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
echo "════════ SERVER HEALTH $(date) ════════"
echo ""
echo "─── CPU / RAM ───"
top -bn1 | head -5

echo ""
echo "─── LVE Top Abusers ───"
lvectl list | sort -k3 -rn | head -10

echo ""
echo "─── MySQL Connections ───"
mysql -e "SELECT COUNT(*) total, SUM(command='Sleep') sleeping, SUM(command!='Sleep') active FROM information_schema.processlist;" 2>/dev/null

echo ""
echo "─── MySQL Slow Queries ───"
mysql -e "SHOW STATUS LIKE 'Slow_queries';" 2>/dev/null

echo ""
echo "─── Redis Status ───"
redis-cli info stats 2>/dev/null | grep -E "keyspace_hits|keyspace_misses|connected_clients"

echo ""
echo "─── LiteSpeed Processes ───"
ps aux | grep lsphp | grep -v grep | wc -l | xargs echo "Active lsphp workers:"

echo ""
echo "─── Mail Queue ───"
exim -bpc 2>/dev/null | xargs echo "Queued emails:"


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