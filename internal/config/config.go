// Package config provides configuration loading, validation, and defaults
// for the hssh platform. Configuration is loaded from YAML files with
// environment variable overrides (prefixed HSSH_).
package config

import (
	"fmt"
	"os"
	"path/filepath"
	"strings"

	"gopkg.in/yaml.v3"
)

// Build-time variables set via ldflags in Makefile.
var (
	Version = "dev"
	Commit  = "none"
	Date    = "unknown"
)

// Config holds the complete hssh platform configuration.
type Config struct {
	Daemon        DaemonConfig        `yaml:"daemon"`
	Paths         PathsConfig         `yaml:"paths"`
	Logging       LoggingConfig       `yaml:"logging"`
	History       HistoryConfig       `yaml:"history"`
	Scheduler     SchedulerConfig     `yaml:"scheduler"`
	Notifications NotificationsConfig `yaml:"notifications"`
	API           APIConfig           `yaml:"api"`
	Resources     ResourcesConfig     `yaml:"resources"`
	Theme         ThemeConfig         `yaml:"theme"`
	Security      SecurityConfig      `yaml:"security"`
}

// DaemonConfig controls the hsshd daemon behavior.
type DaemonConfig struct {
	SocketPath        string `yaml:"socket_path"`
	PIDFile           string `yaml:"pid_file"`
	MaxConcurrentJobs int    `yaml:"max_concurrent_jobs"`
	DefaultJobTimeout int    `yaml:"default_job_timeout"`
	ShutdownTimeout   int    `yaml:"shutdown_timeout"`
}

// PathsConfig defines filesystem locations.
type PathsConfig struct {
	DataDir    string   `yaml:"data_dir"`
	PluginDirs []string `yaml:"plugin_dirs"`
	LogDir     string   `yaml:"log_dir"`
	Database   string   `yaml:"database"`
	JobLogsDir string   `yaml:"job_logs_dir"`
}

// LoggingConfig controls structured logging.
type LoggingConfig struct {
	Level      string `yaml:"level"`
	Format     string `yaml:"format"`
	MaxSizeMB  int    `yaml:"max_size_mb"`
	MaxBackups int    `yaml:"max_backups"`
	MaxAgeDays int    `yaml:"max_age_days"`
}

// HistoryConfig controls job history retention.
type HistoryConfig struct {
	RetentionDays int `yaml:"retention_days"`
	MaxEntries    int `yaml:"max_entries"`
}

// SchedulerConfig controls the built-in job scheduler.
type SchedulerConfig struct {
	Enabled       bool `yaml:"enabled"`
	RecoverMissed bool `yaml:"recover_missed"`
}


// NotificationsConfig controls alerting channels.
type NotificationsConfig struct {
	Terminal bool          `yaml:"terminal"`
	Email    EmailConfig   `yaml:"email"`
	Webhook  WebhookConfig `yaml:"webhook"`
}

// EmailConfig holds SMTP settings for email notifications.
type EmailConfig struct {
	Enabled  bool     `yaml:"enabled"`
	SMTPHost string   `yaml:"smtp_host"`
	SMTPPort int      `yaml:"smtp_port"`
	From     string   `yaml:"from"`
	To       []string `yaml:"to"`
}

// WebhookConfig holds webhook notification settings.
type WebhookConfig struct {
	Enabled bool   `yaml:"enabled"`
	URL     string `yaml:"url"`
	Secret  string `yaml:"secret"`
}

// APIConfig controls the REST API.
type APIConfig struct {
	Enabled bool   `yaml:"enabled"`
	Listen  string `yaml:"listen"`
	TLS     bool   `yaml:"tls"`
	TLSCert string `yaml:"tls_cert"`
	TLSKey  string `yaml:"tls_key"`
}

// ResourcesConfig controls system resource monitoring.
type ResourcesConfig struct {
	CollectInterval int  `yaml:"collect_interval"`
	PerJobTracking  bool `yaml:"per_job_tracking"`
}

// ThemeConfig controls TUI appearance.
type ThemeConfig struct {
	Scheme  string `yaml:"scheme"`
	Accent  string `yaml:"accent"`
	Unicode bool   `yaml:"unicode"`
}

// SecurityConfig controls access and audit settings.
type SecurityConfig struct {
	RequireRoot        bool `yaml:"require_root"`
	VerifySignatures   bool `yaml:"verify_signatures"`
	AuditLog           bool `yaml:"audit_log"`
	ConfirmDestructive bool `yaml:"confirm_destructive"`
}

