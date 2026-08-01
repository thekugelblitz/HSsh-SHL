// Package job — manager.go implements the process manager that spawns,
// monitors, and controls plugin execution as managed jobs.
package job

import (
	"bufio"
	"context"
	"fmt"
	"os/exec"
	"strings"
	"sync"
	"time"

	"github.com/hostingspell/hssh/internal/config"
	hsshlog "github.com/hostingspell/hssh/internal/log"
	"github.com/hostingspell/hssh/internal/plugin"
)

// HistoryRecorder is the interface used by the Manager to persist job state.
// This avoids a circular dependency between the job and history packages.
type HistoryRecorder interface {
	RecordJobStart(j *Job)
	RecordJobEnd(j *Job)
}

// Manager manages the lifecycle of all jobs: submission, execution,
// monitoring, and cleanup.
type Manager struct {
	cfg      *config.Config
	logger   *hsshlog.Logger
	registry *plugin.Registry
	store    HistoryRecorder

	mu      sync.RWMutex
	jobs    map[string]*Job               // All active jobs by ID
	cancels map[string]context.CancelFunc // Cancel functions for running jobs
	cmds    map[string]*exec.Cmd          // Running commands for signal control
	queue   chan *Job                     // Pending jobs waiting to run

}

// NewManager creates a new job manager.
func NewManager(cfg *config.Config, logger *hsshlog.Logger, registry *plugin.Registry, store HistoryRecorder) *Manager {
	return &Manager{
		cfg:      cfg,
		logger:   logger,
		registry: registry,
		store:    store,
		jobs:     make(map[string]*Job),
		cancels:  make(map[string]context.CancelFunc),
		queue:    make(chan *Job, 1000),
	}
}

// Run starts the job manager main loop. Processes queued jobs up to
// the configured concurrency limit.
func (m *Manager) Run(ctx context.Context) {
	m.logger.Info("Job manager started",
		"max_concurrent", m.cfg.Daemon.MaxConcurrentJobs,
	)

	for {
		select {
		case <-ctx.Done():
			m.logger.Info("Job manager stopping")
			m.cancelAll()
			return
		case j := <-m.queue:
			// Check concurrency limit
			if m.cfg.Daemon.MaxConcurrentJobs > 0 && m.RunningCount() >= m.cfg.Daemon.MaxConcurrentJobs {
				m.logger.Warn("Concurrency limit reached, re-queuing job",
					"job_id", j.ID[:8],
					"running", m.RunningCount(),
				)
				// Re-queue after a brief delay
				go func(job *Job) {
					time.Sleep(time.Second)
					m.queue <- job
				}(j)
				continue
			}

			// Execute the job
			go m.execute(ctx, j)
		}
	}
}

// Submit creates a new job for the given plugin and queues it for execution.
func (m *Manager) Submit(pluginID string, params map[string]string) (*Job, error) {
	p := m.registry.Get(pluginID)
	if p == nil {
		return nil, fmt.Errorf("plugin not found: %s", pluginID)
	}

	// Validate required parameters
	for _, param := range p.RequiredParams() {
		if _, ok := params[param.Name]; !ok {
			return nil, fmt.Errorf("missing required parameter: %s", param.Name)
		}
	}

	j := NewJob(pluginID, "root", params)

	m.mu.Lock()
	m.jobs[j.ID] = j
	m.mu.Unlock()

	m.logger.Info("Job submitted",
		"job_id", j.ID[:8],
		"plugin", pluginID,
	)

	// Record in history
	m.store.RecordJobStart(j)

	// Queue for execution
	m.queue <- j

	return j, nil
}

// Stop cancels a running job.
func (m *Manager) Stop(jobID string) error {
	m.mu.Lock()
	cancel, ok := m.cancels[jobID]
	m.mu.Unlock()

	if !ok {
		return fmt.Errorf("job not found or not running: %s", jobID)
	}

	cancel()
	return nil
}

// Pause sends SIGSTOP to a running job
func (m *Manager) Pause(jobID string) error {
	m.mu.Lock()
	cmd, ok := m.cmds[jobID]
	m.mu.Unlock()
	if !ok || cmd == nil || cmd.Process == nil {
		return fmt.Errorf("job not running")
	}
	return exec.Command("kill", "-STOP", fmt.Sprintf("%d", cmd.Process.Pid)).Run()
}

// Resume sends SIGCONT to a paused job
func (m *Manager) Resume(jobID string) error {
	m.mu.Lock()
	cmd, ok := m.cmds[jobID]
	m.mu.Unlock()
	if !ok || cmd == nil || cmd.Process == nil {
		return fmt.Errorf("job not running")
	}
	return exec.Command("kill", "-CONT", fmt.Sprintf("%d", cmd.Process.Pid)).Run()
}

// Get returns a job by ID, or nil if not found.
func (m *Manager) Get(jobID string) *Job {
	m.mu.RLock()
	defer m.mu.RUnlock()
	return m.jobs[jobID]
}

// ListActive returns all non-terminal jobs.
func (m *Manager) ListActive() []*Job {
	m.mu.RLock()
	defer m.mu.RUnlock()

	var active []*Job
	for _, j := range m.jobs {
		if !j.GetState().IsTerminal() {
			active = append(active, j)
		}
	}
	return active
}

