#!/bin/bash
# =============================================================================
# HSSH Plugin SDK  —  Unified Bash Library for HostingSpell SH Plugins
# =============================================================================
# This file is sourced by every HSSH plugin script. It provides:
#   - Structured logging (hssh_info, hssh_warn, hssh_error, hssh_debug, hssh_section)
#   - Progress reporting (hssh_progress)
#   - Auxiliary log registration (hssh_register_log)
#   - Environment detection (HSSH_JOB_ID, HSSH_JOB_LOG, HSSH_JOB_DIR)
#
# When run under hsshd:
#   - stdout/stderr are captured by the daemon and written to the job log
#   - Progress lines are parsed by the daemon for real-time UI updates
#   - Auxiliary logs are copied into the job's artifact directory
#
# When run standalone (outside hsshd):
#   - Falls back to stdout/stderr
#   - Progress lines are printed as info messages
#   - Log registration is a no-op
#
# Usage in plugin scripts:
#   #!/bin/bash
#   HSSH_SDK_DIR="${HSSH_SDK_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
#   source "${HSSH_SDK_DIR}/hssh_sdk.sh" 2>/dev/null || true
#
# =============================================================================

# Guard against double-sourcing
[[ -n "${_HSSH_SDK_LOADED:-}" ]] && return 0
readonly _HSSH_SDK_LOADED=1

# =============================================================================
# ENVIRONMENT DETECTION
# =============================================================================

# These are set by the hsshd job manager when spawning a plugin process
readonly HSSH_JOB_ID="${HSSH_JOB_ID:-}"
readonly HSSH_JOB_LOG="${HSSH_JOB_LOG:-}"
readonly HSSH_JOB_DIR="${HSSH_JOB_DIR:-}"
readonly HSSH_PLUGIN_ID="${HSSH_PLUGIN_ID:-unknown}"

# Detect if we're running under hsshd
if [[ -n "$HSSH_JOB_ID" ]]; then
    readonly _HSSH_MANAGED=1
else
    readonly _HSSH_MANAGED=0
fi

# =============================================================================
# COLOR SUPPORT
# =============================================================================
# Colors are always emitted to stdout (the daemon captures them for the TUI).
# When writing to log files directly, we strip ANSI codes.

if [[ -t 1 ]] || [[ "$_HSSH_MANAGED" -eq 1 ]]; then
    readonly HSSH_RED=$'\033[0;31m'
    readonly HSSH_GREEN=$'\033[0;32m'
    readonly HSSH_YELLOW=$'\033[1;33m'
    readonly HSSH_BLUE=$'\033[0;34m'
    readonly HSSH_MAGENTA=$'\033[0;35m'
    readonly HSSH_CYAN=$'\033[0;36m'
    readonly HSSH_BOLD=$'\033[1m'
    readonly HSSH_DIM=$'\033[2m'
    readonly HSSH_RESET=$'\033[0m'
else
    readonly HSSH_RED=''
    readonly HSSH_GREEN=''
    readonly HSSH_YELLOW=''
    readonly HSSH_BLUE=''
    readonly HSSH_MAGENTA=''
    readonly HSSH_CYAN=''
    readonly HSSH_BOLD=''
    readonly HSSH_DIM=''
    readonly HSSH_RESET=''
fi

# Legacy color aliases for backward compatibility with existing scripts
RED="$HSSH_RED"
GREEN="$HSSH_GREEN"
YELLOW="$HSSH_YELLOW"
BLUE="$HSSH_BLUE"
MAGENTA="$HSSH_MAGENTA"
CYAN="$HSSH_CYAN"
BOLD="$HSSH_BOLD"
DIM="$HSSH_DIM"
RESET="$HSSH_RESET"
NC="$HSSH_RESET"

# =============================================================================
# INTERNAL HELPERS
# =============================================================================

# Timestamp for log lines
_hssh_ts() {
    date '+%Y-%m-%d %H:%M:%S'
}

# Strip ANSI escape codes from a string (for file output)
_hssh_strip_ansi() {
    sed 's/\x1b\[[0-9;]*[a-zA-Z]//g'
}

