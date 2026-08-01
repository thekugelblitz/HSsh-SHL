// Package daemon implements the hsshd daemon lifecycle, managing the
// plugin registry, job engine, socket server, and all subsystems.
package daemon

import (
	"context"
	"fmt"
	"os"
	"os/signal"
	"sync"
	"syscall"
	"time"

	"github.com/hostingspell/hssh/internal/api"
	"github.com/hostingspell/hssh/internal/config"
	"github.com/hostingspell/hssh/internal/history"
	"github.com/hostingspell/hssh/internal/job"
	hsshlog "github.com/hostingspell/hssh/internal/log"
	"github.com/hostingspell/hssh/internal/plugin"
)

// Daemon is the central orchestrator for the hssh platform.
type Daemon struct {
	cfg       *config.Config
	logger    *hsshlog.Logger
	registry  *plugin.Registry
	manager   *job.Manager
	scheduler *job.Scheduler
	store     *history.Store
	server    *Server
	apiServer *api.Server

	startedAt time.Time
	ctx       context.Context
	cancel    context.CancelFunc
	wg        sync.WaitGroup
}

// New creates a new Daemon with the given configuration.
func New(cfg *config.Config, logger *hsshlog.Logger) (*Daemon, error) {
	ctx, cancel := context.WithCancel(context.Background())

	d := &Daemon{
		cfg:       cfg,
		logger:    logger,
		startedAt: time.Now(),
		ctx:       ctx,
		cancel:    cancel,
	}

	// Initialize plugin registry
	d.registry = plugin.NewRegistry(logger)

	// Initialize history store
	store, err := history.NewStore(cfg.Paths.Database, logger)
	if err != nil {
		cancel()
		return nil, fmt.Errorf("initializing history store: %w", err)
	}
	d.store = store

	// Initialize job manager (using adapter to bridge job ↔ history)
	adapter := newHistoryAdapter(d.store)
	d.manager = job.NewManager(cfg, logger, d.registry, adapter)

	// Initialize scheduler
	d.scheduler = job.NewScheduler(cfg, logger, d.manager)

	// Initialize IPC server
	d.server = NewServer(cfg.Daemon.SocketPath, d, logger)

	// Initialize API server
	if cfg.API.Enabled {
		d.apiServer = api.NewServer(cfg, logger, d.manager, d.registry, d.store)
	}

	return d, nil
}

// Start begins all daemon subsystems and blocks until shutdown.
func (d *Daemon) Start() error {
	d.logger.Info("Starting hsshd",
		"version", config.Version,
		"pid", os.Getpid(),
		"socket", d.cfg.Daemon.SocketPath,
	)

	// Create required directories
	if err := d.ensureDirectories(); err != nil {
		return fmt.Errorf("creating directories: %w", err)
	}

	// Load plugins
	pluginCount := 0
	for _, dir := range d.cfg.Paths.PluginDirs {
		n, err := d.registry.LoadFromDirectory(dir)
		if err != nil {
			d.logger.Warn("Failed to load plugins from directory", "dir", dir, "error", err)
			continue
		}
		pluginCount += n
	}
	d.logger.Info("Plugins loaded", "count", pluginCount)

	// Start job manager
	d.wg.Add(1)
	go func() {
		defer d.wg.Done()
		d.manager.Run(d.ctx)
	}()

	// Start scheduler if enabled
	if d.cfg.Scheduler.Enabled {
		d.wg.Add(1)
		go func() {
			defer d.wg.Done()
			d.scheduler.Run(d.ctx)
		}()
	}

	// Start IPC server
	d.wg.Add(1)
	go func() {
		defer d.wg.Done()
		if err := d.server.Serve(d.ctx); err != nil {
			d.logger.Error("IPC server error", "error", err)
		}
	}()

	d.logger.Info("Daemon ready",
		"plugins", pluginCount,
		"max_jobs", d.cfg.Daemon.MaxConcurrentJobs,
	)

	// Start API server if enabled
	if d.apiServer != nil {
		d.wg.Add(1)
		go func() {
			defer d.wg.Done()
			addr := d.cfg.API.Listen
			if addr == "" {
				addr = "127.0.0.1:8080"
			}
			if err := d.apiServer.Start(addr); err != nil {
				d.logger.Error("API server error", "error", err)
			}
		}()
	}

	// Wait for shutdown signal
	d.waitForSignals()

	return nil
}

