// Package hsshlog provides structured logging for the hssh platform.
// It wraps charmbracelet/log for consistent, leveled, structured output
// across the daemon, CLI, and plugins.
package hsshlog

import (
	"fmt"
	"io"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"

	"github.com/charmbracelet/log"
)

// Level maps to charmbracelet/log levels.
type Level int

const (
	LevelDebug Level = iota
	LevelInfo
	LevelWarn
	LevelError
)

// Logger wraps charmbracelet/log with per-job logging support.
type Logger struct {
	base   *log.Logger
	writer io.Writer // stored reference since charmbracelet/log has no GetOutput()
	mu     sync.RWMutex
	jobDir string
	jobs   map[string]*log.Logger
}

// New creates a new Logger writing to the given writer at the specified level.
func New(w io.Writer, level string, format string) *Logger {
	l := log.NewWithOptions(w, log.Options{
		ReportCaller:    false,
		ReportTimestamp: true,
		TimeFormat:      time.RFC3339,
	})

	switch strings.ToLower(level) {
	case "debug":
		l.SetLevel(log.DebugLevel)
	case "warn":
		l.SetLevel(log.WarnLevel)
	case "error":
		l.SetLevel(log.ErrorLevel)
	default:
		l.SetLevel(log.InfoLevel)
	}

	return &Logger{
		base:   l,
		writer: w,
		jobs:   make(map[string]*log.Logger),
	}
}

// NewDefault creates a logger with info level writing to stderr.
func NewDefault() *Logger {
	return New(os.Stderr, "info", "text")
}

// SetJobLogDir sets the directory for per-job log files.
func (l *Logger) SetJobLogDir(dir string) error {
	if err := os.MkdirAll(dir, 0750); err != nil {
		return fmt.Errorf("creating job log dir %s: %w", dir, err)
	}
	l.jobDir = dir
	return nil
}

// JobLogger returns a logger scoped to a specific job.
// Creates a per-job log file in the configured job log directory.
func (l *Logger) JobLogger(jobID string) *log.Logger {
	l.mu.Lock()
	defer l.mu.Unlock()

	if jl, ok := l.jobs[jobID]; ok {
		return jl
	}

	// Create per-job log file
	if l.jobDir != "" {
		logPath := filepath.Join(l.jobDir, jobID+".log")
		f, err := os.OpenFile(logPath, os.O_CREATE|os.O_WRONLY|os.O_APPEND, 0640)
		if err == nil {
			jl := log.NewWithOptions(io.MultiWriter(l.writer, f), log.Options{
				ReportTimestamp: true,
				TimeFormat:      time.RFC3339,
				Prefix:          jobID[:8],
			})
			jl.SetLevel(l.base.GetLevel())
			l.jobs[jobID] = jl
			return jl
		}
	}

	// Fallback: prefix-only logger using the base writer
	jl := log.NewWithOptions(l.writer, log.Options{
		ReportTimestamp: true,
		TimeFormat:      time.RFC3339,
		Prefix:          jobID[:8],
	})
	jl.SetLevel(l.base.GetLevel())
	l.jobs[jobID] = jl
	return jl
}

// CleanupJobLogger closes and removes the logger for a finished job.
func (l *Logger) CleanupJobLogger(jobID string) {
	l.mu.Lock()
	defer l.mu.Unlock()
	delete(l.jobs, jobID)
}

// Debug logs at debug level.
func (l *Logger) Debug(msg string, keyvals ...interface{}) {
	l.base.Debug(msg, keyvals...)
}

// Info logs at info level.
func (l *Logger) Info(msg string, keyvals ...interface{}) {
	l.base.Info(msg, keyvals...)
}

// Warn logs at warn level.
func (l *Logger) Warn(msg string, keyvals ...interface{}) {
	l.base.Warn(msg, keyvals...)
}

// Error logs at error level.
func (l *Logger) Error(msg string, keyvals ...interface{}) {
	l.base.Error(msg, keyvals...)
}

// Fatal logs at error level and exits.
func (l *Logger) Fatal(msg string, keyvals ...interface{}) {
	l.base.Fatal(msg, keyvals...)
}

// With returns a child logger with the given key-value pairs.
func (l *Logger) With(keyvals ...interface{}) *log.Logger {
	return l.base.With(keyvals...)
}

// Base returns the underlying charmbracelet/log.Logger.
func (l *Logger) Base() *log.Logger {
	return l.base
}