# =============================================================================
# LOGGING FUNCTIONS
# =============================================================================
# All log functions write to stdout. The daemon captures stdout and writes it
# to the per-job log file. When run standalone, output goes to the terminal.
#
# Format: [TIMESTAMP] [LEVEL] message
# This makes logs grep-able and parseable by the TUI.

hssh_info() {
    echo -e "${HSSH_DIM}[$(_hssh_ts)]${HSSH_RESET} ${HSSH_GREEN}[INFO ]${HSSH_RESET} $*"
}

hssh_warn() {
    echo -e "${HSSH_DIM}[$(_hssh_ts)]${HSSH_RESET} ${HSSH_YELLOW}[WARN ]${HSSH_RESET} $*"
}

hssh_error() {
    echo -e "${HSSH_DIM}[$(_hssh_ts)]${HSSH_RESET} ${HSSH_RED}[ERROR]${HSSH_RESET} $*" >&2
}

hssh_debug() {
    if [[ "${HSSH_DEBUG:-0}" -eq 1 ]]; then
        echo -e "${HSSH_DIM}[$(_hssh_ts)] [DEBUG] $*${HSSH_RESET}"
    fi
}

# Section header — visually prominent divider for major phases
hssh_section() {
    echo ""
    echo -e "${HSSH_BOLD}${HSSH_CYAN}══════════════════════════════════════════════════════${HSSH_RESET}"
    echo -e "${HSSH_BOLD}${HSSH_CYAN}  $*${HSSH_RESET}"
    echo -e "${HSSH_BOLD}${HSSH_CYAN}══════════════════════════════════════════════════════${HSSH_RESET}"
}

# Subsection header
hssh_subsection() {
    echo -e "\n  ${HSSH_BOLD}${HSSH_YELLOW}▶ $*${HSSH_RESET}"
}

# Visual divider line
hssh_divider() {
    echo -e "  ${HSSH_DIM}──────────────────────────────────────────────────${HSSH_RESET}"
}

# Key-value pair display
hssh_kv() {
    printf "  ${HSSH_BOLD}%-28s${HSSH_RESET}${HSSH_CYAN}%s${HSSH_RESET}\n" "$1" "$2"
}

# Success message
hssh_ok() {
    echo -e "  ${HSSH_GREEN}✓  $*${HSSH_RESET}"
}

# Alert message (high severity)
hssh_alert() {
    echo -e "  ${HSSH_RED}${HSSH_BOLD}🚨 $*${HSSH_RESET}"
}

# =============================================================================
# PROGRESS REPORTING
# =============================================================================
# The daemon parses lines matching the protocol pattern:
#   ##HSSH_PROGRESS:<percent>:<message>
# to update the job's progress in real-time in the TUI.

hssh_progress() {
    local percent="${1:-0}"
    local message="${2:-Working...}"

    # Emit the protocol line (parsed by daemon, hidden from user view in TUI)
    echo "##HSSH_PROGRESS:${percent}:${message}"

    # Also emit a human-readable version
    if [[ "$_HSSH_MANAGED" -eq 0 ]]; then
        printf "\r  [%-50s] %3d%% %s" \
            "$(printf '#%.0s' $(seq 1 $((percent / 2))))" \
            "$percent" "$message"
        [[ "$percent" -ge 100 ]] && echo ""
    fi
}

# Step-based progress (e.g., step 3 of 10)
hssh_step() {
    local current="${1:-0}"
    local total="${2:-1}"
    local message="${3:-Processing...}"

    local percent=0
    if [[ "$total" -gt 0 ]]; then
        percent=$(( (current * 100) / total ))
    fi

    hssh_progress "$percent" "Step ${current}/${total}: ${message}"
}

# =============================================================================
# AUXILIARY LOG REGISTRATION
# =============================================================================
# Scripts that generate their own report files (HTML reports, text logs, etc.)
# can register them so the daemon copies them into the job's artifact directory.
#
# Usage: hssh_register_log "/root/abuse_report_20260803.html"
#
# When run under hsshd, the file is copied to /var/log/hssh/jobs/<job-id>/
# When run standalone, it's a no-op (just prints the path).

