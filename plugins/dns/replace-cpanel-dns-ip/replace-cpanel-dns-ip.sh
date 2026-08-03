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

# Replace IP in all cPanel DNS zone files

OLD_IP="103.171.45.166"
NEW_IP="103.171.45.137"

ZONE_DIR="/var/named"
BACKUP_DIR="/var/named/backup_$(date +%F_%T)"
mkdir -p "$BACKUP_DIR"

echo "Backing up DNS zone files to: $BACKUP_DIR"
echo "Replacing $OLD_IP → $NEW_IP"

# Loop through all .db files
find "$ZONE_DIR" -type f -name "*.db" | while read -r ZONE_FILE; do
    echo "Processing: $ZONE_FILE"

    # Backup file
    cp "$ZONE_FILE" "$BACKUP_DIR/"

    # Replace IP in zone file
    sed -i "s/$OLD_IP/$NEW_IP/g" "$ZONE_FILE"
done

# Rebuild DNS zones
echo "Rebuilding DNS zone configs..."
/scripts/rebuilddnsconfig

# Reload BIND
echo "Restarting named..."
/scripts/restartsrv_named

echo "Done."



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