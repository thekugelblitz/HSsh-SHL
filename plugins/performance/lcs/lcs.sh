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

### sli.sh v2 - LiteSpeed Load Investigation Script
# Author: Nimit (HostingSpell)
# Description: Identifies high traffic IPs, top hitting domains, maps to cPanel users, and suggests blocks.

# === Config ===
MAX_IPS=20
TAIL_LINES=5000
TMP_LOG="/tmp/sli_output.$$"

# === Cleanup ===
trap "rm -f $TMP_LOG" EXIT

# === 1. Top Hitting IPs ===
echo -e "\n===== Top ${MAX_IPS} IPs Hitting LiteSpeed (last $TAIL_LINES lines x all domains) ====="
find /usr/local/apache/domlogs/ -type f ! -name "*.err" -exec tail -n $TAIL_LINES {} + 2>/dev/null |
  awk '{print $1}' | sort | uniq -c | sort -nr | head -$MAX_IPS | tee "$TMP_LOG"

# === 2. Resolve Domains per IP ===
echo -e "\n===== IP to Domain Map (based on logs) ====="
while read -r count ip; do
  [[ "$ip" =~ ^[0-9] ]] || continue
  echo -e "\n$ip ($count hits):"
  grep -l "$ip" /usr/local/apache/domlogs/* 2>/dev/null | head -10 | while read file; do
    dom=$(basename "$file")
    echo "  ↳ $dom"
  done
done < "$TMP_LOG"

# === 3. Match IPs to Requests ===
echo -e "\n===== Top Paths Hit per IP (sampled) ====="
while read -r count ip; do
  [[ "$ip" =~ ^[0-9] ]] || continue
  echo -e "\n$ip ($count hits):"
  find /usr/local/apache/domlogs/ -type f ! -name "*.err" -exec grep "$ip" {} + 2>/dev/null | awk '{print $7}' |
    sort | uniq -c | sort -nr | head -10
  sleep 0.5
done < "$TMP_LOG"

# === 4. Map Domains to cPanel Users ===
echo -e "\n===== Domain to cPanel Username Map ====="
awk '{print $2}' "$TMP_LOG" | grep -Eo '^[0-9.]+$' | while read ip; do
  grep -l "$ip" /usr/local/apache/domlogs/* 2>/dev/null | while read file; do
    dom=$(basename "$file")
    user=$(grep -w "$dom" /etc/userdatadomains 2>/dev/null | cut -d: -f2 | head -1)
    [[ -n "$user" ]] && echo "$dom → $user"
  done
done | sort | uniq

# === 5. Suggest CSF Blocks ===
echo -e "\n===== Suggested CSF Block Commands ====="
awk '{print $2}' "$TMP_LOG" | grep -E '^[0-9.]+' | grep -v '^127\.' | grep -v '$(hostname -I | cut -d" " -f1)' | sort | uniq | while read ip; do
  echo "csf -d $ip 'High load abuse - sli.sh'"
done

# === 6. Show Active lsphp + Top PHP Scripts ===
echo -e "\n===== Active lsphp Processes ====="
ps -eo user,pid,pcpu,pmem,etime,cmd --sort=-pcpu | grep lsphp | head -20

# === 7. Check if Server is Flooding Itself (Internal IP Hits) ===
echo -e "\n===== Internal Traffic (loopback/IP self-hit) ====="
MYIP=$(hostname -I | cut -d" " -f1)
grep "$MYIP" /usr/local/apache/domlogs/* 2>/dev/null | awk '{print $7}' | sort | uniq -c | sort -nr | head -10

exit 0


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