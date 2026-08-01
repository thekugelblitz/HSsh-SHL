// Package daemon — adapter.go bridges the job.HistoryRecorder interface
// to the history.Store, converting between job.Job and history.JobData.
package daemon

import (
	"time"

	"github.com/hostingspell/hssh/internal/history"
	"github.com/hostingspell/hssh/internal/job"
)

// historyAdapter implements job.HistoryRecorder by delegating to history.Store.
type historyAdapter struct {
	store *history.Store
}

func newHistoryAdapter(store *history.Store) *historyAdapter {
	return &historyAdapter{store: store}
}

// RecordJobStart implements job.HistoryRecorder.
func (a *historyAdapter) RecordJobStart(j *job.Job) {
	a.store.RecordJobStartData(jobToData(j))
}

// RecordJobEnd implements job.HistoryRecorder.
func (a *historyAdapter) RecordJobEnd(j *job.Job) {
	a.store.RecordJobEndData(jobToData(j))
}

// jobToData converts a job.Job to a history.JobData snapshot.
func jobToData(j *job.Job) history.JobData {
	rec := j.GetJobRecord()

	var durationMs int64
	if rec.StartedAt != nil {
		end := time.Now()
		if rec.FinishedAt != nil {
			end = *rec.FinishedAt
		}
		durationMs = end.Sub(*rec.StartedAt).Milliseconds()
	}

	return history.JobData{
		ID:              rec.ID,
		PluginID:        rec.PluginID,
		State:           rec.State,
		ExitCode:        rec.ExitCode,
		Error:           rec.Error,
		Owner:           rec.Owner,
		Priority:        rec.Priority,
		ProgressPercent: rec.ProgressPercent,
		ProgressMessage: rec.ProgressMessage,
		CreatedAt:       rec.CreatedAt,
		StartedAt:       rec.StartedAt,
		FinishedAt:      rec.FinishedAt,
		DurationMs:      durationMs,
		LogFile:         rec.LogFile,
	}
}
