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

# Script to suspend or unsuspend a cPanel account using native WHM scripts with --force
# Use option # Example usage:
# ./cpanel_sus_toggle.sh -sus testuser
# ./cpanel_sus_toggle.sh -unsus testuser
# Function to suspend account
suspend_account() {
    echo "📛 Forcing suspension of account: $1"
    /usr/local/cpanel/scripts/suspendacct "$1" --force
    if [ $? -eq 0 ]; then
        echo "✅ Account '$1' suspended successfully."
    else
        echo "❌ Failed to suspend account '$1'."
    fi
}

# Function to unsuspend account
unsuspend_account() {
    echo "🔓 Forcing unsuspension of account: $1"
    /usr/local/cpanel/scripts/unsuspendacct "$1" --force
    if [ $? -eq 0 ]; then
        echo "✅ Account '$1' unsuspended successfully."
    else
        echo "❌ Failed to unsuspend account '$1'."
    fi
}

# Help message
usage() {
    echo "Usage:"
    echo "  $0 -sus <cpanel_username>    # Suspend a cPanel account"
    echo "  $0 -unsus <cpanel_username>  # Unsuspend a cPanel account"
    exit 1
}

# Argument validation
if [ $# -ne 2 ]; then
    usage
fi

option="$1"
username="$2"

case "$option" in
    -sus)
        suspend_account "$username"
        ;;
    -unsus)
        unsuspend_account "$username"
        ;;
    *)
        usage
        ;;
esac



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