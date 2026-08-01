// hssh — HostingSpell SH CLI
//
// The primary user-facing binary for the hssh platform. Communicates
// with the hsshd daemon over a Unix domain socket. Can also launch
// the interactive TUI when invoked without arguments.
package main

import (
	"encoding/json"
	"fmt"
	"os"
	"strings"

	tea "charm.land/bubbletea/v2"
	"github.com/spf13/cobra"
	"github.com/spf13/pflag"

	"github.com/hostingspell/hssh/internal/config"
	"github.com/hostingspell/hssh/internal/ipc"
	"github.com/hostingspell/hssh/tui"
)

var cfg *config.Config
var client *ipc.Client

func main() {
	root := &cobra.Command{
		Use:   "hssh",
		Short: "HostingSpell SH — Server Automation Platform",
		Long: `hssh is an enterprise-grade automation platform for Linux/cPanel/WHM servers.
Run plugins as managed jobs, monitor them, view live logs, and manage your
infrastructure from a modern terminal UI.

Launch without arguments to open the interactive dashboard.`,
		SilenceUsage:  true,
		SilenceErrors: true,
		PersistentPreRunE: func(cmd *cobra.Command, args []string) error {
			// Skip config/client loading for version and help commands
			if cmd.Name() == "version" || cmd.Name() == "help" {
				return nil
			}

			// Load config
			cfgPath, _ := cmd.Flags().GetString("config")
			if cfgPath == "" {
				cfgPath = config.FindConfigFile()
			}
			var err error
			cfg, err = config.Load(cfgPath)
			if err != nil {
				return fmt.Errorf("loading config: %w", err)
			}

			// Override socket path if provided
			socketPath, _ := cmd.Flags().GetString("socket")
			if socketPath == "" {
				socketPath = cfg.Daemon.SocketPath
			}

			// Initialize IPC client
			client = ipc.NewClient(socketPath)
			return nil
		},
		RunE: func(cmd *cobra.Command, args []string) error {
			// Connect to daemon
			connectOrDie()
			
			// Initialize and run TUI
			p := tea.NewProgram(tui.NewApp(client))
			_, err := p.Run()
			return err
		},
	}

	// Global flags
	root.PersistentFlags().StringP("config", "c", "", "config file path (default: auto-detect)")
	root.PersistentFlags().StringP("socket", "s", "", "daemon socket path override")
	root.PersistentFlags().BoolP("json", "j", false, "output as JSON")

	// Subcommands
	root.AddCommand(
		newRunCmd(),
		newStopCmd(),
		newRestartCmd(),
		newLogsCmd(),
		newJobsCmd(),
		newPluginsCmd(),
		newHistoryCmd(),
		newStatsCmd(),
		newDoctorCmd(),
		newConfigCmd(),
		newVersionCmd(),
	)

	if err := root.Execute(); err != nil {
		fmt.Fprintf(os.Stderr, "Error: %v\n", err)
		os.Exit(1)
	}
}

// --- Helpers ---

func connectOrDie() {
	if err := client.Connect(); err != nil {
		fmt.Fprintf(os.Stderr, "Error: %v\n", err)
		os.Exit(1)
	}
}

func printJSON(data interface{}) error {
	b, err := json.MarshalIndent(data, "", "  ")
	if err != nil {
		return err
	}
	fmt.Println(string(b))
	return nil
}

// --- Subcommand definitions ---

func newRunCmd() *cobra.Command {
	cmd := &cobra.Command{
		Use:   "run <plugin> [flags]",
		Short: "Execute a plugin as a managed job",
		Args:  cobra.MinimumNArgs(1),
		Example: `  hssh run detect_compromise
  hssh run fixperms --user john
  hssh run wp_core_restore --path /home/john/public_html --dry-run`,
		RunE: func(cmd *cobra.Command, args []string) error {
			connectOrDie()
			defer client.Close()

			pluginID := args[0]
			
			// Collect params from flags
			params := make(map[string]string)
			cmd.Flags().Visit(func(f *pflag.Flag) {
				params[f.Name] = f.Value.String()
			})

			resp, err := client.RunJob(pluginID, params)
			if err != nil {
				return err
			}
			if !resp.Success {
				return fmt.Errorf("failed to start job: %s", resp.Error)
			}

			if isJSON, _ := cmd.Flags().GetBool("json"); isJSON {
				return printJSON(resp.Data)
			}

			data := resp.Data.(map[string]interface{})
			fmt.Printf("Job started successfully.\nJob ID: %s\n", data["job_id"])
			return nil
		},
	}
	cmd.Flags().StringP("user", "u", "", "target cPanel username")
	cmd.Flags().StringP("domain", "d", "", "target domain")
	cmd.Flags().Bool("force", false, "skip confirmation prompts")
	cmd.Flags().Bool("dry-run", false, "preview changes without applying")
	cmd.Flags().Bool("yes", false, "auto-confirm destructive operations")
	cmd.Flags().Int("threads", 1, "number of parallel threads")
	cmd.Flags().String("timeout", "", "override default timeout (e.g. 30m, 2h)")
	cmd.Flags().Bool("verbose", false, "enable verbose output")
	cmd.Flags().Bool("silent", false, "suppress all output except errors")
	return cmd
}

