// Package job defines the core job domain model for the hssh platform.
// Every plugin execution becomes a tracked Job with a unique ID, lifecycle
// states, resource metrics, and timing information.
package job

import (
	"sync"
	"time"

	"github.com/google/uuid"
)

// State represents the lifecycle state of a job.
type State string

const (
	StateQueued    State = "queued"
	StateStarting  State = "starting"
	StateRunning   State = "running"
	StateWaiting   State = "waiting"
	StatePaused    State = "paused"
	StateCompleted State = "completed"
	StateCancelled State = "cancelled"
	StateFailed    State = "failed"
	StateTimeout   State = "timeout"
	StateKilled    State = "killed"
)

// IsTerminal returns true if the job state is a final state.
func (s State) IsTerminal() bool {
	switch s {
	case StateCompleted, StateCancelled, StateFailed, StateTimeout, StateKilled:
		return true
	}
	return false
}

// IsActive returns true if the job is currently executing or about to execute.
func (s State) IsActive() bool {
	switch s {
	case StateQueued, StateStarting, StateRunning, StateWaiting, StatePaused:
		return true
	}
	return false
}

// Priority controls job scheduling order. Lower value = higher priority.
type Priority int

const (
	PriorityCritical Priority = 0
	PriorityHigh     Priority = 10
	PriorityNormal   Priority = 50
	PriorityLow      Priority = 90
	PriorityIdle     Priority = 100
)

// Resources tracks CPU, memory, and IO usage for a running job.
type Resources struct {
	CPUPercent    float64 `json:"cpu_percent"`
	MemoryBytes   int64   `json:"memory_bytes"`
	DiskReadBytes int64   `json:"disk_read_bytes"`
	DiskWriteBytes int64  `json:"disk_write_bytes"`
	OpenFiles     int     `json:"open_files"`
	ChildPIDs     []int   `json:"child_pids,omitempty"`
}

// Progress tracks execution progress for a running job.
type Progress struct {
	Percent     float64 `json:"percent"`
	CurrentStep string  `json:"current_step"`
	TotalSteps  int     `json:"total_steps"`
	StepIndex   int     `json:"step_index"`
	Message     string  `json:"message"`
	ETA         string  `json:"eta,omitempty"`
}

// Job represents a single plugin execution managed by the daemon.
type Job struct {
	mu sync.RWMutex

	// Identity
	ID       string `json:"id"`
	PluginID string `json:"plugin_id"`

	// Process
	PID int `json:"pid,omitempty"`

	// Lifecycle
	State    State  `json:"state"`
	ExitCode int    `json:"exit_code"`
	Error    string `json:"error,omitempty"`

	// Ownership
	Owner    string   `json:"owner"`
	Priority Priority `json:"priority"`

	// Parameters passed to the plugin
	Params map[string]string `json:"params,omitempty"`

	// Display — formatted command line for UI display
	Args string `json:"args,omitempty"`

	// Progress tracking
	Progress Progress `json:"progress"`

	// Resource usage (last sampled)
	Resources Resources `json:"resources"`

	// Timing
	CreatedAt   time.Time  `json:"created_at"`
	StartedAt   *time.Time `json:"started_at,omitempty"`
	FinishedAt  *time.Time `json:"finished_at,omitempty"`

	// Logging
	LogFile     string `json:"log_file,omitempty"`
	ArtifactDir string `json:"artifact_dir,omitempty"`
}

// NewJob creates a new queued job for the given plugin.
func NewJob(pluginID string, owner string, params map[string]string) *Job {
	return &Job{
		ID:        uuid.New().String(),
		PluginID:  pluginID,
		State:     StateQueued,
		Owner:     owner,
		Priority:  PriorityNormal,
		Params:    params,
		CreatedAt: time.Now(),
		ExitCode:  -1,
	}
}

// SetState updates the job state with proper locking.
func (j *Job) SetState(state State) {
	j.mu.Lock()
	defer j.mu.Unlock()
	j.State = state

	now := time.Now()
	switch state {
	case StateRunning:
		if j.StartedAt == nil {
			j.StartedAt = &now
		}
	case StateCompleted, StateFailed, StateCancelled, StateTimeout, StateKilled:
		j.FinishedAt = &now
	}
}

// GetState returns the current job state with proper locking.
func (j *Job) GetState() State {
	j.mu.RLock()
	defer j.mu.RUnlock()
	return j.State
}

// SetProgress updates the job progress with proper locking.
func (j *Job) SetProgress(p Progress) {
	j.mu.Lock()
	defer j.mu.Unlock()
	j.Progress = p
}

// GetProgress returns the current progress with proper locking.
func (j *Job) GetProgress() Progress {
	j.mu.RLock()
	defer j.mu.RUnlock()
	return j.Progress
}

// SetResources updates the resource snapshot with proper locking.
func (j *Job) SetResources(r Resources) {
	j.mu.Lock()
	defer j.mu.Unlock()
	j.Resources = r
}

// Duration returns how long the job has been running (or ran).
func (j *Job) Duration() time.Duration {
	j.mu.RLock()
	defer j.mu.RUnlock()

	if j.StartedAt == nil {
		return 0
	}
	if j.FinishedAt != nil {
		return j.FinishedAt.Sub(*j.StartedAt)
	}
	return time.Since(*j.StartedAt)
}

// Summary returns a one-line description of the job for display.
func (j *Job) Summary() string {
	j.mu.RLock()
	defer j.mu.RUnlock()
	return j.ID[:8] + " " + j.PluginID + " [" + string(j.State) + "]"
}

// JobRecord is used by the history store for persistence.
// Defined here to avoid circular imports.
type JobRecord struct {
	ID              string     `json:"id"`
	PluginID        string     `json:"plugin_id"`
	State           string     `json:"state"`
	ExitCode        int        `json:"exit_code"`
	Error           string     `json:"error,omitempty"`
	Owner           string     `json:"owner"`
	Priority        int        `json:"priority"`
	Params          string     `json:"params,omitempty"`
	Args            string     `json:"args,omitempty"`
	ProgressPercent float64    `json:"progress_percent"`
	ProgressMessage string     `json:"progress_message,omitempty"`
	CreatedAt       time.Time  `json:"created_at"`
	StartedAt       *time.Time `json:"started_at,omitempty"`
	FinishedAt      *time.Time `json:"finished_at,omitempty"`
	DurationMs      int64      `json:"duration_ms"`
	LogFile         string     `json:"log_file,omitempty"`
	ArtifactDir     string     `json:"artifact_dir,omitempty"`
}

// GetJobRecord returns a serializable record for history persistence.
func (j *Job) GetJobRecord() JobRecord {
	j.mu.RLock()
	defer j.mu.RUnlock()

	var durationMs int64
	if j.StartedAt != nil {
		end := time.Now()
		if j.FinishedAt != nil {
			end = *j.FinishedAt
		}
		durationMs = end.Sub(*j.StartedAt).Milliseconds()
	}

	return JobRecord{
		ID:              j.ID,
		PluginID:        j.PluginID,
		State:           string(j.State),
		ExitCode:        j.ExitCode,
		Error:           j.Error,
		Owner:           j.Owner,
		Priority:        int(j.Priority),
		Args:            j.Args,
		ProgressPercent: j.Progress.Percent,
		ProgressMessage: j.Progress.Message,
		CreatedAt:       j.CreatedAt,
		StartedAt:       j.StartedAt,
		FinishedAt:      j.FinishedAt,
		DurationMs:      durationMs,
		LogFile:         j.LogFile,
		ArtifactDir:     j.ArtifactDir,
	}
}

