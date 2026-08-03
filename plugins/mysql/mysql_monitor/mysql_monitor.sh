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
# ==================================================
# MySQL cPanel Processlist Monitor (v2)
# Live colored display + long queries + 10min history + load averages
# ==================================================

LOGFILE=${HSSH_JOB_LOG:-/dev/stdout}
INTERVAL=3   # seconds between checks
THRESHOLD=20 # active queries threshold
LONGTIME=30  # long-running query threshold (seconds)

# Colors
RED=$(tput setaf 1)
YELLOW=$(tput setaf 3)
GREEN=$(tput setaf 2)
CYAN=$(tput setaf 6)
BOLD=$(tput bold)
RESET=$(tput sgr0)

touch "$LOGFILE"

while true; do
    clear
    loadavg=$(awk '{print $1, $2, $3}' /proc/loadavg)
    echo -e "${CYAN}${BOLD}===== MySQL Process Monitor ($(date)) =====${RESET}"
    echo -e "${BOLD}Server Load Average:${RESET} ${loadavg}\n"

    # ---------------------------
    # 1) LIVE VIEW (current queries)
    # ---------------------------
    echo -e "${CYAN}>>> Live Active Queries (Top 10 Users) <<<${RESET}"

    RESULT=$(mysql -e "
        SELECT SUBSTRING_INDEX(user,'_',1) AS cpanel_user,
               COUNT(*) AS active_queries
        FROM information_schema.processlist
        WHERE command!='Sleep'
        GROUP BY cpanel_user
        ORDER BY active_queries DESC
        LIMIT 10;"
    )

    echo "$RESULT" | while IFS=$'\t' read -r cpanel_user active_queries; do
        if [[ "$cpanel_user" == "cpanel_user" ]]; then
            echo -e "${BOLD}$cpanel_user\tactive_queries\tstatus${RESET}"
            continue
        fi

        if [[ "$active_queries" -ge "$THRESHOLD" ]]; then
            color=$RED; status="CULPRIT 🚨"
        elif [[ "$active_queries" -ge 5 ]]; then
            color=$YELLOW; status="HIGH"
        else
            color=$GREEN; status="OK"
        fi

        echo -e "${color}${cpanel_user}\t${active_queries}\t${status}${RESET}"
        echo "$(date '+%s')|$cpanel_user|$active_queries" >> "$LOGFILE"
    done

    # ---------------------------
    # 2) LONG RUNNING QUERIES
    # ---------------------------
    echo -e "\n${CYAN}>>> Long Running Queries (>${LONGTIME}s) <<<${RESET}"

    mysql -e "
        SELECT id, SUBSTRING_INDEX(user,'_',1) AS cpanel_user,
               time, left(info,80) AS query
        FROM information_schema.processlist
        WHERE command!='Sleep' AND time > $LONGTIME
        ORDER BY time DESC LIMIT 5;" \
    | while IFS=$'\t' read -r id cpanel_user time query; do
        if [[ "$id" == "id" ]]; then
            echo -e "${BOLD}$id\tcpuser\ttime(s)\tquery${RESET}"
            continue
        fi
        echo -e "${RED}${id}\t$cpanel_user\t${time}s\t$query${RESET}"
        echo "$(date '+%s')|$cpanel_user|LONG|$time|$query" >> "$LOGFILE"
    done

    # ---------------------------
    # 3) PATTERN ANALYSIS (last 10 mins)
    # ---------------------------
    echo -e "\n${CYAN}>>> Top Users in Past 10 Minutes <<<${RESET}"

    cutoff=$(date -d '10 minutes ago' +%s)

    awk -F'|' -v cutoff="$cutoff" '
    {
        if ($1 >= cutoff && $3 != "LONG") {
            user=$2; q=$3
            count[user]+=q
            samples[user]++
        }
    }
    END {
        printf("%-15s %-10s %-10s %-10s\n","cpanel_user","samples","queries","status")
        for (u in count) {
            avg = (count[u]/samples[u])
            if (avg >= 20) status="CULPRIT 🚨"
            else if (avg >= 5) status="HIGH"
            else status="OK"
            printf("%-15s %-10s %-10s %-10s\n",u,samples[u],count[u],status)
        }
    }' "$LOGFILE" | sort -k3 -nr | head -n 11

    echo -e "\n${CYAN}Sleeping ${INTERVAL}s...${RESET}"
    sleep $INTERVAL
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