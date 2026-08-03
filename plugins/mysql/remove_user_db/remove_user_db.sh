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
# File: remove_user_dbs.sh

MYSQL_DIR="/var/lib/mysql"
USER_LIST="/root/list_of_users-2025-07-05"    # Change this to your actual file path
LOGFILE=${HSSH_JOB_LOG:-/dev/stdout}

echo "==== Deletion Started at $(date) ====" | tee -a "$LOGFILE"
cd "$MYSQL_DIR" || { echo "Failed to cd to $MYSQL_DIR"; exit 1; }

while read -r USER; do
    [[ -z "$USER" ]] && continue  # Skip empty lines

    echo "Processing user: $USER" | tee -a "$LOGFILE"
    # List all DB dirs/files for this user
    for db in ${USER}_*; do
        # Check existence and skip system or special files
        if [[ -e "$db" ]]; then
            # Double-check it's not a system file/dir
            case "$db" in
                mysql*|performance_schema*|information_schema*|aria_log*|ibdata*|ib_logfile*|tc.log|undo*|binlog.*|ibtmp1|*.pem|*.crt|*.key)
                    echo "  [SKIP] $db (system file/dir)" | tee -a "$LOGFILE"
                    ;;
                *)
                    echo "  [DELETE] $db" | tee -a "$LOGFILE"
                    rm -rf "$db"
                    if [[ $? -eq 0 ]]; then
                        echo "  [OK] Deleted $db" | tee -a "$LOGFILE"
                    else
                        echo "  [ERROR] Failed to delete $db" | tee -a "$LOGFILE"
                    fi
                    ;;
            esac
        fi
    done
done < "$USER_LIST"

echo "==== Deletion Finished at $(date) ====" | tee -a "$LOGFILE"
echo "Logfile: $LOGFILE"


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