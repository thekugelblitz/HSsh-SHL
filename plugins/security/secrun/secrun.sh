#!/usr/bin/env bash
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
# secrun.sh — cPanel/WHM per-account security audit + AV/malware scans
# Version: 1.4 (2025-08-20)
#
# Changes in v1.4:
# - Detects ImunifyAV vs Imunify360 automatically.
# - Uses proper workflow:
#     * ImunifyAV  : queue -> start -> poll status -> list results
#     * Imunify360 : on-demand scan (user/path) -> list results
# - Polls ImunifyAV status with progress updates (JSON-aware if available).
# - Default output is QUIET (counts only). Use --verbose-audit to see lists.
# - Heuristic grep is opt-in (use --grep). Defaults exclude vendor/3rdparty/node_modules.
# - Default scan scope = ENTIRE homedir (/home/<user>). Use --fast for docroots only.
# - No screen by default. Use --screen to detach.
#
# Usage:
#   sudo ./secrun.sh <cpanel_username> [flags]
#
# Flags:
#   --scan                 Enable all engines (Maldet, Imunify, ClamAV)
#   --maldet               Enable Maldet/LMD
#   --imunify              Enable Imunify (AV or 360; auto-detected)
#   --clamscan             Enable ClamAV
#   --grep | --heuristic   Include heuristic PHP-grep (OFF by default)
#   --no-grep              Force-disable heuristic
#   --fast                 Scan only docroots (public_html + subdomain docroots)
#   --audit-only           Only run audits (no malware engines)
#   --verbose-audit        Show detailed lists in audits (world-writable, recent files, etc.)
#   --screen | --s         Run detached in GNU screen (default OFF)
#   -y | --yes             Assume “yes” to install prompts
#   --summary              Print a compact summary at end
#   -h | --help            Show help
#
# Output:
#   /secrun/log/<username>-YYYYMMDD-HHMMSS.txt
#
# Safety:
#   - Run as root. Uses nice/ionice. Skips noisy/extraneous dirs by default.

set -eo pipefail

# ---------- Styling ----------
RED="$(tput setaf 1 2>/dev/null || true)"
GRN="$(tput setaf 2 2>/dev/null || true)"
YEL="$(tput setaf 3 2>/dev/null || true)"
BLU="$(tput setaf 4 2>/dev/null || true)"
CYN="$(tput setaf 6 2>/dev/null || true)"
BOLD="$(tput bold 2>/dev/null || true)"
RST="$(tput sgr0 2>/dev/null || true)"
section(){ echo -e "\n${BOLD}${BLU}====================== $* ======================${RST}\n"; }
info(){ echo -e "${CYN}[INFO ]${RST} $*"; }
ok(){   echo -e "${GRN}[ OK  ]${RST} $*"; }
warn(){ echo -e "${YEL}[WARN ]${RST} $*"; }
fail(){ echo -e "${RED}[ERROR]${RST} $*" >&2; exit 1; }

# ---------- Globals ----------
SCRIPT_NAME="$(basename "$0")"
START_TS="$(date +%Y%m%d_%H%M%S)"
BASE_DIR="/secrun"
LOG_DIR="$BASE_DIR/log"
LOGFILE=${HSSH_JOB_LOG:-/dev/stdout}
INSIDE_SCREEN_FLAG="${INSIDE_SCREEN:-0}"

ASSUME_YES=0
RUN_IN_SCREEN=0
DO_AUDIT_ONLY=0
DO_SUMMARY=0
SCAN_FAST=0
REQ_SCAN_ANY=0
VERBOSE_AUDIT=0

USE_MALDET=0
USE_IMUNIFY=0
USE_CLAMAV=0
USE_GREP=0
FORCE_NO_GREP=0

USERNAME=""
HOMEDIR=""
ORIG_ARGS=( "$@" )

# Exclusions for audits/greps (keeps noise low)
EXCLUDES_REGEX='(^|/)(mail|logs|\.cpanel|etc|ssl|softaculous_backups|awstats|\.trash|\.cl\.selector|\.cpan|\.pki|\.cache|cache|node_modules|vendor|3rdparty|storage/logs)(/|$)'

