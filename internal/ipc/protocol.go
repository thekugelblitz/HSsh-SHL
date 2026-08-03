// Package ipc defines the wire protocol for communication between the
// hssh CLI and the hsshd daemon over a Unix domain socket.
// All messages are JSON-encoded with a type discriminator.
package ipc

import (
	"time"

	"github.com/hostingspell/hssh/internal/history"
	"github.com/hostingspell/hssh/internal/job"
	"github.com/hostingspell/hssh/internal/plugin"
)

// MessageType identifies the kind of IPC message.
type MessageType string

const (
	// Requests (CLI → Daemon)
	MsgRunJob       MessageType = "run_job"
	MsgStopJob      MessageType = "stop_job"
	MsgPauseJob     MessageType = "pause_job"
	MsgResumeJob    MessageType = "resume_job"
	MsgRestartJob   MessageType = "restart_job"
	MsgDeleteJob    MessageType = "delete_job"
	MsgListJobs     MessageType = "list_jobs"
	MsgGetJob       MessageType = "get_job"
	MsgGetJobLogs   MessageType = "get_job_logs"
	MsgListPlugins  MessageType = "list_plugins"
	MsgGetPlugin    MessageType = "get_plugin"
	MsgGetLogs      MessageType = "get_logs"
	MsgStreamLogs   MessageType = "stream_logs"
	MsgGetHistory   MessageType = "get_history"
	MsgGetStats     MessageType = "get_stats"
	MsgDaemonStatus MessageType = "daemon_status"
	MsgDoctor       MessageType = "doctor"
	MsgReloadConfig MessageType = "reload_config"

	// Responses (Daemon → CLI)
	MsgOK           MessageType = "ok"
	MsgError        MessageType = "error"
	MsgJobCreated   MessageType = "job_created"
	MsgJobList      MessageType = "job_list"
	MsgJobDetail    MessageType = "job_detail"
	MsgPluginList   MessageType = "plugin_list"
	MsgPluginDetail MessageType = "plugin_detail"
	MsgLogEntries   MessageType = "log_entries"
	MsgLogLine      MessageType = "log_line"
	MsgHistoryList  MessageType = "history_list"
	MsgStatsData    MessageType = "stats_data"
	MsgStatusData   MessageType = "status_data"
	MsgDoctorReport MessageType = "doctor_report"
)

// Request is a message sent from the CLI to the daemon.
type Request struct {
	Type   MessageType       `json:"type"`
	ID     string            `json:"id,omitempty"`      // Job or Plugin ID
	Plugin string            `json:"plugin,omitempty"`   // Plugin ID for run
	Params map[string]string `json:"params,omitempty"`   // Parameters for run
	Filter *FilterParams     `json:"filter,omitempty"`   // For list/history queries
}

// Response is a message sent from the daemon to the CLI.
type Response struct {
	Type    MessageType `json:"type"`
	Success bool        `json:"success"`
	Error   string      `json:"error,omitempty"`
	Data    interface{} `json:"data,omitempty"`
}

// FilterParams controls filtering and pagination for list queries.
type FilterParams struct {
	Plugin   string     `json:"plugin,omitempty"`
	Category string     `json:"category,omitempty"`
	State    string     `json:"state,omitempty"`
	Owner    string     `json:"owner,omitempty"`
	Since    *time.Time `json:"since,omitempty"`
	Until    *time.Time `json:"until,omitempty"`
	Limit    int        `json:"limit,omitempty"`
	Offset   int        `json:"offset,omitempty"`
	Search   string     `json:"search,omitempty"`
}

// DaemonStatusData holds daemon health information.
type DaemonStatusData struct {
	Version     string    `json:"version"`
	Uptime      string    `json:"uptime"`
	StartedAt   time.Time `json:"started_at"`
	PID         int       `json:"pid"`
	JobsRunning int       `json:"jobs_running"`
	JobsQueued  int       `json:"jobs_queued"`
	JobsTotal   int       `json:"jobs_total"`
	PluginCount int       `json:"plugin_count"`
	CPUPercent  float64   `json:"cpu_percent"`
	MemoryMB    float64   `json:"memory_mb"`
}

