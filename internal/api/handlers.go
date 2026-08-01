package api

import (
	"encoding/json"
	"net/http"
	"os"

	"github.com/hostingspell/hssh/internal/config"
)

func (s *Server) handleStatus(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		s.errorResponse(w, "Method not allowed", http.StatusMethodNotAllowed)
		return
	}

	s.jsonResponse(w, map[string]interface{}{
		"version":      config.Version,
		"uptime":       "API uptime tracking not fully wired",
		"pid":          os.Getpid(),
		"plugin_count": len(s.registry.List()),
		"jobs_running": s.manager.RunningCount(),
	}, http.StatusOK)
}

func (s *Server) handleListJobs(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		s.errorResponse(w, "Method not allowed", http.StatusMethodNotAllowed)
		return
	}

	jobs := s.manager.ListActive()
	s.jsonResponse(w, jobs, http.StatusOK)
}

func (s *Server) handleRunJob(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		s.errorResponse(w, "Method not allowed", http.StatusMethodNotAllowed)
		return
	}

	var req struct {
		Plugin string            `json:"plugin"`
		Params map[string]string `json:"params"`
	}

	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		s.errorResponse(w, "Invalid request body", http.StatusBadRequest)
		return
	}

	if req.Plugin == "" {
		s.errorResponse(w, "Plugin ID is required", http.StatusBadRequest)
		return
	}

	if req.Params == nil {
		req.Params = make(map[string]string)
	}

	job, err := s.manager.Submit(req.Plugin, req.Params)
	if err != nil {
		s.errorResponse(w, err.Error(), http.StatusInternalServerError)
		return
	}

	s.jsonResponse(w, map[string]string{"job_id": job.ID}, http.StatusAccepted)
}

func (s *Server) handleStopJob(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		s.errorResponse(w, "Method not allowed", http.StatusMethodNotAllowed)
		return
	}

	var req struct {
		JobID string `json:"job_id"`
	}

	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		s.errorResponse(w, "Invalid request body", http.StatusBadRequest)
		return
	}

	if err := s.manager.Stop(req.JobID); err != nil {
		s.errorResponse(w, err.Error(), http.StatusNotFound)
		return
	}

	s.jsonResponse(w, map[string]string{"status": "stopped"}, http.StatusOK)
}

func (s *Server) handleListPlugins(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		s.errorResponse(w, "Method not allowed", http.StatusMethodNotAllowed)
		return
	}

	plugins := s.registry.List()
	s.jsonResponse(w, plugins, http.StatusOK)
}

func (s *Server) handleStats(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		s.errorResponse(w, "Method not allowed", http.StatusMethodNotAllowed)
		return
	}

	stats := s.store.GetStats()
	s.jsonResponse(w, stats, http.StatusOK)
}
