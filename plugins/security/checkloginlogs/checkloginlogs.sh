#!/bin/bash
# Source HSSH SDK if running inside HSSH
if [ -z "${_HSSH_SDK_LOADED:-}" ]; then
    HSSH_SDK_DIR="${HSSH_SDK_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}"
    if [ -f "${HSSH_SDK_DIR}/../../hssh_sdk.sh" ]; then
        source "${HSSH_SDK_DIR}/../../hssh_sdk.sh"
    elif [ -f "${HSSH_SDK_DIR}/../hssh_sdk.sh" ]; then
        source "${HSSH_SDK_DIR}/../hssh_sdk.sh"
    elif [ -f "${HSSH_SDK_DIR}/hssh_sdk.sh" ]; then
        source "${HSSH_SDK_DIR}/hssh_sdk.sh"
    elif [ -f "/usr/lib/hssh/plugins/hssh_sdk.sh" ]; then
        source "/usr/lib/hssh/plugins/hssh_sdk.sh"
    fi
fi
set -eo pipefail

# Description:
# This script retrieves cPanel login-related logs for a given username.
# It supports filtering by failed, successful, or all login attempts,
# and can also display only the latest matching log entry if requested.
#
# Usage:
#   ./cpanel_log_search.sh <username> [options]
#
# Options:
#   -f   Show only failed/error login attempts
#   -s   Show only successful login attempts
#   -a   Show all login attempts (default if no flag provided)
#   -l   Show only the latest (most recent) matching log entry
#   -h   Show this help message and exit

LOG_DIR="/usr/local/cpanel/logs"
LOGIN_LOG="$LOG_DIR/login_log"
ACCESS_LOG="$LOG_DIR/access_log"
SECURITYAUTH_LOG="$LOG_DIR/securityauth_log"

# Parse arguments
USER=""
PATTERN=""
LATEST="false"

while [[ $# -gt 0 ]]; do
    case "$1" in
        -h)
            echo "Usage: $0 <username> [-f|-s|-a] [-l] [-h]"
            echo ""
            echo "Options:"
            echo "  -f   Show only failed/error login attempts"
            echo "  -s   Show only successful login attempts"
            echo "  -a   Show all login attempts (default if no other filter is provided)"
            echo "  -l   Show only the latest (most recent) matching log entry"
            echo "  -h   Show this help message and exit"
            exit 0
            ;;
        -f)
            PATTERN="fail"
            shift
            ;;
        -s)
            PATTERN="succ"
            shift
            ;;
        -a)
            PATTERN=""
            shift
            ;;
        -l)
            LATEST="true"
            shift
            ;;
        *)
            # Assuming the first non-flag argument is the username
            if [ -z "$USER" ]; then
                USER="$1"
            else
                echo "Unknown parameter: $1"
                exit 1
            fi
            shift
            ;;
    esac
done

if [ -z "$USER" ]; then
    echo "Username not provided."
    echo "Usage: $0 <username> [-f|-s|-a] [-l] [-h]"
    exit 1
fi

echo "=== Searching logs for user: $USER ==="
if [ -n "$PATTERN" ]; then
    echo "=== Filtering logs by pattern: $PATTERN ==="
else
    echo "=== Showing all login attempts (no filter) ==="
fi

if [ "$LATEST" = "true" ]; then
    echo "=== Showing only the latest matching log entry ==="
fi

search_logs() {
    local file="$1"
    local results=""

    # Search logic
    if [ -z "$PATTERN" ]; then
        results=$(grep -i "$USER" "$file" 2>/dev/null)
    else
        results=$(grep -i "$USER" "$file" 2>/dev/null | grep -i "$PATTERN")
    fi

    # If LATEST is set, show only the last line of the results
    if [ "$LATEST" = "true" ]; then
        echo "$results" | tail -n 1
    else
        echo "$results"
    fi
}

echo "=== Checking current logs ==="
search_logs "$LOGIN_LOG"
search_logs "$ACCESS_LOG"
search_logs "$SECURITYAUTH_LOG"

echo "=== Checking rotated logs ==="
for file in $LOG_DIR/login_log.*.gz $LOG_DIR/access_log.*.gz $LOG_DIR/securityauth_log.*.gz; do
    [ -f "$file" ] || continue

    # Perform the same search logic on compressed files
    if [ -z "$PATTERN" ]; then
        results=$(zgrep -i "$USER" "$file" 2>/dev/null)
    else
        results=$(zgrep -i "$USER" "$file" 2>/dev/null | grep -i "$PATTERN")
    fi

    if [ "$LATEST" = "true" ]; then
        echo "$results" | tail -n 1
    else
        echo "$results"
    fi
done


# =============================================================================
# HSSH INTEGRATION HOOK (AUTOMATED)
# =============================================================================
if [ -n "${HSSH_JOB_ID:-}" ]; then
    # Register any script-specific log/report files
    [ -f "${LOGFILE:-}" ] && [ "$LOGFILE" != "/dev/stdout" ] && hssh_register_log "$LOGFILE"
    [ -f "${LOG_FILE:-}" ] && [ "$LOG_FILE" != "/dev/stdout" ] && hssh_register_log "$LOG_FILE"
    [ -f "${log_file:-}" ] && [ "$log_file" != "/dev/stdout" ] && hssh_register_log "$log_file"
    [ -f "${REPORT:-}" ] && hssh_register_log "$REPORT"
    [ -f "${HTML_FILE:-}" ] && hssh_register_log "$HTML_FILE" "html_report"
    # End progress report
    hssh_complete 0
fi