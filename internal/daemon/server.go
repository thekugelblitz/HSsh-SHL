// Package daemon — server.go provides the Unix domain socket IPC server
// that accepts and dispatches commands from the hssh CLI.
package daemon

import (
	"bufio"
	"context"
	"encoding/json"
	"fmt"
	"net"
	"os"
	"path/filepath"
	"sync"

	hsshlog "github.com/hostingspell/hssh/internal/log"
	"github.com/hostingspell/hssh/internal/ipc"
)

// Server listens on a Unix domain socket for CLI commands.
type Server struct {
	socketPath string
	daemon     *Daemon
	logger     *hsshlog.Logger
	listener   net.Listener
	mu         sync.Mutex
}

// NewServer creates a new IPC server.
func NewServer(socketPath string, daemon *Daemon, logger *hsshlog.Logger) *Server {
	return &Server{
		socketPath: socketPath,
		daemon:     daemon,
		logger:     logger,
	}
}

// Serve starts listening for connections. Blocks until context is cancelled.
func (s *Server) Serve(ctx context.Context) error {
	// Remove stale socket file
	if err := os.Remove(s.socketPath); err != nil && !os.IsNotExist(err) {
		return fmt.Errorf("removing stale socket: %w", err)
	}

	var err error
	s.listener, err = net.Listen("unix", s.socketPath)
	if err != nil {
		return fmt.Errorf("listening on %s: %w", s.socketPath, err)
	}
	defer s.listener.Close()

	// Set socket permissions (owner-only)
	if err := os.Chmod(s.socketPath, 0600); err != nil {
		s.logger.Warn("Could not set socket permissions", "error", err)
	}

	s.logger.Info("IPC server listening", "socket", s.socketPath)

	// Accept connections in a goroutine, respect context cancellation
	go func() {
		<-ctx.Done()
		s.listener.Close()
	}()

	for {
		conn, err := s.listener.Accept()
		if err != nil {
			select {
			case <-ctx.Done():
				return nil // Expected shutdown
			default:
				s.logger.Error("Accept error", "error", err)
				continue
			}
		}

		go s.handleConnection(ctx, conn)
	}
}

// handleConnection processes a single client connection.
func (s *Server) handleConnection(ctx context.Context, conn net.Conn) {
	defer conn.Close()

	scanner := bufio.NewScanner(conn)
	// Allow large messages (16 MB max)
	scanner.Buffer(make([]byte, 0, 64*1024), 16*1024*1024)

	for scanner.Scan() {
		var req ipc.Request
		if err := json.Unmarshal(scanner.Bytes(), &req); err != nil {
			s.sendResponse(conn, ipc.NewErrorResponse("invalid request: "+err.Error()))
			continue
		}

		resp := s.dispatch(ctx, &req)
		s.sendResponse(conn, resp)
	}
}

