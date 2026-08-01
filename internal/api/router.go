// Package api provides a RESTful interface for the hssh daemon.
package api

import (
	"encoding/json"
	"net/http"
	"time"

	"github.com/hostingspell/hssh/internal/config"
	"github.com/hostingspell/hssh/internal/history"
	"github.com/hostingspell/hssh/internal/job"
	hsshlog "github.com/hostingspell/hssh/internal/log"
	"github.com/hostingspell/hssh/internal/plugin"
)

// Server handles REST API requests.
type Server struct {
	cfg      *config.Config
	logger   *hsshlog.Logger
	manager  *job.Manager
	registry *plugin.Registry
	store    *history.Store
	router   *http.ServeMux
	server   *http.Server
}

// NewServer creates a new REST API server.
func NewServer(cfg *config.Config, logger *hsshlog.Logger, m *job.Manager, r *plugin.Registry, s *history.Store) *Server {
	srv := &Server{
		cfg:      cfg,
		logger:   logger,
		manager:  m,
		registry: r,
		store:    s,
		router:   http.NewServeMux(),
	}
	srv.routes()
	return srv
}

func (s *Server) routes() {
	// Status
	s.router.HandleFunc("/api/v1/status", s.handleStatus)

	// Jobs
	s.router.HandleFunc("/api/v1/jobs", s.handleListJobs)
	s.router.HandleFunc("/api/v1/jobs/run", s.handleRunJob)
	s.router.HandleFunc("/api/v1/jobs/stop", s.handleStopJob)

	// Plugins
	s.router.HandleFunc("/api/v1/plugins", s.handleListPlugins)

	// History & Stats
	s.router.HandleFunc("/api/v1/stats", s.handleStats)
}

// Start begins listening on the configured address.
func (s *Server) Start(addr string) error {
	s.server = &http.Server{
		Addr:         addr,
		Handler:      s.router,
		ReadTimeout:  15 * time.Second,
		WriteTimeout: 15 * time.Second,
		IdleTimeout:  60 * time.Second,
	}

	s.logger.Info("Starting REST API server", "addr", addr)
	return s.server.ListenAndServe()
}

// Stop gracefully shuts down the API server.
func (s *Server) Stop() error {
	if s.server != nil {
		return s.server.Close()
	}
	return nil
}

// --- Helpers ---

func (s *Server) jsonResponse(w http.ResponseWriter, data interface{}, statusCode int) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(statusCode)
	if err := json.NewEncoder(w).Encode(data); err != nil {
		s.logger.Error("Failed to encode JSON response", "error", err)
	}
}

func (s *Server) errorResponse(w http.ResponseWriter, message string, statusCode int) {
	s.jsonResponse(w, map[string]string{"error": message}, statusCode)
}
