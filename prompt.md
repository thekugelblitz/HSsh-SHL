This is a great candidate for treating your scripts as a **real operating platform**, not just a collection of Bash files.

I would avoid designing it as "a menu that runs scripts." Instead, design it as an **execution framework** where scripts are simply plugins.

Think of it like:

* Docker CLI + daemon
* systemctl + systemd
* git + git plumbing
* kubectl + Kubernetes

where **hssh** is the client, and **hsshd** is the daemon.

---

# Master Prompt

---

# HostingSpell SH (hssh)

## Project Name

HostingSpell SH

CLI Binary:

```
hssh
```

Daemon:

```
hsshd
```

Library:

```
SH Library (SHL)
```

Repository Structure

```
HostingSpell-SH/

core/
daemon/
cli/
plugins/
lib/
modules/
internal/
config/
themes/
logs/
history/
runtime/
api/
docs/
tests/
install/
```

---

# Objective

Build an enterprise-grade automation platform for Linux/cPanel/WHM servers.

This is NOT a menu wrapper around shell scripts.

This is an execution engine.

The platform should execute tools as managed jobs, monitor them, log everything, provide a modern terminal UI, support future web APIs, and make every tool behave consistently.

Everything should be modular.

---

# Platform Goals

Current scripts become plugins.

Every plugin should have:

* metadata
* version
* description
* author
* supported OS
* permissions
* parameters
* categories
* dependencies
* timeout
* live progress
* logging
* exit codes

Users never execute scripts directly.

Instead:

```
hssh run wp_core_restore
```

or

```
hssh run detect_compromise --user john
```

The daemon manages everything.

---

# Architecture

```
          hssh CLI

              │

              ▼

          hsshd Daemon

      Job Scheduler

      Process Manager

      Plugin Loader

      Event Bus

      Log Engine

      History Engine

      Resource Monitor

              │

              ▼

          SH Library

      Plugin A

      Plugin B

      Plugin C
```

---

# Daemon

The daemon must be permanent.

Runs via systemd.

```
systemctl enable hsshd
systemctl start hsshd
```

Daemon responsibilities:

* spawn jobs
* monitor jobs
* restart if required
* collect logs
* monitor resources
* expose socket
* maintain history
* provide status
* store metadata
* job cleanup
* lock handling

---

# CLI

Everything begins with

```
hssh
```

Examples

```
hssh
```

Launch UI.

```
hssh run detect_compromise
```

```
hssh stop 18
```

```
hssh restart 22
```

```
hssh logs
```

```
hssh jobs
```

```
hssh plugins
```

```
hssh history
```

```
hssh stats
```

```
hssh doctor
```

```
hssh config
```

```
hssh update
```

---

# Terminal UI

The interface must feel like:

* btop
* lazygit
* k9s
* lazydocker
* ctop

NOT ncurses from the 1990s.

Use:

Go Bubble Tea

Lip Gloss

Bubbles

for a polished TUI.

---

# Theme

HostingSpell dark theme.

Rounded panels.

Unicode borders.

Keyboard driven.

Mouse support.

Responsive.

---

# Dashboard

When launching

```
hssh
```

Display:

```
CPU

RAM

Load

Disk

IO

MySQL

Apache/LiteSpeed

MariaDB

Running Jobs

Queued Jobs

Daemon Status

Plugin Count

Last Errors

Latest Logs

Alerts

Server Uptime
```

---

# Sidebar

```
Dashboard

Jobs

Running

History

Plugins

Categories

Logs

Scheduler

Notifications

Server

Updates

Settings

Help
```

---

# Plugin Categories

Maintenance

Security

WordPress

MySQL

CloudLinux

Backups

DNS

Mail

Abuse

Filesystem

Performance

Network

Utilities

Custom

---

# Plugin Browser

Display

Name

Version

Description

Author

Dependencies

Last Run

Average Runtime

Success %

Category

---

# Plugin Metadata

Each plugin includes

```
id

name

version

author

description

tags

required_root

supports_cpanel

supports_cloudlinux

supports_litespeed

parameters

timeout

parallel

default_options
```

---

# Plugin Parameters

Each plugin declares

```
--user

--domain

--force

--yes

--threads

--dry-run

--json

--verbose

--silent

--timeout

--exclude

--include

--output
```

Auto-generated forms inside UI.

---

# Job Manager

Every execution becomes a Job.

Job contains

UUID