// StatsData holds aggregated platform statistics.
type StatsData struct {
	TotalJobsRun    int     `json:"total_jobs_run"`
	TotalSuccesses  int     `json:"total_successes"`
	TotalFailures   int     `json:"total_failures"`
	AvgDurationSec  float64 `json:"avg_duration_sec"`
	TopPlugins      []PluginStat `json:"top_plugins"`
	RecentErrors    []ErrorEntry `json:"recent_errors"`
}

// PluginStat holds per-plugin run statistics.
type PluginStat struct {
	PluginID    string  `json:"plugin_id"`
	RunCount    int     `json:"run_count"`
	SuccessRate float64 `json:"success_rate"`
	AvgDuration float64 `json:"avg_duration"`
}

// ErrorEntry is a recent error for display.
type ErrorEntry struct {
	JobID    string    `json:"job_id"`
	PluginID string    `json:"plugin_id"`
	Error    string    `json:"error"`
	Time     time.Time `json:"time"`
}

// DoctorCheck is a single health check result.
type DoctorCheck struct {
	Name    string `json:"name"`
	Status  string `json:"status"` // "ok", "warn", "fail"
	Message string `json:"message"`
}

// LogEntry is a single structured log line.
type LogEntry struct {
	Timestamp time.Time         `json:"timestamp"`
	Level     string            `json:"level"`
	Message   string            `json:"message"`
	JobID     string            `json:"job_id,omitempty"`
	PluginID  string            `json:"plugin_id,omitempty"`
	Fields    map[string]string `json:"fields,omitempty"`
}

// NewOKResponse creates a success response.
func NewOKResponse(data interface{}) *Response {
	return &Response{Type: MsgOK, Success: true, Data: data}
}

// NewErrorResponse creates an error response.
func NewErrorResponse(err string) *Response {
	return &Response{Type: MsgError, Success: false, Error: err}
}

// JobListFromJobs converts a slice of jobs to serializable data.
func JobListFromJobs(jobs []*job.Job) []map[string]interface{} {
	result := make([]map[string]interface{}, len(jobs))
	for i, j := range jobs {
		result[i] = map[string]interface{}{
			"id":           j.ID,
			"plugin_id":    j.PluginID,
			"state":        j.State,
			"exit_code":    j.ExitCode,
			"error":        j.Error,
			"owner":        j.Owner,
			"priority":     j.Priority,
			"progress":     j.Progress.Percent,
			"progress_msg": j.Progress.Message,
			"pid":          j.PID,
			"args":         j.Args,
			"duration":     j.Duration().String(),
			"created_at":   j.CreatedAt,
			"artifact_dir": j.ArtifactDir,
		}
	}
	return result
}

func JobListFromHistory(history []history.JobData) []map[string]interface{} {
	result := make([]map[string]interface{}, len(history))
	for i, h := range history {
		dur := time.Duration(h.DurationMs) * time.Millisecond
		result[i] = map[string]interface{}{
			"id":        h.ID,
			"plugin_id": h.PluginID,
			"state":     h.State,
			"owner":     h.Owner,
			"priority":  h.Priority,
			"progress":  h.ProgressPercent,
			"duration":  dur.String(),
			"created_at": h.CreatedAt,
		}
	}
	return result
}

// PluginListFromPlugins converts a slice of plugins to serializable data.
func PluginListFromPlugins(plugins []*plugin.Plugin) []map[string]interface{} {
	result := make([]map[string]interface{}, len(plugins))
	for i, p := range plugins {
		result[i] = map[string]interface{}{
			"id":               p.ID,
			"name":             p.Name,
			"version":          p.Version,
			"category":         p.Category,
			"description":      p.Description,
			"help_text":        p.HelpText,
			"total_runs":       p.TotalRuns,
			"success_rate":     p.SuccessRate(),
			"avg_duration_sec": p.AvgDurationSec,
			"params":           p.Params,
		}
		if p.LastRun != nil {
			result[i]["last_run"] = *p.LastRun
		}
	}
	return result
}