cmd_exists(){ command -v "$1" >/dev/null 2>&1; }
need_root(){ [[ $EUID -eq 0 ]] || fail "Please run as root (sudo)."; }
detect_pkg_mgr(){ cmd_exists dnf && { echo dnf; return; }; cmd_exists yum && { echo yum; return; }; cmd_exists apt-get && { echo apt-get; return; }; cmd_exists zypper && { echo zypper; return; }; echo ""; }
prompt_yes_no(){ local p="${1:-Proceed?}"; [[ $ASSUME_YES -eq 1 ]] && { echo yes; return; }; read -r -p "$p [Y/n]: " a || true; a="${a:-Y}"; [[ "$a" =~ ^[Yy] ]] && echo yes || echo no; }
install_pkg(){ local pkg="$1" mgr; mgr="$(detect_pkg_mgr)"; [[ -n "$mgr" ]] || { warn "No supported package manager. Skip '$pkg'."; return 1; }
  info "Installing '$pkg' via $mgr..."; case "$mgr" in
    dnf|yum) $mgr -y install "$pkg" || return 1 ;;
    apt-get) apt-get update -y && apt-get install -y "$pkg" || return 1 ;;
    zypper)  zypper --non-interactive in "$pkg" || return 1 ;;
  esac; }

abs_path(){ if cmd_exists realpath; then realpath "$1"; else readlink -f "$1"; fi; }

print_help(){
cat <<'HLP'
Usage:
  sudo ./secrun.sh <cpanel_username> [flags]

Flags:
  --scan                 Enable all engines (Maldet, Imunify, ClamAV)
  --maldet               Enable Maldet/LMD
  --imunify              Enable Imunify (AV/360 auto-detected)
  --clamscan             Enable ClamAV
  --grep | --heuristic   Include heuristic PHP grep (OFF by default)
  --no-grep              Force-disable heuristic
  --fast                 Scan only docroots (public_html + subdomain docroots)
  --audit-only           Only audits (no scanners)
  --verbose-audit        Show detailed lists (otherwise counts only)
  --screen | --s         Run detached in GNU screen (default OFF)
  -y | --yes             Assume “yes” to prompts
  --summary              Print compact summary
  -h | --help            This help

Default scope: entire homedir (/home/<user>). Use --fast for docroots only.
HLP
}

parse_args(){
  [[ $# -gt 0 ]] || { print_help; exit 0; }
  case "$1" in -h|--help) print_help; exit 0 ;; esac
  USERNAME="$1"; shift || true
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --scan) REQ_SCAN_ANY=1; USE_MALDET=1; USE_IMUNIFY=1; USE_CLAMAV=1 ;;
      --maldet) USE_MALDET=1; REQ_SCAN_ANY=1 ;;
      --imunify) USE_IMUNIFY=1; REQ_SCAN_ANY=1 ;;
      --clamscan) USE_CLAMAV=1; REQ_SCAN_ANY=1 ;;
      --grep|--heuristic) USE_GREP=1 ;;
      --no-grep) FORCE_NO_GREP=1 ;;
      --fast) SCAN_FAST=1 ;;
      --audit-only) DO_AUDIT_ONLY=1 ;;
      --verbose-audit) VERBOSE_AUDIT=1 ;;
      --screen|--s) RUN_IN_SCREEN=1 ;;
      -y|--yes) ASSUME_YES=1 ;;
      --summary) DO_SUMMARY=1 ;;
      -h|--help) print_help; exit 0 ;;
      *) fail "Unknown argument: $1" ;;
    esac
    shift
  done
  # Defaults: if no scanner explicitly chosen and not audit-only, enable all (except grep)
  if [[ $REQ_SCAN_ANY -eq 0 && $DO_AUDIT_ONLY -eq 0 ]]; then USE_MALDET=1; USE_IMUNIFY=1; USE_CLAMAV=1; fi
  [[ $FORCE_NO_GREP -eq 1 ]] && USE_GREP=0
}