PID

Plugin

Status

Owner

Priority

Progress

CPU

RAM

Logs

Runtime

Start

Finish

Exit Code

---

# Job States

Queued

Starting

Running

Waiting

Paused

Completed

Cancelled

Failed

Timeout

Killed

---

# Running Jobs Page

Shows

Live output

Progress

Current step

Resource usage

Estimated completion

Hotkeys

Pause

Resume

Restart

Kill

Open logs

---

# Multi Job Support

Run

100 jobs

simultaneously.

Independent logs.

Independent status.

Independent resources.

---

# Scheduler

Cron replacement.

Create scheduled jobs.

Examples

Every hour

Every Sunday

Every midnight

Every boot

Every month

One time

Missed job recovery.

---

# Live Logs

Each job gets

```
stdout

stderr

structured logs

timing

warnings

errors
```

Live streaming.

Searchable.

---

# History

Every job stored forever.

Search

Filter

Plugin

User

Result

Duration

Date

Status

Export

---

# Notifications

Desktop terminal notification.

Email.

Webhook.

Discord.

Slack.

Telegram.

Mattermost.

---

# Security

Role based permissions.

Plugin permissions.

Root validation.

Confirmation dialogs.

Audit logs.

Tamper detection.

Command sanitization.

Safe parameter parsing.

Sandbox execution where appropriate.

Plugin signature verification.

---

# Resource Manager

Track

CPU

Memory

Disk

IO

Network

Open files

Processes

Child processes

Execution time

---

# Plugin SDK

Provide SDK for writing plugins.

Plugin interface.

Hooks.

Logging API.

Progress API.

Status API.

Metrics API.

Parameter parser.

Cancellation API.

---

# Existing Plugins to Convert

Convert ALL of the following scripts from the SH Library into native plugins.
Each must be rewritten to use the SH SDK instead of standalone Bash conventions.

## Maintenance (10 scripts)

```
trashclean              # Clean .trash directories across accounts
unsusac                 # Unsuspend cPanel accounts
auto_cp_terminate       # Auto-terminate runaway cPanel processes
force_suspend_bulk      # Bulk suspend accounts
change_plan             # Change hosting plan for accounts
cp_su_unsus_toggle      # Toggle suspend/unsuspend for accounts
fixperms                # Fix file/directory permissions (suPHP/FastCGI)
zerotemp                # Clean temporary files and directories
auto_cleanup_install    # Install automatic cleanup cron jobs
hload                   # Quick load average display
```

## Security (5 scripts)

```
detect_compromise       # Scan for cron/backdoor IOCs across all accounts
abuse_detector          # Resource abuse detection with HTML reports
secrun                  # Security hardening and scanning runner
CSFreinstaller          # Reinstall ConfigServer Firewall
checkloginlogs          # Analyze authentication/login logs
```

## WordPress (4 scripts)

```
wp_core_restore         # Restore WordPress core files from clean source
wpcc                    # WordPress configuration checker
wpcrondis               # WordPress cron diagnostics and management
wp_core_restore         # WordPress core file restoration
```

## MySQL / Database (7 scripts)

```
mysql_kill_sleep        # Kill sleeping MySQL connections
mysql_csf_whitelist     # Whitelist MySQL IPs in CSF firewall
mysql_analyse           # Analyze MySQL tables and performance
mysql_monitor           # Real-time MySQL connection monitoring
slow_query_analyzer     # Analyze MySQL slow query logs
query_analyzer          # Deep query analysis with fix suggestions
remove_user_db          # Remove user databases cleanly
```

## Performance / Monitoring (4 scripts)

```
clear_lscache           # Clear LiteSpeed cache for accounts
loadwatch               # Load average monitoring with alerts
livesstats              # Server health monitor daemon + live dashboard
lcs                     # LiteSpeed cache status checker
```

## DNS / Network (2 scripts)

```
replace_cpanel_dns_ip   # Replace DNS zone IP addresses in cPanel
check_root_reachability # Check root-level network reachability
```

## Filesystem (2 scripts)

```
fdl                     # File download/transfer utility
hd                      # Disk usage analysis tool
```

## Backups (2 scripts)

```
backupcheck             # Verify backup integrity and status
cdbb                    # cPanel database backup manager
```

## Utilities (4 scripts)

```
check_server            # Quick server health check
owner_check             # File ownership verification
rchk                    # Resource check utility
rgs                     # Regex search across accounts
ams                     # Account management summary
```

