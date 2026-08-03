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
#
# Auto restarts MySQL + LiteSpeed if load average > threshold.
# Includes cooldown, log rotation, and optional Discord webhook alerts.
#

### ===== CONFIGURATION =====
THRESHOLD=90              # Load average threshold
COOLDOWN=180              # Cooldown in seconds (default: 3 minutes)
LOG_FILE=${HSSH_JOB_LOG:-/dev/stdout}
MAX_LOG_SIZE=$((10 * 1024 * 1024))   # 10 MB
STATE_FILE="/root/loadwatch.last"    # store last run info safely in /root

ENABLE_ALERTS=1           # 1 = enable, 0 = disable Discord notifications
DISCORD_WEBHOOK="https://discord.com/api/webhooks/1422678988387778633/FnHddf8q1SIwhqiP3IX_y29QLlkRzqPc9-1QqkrLQyPirtfIZ9MNncy-ncE7G_xKW2B5"
### ==========================

MYSQL_RESTART="/scripts/restartsrv_mysql"
LSWS_RESTART="service lsws restart"

# Ensure log dir exists
mkdir -p "$(dirname "$LOG_FILE")"

log_message() {
    local msg="$1"
    echo "$(date '+%F %T') - $msg" | tee -a "$LOG_FILE"
}

rotate_log_if_needed() {
    if [ -f "$LOG_FILE" ]; then
        local size
        size=$(stat -c%s "$LOG_FILE")
        if [ "$size" -ge "$MAX_LOG_SIZE" ]; then
            local ts
            ts=$(date '+%Y%m%d-%H%M%S')
            mv "$LOG_FILE" "${LOG_FILE}.${ts}"
            touch "$LOG_FILE"
            log_message "Log rotated. Old file: ${LOG_FILE}.${ts}"
        fi
    fi
}

send_alert() {
    local content="$1"
    if [[ $ENABLE_ALERTS -eq 1 && -n "$DISCORD_WEBHOOK" ]]; then
        curl -s -H "Content-Type: application/json" \
             -X POST \
             -d "{\"content\": \"${content}\"}" \
             "$DISCORD_WEBHOOK" >/dev/null 2>&1
    fi
}

restart_mysql() {
    if $MYSQL_RESTART >/dev/null 2>&1; then
        log_message "MySQL restarted successfully. Load avg: $(awk '{print $1,$2,$3}' /proc/loadavg)"
        send_alert "⚠️ MySQL restarted on $(hostname). Load avg: $(awk '{print $1,$2,$3}' /proc/loadavg)"
    else
        log_message "MySQL restart failed!"
        send_alert "❌ MySQL restart failed on $(hostname)."
    fi
}

restart_lsws() {
    if $LSWS_RESTART >/dev/null 2>&1; then
        log_message "LiteSpeed restarted successfully. Load avg: $(awk '{print $1,$2,$3}' /proc/loadavg)"
        send_alert "⚠️ LiteSpeed restarted on $(hostname). Load avg: $(awk '{print $1,$2,$3}' /proc/loadavg)"
    else
        log_message "LiteSpeed restart failed!"
        send_alert "❌ LiteSpeed restart failed on $(hostname)."
    fi
}

check_load() {
    LOAD=$(awk '{print $1}' /proc/loadavg)

    if awk "BEGIN {exit !($LOAD > $THRESHOLD)}"; then
        local now epoch_diff last_time last_load

        now=$(date +%s)

        if [ -f "$STATE_FILE" ]; then
            read -r last_time last_load <"$STATE_FILE"
            epoch_diff=$((now - last_time))

            if [ "$epoch_diff" -lt "$COOLDOWN" ]; then
                if (( $(echo "$LOAD >= $last_load" | bc -l) )); then
                    log_message "High load ($LOAD > $THRESHOLD) persists/increased during cooldown. Restarting again. [REPEATED]"
                    send_alert "🔁 High load persists ($LOAD) on $(hostname). Restarting services again. [REPEATED]"
                    restart_mysql
                    restart_lsws
                    echo "$now $LOAD" >"$STATE_FILE"
                    return
                else
                    log_message "High load ($LOAD), but decreased since last restart. Cooldown active, skipping."
                    return
                fi
            fi
        fi

        log_message "High load detected ($LOAD > $THRESHOLD). Restarting MySQL + LiteSpeed..."
        send_alert "⚠️ High load detected ($LOAD) on $(hostname). Restarting MySQL + LiteSpeed..."
        restart_mysql
        restart_lsws
        echo "$now $LOAD" >"$STATE_FILE"
    else
        log_message "Load normal ($LOAD ≤ $THRESHOLD). No action taken."
    fi
}

# ---- Main ----
rotate_log_if_needed

case "$1" in
    -sql) restart_mysql ;;
    -ls)  restart_lsws ;;
    "" )  check_load ;;  # default for cron
    *) echo "Usage: $0 [-sql | -ls]" ;;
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