// RunningCount returns the number of currently running jobs.
func (m *Manager) RunningCount() int {
	m.mu.RLock()
	defer m.mu.RUnlock()

	count := 0
	for _, j := range m.jobs {
		if j.GetState() == StateRunning {
			count++
		}
	}
	return count
}

// QueuedCount returns the number of queued jobs.
func (m *Manager) QueuedCount() int {
	return len(m.queue)
}

// execute runs a single job, managing its lifecycle from start to completion.
func (m *Manager) execute(ctx context.Context, j *Job) {
	p := m.registry.Get(j.PluginID)
	if p == nil {
		j.SetState(StateFailed)
		j.Error = "plugin not found"
		m.store.RecordJobEnd(j)
		return
	}

	// Create a cancellable context for this job
	timeout := time.Duration(m.cfg.Daemon.DefaultJobTimeout) * time.Second
	if p.Timeout > 0 {
		timeout = time.Duration(p.Timeout) * time.Second
	}

	var jobCtx context.Context
	var jobCancel context.CancelFunc
	if timeout > 0 {
		jobCtx, jobCancel = context.WithTimeout(ctx, timeout)
	} else {
		jobCtx, jobCancel = context.WithCancel(ctx)
	}
	defer jobCancel()

	// Store cancel function for external stop requests
	m.mu.Lock()
	m.cancels[j.ID] = jobCancel
	m.mu.Unlock()

	// Transition to running
	j.SetState(StateRunning)
	jlog := m.logger.JobLogger(j.ID)

	scriptPath := p.ResolvedScriptPath()
	jlog.Info("Executing plugin",
		"plugin", j.PluginID,
		"script", scriptPath,
	)

	// Build command arguments
	args := []string{scriptPath}
	if len(p.Params) > 0 {
		for _, paramDef := range p.Params {
			if val, ok := j.Params[paramDef.Name]; ok {
				args = append(args, val)
			} else {
				args = append(args, "")
			}
		}
	} else if raw, ok := j.Params["_raw_args"]; ok && raw != "" {
		rawArgs := strings.Fields(raw)
		args = append(args, rawArgs...)
	}

	// Execute the bash script
	cmd := exec.CommandContext(jobCtx, "bash", args...)
	cmd.Dir = p.BasePath

	m.mu.Lock()
	if m.cmds == nil {
		m.cmds = make(map[string]*exec.Cmd)
	}
	m.cmds[j.ID] = cmd
	m.mu.Unlock()
	
	defer func() {
		m.mu.Lock()
		delete(m.cmds, j.ID)
		m.mu.Unlock()
	}()

	// Capture stdout for progress parsing
	stdout, err := cmd.StdoutPipe()
	if err != nil {
		j.SetState(StateFailed)
		j.Error = fmt.Sprintf("stdout pipe: %v", err)
		m.store.RecordJobEnd(j)
		return
	}

	// Capture stderr
	stderr, err := cmd.StderrPipe()
	if err != nil {
		j.SetState(StateFailed)
		j.Error = fmt.Sprintf("stderr pipe: %v", err)
		m.store.RecordJobEnd(j)
		return
	}

	if err := cmd.Start(); err != nil {
		j.SetState(StateFailed)
		j.Error = fmt.Sprintf("start: %v", err)
		m.store.RecordJobEnd(j)
		return
	}

	j.PID = cmd.Process.Pid
	jlog.Info("Process started", "pid", j.PID)

	// Stream stdout
	go func() {
		scanner := bufio.NewScanner(stdout)
		for scanner.Scan() {
			line := scanner.Text()
			jlog.Debug(line)
		}
	}()

	// Stream stderr
	go func() {
		scanner := bufio.NewScanner(stderr)
		for scanner.Scan() {
			line := scanner.Text()
			jlog.Warn(line)
		}
	}()

	// Wait for process to finish
	err = cmd.Wait()

	// Clean up cancel function
	m.mu.Lock()
	delete(m.cancels, j.ID)
	m.mu.Unlock()

	// Determine final state
	if err != nil {
		if jobCtx.Err() == context.DeadlineExceeded {
			j.SetState(StateTimeout)
			j.Error = fmt.Sprintf("timeout after %v", timeout)
			jlog.Warn("Job timed out", "timeout", timeout)
		} else if jobCtx.Err() == context.Canceled {
			j.SetState(StateCancelled)
			jlog.Info("Job cancelled")
		} else {
			j.SetState(StateFailed)
			j.Error = err.Error()
			if exitErr, ok := err.(*exec.ExitError); ok {
				j.ExitCode = exitErr.ExitCode()
			}
			jlog.Error("Job failed", "error", err, "exit_code", j.ExitCode)
		}
	} else {
		j.SetState(StateCompleted)
		j.ExitCode = 0
		jlog.Info("Job completed successfully", "duration", j.Duration())
	}

	// Record completion in history
	m.store.RecordJobEnd(j)

	// Update plugin stats
	m.registry.RecordRun(j.PluginID, j.GetState() == StateCompleted, j.Duration())

	// Clean up job logger
	m.logger.CleanupJobLogger(j.ID)
}

// cancelAll cancels all running jobs (used during shutdown).
func (m *Manager) cancelAll() {
	m.mu.Lock()
	defer m.mu.Unlock()

	for id, cancel := range m.cancels {
		m.logger.Info("Cancelling job on shutdown", "job_id", id[:8])
		cancel()
	}
}
