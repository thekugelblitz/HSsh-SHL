// Package job — manager.go implements the process manager that spawns,
// monitors, and controls plugin execution as managed jobs.
package job

import (
	"bufio"
	"context"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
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

	// Build display args string
	j.Args = m.buildArgsString(p, params)

	// Create per-job artifact directory
	artifactDir := filepath.Join(m.cfg.Paths.JobLogsDir, j.ID)
	if err := os.MkdirAll(artifactDir, 0750); err != nil {
		m.logger.Warn("Could not create job artifact dir", "dir", artifactDir, "error", err)
	} else {
		j.ArtifactDir = artifactDir
	}

	// Set log file path
	j.LogFile = filepath.Join(m.cfg.Paths.JobLogsDir, j.ID+".log")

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
	err := exec.Command("kill", "-STOP", fmt.Sprintf("%d", cmd.Process.Pid)).Run()
	if err == nil {
		if j := m.Get(jobID); j != nil {
			j.SetState(StatePaused)
		}
	}
	return err
}

// Resume sends SIGCONT to a paused job
func (m *Manager) Resume(jobID string) error {
	m.mu.Lock()
	cmd, ok := m.cmds[jobID]
	m.mu.Unlock()
	if !ok || cmd == nil || cmd.Process == nil {
		return fmt.Errorf("job not running")
	}
	err := exec.Command("kill", "-CONT", fmt.Sprintf("%d", cmd.Process.Pid)).Run()
	if err == nil {
		if j := m.Get(jobID); j != nil {
			j.SetState(StateRunning)
		}
	}
	return err
}

// Restart stops the current job (if running) and submits a new one with
// the same plugin and params. Returns the new job.
func (m *Manager) Restart(jobID string) (*Job, error) {
	j := m.Get(jobID)
	if j == nil {
		return nil, fmt.Errorf("job not found: %s", jobID)
	}

	// Stop if still active
	if j.GetState().IsActive() {
		_ = m.Stop(jobID)
		// Brief pause for cleanup
		time.Sleep(200 * time.Millisecond)
	}

	// Submit a new job with the same plugin and params
	return m.Submit(j.PluginID, j.Params)
}

// Delete removes a job from the active map. Only terminal jobs can be deleted.
func (m *Manager) Delete(jobID string) error {
	m.mu.Lock()
	defer m.mu.Unlock()

	j, ok := m.jobs[jobID]
	if !ok {
		return fmt.Errorf("job not found: %s", jobID)
	}
	if !j.GetState().IsTerminal() {
		return fmt.Errorf("cannot delete active job %s (state: %s)", jobID[:8], j.GetState())
	}

	delete(m.jobs, jobID)
	return nil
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

// ListAll returns all jobs in the active map (including terminal ones
// that haven't been cleaned up yet).
func (m *Manager) ListAll() []*Job {
	m.mu.RLock()
	defer m.mu.RUnlock()

	all := make([]*Job, 0, len(m.jobs))
	for _, j := range m.jobs {
		all = append(all, j)
	}
	return all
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

// buildArgsString creates a human-readable representation of the command args.
func (m *Manager) buildArgsString(p *plugin.Plugin, params map[string]string) string {
	var parts []string
	parts = append(parts, p.ID)
	for k, v := range params {
		if v == "" {
			continue
		}
		if k == "_raw_args" {
			parts = append(parts, v)
		} else {
			parts = append(parts, fmt.Sprintf("--%s=%s", k, v))
		}
	}
	return strings.Join(parts, " ")
}

// sdkPath returns the absolute path to the hssh_sdk.sh bash library.
func (m *Manager) sdkPath() string {
	// Try each plugin dir for the SDK
	for _, dir := range m.cfg.Paths.PluginDirs {
		path := filepath.Join(dir, "hssh_sdk.sh")
		if _, err := os.Stat(path); err == nil {
			return path
		}
		// Also check parent of category dirs
		parent := filepath.Dir(dir)
		path = filepath.Join(parent, "hssh_sdk.sh")
		if _, err := os.Stat(path); err == nil {
			return path
		}
	}
	return ""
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

	// Set environment variables for the HSSH SDK
	cmd.Env = append(os.Environ(),
		"HSSH_JOB_ID="+j.ID,
		"HSSH_JOB_LOG="+j.LogFile,
		"HSSH_JOB_DIR="+j.ArtifactDir,
		"HSSH_PLUGIN_ID="+j.PluginID,
		"HSSH_SDK_DIR="+filepath.Dir(m.sdkPath()),
	)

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

	// Stream stdout — parse progress protocol lines
	go func() {
		scanner := bufio.NewScanner(stdout)
		scanner.Buffer(make([]byte, 0, 64*1024), 1024*1024)
		for scanner.Scan() {
			line := scanner.Text()

			// Check for HSSH progress protocol line
			if strings.HasPrefix(line, "##HSSH_PROGRESS:") {
				m.parseProgressLine(j, line)
				continue // Don't log protocol lines
			}

			jlog.Info(line)
		}
	}()

	// Stream stderr
	go func() {
		scanner := bufio.NewScanner(stderr)
		scanner.Buffer(make([]byte, 0, 64*1024), 1024*1024)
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

// parseProgressLine extracts percent and message from a progress protocol line.
// Format: ##HSSH_PROGRESS:<percent>:<message>
func (m *Manager) parseProgressLine(j *Job, line string) {
	// Strip the prefix
	data := strings.TrimPrefix(line, "##HSSH_PROGRESS:")
	parts := strings.SplitN(data, ":", 2)
	if len(parts) < 1 {
		return
	}

	percent, err := strconv.ParseFloat(strings.TrimSpace(parts[0]), 64)
	if err != nil {
		return
	}

	message := ""
	if len(parts) > 1 {
		message = strings.TrimSpace(parts[1])
	}

	j.SetProgress(Progress{
		Percent: percent,
		Message: message,
	})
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