// dispatch routes a request to the appropriate handler.
func (s *Server) dispatch(ctx context.Context, req *ipc.Request) *ipc.Response {
	switch req.Type {
	case ipc.MsgDaemonStatus:
		return ipc.NewOKResponse(s.daemon.Status())

	case ipc.MsgRunJob:
		if req.Plugin == "" {
			return ipc.NewErrorResponse("plugin ID is required")
		}
		j, err := s.daemon.manager.Submit(req.Plugin, req.Params)
		if err != nil {
			return ipc.NewErrorResponse(err.Error())
		}
		return &ipc.Response{
			Type:    ipc.MsgJobCreated,
			Success: true,
			Data:    map[string]string{"job_id": j.ID},
		}

	case ipc.MsgStopJob:
		if req.ID == "" {
			return ipc.NewErrorResponse("job ID is required")
		}
		if err := s.daemon.manager.Stop(req.ID); err != nil {
			return ipc.NewErrorResponse(err.Error())
		}
		return ipc.NewOKResponse("job stopped")

	case ipc.MsgPauseJob:
		if req.ID == "" {
			return ipc.NewErrorResponse("job ID is required")
		}
		if err := s.daemon.manager.Pause(req.ID); err != nil {
			return ipc.NewErrorResponse(err.Error())
		}
		return ipc.NewOKResponse("job paused")

	case ipc.MsgResumeJob:
		if req.ID == "" {
			return ipc.NewErrorResponse("job ID is required")
		}
		if err := s.daemon.manager.Resume(req.ID); err != nil {
			return ipc.NewErrorResponse(err.Error())
		}
		return ipc.NewOKResponse("job resumed")

	case ipc.MsgRestartJob:
		if req.ID == "" {
			return ipc.NewErrorResponse("job ID is required")
		}
		newJob, err := s.daemon.manager.Restart(req.ID)
		if err != nil {
			return ipc.NewErrorResponse(err.Error())
		}
		return &ipc.Response{
			Type:    ipc.MsgJobCreated,
			Success: true,
			Data:    map[string]string{"job_id": newJob.ID},
		}

	case ipc.MsgDeleteJob:
		if req.ID == "" {
			return ipc.NewErrorResponse("job ID is required")
		}
		if err := s.daemon.manager.Delete(req.ID); err != nil {
			return ipc.NewErrorResponse(err.Error())
		}
		return ipc.NewOKResponse("job deleted")

	case ipc.MsgListJobs:
		jobs := s.daemon.manager.ListActive()
		hist, _ := s.daemon.store.GetHistory(20, 0, "", "") // Add 20 recent jobs
		
		result := ipc.JobListFromJobs(jobs)
		
		// Dedup running jobs from history so they don't appear twice
		activeIDs := make(map[string]bool)
		for _, j := range jobs {
			activeIDs[j.ID] = true
		}
		
		histList := ipc.JobListFromHistory(hist)
		for _, h := range histList {
			id := h["id"].(string)
			if !activeIDs[id] {
				result = append(result, h)
			}
		}

		return &ipc.Response{
			Type:    ipc.MsgJobList,
			Success: true,
			Data:    result,
		}

	case ipc.MsgGetJob:
		if req.ID == "" {
			return ipc.NewErrorResponse("job ID is required")
		}
		j := s.daemon.manager.Get(req.ID)
		if j == nil {
			return ipc.NewErrorResponse("job not found: " + req.ID)
		}
		return &ipc.Response{
			Type:    ipc.MsgJobDetail,
			Success: true,
			Data:    j,
		}

	case ipc.MsgGetJobLogs:
		if req.ID == "" {
			return ipc.NewErrorResponse("job ID is required")
		}
		logPath := filepath.Join(s.daemon.cfg.Paths.JobLogsDir, req.ID+".log")
		data, err := os.ReadFile(logPath)
		if err != nil {
			if os.IsNotExist(err) {
				return ipc.NewOKResponse("Waiting for logs...")
			}
			return ipc.NewErrorResponse(err.Error())
		}
		// Return last ~10KB if too large
		if len(data) > 10240 {
			data = data[len(data)-10240:]
		}
		return ipc.NewOKResponse(string(data))

	case ipc.MsgListPlugins:
		plugins := s.daemon.registry.List()
		return &ipc.Response{
			Type:    ipc.MsgPluginList,
			Success: true,
			Data:    ipc.PluginListFromPlugins(plugins),
		}

	case ipc.MsgGetPlugin:
		if req.ID == "" {
			return ipc.NewErrorResponse("plugin ID is required")
		}
		p := s.daemon.registry.Get(req.ID)
		if p == nil {
			return ipc.NewErrorResponse("plugin not found: " + req.ID)
		}
		return &ipc.Response{
			Type:    ipc.MsgPluginDetail,
			Success: true,
			Data:    p,
		}

	case ipc.MsgGetStats:
		stats := s.daemon.store.GetStats()
		return &ipc.Response{
			Type:    ipc.MsgStatsData,
			Success: true,
			Data:    stats,
		}

	default:
		return ipc.NewErrorResponse(fmt.Sprintf("unknown message type: %s", req.Type))
	}
}

func (s *Server) sendResponse(conn net.Conn, resp *ipc.Response) {
	data, err := json.Marshal(resp)
	if err != nil {
		s.logger.Error("Failed to marshal response", "error", err)
		return
	}
	data = append(data, '\n')
	if _, err := conn.Write(data); err != nil {
		s.logger.Debug("Failed to write response", "error", err)
	}
}
