// Package sdk provides the public Go API for writing native hssh plugins.
package sdk

import (
	"context"
)

// Plugin is the interface that native Go plugins must implement.
type Plugin interface {
	// Execute runs the plugin's main logic.
	Execute(ctx context.Context, params map[string]string, env Environment) error
}

// Environment provides services to the running plugin.
type Environment interface {
	// Logger returns a structured logger scoped to the plugin.
	Logger() Logger
	
	// Progress returns an interface to update job progress.
	Progress() ProgressReporter
	
	// Status updates the job's current state.
	Status() StatusUpdater
}

// Logger provides structured logging for plugins.
type Logger interface {
	Debug(msg string, keyvals ...interface{})
	Info(msg string, keyvals ...interface{})
	Warn(msg string, keyvals ...interface{})
	Error(msg string, keyvals ...interface{})
	With(keyvals ...interface{}) Logger
}

// ProgressReporter allows a plugin to report execution progress.
type ProgressReporter interface {
	// SetPercent updates the completion percentage (0-100).
	SetPercent(percent float64)
	
	// SetMessage updates the current progress message.
	SetMessage(msg string)
	
	// SetStep updates both step and percentage.
	SetStep(current, total int, msg string)
}

// StatusUpdater allows a plugin to change its lifecycle state.
type StatusUpdater interface {
	// Wait indicates the plugin is waiting for external input/resources.
	Wait(reason string)
	
	// Resume indicates the plugin has resumed execution.
	Resume()
}
