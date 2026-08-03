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

LOG_FILE=${HSSH_JOB_LOG:-/dev/stdout}
TIMESTAMP=$(date '+%Y-%m-%d %H:%M:%S')

# Expected IPs map
declare -A expected_ips=(
  [a]="198.41.0.4"
  [b]="170.247.170.2"
  [c]="192.33.4.12"
  [d]="199.7.91.13"
  [e]="192.203.230.10"
  [f]="192.5.5.241"
  [g]="192.112.36.4"
  [h]="198.97.190.53"
  [i]="192.36.148.17"
  [j]="192.58.128.30"
  [k]="193.0.14.129"
  [l]="199.7.83.42"
  [m]="202.12.27.33"
)

echo "===== Reachability Check at $TIMESTAMP =====" >> "$LOG_FILE"

for i in {a..m}; do
    RESPONSE=$(dig -4 "$i".root-servers.net @"$i".root-servers.net +short -b 103.171.45.137)
    EXPECTED=${expected_ips[$i]}

    if [ -z "$RESPONSE" ]; then
        echo "$i.root-servers.net: UNREACHABLE (no response)" >> "$LOG_FILE"
    elif [[ "$RESPONSE" != "$EXPECTED" ]]; then
        echo "$i.root-servers.net: UNREACHABLE (got $RESPONSE, expected $EXPECTED)" >> "$LOG_FILE"
    else
        echo "$i.root-servers.net: $RESPONSE (OK)" >> "$LOG_FILE"
    fi
done

echo "" >> "$LOG_FILE"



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