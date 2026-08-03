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
# detect_compromise.sh
# Scans all cPanel user crontabs and home directories for known
# IOC patterns associated with the fake-plugin backdoor / beacon /
# process-masquerading persistence described in cron_compromise_report.md
#
# Run as root. Read-only — makes NO changes to the system.
#
# Usage: ./detect_compromise.sh [output_dir]

set -uo pipefail

OUTDIR="${1:-/root/incident-$(date +%Y%m%d-%H%M%S)}"
mkdir -p "$OUTDIR"
CRON_DIR="/var/spool/cron"
REPORT="${HSSH_JOB_LOG:-$OUTDIR/detection_report.txt}"

echo "== Cron / Backdoor Detection Scan ==" | tee "$REPORT"
echo "Started: $(date)" | tee -a "$REPORT"
echo "" | tee -a "$REPORT"

# ---------------------------------------------------------------------------
# 1. Scan crontabs for known malicious patterns
# ---------------------------------------------------------------------------
echo "--- [1] Crontab IOC matches ---" | tee -a "$REPORT"

declare -A PATTERNS=(
  ["fake_plugin_cron"]='class-wp-taxonomy-[0-9a-f]{6}\.php'
  ["wp_health_beacon"]='wp_health_[0-9a-f]{6,8}|feature=selftest'
  ["process_masquerade"]='SEED PRNG|kcached|gs-dbus|GS_ARGS='
  ["miner_watchdog"]='check_miner_locked|miner'
)

: > "$OUTDIR/affected_accounts.txt"

for f in "$CRON_DIR"/*; do
  [ -f "$f" ] || continue
  user=$(basename "$f")
  for label in "${!PATTERNS[@]}"; do
    if grep -Eiq "${PATTERNS[$label]}" "$f" 2>/dev/null; then
      echo "[$label] user=$user file=$f" | tee -a "$REPORT"
      echo "$user" >> "$OUTDIR/affected_accounts.txt"
    fi
  done
done

sort -u "$OUTDIR/affected_accounts.txt" -o "$OUTDIR/affected_accounts.txt"
echo "" | tee -a "$REPORT"
echo "Unique affected accounts: $(wc -l < "$OUTDIR/affected_accounts.txt")" | tee -a "$REPORT"
echo "List saved to: $OUTDIR/affected_accounts.txt" | tee -a "$REPORT"
echo "" | tee -a "$REPORT"

# ---------------------------------------------------------------------------
# 2. Search home directories for the payload files themselves
#    (covers cases where the cron line was already removed/edited but the
#    payload/backdoor files remain)
# ---------------------------------------------------------------------------
echo "--- [2] Payload file search (/home) ---" | tee -a "$REPORT"

find /home -maxdepth 8 -type f \( \
    -iname 'class-wp-taxonomy-*.php' -o \
    -iname 'class-wp-cache-*.php' \
  \) 2>/dev/null | tee -a "$OUTDIR/payload_files.txt" | tee -a "$REPORT"

echo "" | tee -a "$REPORT"
echo "Payload files found: $(wc -l < "$OUTDIR/payload_files.txt" 2>/dev/null || echo 0)" | tee -a "$REPORT"
echo "" | tee -a "$REPORT"

# ---------------------------------------------------------------------------
# 3. Search for the persistence binary/data files
# ---------------------------------------------------------------------------
echo "--- [3] Persistence artifact search (~/.config/dbus) ---" | tee -a "$REPORT"

find /home -maxdepth 6 -path '*/.config/dbus/*' 2>/dev/null | tee -a "$OUTDIR/persistence_artifacts.txt" | tee -a "$REPORT"

echo "" | tee -a "$REPORT"

# ---------------------------------------------------------------------------
# 4. Check running processes for masqueraded / bracketed fake names
#    Real kernel threads have PPID 2 (kthreadd). Anything bracketed with a
#    non-root owner or PPID != 2 is highly suspicious.
# ---------------------------------------------------------------------------
echo "--- [4] Suspicious bracketed processes (masquerading check) ---" | tee -a "$REPORT"

ps -eo pid,ppid,user,comm,cmd | awk '
  $4 ~ /^\[.*\]$/ { print }
' | while read -r pid ppid user comm rest; do
  real_ppid=$(ps -o ppid= -p "$pid" 2>/dev/null | tr -d ' ')
  if [ "$user" != "root" ] && [ "$real_ppid" != "2" ]; then
    echo "SUSPECT: pid=$pid ppid=$ppid user=$user comm=$comm cmd=$rest" | tee -a "$REPORT"
  fi
done

echo "" | tee -a "$REPORT"

# ---------------------------------------------------------------------------
# 5. Check for wp-content/uploads directories that allow PHP execution
#    (structural weakness that enables Finding #1)
# ---------------------------------------------------------------------------
echo "--- [5] wp-content/uploads directories WITHOUT PHP-execution lockdown ---" | tee -a "$REPORT"

: > "$OUTDIR/unprotected_uploads.txt"
find /home -maxdepth 6 -type d -iname uploads -path '*wp-content*' 2>/dev/null | while read -r dir; do
  if [ ! -f "$dir/.htaccess" ] || ! grep -q "FilesMatch.*php" "$dir/.htaccess" 2>/dev/null; then
    echo "$dir" >> "$OUTDIR/unprotected_uploads.txt"
  fi
done
wc -l "$OUTDIR/unprotected_uploads.txt" 2>/dev/null | tee -a "$REPORT"
echo "Full list: $OUTDIR/unprotected_uploads.txt" | tee -a "$REPORT"

echo "" | tee -a "$REPORT"
echo "== Scan complete: $(date) ==" | tee -a "$REPORT"
echo "All output saved under: $OUTDIR" | tee -a "$REPORT"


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