maybe_run_in_screen(){
  [[ $RUN_IN_SCREEN -eq 1 ]] || return 0
  [[ "$INSIDE_SCREEN_FLAG" = "1" || -n "${STY:-}" ]] && return 0
  if ! cmd_exists screen; then
    warn "'screen' not found."
    if [[ "$(prompt_yes_no "Install 'screen'?")" == "yes" ]]; then install_pkg screen || warn "Couldn't install 'screen'."; else warn "Running in current terminal."; return 0; fi
  fi
  local script_path sess; script_path="$(abs_path "$0")"; sess="secrun-${USERNAME}-${START_TS}"
  mkdir -p "$LOG_DIR"; : >"$LOGFILE" || true
  info "Starting detached screen session: ${BOLD}$sess${RST}"
  screen -dmS "$sess" bash -lc "INSIDE_SCREEN=1 \"$script_path\" ${ORIG_ARGS[*]@Q} 2>&1 | tee -a \"$LOGFILE\""
  ok "Attach with: screen -r $sess"
  exit 0
}

prepare_logging(){
  mkdir -p "$LOG_DIR"; LOGFILE="${HSSH_JOB_LOG:-$LOG_DIR/${USERNAME}-${START_TS}.txt}"
  [[ -z "${HSSH_JOB_ID:-}" ]] && exec > >(tee -a "$LOGFILE") 2>&1
  section "secrun.sh — Session started"
  echo "User          : $USERNAME"
  echo "Started       : $(date -Is)"
  echo "Log file      : $LOGFILE"
  echo "Host          : $(hostname -f 2>/dev/null || hostname)"
  echo "Kernel        : $(uname -r)"
  echo "OS            : $(cat /etc/*release | head -n1 || true)"
  [[ -x /usr/local/cpanel/cpanel ]] && echo "cPanel        : $(/usr/local/cpanel/cpanel -V 2>/dev/null || echo unknown)"
  cmd_exists cloudlinux-version && echo "CloudLinux    : $(cloudlinux-version 2>/dev/null || true)"
  echo
}

# ---------- cPanel Helpers ----------
get_user_home(){
  if [[ -x /usr/local/cpanel/bin/whmapi1 ]]; then
    local h; h="$(/usr/local/cpanel/bin/whmapi1 accountsummary user="$USERNAME" 2>/dev/null | awk -F': ' '/^\s*homedir:/ {print $2; exit}')"
    [[ -n "${h:-}" && -d "$h" ]] && { HOMEDIR="$h"; return; }
  fi
  if [[ -f "/var/cpanel/users/$USERNAME" ]]; then
    local h; h="$(awk -F= '/^HOMEDIR=/{print $2}' "/var/cpanel/users/$USERNAME" 2>/dev/null)"
    [[ -n "${h:-}" && -d "$h" ]] && { HOMEDIR="$h"; return; }
  fi
  local h; h="$(getent passwd "$USERNAME" | awk -F: '{print $6}')"
  [[ -n "${h:-}" && -d "$h" ]] && { HOMEDIR="$h"; return; }
  fail "Could not determine homedir for '$USERNAME'."
}