Total: 40 scripts to convert into native hssh plugins.

---

# Future Plugins

Allow plugins in:

Go

Bash

Python

Rust

Node.js

Compiled binaries

All via a common execution interface.

---

# Configuration

Global config

Plugin config

Secrets

Profiles

Themes

Environment variables

Validation

Schema versioning

---

# REST API

Provide daemon API.

Examples

```
GET /jobs

POST /run

GET /plugins

GET /logs

POST /stop

POST /pause

POST /resume
```

Future Web UI compatibility.

---

# Socket API

CLI communicates with daemon through a Unix domain socket for local security and performance. Support optional TLS-enabled TCP access only when explicitly configured.

---

# Database

Use SQLite for:

History

Settings

Plugin metadata

Schedules

Job metadata

Statistics

Bookmarks

Saved filters

Use WAL mode and proper migrations.

---

# Recovery

If terminal closes

Job continues.

Reconnect

```
hssh
```

View live job.

Resume log streaming.

---

# Performance

Should comfortably manage:

* 5,000+ cPanel accounts
* 100+ concurrent jobs
* Large filesystem scans (millions of files)
* Long-running maintenance tasks (days if needed)
* Minimal idle CPU and memory usage

---

# Packaging

Provide:

* RPM packages
* DEB packages
* Standalone installer
* Automatic updates
* Version rollback
* Dependency verification
* Clean uninstall

---

# Testing

Include:

* Unit tests
* Integration tests
* Plugin tests
* Failure injection
* Daemon restart recovery tests
* Load testing
* Security testing
* Upgrade testing

---

# Documentation

Generate comprehensive documentation for:

* User Guide
* Administrator Guide
* Plugin Developer Guide
* SDK Reference
* Architecture
* Troubleshooting
* Recovery Procedures
* API Reference
* Style Guide

---

# Code Quality Requirements

* Modular, production-grade architecture.
* Strong typing where applicable.
* Consistent error handling.
* Structured logging.
* No hard-coded paths or credentials.
* Safe concurrency and cancellation.
* Idempotent operations where possible.
* Graceful degradation and recovery from crashes.
* Clean separation between CLI, daemon, SDK, and plugins.

---

## Recommended Technology Stack

* **Language:** Go (primary)
* **CLI/TUI:** Bubble Tea v2 + Lip Gloss v2 + Bubbles (Charmbracelet suite)
* **Daemon:** Native Go service managed by systemd
* **Plugin SDK:** Go interfaces with adapters for Bash, Python, Node.js, and compiled binaries
* **Database:** SQLite (WAL mode) via modernc.org/sqlite (pure Go, no CGO)
* **Configuration:** YAML with schema validation (gopkg.in/yaml.v3)
* **Logging:** Structured JSON via charmbracelet/log plus human-readable logs
* **IPC:** Unix domain sockets (default), optional authenticated TCP
* **Packaging:** goreleaser for RPM/DEB and standalone binaries
* **Testing:** Go standard testing + testify assertions

### TUI Decision: Go Bubble Tea v2 (Best Case)

Bubble Tea v2 (February 2026) is confirmed as the best-case TUI for this platform:

* **10x rendering performance** via the "Cursed Renderer" (ncurses-algorithm based)
* **The Elm Architecture (MVU)** — predictable state, testable, maintainable
* **Single binary deployment** — no runtime dependencies (no Bun, Node, Python)
* **Battle-tested** — production use at AWS, NVIDIA, Microsoft; powers lazygit, k9s
* **Native Go concurrency** — goroutines for 100+ concurrent jobs
* **Complete ecosystem** — Lip Gloss (styling), Bubbles (components), Huh (forms)
* **systemd-native** — trivial integration as Go binary

Alternatives evaluated and rejected:

* OpenTUI — Requires Bun runtime on production servers; not suitable for single-binary deployment to Linux infrastructure
* Textual (Python) — Adds Python dependency; performance concerns at scale
* Ratatui (Rust) — Different language; would split the codebase

This design makes **HostingSpell SH (hssh)** much more than a launcher—it becomes a long-term automation platform for your infrastructure. It also provides a foundation for future capabilities such as distributed execution across multiple cPanel servers, a centralized web dashboard, RBAC with authentication, plugin marketplace support, clustered job scheduling, and AI-assisted diagnostics without requiring a redesign of the core architecture.
