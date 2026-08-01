// Package history provides SQLite-backed persistent storage for job
// execution history, statistics, and daemon state.
package history

import (
	"database/sql"
	"fmt"
	"time"

	hsshlog "github.com/hostingspell/hssh/internal/log"

	_ "modernc.org/sqlite"
)

// JobData is a snapshot of job state used for persistence.
// Decoupled from the job package to avoid import cycles.
type JobData struct {
	ID              string
	PluginID        string
	State           string
	ExitCode        int
	Error           string
	Owner           string
	Priority        int
	Params          string
	ProgressPercent float64
	ProgressMessage string
	CreatedAt       time.Time
	StartedAt       *time.Time
	FinishedAt      *time.Time
	DurationMs      int64
	LogFile         string
}

// Store wraps an SQLite database for job history persistence.
type Store struct {
	db     *sql.DB
	logger *hsshlog.Logger
}

// NewStore opens (or creates) the SQLite database at the given path.
func NewStore(dbPath string, logger *hsshlog.Logger) (*Store, error) {
	db, err := sql.Open("sqlite", dbPath+"?_pragma=journal_mode(wal)&_pragma=busy_timeout(5000)")
	if err != nil {
		return nil, fmt.Errorf("opening database %s: %w", dbPath, err)
	}

	if err := db.Ping(); err != nil {
		db.Close()
		return nil, fmt.Errorf("pinging database: %w", err)
	}

	s := &Store{db: db, logger: logger}

	if err := s.migrate(); err != nil {
		db.Close()
		return nil, fmt.Errorf("running migrations: %w", err)
	}

	logger.Info("History store initialized", "path", dbPath)
	return s, nil
}

// Close closes the database connection.
func (s *Store) Close() error {
	return s.db.Close()
}

// migrate creates the required tables if they don't exist.
func (s *Store) migrate() error {
	migrations := []string{
		`CREATE TABLE IF NOT EXISTS jobs (
			id TEXT PRIMARY KEY,
			plugin_id TEXT NOT NULL,
			state TEXT NOT NULL,
			exit_code INTEGER DEFAULT -1,
			error TEXT,
			owner TEXT,
			priority INTEGER DEFAULT 50,
			params TEXT,
			progress_percent REAL DEFAULT 0,
			progress_message TEXT,
			created_at DATETIME NOT NULL,
			started_at DATETIME,
			finished_at DATETIME,
			duration_ms INTEGER DEFAULT 0,
			log_file TEXT
		)`,
		`CREATE INDEX IF NOT EXISTS idx_jobs_plugin ON jobs(plugin_id)`,
		`CREATE INDEX IF NOT EXISTS idx_jobs_state ON jobs(state)`,
		`CREATE INDEX IF NOT EXISTS idx_jobs_created ON jobs(created_at)`,

		`CREATE TABLE IF NOT EXISTS schedules (
			id TEXT PRIMARY KEY,
			plugin_id TEXT NOT NULL,
			cron TEXT NOT NULL,
			params TEXT,
			enabled INTEGER DEFAULT 1,
			last_run DATETIME,
			next_run DATETIME,
			created_at DATETIME DEFAULT CURRENT_TIMESTAMP
		)`,

		`CREATE TABLE IF NOT EXISTS plugin_stats (
			plugin_id TEXT PRIMARY KEY,
			total_runs INTEGER DEFAULT 0,
			success_count INTEGER DEFAULT 0,
			failure_count INTEGER DEFAULT 0,
			avg_duration_sec REAL DEFAULT 0,
			last_run DATETIME,
			updated_at DATETIME DEFAULT CURRENT_TIMESTAMP
		)`,

		`CREATE TABLE IF NOT EXISTS settings (
			key TEXT PRIMARY KEY,
			value TEXT,
			updated_at DATETIME DEFAULT CURRENT_TIMESTAMP
		)`,
	}

	for _, m := range migrations {
		if _, err := s.db.Exec(m); err != nil {
			return fmt.Errorf("migration failed: %w\nSQL: %s", err, m)
		}
	}

	s.logger.Debug("Database migrations complete")
	return nil
}