// Stop gracefully shuts down all daemon subsystems.
func (d *Daemon) Stop() {
	d.logger.Info("Initiating graceful shutdown",
		"timeout", fmt.Sprintf("%ds", d.cfg.Daemon.ShutdownTimeout),
	)

	// Signal all subsystems to stop
	d.cancel()

	// Wait for subsystems with timeout
	done := make(chan struct{})
	go func() {
		d.wg.Wait()
		close(done)
	}()

	select {
	case <-done:
		d.logger.Info("All subsystems stopped gracefully")
	case <-time.After(time.Duration(d.cfg.Daemon.ShutdownTimeout) * time.Second):
		d.logger.Warn("Shutdown timeout reached, forcing exit")
	}

	// Close the history store
	if err := d.store.Close(); err != nil {
		d.logger.Error("Error closing history store", "error", err)
	}

	d.logger.Info("Daemon stopped", "uptime", time.Since(d.startedAt).String())
}

// Status returns current daemon status information.
func (d *Daemon) Status() DaemonStatus {
	return DaemonStatus{
		Version:     config.Version,
		PID:         os.Getpid(),
		Uptime:      time.Since(d.startedAt).String(),
		StartedAt:   d.startedAt,
		PluginCount: d.registry.Count(),
		JobsRunning: d.manager.RunningCount(),
		JobsQueued:  d.manager.QueuedCount(),
	}
}

// DaemonStatus holds current daemon state for IPC responses.
type DaemonStatus struct {
	Version     string    `json:"version"`
	PID         int       `json:"pid"`
	Uptime      string    `json:"uptime"`
	StartedAt   time.Time `json:"started_at"`
	PluginCount int       `json:"plugin_count"`
	JobsRunning int       `json:"jobs_running"`
	JobsQueued  int       `json:"jobs_queued"`
}

func (d *Daemon) waitForSignals() {
	sigCh := make(chan os.Signal, 1)
	signal.Notify(sigCh, syscall.SIGTERM, syscall.SIGINT, syscall.SIGHUP)

	for {
		select {
		case sig := <-sigCh:
			switch sig {
			case syscall.SIGHUP:
				d.logger.Info("Received SIGHUP, reloading configuration")
				d.reloadConfig()
			case syscall.SIGTERM, syscall.SIGINT:
				d.logger.Info("Received shutdown signal", "signal", sig)
				d.Stop()
				return
			}
		case <-d.ctx.Done():
			return
		}
	}
}

func (d *Daemon) reloadConfig() {
	cfgPath := config.FindConfigFile()
	newCfg, err := config.Load(cfgPath)
	if err != nil {
		d.logger.Error("Config reload failed", "error", err)
		return
	}
	d.cfg = newCfg
	d.logger.Info("Configuration reloaded successfully")
}

func (d *Daemon) ensureDirectories() error {
	dirs := []string{
		d.cfg.Paths.DataDir,
		d.cfg.Paths.LogDir,
		d.cfg.Paths.JobLogsDir,
	}
	for _, dir := range dirs {
		if err := os.MkdirAll(dir, 0750); err != nil {
			return fmt.Errorf("creating %s: %w", dir, err)
		}
	}

	// Ensure socket directory exists
	socketDir := d.cfg.Daemon.SocketPath
	if idx := len(socketDir) - 1; idx > 0 {
		for i := idx; i >= 0; i-- {
			if socketDir[i] == '/' {
				socketDir = socketDir[:i]
				break
			}
		}
		if err := os.MkdirAll(socketDir, 0750); err != nil {
			return fmt.Errorf("creating socket dir %s: %w", socketDir, err)
		}
	}

	return nil
}
