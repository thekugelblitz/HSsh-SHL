// Package job — scheduler.go implements the cron-replacement scheduler
// for automated job execution.
package job

import (
	"context"
	"sync"
	"time"

	"github.com/hostingspell/hssh/internal/config"
	hsshlog "github.com/hostingspell/hssh/internal/log"
)

// Schedule defines a recurring job execution plan.
type Schedule struct {
	ID       string            `json:"id"        yaml:"id"`
	PluginID string            `json:"plugin_id" yaml:"plugin_id"`
	Cron     string            `json:"cron"      yaml:"cron"`      // Cron expression
	Params   map[string]string `json:"params"    yaml:"params"`
	Enabled  bool              `json:"enabled"   yaml:"enabled"`
	LastRun  *time.Time        `json:"last_run,omitempty"`
	NextRun  *time.Time        `json:"next_run,omitempty"`
}

// Scheduler manages recurring job schedules.
type Scheduler struct {
	cfg       *config.Config
	logger    *hsshlog.Logger
	manager   *Manager

	mu        sync.RWMutex
	schedules map[string]*Schedule
}

// NewScheduler creates a new job scheduler.
func NewScheduler(cfg *config.Config, logger *hsshlog.Logger, manager *Manager) *Scheduler {
	return &Scheduler{
		cfg:       cfg,
		logger:    logger,
		manager:   manager,
		schedules: make(map[string]*Schedule),
	}
}

// Run starts the scheduler loop. Checks for due jobs every minute.
func (s *Scheduler) Run(ctx context.Context) {
	s.logger.Info("Scheduler started",
		"recover_missed", s.cfg.Scheduler.RecoverMissed,
	)

	ticker := time.NewTicker(time.Minute)
	defer ticker.Stop()

	for {
		select {
		case <-ctx.Done():
			s.logger.Info("Scheduler stopping")
			return
		case <-ticker.C:
			s.checkDueJobs()
		}
	}
}

// AddSchedule registers a new schedule.
func (s *Scheduler) AddSchedule(sched *Schedule) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.schedules[sched.ID] = sched
	s.logger.Info("Schedule added", "id", sched.ID, "plugin", sched.PluginID, "cron", sched.Cron)
}

// RemoveSchedule removes a schedule by ID.
func (s *Scheduler) RemoveSchedule(id string) {
	s.mu.Lock()
	defer s.mu.Unlock()
	delete(s.schedules, id)
	s.logger.Info("Schedule removed", "id", id)
}

// ListSchedules returns all registered schedules.
func (s *Scheduler) ListSchedules() []*Schedule {
	s.mu.RLock()
	defer s.mu.RUnlock()

	list := make([]*Schedule, 0, len(s.schedules))
	for _, sched := range s.schedules {
		list = append(list, sched)
	}
	return list
}

// checkDueJobs evaluates all schedules and submits jobs for any that are due.
func (s *Scheduler) checkDueJobs() {
	s.mu.RLock()
	defer s.mu.RUnlock()

	for _, sched := range s.schedules {
		if !sched.Enabled {
			continue
		}

		if sched.NextRun != nil && time.Now().Before(*sched.NextRun) {
			continue
		}

		// Submit the job
		_, err := s.manager.Submit(sched.PluginID, sched.Params)
		if err != nil {
			s.logger.Error("Scheduled job submission failed",
				"schedule_id", sched.ID,
				"plugin", sched.PluginID,
				"error", err,
			)
			continue
		}

		now := time.Now()
		sched.LastRun = &now
		s.logger.Info("Scheduled job submitted",
			"schedule_id", sched.ID,
			"plugin", sched.PluginID,
		)
	}
}
