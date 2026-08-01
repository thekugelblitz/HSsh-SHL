// hsshd — HostingSpell SH Daemon
//
// The persistent background service that manages jobs, loads plugins,
// maintains history, and exposes the Unix socket for CLI communication.
// Designed to run under systemd.
package main

import (
	"fmt"
	"os"

	"github.com/spf13/cobra"

	"github.com/hostingspell/hssh/internal/config"
	"github.com/hostingspell/hssh/internal/daemon"
	hsshlog "github.com/hostingspell/hssh/internal/log"
)

func main() {
	root := &cobra.Command{
		Use:   "hsshd",
		Short: "HostingSpell SH Daemon — Background job execution engine",
		Long: `hsshd is the daemon component of the hssh platform. It manages plugin
execution as tracked jobs, maintains history in SQLite, monitors resources,
and exposes a Unix domain socket for the hssh CLI.

Run as a systemd service:
  systemctl enable hsshd
  systemctl start hsshd

Or directly for development:
  hsshd --config /etc/hssh/hssh.yaml`,
		SilenceUsage:  true,
		SilenceErrors: true,
		RunE:          runDaemon,
	}

	root.Flags().StringP("config", "c", "", "config file path")
	root.Flags().Bool("foreground", false, "run in foreground (don't daemonize)")

	root.AddCommand(&cobra.Command{
		Use:   "version",
		Short: "Show daemon version",
		Run: func(cmd *cobra.Command, args []string) {
			fmt.Println(config.VersionString())
		},
	})

	root.AddCommand(&cobra.Command{
		Use:   "check",
		Short: "Validate configuration and exit",
		RunE: func(cmd *cobra.Command, args []string) error {
			cfgPath, _ := cmd.Flags().GetString("config")
			if cfgPath == "" {
				cfgPath = config.FindConfigFile()
			}
			cfg, err := config.Load(cfgPath)
			if err != nil {
				return fmt.Errorf("config validation failed: %w", err)
			}
			_ = cfg
			fmt.Println("Configuration is valid")
			return nil
		},
	})

	if err := root.Execute(); err != nil {
		fmt.Fprintf(os.Stderr, "Error: %v\n", err)
		os.Exit(1)
	}
}

func runDaemon(cmd *cobra.Command, args []string) error {
	logger := hsshlog.NewDefault()
	logger.Info("Starting hsshd", "version", config.Version)

	// Load configuration
	cfgPath, _ := cmd.Flags().GetString("config")
	if cfgPath == "" {
		cfgPath = config.FindConfigFile()
	}

	cfg, err := config.Load(cfgPath)
	if err != nil {
		logger.Error("Failed to load config", "error", err)
		return err
	}

	// Set up per-job log directory
	if err := logger.SetJobLogDir(cfg.Paths.JobLogsDir); err != nil {
		logger.Warn("Could not set up job log directory", "error", err)
	}

	// Create and start the daemon
	d, err := daemon.New(cfg, logger)
	if err != nil {
		logger.Error("Failed to initialize daemon", "error", err)
		return err
	}

	return d.Start()
}