// RecordJobStartData inserts a new job record.
func (s *Store) RecordJobStartData(d JobData) {
	_, err := s.db.Exec(
		`INSERT OR REPLACE INTO jobs (id, plugin_id, state, exit_code, owner, priority, params, created_at, log_file)
		 VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)`,
		d.ID, d.PluginID, d.State, d.ExitCode, d.Owner, d.Priority,
		d.Params, d.CreatedAt, d.LogFile,
	)
	if err != nil {
		s.logger.Error("Failed to record job start", "job_id", d.ID[:8], "error", err)
	}
}

// RecordJobEndData updates the job record when a job finishes.
func (s *Store) RecordJobEndData(d JobData) {
	_, err := s.db.Exec(
		`UPDATE jobs SET state=?, exit_code=?, error=?, started_at=?, finished_at=?, duration_ms=?,
		 progress_percent=?, progress_message=?
		 WHERE id=?`,
		d.State, d.ExitCode, d.Error, d.StartedAt, d.FinishedAt,
		d.DurationMs, d.ProgressPercent, d.ProgressMessage, d.ID,
	)
	if err != nil {
		s.logger.Error("Failed to record job end", "job_id", d.ID[:8], "error", err)
	}
}

// GetHistory retrieves job history with optional filtering.
func (s *Store) GetHistory(limit, offset int, pluginID, state string) ([]JobData, error) {
	query := "SELECT id, plugin_id, state, exit_code, error, owner, priority, params, " +
		"progress_percent, progress_message, created_at, started_at, finished_at, duration_ms, log_file " +
		"FROM jobs WHERE 1=1"
	var args []interface{}

	if pluginID != "" {
		query += " AND plugin_id = ?"
		args = append(args, pluginID)
	}
	if state != "" {
		query += " AND state = ?"
		args = append(args, state)
	}

	query += " ORDER BY created_at DESC LIMIT ? OFFSET ?"
	args = append(args, limit, offset)

	rows, err := s.db.Query(query, args...)
	if err != nil {
		return nil, fmt.Errorf("querying history: %w", err)
	}
	defer rows.Close()

	var records []JobData
	for rows.Next() {
		var r JobData
		err := rows.Scan(
			&r.ID, &r.PluginID, &r.State, &r.ExitCode, &r.Error, &r.Owner,
			&r.Priority, &r.Params, &r.ProgressPercent, &r.ProgressMessage,
			&r.CreatedAt, &r.StartedAt, &r.FinishedAt, &r.DurationMs, &r.LogFile,
		)
		if err != nil {
			s.logger.Error("Error scanning job record", "error", err)
			continue
		}
		records = append(records, r)
	}
	return records, nil
}

// StatsResult holds aggregated statistics.
type StatsResult struct {
	TotalJobs      int     `json:"total_jobs"`
	TotalSuccesses int     `json:"total_successes"`
	TotalFailures  int     `json:"total_failures"`
	AvgDurationMs  float64 `json:"avg_duration_ms"`
}

// GetStats returns aggregated job statistics.
func (s *Store) GetStats() StatsResult {
	var stats StatsResult

	row := s.db.QueryRow(
		`SELECT COUNT(*), 
		 COALESCE(SUM(CASE WHEN state='completed' THEN 1 ELSE 0 END), 0),
		 COALESCE(SUM(CASE WHEN state='failed' THEN 1 ELSE 0 END), 0),
		 COALESCE(AVG(duration_ms), 0)
		 FROM jobs`,
	)

	if err := row.Scan(&stats.TotalJobs, &stats.TotalSuccesses, &stats.TotalFailures, &stats.AvgDurationMs); err != nil {
		s.logger.Error("Failed to get stats", "error", err)
	}

	return stats
}

// PurgeOlderThan removes job records older than the given duration.
func (s *Store) PurgeOlderThan(age time.Duration) (int64, error) {
	cutoff := time.Now().Add(-age)
	result, err := s.db.Exec("DELETE FROM jobs WHERE finished_at < ? AND finished_at IS NOT NULL", cutoff)
	if err != nil {
		return 0, fmt.Errorf("purging old jobs: %w", err)
	}
	return result.RowsAffected()
}