func newStopCmd() *cobra.Command {
	return &cobra.Command{
		Use:   "stop <job-id>",
		Short: "Stop a running job",
		Args:  cobra.ExactArgs(1),
		RunE: func(cmd *cobra.Command, args []string) error {
			connectOrDie()
			defer client.Close()

			resp, err := client.StopJob(args[0])
			if err != nil {
				return err
			}
			if !resp.Success {
				return fmt.Errorf("failed to stop job: %s", resp.Error)
			}

			fmt.Println("Job stopped successfully.")
			return nil
		},
	}
}

func newRestartCmd() *cobra.Command {
	return &cobra.Command{
		Use:   "restart <job-id>",
		Short: "Restart a job",
		Args:  cobra.ExactArgs(1),
		RunE: func(cmd *cobra.Command, args []string) error {
			fmt.Printf("Restarting job: %s (not implemented in Phase 3)\n", args[0])
			return nil
		},
	}
}

func newLogsCmd() *cobra.Command {
	cmd := &cobra.Command{
		Use:   "logs [job-id]",
		Short: "View logs (all or for a specific job)",
		RunE: func(cmd *cobra.Command, args []string) error {
			fmt.Println("Showing logs (not fully implemented in Phase 3)")
			return nil
		},
	}
	cmd.Flags().BoolP("follow", "f", false, "follow log output (like tail -f)")
	cmd.Flags().IntP("lines", "n", 50, "number of lines to show")
	cmd.Flags().String("level", "", "filter by log level (debug,info,warn,error)")
	return cmd
}

func newJobsCmd() *cobra.Command {
	cmd := &cobra.Command{
		Use:   "jobs",
		Short: "List running and queued jobs",
		RunE: func(cmd *cobra.Command, args []string) error {
			connectOrDie()
			defer client.Close()

			resp, err := client.ListJobs()
			if err != nil {
				return err
			}
			if !resp.Success {
				return fmt.Errorf("failed to list jobs: %s", resp.Error)
			}

			if isJSON, _ := cmd.Flags().GetBool("json"); isJSON {
				return printJSON(resp.Data)
			}

			jobs := resp.Data.([]interface{})
			if len(jobs) == 0 {
				fmt.Println("No active jobs.")
				return nil
			}

			fmt.Printf("%-36s %-20s %-10s %-15s\n", "JOB ID", "PLUGIN", "STATE", "DURATION")
			fmt.Println(strings.Repeat("-", 85))
			for _, j := range jobs {
				job := j.(map[string]interface{})
				fmt.Printf("%-36s %-20s %-10s %-15s\n", 
					job["id"], job["plugin_id"], job["state"], job["duration"])
			}
			return nil
		},
	}
	cmd.Flags().BoolP("all", "a", false, "include completed jobs")
	cmd.Flags().String("state", "", "filter by state (running,queued,completed,failed)")
	cmd.Flags().String("plugin", "", "filter by plugin ID")
	return cmd
}

func newPluginsCmd() *cobra.Command {
	cmd := &cobra.Command{
		Use:   "plugins",
		Short: "List available plugins",
		RunE: func(cmd *cobra.Command, args []string) error {
			connectOrDie()
			defer client.Close()

			resp, err := client.ListPlugins()
			if err != nil {
				return err
			}
			if !resp.Success {
				return fmt.Errorf("failed to list plugins: %s", resp.Error)
			}

			if isJSON, _ := cmd.Flags().GetBool("json"); isJSON {
				return printJSON(resp.Data)
			}

			plugins := resp.Data.([]interface{})
			if len(plugins) == 0 {
				fmt.Println("No plugins loaded.")
				return nil
			}

			fmt.Printf("%-25s %-15s %-10s %-30s\n", "ID", "CATEGORY", "VERSION", "DESCRIPTION")
			fmt.Println(strings.Repeat("-", 85))
			for _, p := range plugins {
				plugin := p.(map[string]interface{})
				desc := plugin["description"].(string)
				if len(desc) > 28 {
					desc = desc[:25] + "..."
				}
				fmt.Printf("%-25s %-15s %-10s %-30s\n", 
					plugin["id"], plugin["category"], plugin["version"], desc)
			}
			return nil
		},
	}
	cmd.Flags().String("category", "", "filter by category")
	cmd.Flags().String("search", "", "search plugin name/description")
	return cmd
}