collect_docroots(){
  DOCROOTS=()
  [[ -d "$HOMEDIR/public_html" ]] && DOCROOTS+=("$HOMEDIR/public_html")
  if [[ -f /etc/userdatadomains ]]; then
    while IFS= read -r line; do
      [[ "$line" == *" user=$USERNAME "* ]] || continue
      local dr; dr="$(sed -n 's/.*documentroot=\([^ ]*\).*/\1/p' <<< "$line")"
      [[ -n "$dr" && -d "$dr" ]] && DOCROOTS+=("$dr")
    done < /etc/userdatadomains
  fi
  ((${#DOCROOTS[@]})) && mapfile -t DOCROOTS < <(printf "%s\n" "${DOCROOTS[@]}" | awk '!seen[$0]++')
}

target_paths(){
  if [[ $SCAN_FAST -eq 1 && ${#DOCROOTS[@]} -gt 0 ]]; then
    printf "%s\n" "${DOCROOTS[@]}"
  else
    echo "$HOMEDIR"
  fi
}

# ---------- Audits (quiet by default) ----------
audit_system(){
  section "System & Account Overview"
  echo "Username      : $USERNAME"
  echo "Home Directory: $HOMEDIR"
  echo "UID/GID       : $(id "$USERNAME" 2>/dev/null || true)"
  echo "Disk Usage    : $(du -sh "$HOMEDIR" 2>/dev/null | awk '{print $1}')"
  echo

  section "Cron Jobs (user crontab)"
  if crontab -l -u "$USERNAME" >/dev/null 2>&1; then
    crontab -l -u "$USERNAME"
  else
    echo "(no user crontab found)"
  fi

  section "Web Docroots"
  ((${#DOCROOTS[@]})) && printf "%s\n" "${DOCROOTS[@]}" || echo "(no docroots found; scanning homedir directly)"

  section "World-writable Directories under $HOMEDIR"
  if [[ $VERBOSE_AUDIT -eq 1 ]]; then
    nice -n 10 ionice -c2 -n7 find "$HOMEDIR" -xdev -type d -perm -0002 2>/dev/null | grep -Ev "$EXCLUDES_REGEX" || echo "(none)"
  else
    cnt=$(nice -n 10 ionice -c2 -n7 find "$HOMEDIR" -xdev -type d -perm -0002 2>/dev/null | grep -Ev "$EXCLUDES_REGEX" | wc -l || true)
    echo "Count: $cnt"
  fi

  section "World-writable Files under $HOMEDIR"
  if [[ $VERBOSE_AUDIT -eq 1 ]]; then
    nice -n 10 ionice -c2 -n7 find "$HOMEDIR" -xdev -type f -perm -0002 2>/dev/null | grep -Ev "$EXCLUDES_REGEX" || echo "(none)"
  else
    cnt=$(nice -n 10 ionice -c2 -n7 find "$HOMEDIR" -xdev -type f -perm -0002 2>/dev/null | grep -Ev "$EXCLUDES_REGEX" | wc -l || true)
    echo "Count: $cnt"
  fi

  section "Recently Modified Files (last 48h) in public_html"
  if [[ -d "$HOMEDIR/public_html" ]]; then
    if [[ $VERBOSE_AUDIT -eq 1 ]]; then
      nice -n 10 ionice -c2 -n7 find "$HOMEDIR/public_html" -type f -mtime -2 -printf "%TY-%Tm-%Td %TH:%TM  %p\n" 2>/dev/null | sort -r | head -n 200 || true
    else
      cnt=$(nice -n 10 ionice -c2 -n7 find "$HOMEDIR/public_html" -type f -mtime -2 2>/dev/null | wc -l || true)
      echo "Count (<=48h): $cnt (top file shown if any)"
      nice -n 10 ionice -c2 -n7 find "$HOMEDIR/public_html" -type f -mtime -2 -printf "%TY-%Tm-%Td %TH:%TM  %p\n" 2>/dev/null | sort -r | head -n 1 || true
    fi
  else
    echo "(no public_html)"
  fi

  if [[ $USE_GREP -eq 1 ]]; then
    section "Heuristic PHP scan (quiet mode)"
    # Print only counts by default; list only when --verbose-audit
    local total=0
    while IFS= read -r p; do
      if [[ $VERBOSE_AUDIT -eq 1 ]]; then
        echo "--- $p ---"
        nice -n 10 ionice -c2 -n7 grep -RIl --exclude-dir="{mail,logs,etc,ssl,.cpanel,.trash,vendor,3rdparty,node_modules,storage/logs}" \
          --include='*.php' -E '\b(base64_decode\(|gzinflate\(|str_rot13\(|shell_exec\(|system\(|passthru\(|popen\(|proc_open\()' \
          "$p" 2>/dev/null | head -n 500 || true
      else
        c=$(nice -n 10 ionice -c2 -n7 grep -RIl --exclude-dir="{mail,logs,etc,ssl,.cpanel,.trash,vendor,3rdparty,node_modules,storage/logs}" \
          --include='*.php' -E '\b(base64_decode\(|gzinflate\(|str_rot13\(|shell_exec\(|system\(|passthru\(|popen\(|proc_open\()' \
          "$p" 2>/dev/null | wc -l || true)
        total=$(( total + c ))
      fi
    done < <(target_paths)
    [[ $VERBOSE_AUDIT -eq 1 ]] || echo "Heuristic matches (count only): $total"
  fi
}

# ---------- Scanner detection ----------
detect_scanners(){
  MALDET_BIN=""; IMUNIFY_BIN=""; CLAMSCAN_BIN=""
  cmd_exists maldet && MALDET_BIN="$(command -v maldet)"
  if cmd_exists imunify-antivirus; then IMUNIFY_BIN="$(command -v imunify-antivirus)"
  elif cmd_exists imunify360-agent; then IMUNIFY_BIN="$(command -v imunify360-agent)"
  fi
  cmd_exists clamscan && CLAMSCAN_BIN="$(command -v clamscan)"

  section "Available Scanners"
  echo "Maldet (LMD)  : ${MALDET_BIN:-not found}"
  echo "Imunify*      : ${IMUNIFY_BIN:-not found}"
  echo "ClamAV        : ${CLAMSCAN_BIN:-not found}"
}

maybe_offer_installs(){
  if [[ $USE_MALDET -eq 1 && -z "${MALDET_BIN:-}" ]]; then
    warn "Maldet (LMD) not found."
    if [[ "$(prompt_yes_no "Install 'maldet' from repos if available?")" == "yes" ]]; then
      (install_pkg maldet || install_pkg maldetect) && MALDET_BIN="$(command -v maldet || true)" || warn "Manual install: https://www.rfxn.com/projects/linux-malware-detect/"
    fi
  fi
  if [[ $USE_CLAMAV -eq 1 && -z "${CLAMSCAN_BIN:-}" ]]; then
    warn "ClamAV not found."
    if [[ "$(prompt_yes_no "Install 'clamav'?")" == "yes" ]]; then
      (install_pkg clamav || install_pkg clamd || install_pkg clamav-scanner) && CLAMSCAN_BIN="$(command -v clamscan || true)" || warn "ClamAV install failed."
    fi
  fi
  if [[ $USE_IMUNIFY -eq 1 && -z "${IMUNIFY_BIN:-}" ]]; then
    warn "Imunify (AV/360) not found. For ImunifyAV (free):"
    echo "  wget https://repo.imunify360.cloudlinux.com/defence360/installers/av.sh -O av.sh && bash av.sh"
  fi
}

# ---------- Scanners ----------
run_maldet(){
  [[ $USE_MALDET -eq 1 && -n "${MALDET_BIN:-}" ]] || return 0
  section "Maldet Scan"
  nice -n 10 ionice -c2 -n7 "$MALDET_BIN" -u || true
  while IFS= read -r p; do
    echo "Scanning (Maldet): $p"
    nice -n 10 ionice -c2 -n7 "$MALDET_BIN" -a "$p" || true
  done < <(target_paths)
  echo
  "$MALDET_BIN" -e 2>/dev/null || true
}

# ImunifyAV polling helper
imunify_av_poll_status_user(){
  local user="$1" sleep_s=20 max_wait=86400 waited=0
  echo "Polling ImunifyAV status for user '$user'..."
  while :; do
    # Try JSON if available for cleaner parsing
    if "$IMUNIFY_BIN" malware on-demand status --user "$user" --json >/tmp/imav_status.json 2>/dev/null; then
      jq . </tmp/imav_status.json >/dev/null 2>&1 || true
      local st; st="$(jq -r '.status // empty' </tmp/imav_status.json 2>/dev/null || true)"
      local prog; prog="$(jq -r '.progress // empty' </tmp/imav_status.json 2>/dev/null || true)"
      echo "Status: ${st:-unknown}  Progress: ${prog:-n/a}"
      [[ "${st:-}" =~ ^(completed|idle)$ ]] && break
    else
      # Text fallback
      "$IMUNIFY_BIN" malware on-demand status --user "$user" 2>/dev/null | sed 's/^/  /'
      # Try to detect completion heuristically
      if "$IMUNIFY_BIN" malware on-demand status --user "$user" 2>/dev/null | grep -qiE 'completed|no active tasks|idle'; then
        break
      fi
    fi
    sleep "$sleep_s"
    waited=$(( waited + sleep_s ))
    [[ $waited -ge $max_wait ]] && { warn "ImunifyAV polling exceeded max wait; continuing."; break; }
  done
}

imunify_av_scan(){
  local used=0
  section "ImunifyAV (queue/start/status)"
  # Queue all target paths, then start once
  local queued_any=0
  while IFS= read -r p; do
    echo "Queue path: $p"
    if "$IMUNIFY_BIN" malware on-demand queue "$p" 2>/dev/null; then
      queued_any=1
    else
      warn "Queue failed for: $p"
    fi
  done < <(target_paths)
  if [[ $queued_any -eq 1 ]]; then
    echo "Starting queued scan..."
    "$IMUNIFY_BIN" malware on-demand start 2>/dev/null || warn "Start failed (maybe already running)."
    imunify_av_poll_status_user "$USERNAME"
    echo "Malicious list (user):"
    "$IMUNIFY_BIN" malware malicious list --user "$USERNAME" 2>/dev/null || true
    used=1
  else
    warn "Nothing queued for ImunifyAV."
  fi
  return $used
}

imunify_360_scan(){
  local used=0
  section "Imunify360 On-Demand Scan"
  # Try by user; if that fails, scan per path
  if "$IMUNIFY_BIN" malware on-demand scan --user "$USERNAME" 2>/dev/null; then
    used=1
  else
    while IFS= read -r p; do
      "$IMUNIFY_BIN" malware on-demand scan --path "$p" 2>/dev/null || true
      used=1
    done < <(target_paths)
  fi
  echo "Malicious list (user):"
  "$IMUNIFY_BIN" malware malicious list --user "$USERNAME" 2>/dev/null || true
  return $used
}

run_imunify(){
  [[ $USE_IMUNIFY -eq 1 && -n "${IMUNIFY_BIN:-}" ]] || return 0
  local base; base="$(basename "$IMUNIFY_BIN")"
  if [[ "$base" == "imunify-antivirus" ]]; then
    imunify_av_scan || warn "ImunifyAV run ended with warnings."
  else
    imunify_360_scan || warn "Imunify360 run ended with warnings."
  fi
}

run_clamav(){
  [[ $USE_CLAMAV -eq 1 && -n "${CLAMSCAN_BIN:-}" ]] || return 0
  section "ClamAV Scan"
  if cmd_exists freshclam; then
    info "Updating ClamAV signatures..."
    freshclam || warn "freshclam failed or clamd manages DB; continuing."
  fi
  local excl; excl="--exclude-dir='^$HOMEDIR/(mail|logs|etc|ssl|\.cpanel|\.trash|node_modules|vendor|3rdparty|storage/logs)(/|$)'"
  while IFS= read -r p; do
    echo "Scanning (ClamAV): $p"
    # shellcheck disable=SC2086
    nice -n 10 ionice -c2 -n7 "$CLAMSCAN_BIN" -ri "$p" --max-filesize=200M --max-scansize=1500M $excl || true
  done < <(target_paths)
}

# ---------- Summary ----------
print_summary(){
  section "Summary"
  echo "User          : $USERNAME"
  echo "Home          : $HOMEDIR"
  echo "Scope         : $([[ $SCAN_FAST -eq 1 ]] && echo 'docroots only' || echo 'entire homedir')"
  echo "Docroots      :"
  ((${#DOCROOTS[@]})) && printf "  - %s\n" "${DOCROOTS[@]}" || echo "  (none detected)"
  echo
  echo "Engines executed:"
  printf "  MALDET : %s\n" "$([[ $USE_MALDET -eq 1 && -n "${MALDET_BIN:-}" ]] && echo yes || echo no)"
  printf "  IMUNIFY: %s (%s)\n" "$([[ $USE_IMUNIFY -eq 1 && -n "${IMUNIFY_BIN:-}" ]] && echo yes || echo no)" "${IMUNIFY_BIN:-n/a}"
  printf "  CLAMAV : %s\n" "$([[ $USE_CLAMAV -eq 1 && -n "${CLAMSCAN_BIN:-}" ]] && echo yes || echo no)"
  printf "  GREP   : %s\n" "$([[ $USE_GREP -eq 1 ]] && echo yes || echo no)"
  echo
  echo "Report: $LOGFILE"
  echo "Finished: $(date -Is)"
}

# ---------- Main ----------
main(){
  need_root
  parse_args "${ORIG_ARGS[@]}"

  mkdir -p "$LOG_DIR"; LOGFILE="${HSSH_JOB_LOG:-$LOG_DIR/${USERNAME}-${START_TS}.txt}"
  maybe_run_in_screen
  prepare_logging

  get_user_home
  collect_docroots

  audit_system

  # Detect & optionally install tools
  detect_scanners
  maybe_offer_installs
  detect_scanners

  if [[ $DO_AUDIT_ONLY -eq 1 ]]; then
    info "Audit-only requested. Skipping scanners."
  else
    run_imunify
    run_maldet
    run_clamav
  fi

  if [[ $DO_SUMMARY -eq 1 ]]; then print_summary; else section "Completed"; echo "Full report saved at: $LOGFILE"; fi
}

main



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