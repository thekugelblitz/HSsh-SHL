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

# JetBackup MySQL Backup Report for All cPanel Users (v1)
# Checks if MySQL backups exist for each user, including remote destinations.

if ! command -v jetbackup5api &>/dev/null; then
    echo "❌ jetbackup5api command not found. Make sure JetBackup 5 is installed."
    exit 1
fi

echo "-----------------------------------------------------------------------"
echo " JetBackup 5 MySQL Backup Availability (Remote + Local)"
echo "-----------------------------------------------------------------------"
printf "%-20s %-25s %-20s\n" "cPanel User" "Latest Backup Date" "Status"
echo "-----------------------------------------------------------------------"

for user in $(ls /var/cpanel/users); do
    # Query JetBackup backups for MySQL type for this user
    json=$(jetbackup5api -F listBackups -D "backup_type=mysql" -F "filter=user:$user")

    # Parse the latest backup date using jq if available, else fallback to grep
    if command -v jq &>/dev/null; then
        latest_date=$(echo "$json" | jq -r '.data[] | select(.user=="'"$user"'") | .backup_date' | sort -r | head -n 1)
    else
        latest_date=$(echo "$json" | grep -A5 "\"user\":\"$user\"" | grep '"backup_date"' | head -n1 | awk -F'"' '{print $4}')
    fi

    if [[ -n "$latest_date" ]]; then
        printf "%-20s %-25s %-20s\n" "$user" "$latest_date" "✅ Found"
    else
        printf "%-20s %-25s %-20s\n" "$user" "—" "❌ Not Found"
    fi
done

echo "-----------------------------------------------------------------------"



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