hssh_register_log() {
    local filepath="$1"
    local label="${2:-}"

    if [[ ! -f "$filepath" ]]; then
        hssh_warn "Cannot register log: file not found: $filepath"
        return 1
    fi

    if [[ "$_HSSH_MANAGED" -eq 1 ]] && [[ -n "$HSSH_JOB_DIR" ]]; then
        local basename
        basename="$(basename "$filepath")"
        if [[ -n "$label" ]]; then
            basename="${label}_${basename}"
        fi
        cp -f "$filepath" "${HSSH_JOB_DIR}/${basename}" 2>/dev/null && \
            hssh_info "Registered auxiliary log: ${basename}" || \
            hssh_warn "Failed to copy log to job directory: $filepath"
    else
        hssh_info "Auxiliary log: $filepath"
    fi
}

# =============================================================================
# UTILITY FUNCTIONS
# =============================================================================

# Check if running as root
hssh_require_root() {
    if [[ "$(id -u)" -ne 0 ]]; then
        hssh_error "This plugin must be run as root"
        exit 1
    fi
}

# Check if a command exists
hssh_require_cmd() {
    local cmd="$1"
    if ! command -v "$cmd" &>/dev/null; then
        hssh_error "Required command not found: $cmd"
        exit 1
    fi
}

# Print the HSSH job banner at script start
hssh_banner() {
    local plugin_name="${1:-$HSSH_PLUGIN_ID}"
    echo ""
    echo -e "${HSSH_BOLD}${HSSH_CYAN}╔══════════════════════════════════════════════════════╗${HSSH_RESET}"
    echo -e "${HSSH_BOLD}${HSSH_CYAN}║  HSSH: ${plugin_name}${HSSH_RESET}"
    if [[ "$_HSSH_MANAGED" -eq 1 ]]; then
        echo -e "${HSSH_BOLD}${HSSH_CYAN}║  Job:  ${HSSH_JOB_ID:0:8}${HSSH_RESET}"
    fi
    echo -e "${HSSH_BOLD}${HSSH_CYAN}║  Time: $(date)${HSSH_RESET}"
    echo -e "${HSSH_BOLD}${HSSH_CYAN}╚══════════════════════════════════════════════════════╝${HSSH_RESET}"
    echo ""
}

# Elapsed time helper
_hssh_start_time="${EPOCHSECONDS:-$(date +%s)}"

hssh_elapsed() {
    local now="${EPOCHSECONDS:-$(date +%s)}"
    local elapsed=$(( now - _hssh_start_time ))
    local minutes=$(( elapsed / 60 ))
    local seconds=$(( elapsed % 60 ))
    printf "%dm%02ds" "$minutes" "$seconds"
}

# Print completion summary
hssh_complete() {
    local status="${1:-0}"
    local message="${2:-}"
    echo ""
    if [[ "$status" -eq 0 ]]; then
        echo -e "${HSSH_BOLD}${HSSH_GREEN}══════════════════════════════════════════════════════${HSSH_RESET}"
        echo -e "${HSSH_BOLD}${HSSH_GREEN}  ✓ Completed successfully in $(hssh_elapsed)${HSSH_RESET}"
        [[ -n "$message" ]] && echo -e "${HSSH_GREEN}  $message${HSSH_RESET}"
        echo -e "${HSSH_BOLD}${HSSH_GREEN}══════════════════════════════════════════════════════${HSSH_RESET}"
    else
        echo -e "${HSSH_BOLD}${HSSH_RED}══════════════════════════════════════════════════════${HSSH_RESET}"
        echo -e "${HSSH_BOLD}${HSSH_RED}  ✗ Failed after $(hssh_elapsed) (exit code: $status)${HSSH_RESET}"
        [[ -n "$message" ]] && echo -e "${HSSH_RED}  $message${HSSH_RESET}"
        echo -e "${HSSH_BOLD}${HSSH_RED}══════════════════════════════════════════════════════${HSSH_RESET}"
    fi
    hssh_progress 100 "Finished"
}

# =============================================================================
# CLEANUP TRAP
# =============================================================================
# Automatically register auxiliary logs and flush output on exit

_hssh_cleanup() {
    local exit_code=$?
    # Flush any buffered output
    sync 2>/dev/null || true
    return $exit_code
}

trap _hssh_cleanup EXIT