// DefaultConfig returns a Config with sensible defaults matching config/hssh.yaml.
func DefaultConfig() *Config {
	return &Config{
		Daemon: DaemonConfig{
			SocketPath:        "/var/run/hssh/hssh.sock",
			PIDFile:           "/var/run/hssh/hsshd.pid",
			MaxConcurrentJobs: 100,
			DefaultJobTimeout: 3600,
			ShutdownTimeout:   30,
		},
		Paths: PathsConfig{
			DataDir:    "/var/lib/hssh",
			PluginDirs: []string{"/usr/lib/hssh/plugins", "/etc/hssh/plugins"},
			LogDir:     "/var/log/hssh",
			Database:   "/var/lib/hssh/hssh.db",
			JobLogsDir: "/var/log/hssh/jobs",
		},
		Logging: LoggingConfig{
			Level:      "info",
			Format:     "json",
			MaxSizeMB:  100,
			MaxBackups: 5,
			MaxAgeDays: 30,
		},
		History: HistoryConfig{
			RetentionDays: 365,
			MaxEntries:    0,
		},
		Scheduler: SchedulerConfig{
			Enabled:       true,
			RecoverMissed: true,
		},
		Notifications: NotificationsConfig{
			Terminal: true,
			Email:    EmailConfig{SMTPPort: 587},
			Webhook:  WebhookConfig{},
		},
		API: APIConfig{
			Listen: "127.0.0.1:8484",
		},
		Resources: ResourcesConfig{
			CollectInterval: 30,
			PerJobTracking:  true,
		},
		Theme: ThemeConfig{
			Scheme:  "dark",
			Accent:  "#7C3AED",
			Unicode: true,
		},
		Security: SecurityConfig{
			RequireRoot:        true,
			VerifySignatures:   false,
			AuditLog:           true,
			ConfirmDestructive: true,
		},
	}
}

// Load reads a Config from the given YAML file path, falling back to defaults
// for any unset fields. Environment variables prefixed HSSH_ override file values.
func Load(path string) (*Config, error) {
	cfg := DefaultConfig()

	data, err := os.ReadFile(path)
	if err != nil {
		if os.IsNotExist(err) {
			// No config file — use defaults
			applyEnvOverrides(cfg)
			return cfg, nil
		}
		return nil, fmt.Errorf("reading config %s: %w", path, err)
	}

	if err := yaml.Unmarshal(data, cfg); err != nil {
		return nil, fmt.Errorf("parsing config %s: %w", path, err)
	}

	applyEnvOverrides(cfg)

	if err := cfg.Validate(); err != nil {
		return nil, fmt.Errorf("invalid config: %w", err)
	}

	return cfg, nil
}

// Validate checks the configuration for logical errors.
func (c *Config) Validate() error {
	if c.Daemon.MaxConcurrentJobs < 0 {
		return fmt.Errorf("daemon.max_concurrent_jobs must be >= 0, got %d", c.Daemon.MaxConcurrentJobs)
	}
	if c.Daemon.ShutdownTimeout < 1 {
		return fmt.Errorf("daemon.shutdown_timeout must be >= 1, got %d", c.Daemon.ShutdownTimeout)
	}
	if c.Logging.Level != "" {
		switch c.Logging.Level {
		case "debug", "info", "warn", "error":
			// valid
		default:
			return fmt.Errorf("logging.level must be debug|info|warn|error, got %q", c.Logging.Level)
		}
	}
	if c.Logging.Format != "" {
		switch c.Logging.Format {
		case "json", "text":
			// valid
		default:
			return fmt.Errorf("logging.format must be json|text, got %q", c.Logging.Format)
		}
	}
	return nil
}

// FindConfigFile searches standard paths for the configuration file.
// Search order: ./hssh.yaml, /etc/hssh/hssh.yaml, ~/.hssh/hssh.yaml
func FindConfigFile() string {
	candidates := []string{
		"hssh.yaml",
		"/etc/hssh/hssh.yaml",
	}

	if home, err := os.UserHomeDir(); err == nil {
		candidates = append(candidates, filepath.Join(home, ".hssh", "hssh.yaml"))
	}

	for _, path := range candidates {
		if _, err := os.Stat(path); err == nil {
			return path
		}
	}

	return ""
}

// VersionString returns a formatted version string for CLI output.
func VersionString() string {
	return fmt.Sprintf("hssh %s (commit: %s, built: %s)", Version, Commit, Date)
}

// applyEnvOverrides checks for HSSH_ prefixed environment variables
// and overrides the corresponding config fields.
func applyEnvOverrides(cfg *Config) {
	if v := os.Getenv("HSSH_SOCKET_PATH"); v != "" {
		cfg.Daemon.SocketPath = v
	}
	if v := os.Getenv("HSSH_DATA_DIR"); v != "" {
		cfg.Paths.DataDir = v
	}
	if v := os.Getenv("HSSH_LOG_DIR"); v != "" {
		cfg.Paths.LogDir = v
	}
	if v := os.Getenv("HSSH_LOG_LEVEL"); v != "" {
		cfg.Logging.Level = strings.ToLower(v)
	}
	if v := os.Getenv("HSSH_DATABASE"); v != "" {
		cfg.Paths.Database = v
	}
	if v := os.Getenv("HSSH_API_LISTEN"); v != "" {
		cfg.API.Listen = v
	}
}