func newHistoryCmd() *cobra.Command {
	cmd := &cobra.Command{
		Use:   "history",
		Short: "Show job execution history",
		RunE: func(cmd *cobra.Command, args []string) error {
			fmt.Println("Showing history (not fully implemented in Phase 3)")
			return nil
		},
	}
	cmd.Flags().IntP("limit", "n", 25, "number of entries to show")
	cmd.Flags().String("plugin", "", "filter by plugin ID")
	cmd.Flags().String("status", "", "filter by result (completed,failed)")
	cmd.Flags().String("since", "", "show entries since (e.g. 24h, 7d)")
	return cmd
}

func newStatsCmd() *cobra.Command {
	return &cobra.Command{
		Use:   "stats",
		Short: "Show platform statistics",
		RunE: func(cmd *cobra.Command, args []string) error {
			connectOrDie()
			defer client.Close()

			resp, err := client.GetStats()
			if err != nil {
				return err
			}
			if !resp.Success {
				return fmt.Errorf("failed to get stats: %s", resp.Error)
			}

			if isJSON, _ := cmd.Flags().GetBool("json"); isJSON {
				return printJSON(resp.Data)
			}

			stats := resp.Data.(map[string]interface{})
			fmt.Println("--- hssh Platform Statistics ---")
			fmt.Printf("Total Jobs Run:    %.0f\n", stats["total_jobs"])
			fmt.Printf("Successful Jobs:   %.0f\n", stats["total_successes"])
			fmt.Printf("Failed Jobs:       %.0f\n", stats["total_failures"])
			fmt.Printf("Avg Duration (ms): %.0f\n", stats["avg_duration_ms"])
			return nil
		},
	}
}

func newDoctorCmd() *cobra.Command {
	return &cobra.Command{
		Use:   "doctor",
		Short: "Run health checks on the platform",
		RunE: func(cmd *cobra.Command, args []string) error {
			connectOrDie()
			defer client.Close()
			
			resp, err := client.Status()
			if err != nil {
				return err
			}
			if !resp.Success {
				return fmt.Errorf("failed to get status: %s", resp.Error)
			}

			if isJSON, _ := cmd.Flags().GetBool("json"); isJSON {
				return printJSON(resp.Data)
			}

			status := resp.Data.(map[string]interface{})
			fmt.Println("--- hssh Doctor Report ---")
			fmt.Println("Daemon Status:  [OK] Online")
			fmt.Printf("Version:        %s\n", status["version"])
			fmt.Printf("Uptime:         %s\n", status["uptime"])
			fmt.Printf("Plugins Loaded: %.0f\n", status["plugin_count"])
			fmt.Printf("Jobs Running:   %.0f\n", status["jobs_running"])
			fmt.Printf("Jobs Queued:    %.0f\n", status["jobs_queued"])
			return nil
		},
	}
}

func newConfigCmd() *cobra.Command {
	return &cobra.Command{
		Use:   "config",
		Short: "Show current configuration",
		RunE: func(cmd *cobra.Command, args []string) error {
			// PersistentPreRunE already loaded the config
			if isJSON, _ := cmd.Flags().GetBool("json"); isJSON {
				return printJSON(cfg)
			}
			
			path := config.FindConfigFile()
			if path == "" {
				fmt.Println("No config file found, using defaults")
			} else {
				fmt.Printf("Config file: %s\n", path)
			}
			fmt.Printf("Socket Path: %s\n", cfg.Daemon.SocketPath)
			fmt.Printf("Data Dir:    %s\n", cfg.Paths.DataDir)
			fmt.Printf("Plugin Dirs: %v\n", cfg.Paths.PluginDirs)
			return nil
		},
	}
}

func newVersionCmd() *cobra.Command {
	return &cobra.Command{
		Use:   "version",
		Short: "Show version information",
		Run: func(cmd *cobra.Command, args []string) {
			fmt.Println(config.VersionString())
		},
	}
}
