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
# ============================================================
#  RESOURCE ABUSE DETECTOR
#  For: cPanel / WHM / CloudLinux / LiteSpeed servers
#  Usage: bash abuse_detector.sh [--html]
#  Output: Terminal + optional HTML report
# ============================================================

VERSION="1.0"
REPORT_DATE=$(date '+%Y-%m-%d %H:%M:%S')
HOSTNAME=$(hostname)
HTML_MODE=0
HTML_FILE="/root/abuse_report_$(date +%Y%m%d_%H%M%S).html"
THRESHOLD_CPU=20          # % CPU per process to flag
THRESHOLD_LSPHP=8         # lsphp workers per account to flag
THRESHOLD_MYSQL_TIME=10   # seconds for slow query to flag
THRESHOLD_MYSQL_CONN=10   # connections per DB user to flag
THRESHOLD_MAIL=500        # queued emails per sender to flag
THRESHOLD_LOAD=20         # load average to trigger warnings

# ── Colours ──────────────────────────────────────────────────
RED='\033[0;31m'; YELLOW='\033[1;33m'; GREEN='\033[0;32m'
CYAN='\033[0;36m'; BOLD='\033[1m'; RESET='\033[0m'

# ── Argument parsing ─────────────────────────────────────────
for arg in "$@"; do
  case $arg in
    --html) HTML_MODE=1 ;;
  esac
done

# ── Helpers ──────────────────────────────────────────────────
section()  { echo -e "\n${BOLD}${CYAN}══════════════════════════════════════════${RESET}"; \
             echo -e "${BOLD}${CYAN}  $1${RESET}"; \
             echo -e "${BOLD}${CYAN}══════════════════════════════════════════${RESET}"; }
warn()     { echo -e "  ${YELLOW}⚠  $1${RESET}"; }
alert()    { echo -e "  ${RED}🚨 $1${RESET}"; }
good()     { echo -e "  ${GREEN}✓  $1${RESET}"; }
info()     { echo -e "  $1"; }
divider()  { echo -e "  ${CYAN}──────────────────────────────────────────${RESET}"; }

# ── HTML helpers ─────────────────────────────────────────────
html_init() {
  cat > "$HTML_FILE" << 'HTMLHEAD'
<!DOCTYPE html><html><head><meta charset="utf-8">
<title>Abuse Report</title>
<style>
  body{font-family:monospace;background:#0d1117;color:#c9d1d9;margin:0;padding:20px}
  h1{color:#58a6ff;border-bottom:1px solid #30363d;padding-bottom:10px}
  h2{color:#79c0ff;margin-top:30px;border-left:4px solid #388bfd;padding-left:10px}
  h3{color:#d2a8ff}
  .alert{color:#f85149;font-weight:bold}
  .warn{color:#e3b341}
  .good{color:#56d364}
  .info{color:#8b949e}
  table{border-collapse:collapse;width:100%;margin:10px 0}
  th{background:#161b22;color:#58a6ff;padding:8px 12px;text-align:left;border:1px solid #30363d}
  td{padding:6px 12px;border:1px solid #21262d}
  tr:nth-child(even){background:#161b22}
  tr:hover{background:#1c2128}
  .badge-red{background:#3d1e1e;color:#f85149;padding:2px 8px;border-radius:4px;font-size:12px}
  .badge-yellow{background:#2d2a1e;color:#e3b341;padding:2px 8px;border-radius:4px;font-size:12px}
  .badge-green{background:#1a2e1a;color:#56d364;padding:2px 8px;border-radius:4px;font-size:12px}
  .meta{color:#8b949e;font-size:13px;margin-bottom:20px}
  pre{background:#161b22;padding:12px;border-radius:6px;overflow-x:auto;font-size:13px;border:1px solid #30363d}
  .section{background:#161b22;border:1px solid #30363d;border-radius:8px;padding:15px;margin:20px 0}
</style></head><body>
HTMLHEAD
  echo "<h1>🚨 Resource Abuse Report — $HOSTNAME</h1>" >> "$HTML_FILE"
  echo "<div class='meta'>Generated: $REPORT_DATE &nbsp;|&nbsp; Version $VERSION</div>" >> "$HTML_FILE"
}

html_close() {
  echo "</body></html>" >> "$HTML_FILE"
}

# ── Arrays to collect abusers ────────────────────────────────
declare -A ABUSER_SCORE   # account → abuse score
declare -A ABUSER_REASONS # account → reasons

add_abuser() {
  local acct="$1" reason="$2" score="$3"
  ABUSER_SCORE[$acct]=$(( ${ABUSER_SCORE[$acct]:-0} + score ))
  ABUSER_REASONS[$acct]+="  • $reason\n"
}

# ════════════════════════════════════════════════════════════
#  START
# ════════════════════════════════════════════════════════════
clear
echo -e "${BOLD}${CYAN}"
echo "  ╔══════════════════════════════════════════╗"
echo "  ║      RESOURCE ABUSE DETECTOR v$VERSION       ║"
echo "  ║   cPanel / WHM / CloudLinux / LiteSpeed  ║"
echo "  ╚══════════════════════════════════════════╝"
echo -e "${RESET}"
echo -e "  Host : ${BOLD}$HOSTNAME${RESET}"
echo -e "  Date : $REPORT_DATE"
echo -e "  Mode : $([ $HTML_MODE -eq 1 ] && echo 'Terminal + HTML report' || echo 'Terminal only')"

[ $HTML_MODE -eq 1 ] && html_init

# ════════════════════════════════════════════════════════════
#  SECTION 1 — SERVER OVERVIEW
# ════════════════════════════════════════════════════════════
section "1. SERVER OVERVIEW"

LOAD1=$(uptime | awk -F'load average:' '{print $2}' | awk -F',' '{print $1}' | tr -d ' ')
LOAD5=$(uptime | awk -F'load average:' '{print $2}' | awk -F',' '{print $2}' | tr -d ' ')
LOAD15=$(uptime | awk -F'load average:' '{print $2}' | awk -F',' '{print $3}' | tr -d ' ')
CORES=$(nproc)
MEM_TOTAL=$(free -g | awk '/^Mem:/{print $2}')
MEM_USED=$(free -g | awk '/^Mem:/{print $3}')
MEM_FREE=$(free -g | awk '/^Mem:/{print $7}')
SWAP_USED=$(free -m | awk '/^Swap:/{print $3}')
LSPHP_TOTAL=$(ps aux | grep lsphp | grep -v grep | wc -l)
UPTIME_STR=$(uptime -p 2>/dev/null || uptime)

info "Hostname   : $HOSTNAME"
info "Uptime     : $UPTIME_STR"
info "CPU Cores  : $CORES"
info "RAM        : ${MEM_USED}GB used / ${MEM_TOTAL}GB total / ${MEM_FREE}GB available"
info "Swap Used  : ${SWAP_USED}MB"
info "lsphp procs: $LSPHP_TOTAL active"

LOAD_INT=${LOAD1%.*}
if [ "${LOAD_INT:-0}" -gt "$THRESHOLD_LOAD" ]; then
  alert "Load average ${LOAD1} / ${LOAD5} / ${LOAD15} — CRITICAL (${CORES} cores)"
else
  good "Load average ${LOAD1} / ${LOAD5} / ${LOAD15} — OK (${CORES} cores)"
fi

if [ $HTML_MODE -eq 1 ]; then
  cat >> "$HTML_FILE" << HTMLSEC
<div class='section'>
<h2>1. Server Overview</h2>
<table>
<tr><th>Metric</th><th>Value</th><th>Status</th></tr>
<tr><td>Load Average (1/5/15)</td><td>${LOAD1} / ${LOAD5} / ${LOAD15}</td>
    <td>$([ "${LOAD_INT:-0}" -gt "$THRESHOLD_LOAD" ] && echo "<span class='badge-red'>CRITICAL</span>" || echo "<span class='badge-green'>OK</span>")</td></tr>
<tr><td>CPU Cores</td><td>$CORES</td><td>—</td></tr>
<tr><td>RAM Used / Total</td><td>${MEM_USED}GB / ${MEM_TOTAL}GB</td><td>—</td></tr>
<tr><td>Swap Used</td><td>${SWAP_USED}MB</td><td>$([ "$SWAP_USED" -gt 2048 ] && echo "<span class='badge-yellow'>HIGH</span>" || echo "<span class='badge-green'>OK</span>")</td></tr>
<tr><td>Active lsphp processes</td><td>$LSPHP_TOTAL</td><td>—</td></tr>
</table></div>
HTMLSEC
fi

# ════════════════════════════════════════════════════════════
#  SECTION 2 — CPU ABUSERS (lsphp)
# ════════════════════════════════════════════════════════════
section "2. CPU ABUSERS — lsphp processes"

echo -e "  ${BOLD}Threshold: >${THRESHOLD_CPU}% CPU per process  |  >${THRESHOLD_LSPHP} workers per account${RESET}\n"

# Per-account lsphp count
declare -A LSPHP_COUNT
declare -A LSPHP_CPU
declare -A LSPHP_MEM
declare -A LSPHP_SCRIPTS

while IFS= read -r line; do
  user=$(echo "$line" | awk '{print $1}')
  cpu=$(echo "$line" | awk '{print $3}')
  mem=$(echo "$line" | awk '{print $6}')
  cmd=$(echo "$line" | awk '{print $11}')
  script=$(echo "$cmd" | grep -oP '(?<=lsphp:).*' | head -1)

  LSPHP_COUNT[$user]=$(( ${LSPHP_COUNT[$user]:-0} + 1 ))
  LSPHP_CPU[$user]=$(echo "${LSPHP_CPU[$user]:-0} + $cpu" | bc 2>/dev/null || echo "0")
  LSPHP_MEM[$user]=$(( ${LSPHP_MEM[$user]:-0} + mem ))
  [ -n "$script" ] && LSPHP_SCRIPTS[$user]+="$script "
done < <(ps aux | grep lsphp | grep -v grep)

if [ $HTML_MODE -eq 1 ]; then
  echo "<div class='section'><h2>2. CPU Abusers — lsphp</h2><table>" >> "$HTML_FILE"
  echo "<tr><th>Account</th><th>Workers</th><th>Total CPU%</th><th>RSS (MB)</th><th>Status</th><th>Scripts</th></tr>" >> "$HTML_FILE"
fi

FOUND_CPU=0
for user in $(for u in "${!LSPHP_COUNT[@]}"; do echo "${LSPHP_COUNT[$u]} $u"; done | sort -rn | awk '{print $2}'); do
  count=${LSPHP_COUNT[$user]}
  cpu=${LSPHP_CPU[$user]:-0}
  mem_kb=${LSPHP_MEM[$user]:-0}
  mem_mb=$(( mem_kb / 1024 ))
  scripts="${LSPHP_SCRIPTS[$user]:-unknown}"
  cpu_int=${cpu%.*}

  if [ "$count" -ge "$THRESHOLD_LSPHP" ] || [ "${cpu_int:-0}" -ge "$THRESHOLD_CPU" ]; then
    FOUND_CPU=1
    if [ "$count" -ge 15 ] || [ "${cpu_int:-0}" -ge 50 ]; then
      alert "Account: ${BOLD}$user${RESET}  |  Workers: $count  |  CPU: ${cpu}%  |  RAM: ${mem_mb}MB"
      add_abuser "$user" "HIGH CPU: $count lsphp workers, ${cpu}% total CPU, ${mem_mb}MB RAM" 3
    else
      warn "Account: ${BOLD}$user${RESET}  |  Workers: $count  |  CPU: ${cpu}%  |  RAM: ${mem_mb}MB"
      add_abuser "$user" "Elevated CPU: $count lsphp workers, ${cpu}% total CPU" 1
    fi
    info "    Scripts: $(echo $scripts | tr ' ' '\n' | sort -u | head -5 | tr '\n' ' ')"
    divider

    if [ $HTML_MODE -eq 1 ]; then
      badge=$([ "$count" -ge 15 ] && echo "badge-red" || echo "badge-yellow")
      echo "<tr><td><b>$user</b></td><td>$count</td><td>${cpu}%</td><td>${mem_mb}</td>" >> "$HTML_FILE"
      echo "<td><span class='$badge'>$([ "$count" -ge 15 ] && echo 'CRITICAL' || echo 'WARN')</span></td>" >> "$HTML_FILE"
      echo "<td><small>$(echo $scripts | tr ' ' '\n' | sort -u | head -3 | tr '\n' '<br>')</small></td></tr>" >> "$HTML_FILE"
    fi
  fi
done
[ $FOUND_CPU -eq 0 ] && good "No CPU abusers found above threshold"
[ $HTML_MODE -eq 1 ] && echo "</table></div>" >> "$HTML_FILE"

# ════════════════════════════════════════════════════════════
#  SECTION 3 — wp-cron ABUSERS
# ════════════════════════════════════════════════════════════
section "3. wp-cron ABUSERS"

echo -e "  ${BOLD}Detecting external wp-cron triggers...${RESET}\n"

WPCRON_ABUSERS=$(ps aux | grep "wp-cron.php" | grep -v grep)
WPCRON_COUNT=$(echo "$WPCRON_ABUSERS" | grep -c "wp-cron" || echo 0)

if [ $HTML_MODE -eq 1 ]; then
  echo "<div class='section'><h2>3. wp-cron Abusers</h2>" >> "$HTML_FILE"
fi

if [ "$WPCRON_COUNT" -gt 0 ]; then
  alert "$WPCRON_COUNT wp-cron processes running right now"
  echo "$WPCRON_ABUSERS" | while read -r line; do
    user=$(echo "$line" | awk '{print $1}')
    cpu=$(echo "$line" | awk '{print $3}')
    pid=$(echo "$line" | awk '{print $2}')
    warn "  PID $pid | User: $user | CPU: $cpu%"
    add_abuser "$user" "wp-cron.php running externally (PID $pid, ${cpu}% CPU)" 2

    # Check access log for who is triggering it
    if [ -f "/home/$user/access-logs/"* ] 2>/dev/null; then
      TRIGGER_IPS=$(tail -500 /home/$user/access-logs/* 2>/dev/null | grep "wp-cron" | awk '{print $1}' | sort | uniq -c | sort -rn | head -5)
      [ -n "$TRIGGER_IPS" ] && info "    Triggering IPs:\n$TRIGGER_IPS"
    fi
  done

  if [ $HTML_MODE -eq 1 ]; then
    echo "<table><tr><th>Account</th><th>PID</th><th>CPU%</th><th>Action</th></tr>" >> "$HTML_FILE"
    echo "$WPCRON_ABUSERS" | while read -r line; do
      user=$(echo "$line" | awk '{print $1}')
      cpu=$(echo "$line" | awk '{print $3}')
      pid=$(echo "$line" | awk '{print $2}')
      echo "<tr><td>$user</td><td>$pid</td><td>$cpu%</td>" >> "$HTML_FILE"
      echo "<td><span class='badge-red'>kill -9 $pid</span></td></tr>" >> "$HTML_FILE"
    done
    echo "</table>" >> "$HTML_FILE"
  fi
else
  good "No wp-cron abuse detected"
fi
[ $HTML_MODE -eq 1 ] && echo "</div>" >> "$HTML_FILE"

# ════════════════════════════════════════════════════════════
#  SECTION 4 — xmlrpc.php ATTACKERS
# ════════════════════════════════════════════════════════════
section "4. xmlrpc.php ATTACK DETECTION"

if [ $HTML_MODE -eq 1 ]; then
  echo "<div class='section'><h2>4. xmlrpc.php Attacks</h2>" >> "$HTML_FILE"
fi

XMLRPC_FOUND=0
for logfile in /home/*/access-logs/*; do
  [ -f "$logfile" ] || continue
  user=$(echo "$logfile" | cut -d'/' -f3)
  COUNT=$(tail -5000 "$logfile" 2>/dev/null | grep -c "xmlrpc.php" 2>/dev/null)
  COUNT=${COUNT:-0}
  COUNT=$(echo "$COUNT" | tr -d '[:space:]')
  [[ "$COUNT" =~ ^[0-9]+$ ]] || COUNT=0
  if [ "$COUNT" -gt 50 ]; then
    XMLRPC_FOUND=1
    TOP_IPS=$(tail -5000 "$logfile" 2>/dev/null | grep "xmlrpc.php" | awk '{print $1}' | sort | uniq -c | sort -rn | head -5)
    STATUS=$(tail -5000 "$logfile" 2>/dev/null | grep "xmlrpc.php" | awk '{print $9}' | sort | uniq -c)
    alert "Account: $user — $COUNT xmlrpc.php hits in last 5000 requests"
    info "    Top IPs:\n$(echo "$TOP_IPS" | sed 's/^/      /')"
    info "    Response codes:\n$(echo "$STATUS" | sed 's/^/      /')"
    add_abuser "$user" "xmlrpc.php attack: $COUNT hits, top IPs: $(echo "$TOP_IPS" | head -1)" 2

    if [ $HTML_MODE -eq 1 ]; then
      echo "<h3>$user — $COUNT xmlrpc hits</h3><pre>Top IPs:\n$TOP_IPS\n\nStatus codes:\n$STATUS</pre>" >> "$HTML_FILE"
    fi
  fi
done
[ $XMLRPC_FOUND -eq 0 ] && good "No xmlrpc.php attacks detected in access logs"
[ $HTML_MODE -eq 1 ] && echo "</div>" >> "$HTML_FILE"

# ════════════════════════════════════════════════════════════
#  SECTION 5 — MYSQL ABUSERS
# ════════════════════════════════════════════════════════════
section "5. MYSQL / MARIADB ABUSERS"

if [ $HTML_MODE -eq 1 ]; then
  echo "<div class='section'><h2>5. MySQL Abusers</h2>" >> "$HTML_FILE"
fi

# Slow / long-running queries
echo -e "  ${BOLD}Long-running queries (>${THRESHOLD_MYSQL_TIME}s):${RESET}"
SLOW_QUERIES=$(mysql -e "
SELECT id, user, db, time, state, LEFT(info,120) AS query
FROM information_schema.processlist
WHERE command != 'Sleep' AND time > $THRESHOLD_MYSQL_TIME
ORDER BY time DESC;" 2>/dev/null)

if [ -n "$SLOW_QUERIES" ]; then
  alert "Slow queries found:"
  echo "$SLOW_QUERIES" | while IFS=$'\t' read -r id user db time state query; do
    [ "$id" = "id" ] && continue
    warn "  ID:$id | User:$user | DB:$db | Time:${time}s"
    info "  State: $state"
    info "  Query: $query"
    divider
    # Map DB user to cPanel account
    CPANEL_USER=$(echo "$user" | cut -d'_' -f1)
    add_abuser "$CPANEL_USER" "MySQL slow query running ${time}s: ${query:0:80}" 2
  done

  if [ $HTML_MODE -eq 1 ]; then
    echo "<h3>Long-running queries</h3><table><tr><th>ID</th><th>User</th><th>DB</th><th>Time(s)</th><th>Query</th></tr>" >> "$HTML_FILE"
    echo "$SLOW_QUERIES" | tail -n +2 | while IFS=$'\t' read -r id user db time state query; do
      echo "<tr><td>$id</td><td>$user</td><td>$db</td><td><span class='badge-red'>${time}s</span></td><td><small>$query</small></td></tr>" >> "$HTML_FILE"
    done
    echo "</table>" >> "$HTML_FILE"
  fi
else
  good "No slow queries above ${THRESHOLD_MYSQL_TIME}s"
fi

# Per-user connection count
echo -e "\n  ${BOLD}High connection counts (>${THRESHOLD_MYSQL_CONN} per user):${RESET}"
HIGH_CONN=$(mysql -e "
SELECT user, COUNT(*) AS connections,
  SUM(command='Sleep') AS sleeping,
  SUM(command!='Sleep') AS active
FROM information_schema.processlist
GROUP BY user
HAVING connections > $THRESHOLD_MYSQL_CONN
ORDER BY connections DESC;" 2>/dev/null)

if [ -n "$HIGH_CONN" ]; then
  warn "High connection users:"
  echo "$HIGH_CONN" | tail -n +2 | while IFS=$'\t' read -r user conns sleeping active; do
    warn "  $user — $conns connections ($active active, $sleeping sleeping)"
    CPANEL_USER=$(echo "$user" | cut -d'_' -f1)
    add_abuser "$CPANEL_USER" "MySQL high connections: $conns total ($active active)" 1
  done

  if [ $HTML_MODE -eq 1 ]; then
    echo "<h3>High connection users</h3><table><tr><th>DB User</th><th>Total</th><th>Active</th><th>Sleeping</th></tr>" >> "$HTML_FILE"
    echo "$HIGH_CONN" | tail -n +2 | while IFS=$'\t' read -r user conns sleeping active; do
      echo "<tr><td>$user</td><td><span class='badge-yellow'>$conns</span></td><td>$active</td><td>$sleeping</td></tr>" >> "$HTML_FILE"
    done
    echo "</table>" >> "$HTML_FILE"
  fi
else
  good "No high MySQL connection counts"
fi
[ $HTML_MODE -eq 1 ] && echo "</div>" >> "$HTML_FILE"

# ════════════════════════════════════════════════════════════
#  SECTION 6 — MAIL QUEUE ABUSERS
# ════════════════════════════════════════════════════════════
section "6. MAIL QUEUE ABUSERS"

QUEUE_SIZE=$(exim -bpc 2>/dev/null)
QUEUE_SIZE=${QUEUE_SIZE:-0}
QUEUE_SIZE=$(echo "$QUEUE_SIZE" | tr -d '[:space:]')
[[ "$QUEUE_SIZE" =~ ^[0-9]+$ ]] || QUEUE_SIZE=0
info "Total mail queue size: ${BOLD}$QUEUE_SIZE${RESET} messages"

if [ $HTML_MODE -eq 1 ]; then
  echo "<div class='section'><h2>6. Mail Queue Abusers</h2>" >> "$HTML_FILE"
  echo "<p>Total queue: <b>$QUEUE_SIZE</b> messages</p>" >> "$HTML_FILE"
fi

if [ "$QUEUE_SIZE" -gt 100 ]; then
  alert "Mail queue is $QUEUE_SIZE — investigating senders..."
  echo -e "\n  ${BOLD}Top senders in queue:${RESET}"
  TOP_SENDERS=$(exim -bp 2>/dev/null | exiqsumm 2>/dev/null | head -30)
  info "$TOP_SENDERS"

  # Find which script/account is generating mail
  echo -e "\n  ${BOLD}Scripts generating mail (from exim log):${RESET}"
  MAIL_SCRIPTS=$(grep "cwd=" /var/log/exim_mainlog 2>/dev/null | \
    awk -F'cwd=' '{print $2}' | awk '{print $1}' | \
    grep "/home/" | sort | uniq -c | sort -rn | head -15)
  if [ -n "$MAIL_SCRIPTS" ]; then
    echo "$MAIL_SCRIPTS" | while read -r count path; do
      user=$(echo "$path" | cut -d'/' -f3)
      if [ "$count" -gt "$THRESHOLD_MAIL" ]; then
        alert "  $count emails from: $user ($path)"
        add_abuser "$user" "Mail abuse: $count emails sent from $path" 3
      else
        warn "  $count emails from: $user ($path)"
      fi
    done
  fi

  # Check for bounce spam
  BOUNCES=$(grep "<=.*<>" /var/log/exim_mainlog 2>/dev/null | wc -l)
  [ "$BOUNCES" -gt 100 ] && alert "Backscatter detected: $BOUNCES bounce messages in log"

  if [ $HTML_MODE -eq 1 ]; then
    echo "<pre>$TOP_SENDERS</pre>" >> "$HTML_FILE"
    echo "<h3>Scripts generating mail</h3><pre>$MAIL_SCRIPTS</pre>" >> "$HTML_FILE"
  fi
else
  good "Mail queue size is normal ($QUEUE_SIZE)"
fi
[ $HTML_MODE -eq 1 ] && echo "</div>" >> "$HTML_FILE"

# ════════════════════════════════════════════════════════════
#  SECTION 7 — CLOUDLINUX LVE STATUS
# ════════════════════════════════════════════════════════════
section "7. CLOUDLINUX LVE STATUS"

if [ $HTML_MODE -eq 1 ]; then
  echo "<div class='section'><h2>7. CloudLinux LVE Status</h2>" >> "$HTML_FILE"
fi

# lvetop snapshot
echo -e "  ${BOLD}Current LVE top consumers:${RESET}\n"
if command -v lvetop &>/dev/null; then
  LVETOP=$(lvetop -n 1 2>/dev/null | head -30)
  info "$LVETOP"

  # Parse high EP (entry process) users from lvetop
  echo "$LVETOP" | tail -n +2 | while read -r id ep pno tno speed mem io iops; do
    ep=${ep:-0}; speed=${speed:-0}
    [[ "$ep" =~ ^[0-9]+$ ]] || ep=0
    speed_int=${speed//%/}
    [[ "$speed_int" =~ ^[0-9]+$ ]] || speed_int=0
    if [ "$ep" -ge 10 ] || [ "$speed_int" -ge 80 ]; then
      warn "High LVE usage — $id: EP=$ep SPEED=$speed MEM=${mem}MB"
      add_abuser "$id" "LVE high usage: $ep entry processes, ${speed} CPU speed" 2
    fi
  done

  [ $HTML_MODE -eq 1 ] && echo "<pre>$LVETOP</pre>" >> "$HTML_FILE"
else
  warn "lvetop not found — check CloudLinux installation"
  [ $HTML_MODE -eq 1 ] && echo "<p class='warn'>lvetop not available</p>" >> "$HTML_FILE"
fi

[ $HTML_MODE -eq 1 ] && echo "</div>" >> "$HTML_FILE"

# ════════════════════════════════════════════════════════════
#  SECTION 8 — STUCK / LONG-RUNNING PROCESSES
# ════════════════════════════════════════════════════════════
section "8. STUCK / LONG-RUNNING PROCESSES"

if [ $HTML_MODE -eq 1 ]; then
  echo "<div class='section'><h2>8. Stuck / Long-running Processes</h2><table>" >> "$HTML_FILE"
  echo "<tr><th>User</th><th>PID</th><th>CPU%</th><th>Runtime</th><th>Command</th></tr>" >> "$HTML_FILE"
fi

STUCK_FOUND=0
ps aux --sort=-%cpu | grep -v "^root\|^USER\|grep\|sshd\|systemd\|mariadbd\|lsws\|ai-bolit\|maldet" | \
awk '$10 ~ /[0-9]+:[0-9]+/ && $3>5' | \
while read -r user pid cpu mem vsz rss tty stat start time cmd; do
  mins=$(echo "$time" | awk -F: '{print $1*60+$2}' 2>/dev/null)
  mins=${mins:-0}
  [[ "$mins" =~ ^[0-9]+$ ]] || mins=0
  cpu_int=${cpu%.*}
  cpu_int=${cpu_int:-0}
  [[ "$cpu_int" =~ ^[0-9]+$ ]] || cpu_int=0
  if [ "$mins" -gt 10 ] && [ "$cpu_int" -gt 5 ]; then
    STUCK_FOUND=1
    alert "Long-running: ${BOLD}$user${RESET} | PID:$pid | CPU:$cpu% | Time:$time | $cmd"
    CPANEL_USER=$(echo "$user" | cut -d'_' -f1)
    add_abuser "$CPANEL_USER" "Stuck process PID=$pid running ${time}, ${cpu}% CPU: $cmd" 2

    [ $HTML_MODE -eq 1 ] && \
      echo "<tr><td>$user</td><td>$pid</td><td>$cpu%</td><td><span class='badge-yellow'>$time</span></td><td><small>$cmd</small></td></tr>" >> "$HTML_FILE"
  fi
done
[ $STUCK_FOUND -eq 0 ] && good "No stuck long-running processes found"
[ $HTML_MODE -eq 1 ] && echo "</table></div>" >> "$HTML_FILE"

# ════════════════════════════════════════════════════════════
#  SECTION 9 — MALWARE INDICATORS
# ════════════════════════════════════════════════════════════
section "9. MALWARE INDICATORS"

if [ $HTML_MODE -eq 1 ]; then
  echo "<div class='section'><h2>9. Malware Indicators</h2>" >> "$HTML_FILE"
fi

echo -e "  ${BOLD}Checking for suspicious PHP files (recently modified):${RESET}\n"
SUSPICIOUS=$(find /home/*/public_html -maxdepth 4 \
  \( -name "*.php" \) \
  -newer /etc/passwd \
  -not -path "*/wp-content/cache/*" \
  -not -path "*/wp-content/uploads/cache/*" \
  2>/dev/null | head -30)

if [ -n "$SUSPICIOUS" ]; then
  warn "Recently modified PHP files (potential malware/backdoors):"
  echo "$SUSPICIOUS" | while read -r file; do
    user=$(echo "$file" | cut -d'/' -f3)
    mtime=$(stat -c '%y' "$file" 2>/dev/null | cut -d'.' -f1)
    size=$(stat -c '%s' "$file" 2>/dev/null)
    warn "  $file  (modified: $mtime, size: ${size}b)"
    # Check for common backdoor patterns
    if grep -qiE "eval\(base64|shell_exec|passthru|system\(|assert\(\\\$|FilesMan|r57|c99|WSO" "$file" 2>/dev/null; then
      alert "  ^^^ LIKELY BACKDOOR — contains shell/eval pattern"
      add_abuser "$user" "MALWARE: Suspicious PHP file $file contains backdoor patterns" 5
    fi
  done

  if [ $HTML_MODE -eq 1 ]; then
    echo "<pre>$SUSPICIOUS</pre>" >> "$HTML_FILE"
  fi
else
  good "No recently modified suspicious PHP files found"
fi

# Check for unusual outbound connections
echo -e "\n  ${BOLD}Unusual outbound connections:${RESET}"
OUTBOUND=$(ss -tnp 2>/dev/null | grep ESTAB | grep -v ":22\|:80\|:443\|:3306\|:6379\|127.0.0" | head -20)
if [ -n "$OUTBOUND" ]; then
  warn "Unusual outbound connections detected:"
  info "$OUTBOUND"
  [ $HTML_MODE -eq 1 ] && echo "<h3>Unusual outbound connections</h3><pre>$OUTBOUND</pre>" >> "$HTML_FILE"
else
  good "No unusual outbound connections"
fi
[ $HTML_MODE -eq 1 ] && echo "</div>" >> "$HTML_FILE"

# ════════════════════════════════════════════════════════════
#  SECTION 10 — DISK I/O ABUSERS
# ════════════════════════════════════════════════════════════
section "10. DISK USAGE ABUSERS"

if [ $HTML_MODE -eq 1 ]; then
  echo "<div class='section'><h2>10. Disk Usage Abusers</h2>" >> "$HTML_FILE"
fi

echo -e "  ${BOLD}Top 10 accounts by disk usage:${RESET}\n"
DISK_TOP=$(du -sh /home/*/public_html 2>/dev/null | sort -rh | head -10)
info "$DISK_TOP"

# Flag accounts over 5GB
echo "$DISK_TOP" | while read -r size path; do
  user=$(echo "$path" | cut -d'/' -f3)
  # Flag if size ends in G or T (gigabytes or terabytes)
  if echo "$size" | grep -qE '^[0-9]+(\.[0-9]+)?[GT]$'; then
    size_num=$(echo "$size" | grep -oP '^[\d.]+')
    size_int=${size_num%.*}
    suffix=$(echo "$size" | grep -oP '[GT]$')
    if [ "$suffix" = "T" ] || [ "${size_int:-0}" -ge 5 ]; then
      warn "Large account: $user — $size"
    fi
  fi
done

# Check for accounts with huge access logs (sign of traffic abuse)
echo -e "\n  ${BOLD}Accounts with large access logs (traffic abuse indicator):${RESET}\n"
find /home/*/access-logs -type f -size +100M 2>/dev/null | while read -r logfile; do
  user=$(echo "$logfile" | cut -d'/' -f3)
  size=$(du -sh "$logfile" 2>/dev/null | awk '{print $1}')
  warn "Large access log: $user — $size — $logfile"
  add_abuser "$user" "Large access log ($size) indicates high traffic or bot abuse" 1
done

[ $HTML_MODE -eq 1 ] && echo "<pre>$DISK_TOP</pre></div>" >> "$HTML_FILE"

# ════════════════════════════════════════════════════════════
#  SECTION 11 — ABUSE SUMMARY & RECOMMENDATIONS
# ════════════════════════════════════════════════════════════
section "11. ABUSE SUMMARY & RECOMMENDATIONS"

if [ ${#ABUSER_SCORE[@]} -eq 0 ]; then
  good "No abusers detected above thresholds — server looks healthy!"
else
  echo -e "  ${BOLD}Accounts ranked by abuse score:${RESET}\n"

  if [ $HTML_MODE -eq 1 ]; then
    echo "<div class='section'><h2>11. Abuse Summary</h2><table>" >> "$HTML_FILE"
    echo "<tr><th>Rank</th><th>Account</th><th>Score</th><th>Evidence</th><th>Recommended Action</th></tr>" >> "$HTML_FILE"
  fi

  RANK=1
  for user in $(for u in "${!ABUSER_SCORE[@]}"; do echo "${ABUSER_SCORE[$u]} $u"; done | sort -rn | awk '{print $2}'); do
    score=${ABUSER_SCORE[$user]}
    reasons="${ABUSER_REASONS[$user]}"

    # Determine severity
    if [ "$score" -ge 5 ]; then
      SEVERITY="CRITICAL"; COLOR=$RED; BADGE="badge-red"
      ACTION="Suspend immediately: /scripts/suspendacct $user"
    elif [ "$score" -ge 3 ]; then
      SEVERITY="HIGH"; COLOR=$YELLOW; BADGE="badge-yellow"
      ACTION="Investigate + tighten LVE: lvectl set $user --speed=50 --maxEntryProcs=5"
    else
      SEVERITY="MEDIUM"; COLOR=$CYAN; BADGE="badge-yellow"
      ACTION="Monitor + notify: lvectl set $user --maxEntryProcs=10"
    fi

    echo -e "  ${COLOR}${BOLD}[$RANK] $user${RESET}  Score: $score  Severity: $SEVERITY"
    echo -e "  Evidence:\n$(echo -e "$reasons" | sed 's/^/    /')"
    echo -e "  ${BOLD}Action:${RESET} $ACTION\n"
    divider

    if [ $HTML_MODE -eq 1 ]; then
      echo "<tr><td>$RANK</td><td><b>$user</b></td>" >> "$HTML_FILE"
      echo "<td><span class='$BADGE'>$score</span></td>" >> "$HTML_FILE"
      echo "<td><pre style='margin:0;font-size:12px'>$(echo -e "$reasons")</pre></td>" >> "$HTML_FILE"
      echo "<td><code>$ACTION</code></td></tr>" >> "$HTML_FILE"
    fi

    ((RANK++))
  done

  [ $HTML_MODE -eq 1 ] && echo "</table></div>" >> "$HTML_FILE"

  # Quick-action block
  echo -e "\n  ${BOLD}${RED}━━━ QUICK ACTION COMMANDS ━━━${RESET}\n"

  echo -e "  ${BOLD}Suspend all CRITICAL accounts:${RESET}"
  for user in $(for u in "${!ABUSER_SCORE[@]}"; do echo "${ABUSER_SCORE[$u]} $u"; done | sort -rn | awk '$1>=5{print $2}'); do
    echo -e "  ${RED}/scripts/suspendacct $user${RESET}"
  done

  echo -e "\n  ${BOLD}Tighten LVE for HIGH accounts:${RESET}"
  for user in $(for u in "${!ABUSER_SCORE[@]}"; do echo "${ABUSER_SCORE[$u]} $u"; done | sort -rn | awk '$1>=3 && $1<5{print $2}'); do
    echo -e "  ${YELLOW}lvectl set $user --speed=50 --pmem=256M --maxEntryProcs=5 && lvectl apply $user${RESET}"
  done

  echo -e "\n  ${BOLD}Kill all wp-cron abuse:${RESET}"
  echo -e "  ${CYAN}ps aux | grep wp-cron.php | grep -v grep | awk '{print \$2}' | xargs kill -9${RESET}"

  echo -e "\n  ${BOLD}Clear mail queue (if spam confirmed):${RESET}"
  echo -e "  ${CYAN}exiqgrep -i | xargs exim -Mrm${RESET}"

  if [ $HTML_MODE -eq 1 ]; then
    echo "<div class='section'><h2>Quick Action Commands</h2><pre>" >> "$HTML_FILE"
    echo "# Suspend CRITICAL accounts" >> "$HTML_FILE"
    for user in $(for u in "${!ABUSER_SCORE[@]}"; do echo "${ABUSER_SCORE[$u]} $u"; done | sort -rn | awk '$1>=5{print $2}'); do
      echo "/scripts/suspendacct $user" >> "$HTML_FILE"
    done
    echo "" >> "$HTML_FILE"
    echo "# Tighten LVE for HIGH accounts" >> "$HTML_FILE"
    for user in $(for u in "${!ABUSER_SCORE[@]}"; do echo "${ABUSER_SCORE[$u]} $u"; done | sort -rn | awk '$1>=3 && $1<5{print $2}'); do
      echo "lvectl set $user --speed=50 --pmem=256M --maxEntryProcs=5 && lvectl apply $user" >> "$HTML_FILE"
    done
    echo "</pre></div>" >> "$HTML_FILE"
  fi
fi

# ════════════════════════════════════════════════════════════
#  FOOTER
# ════════════════════════════════════════════════════════════
section "SCAN COMPLETE"
info "Scan finished at: $(date '+%Y-%m-%d %H:%M:%S')"
info "Thresholds used:"
info "  CPU per process : >${THRESHOLD_CPU}%"
info "  lsphp workers   : >${THRESHOLD_LSPHP} per account"
info "  MySQL slow query: >${THRESHOLD_MYSQL_TIME}s"
info "  MySQL conns     : >${THRESHOLD_MYSQL_CONN} per user"
info "  Mail queue      : >${THRESHOLD_MAIL} per sender"

if [ $HTML_MODE -eq 1 ]; then
  html_close
  echo -e "\n  ${GREEN}${BOLD}HTML report saved: $HTML_FILE${RESET}"
  echo -e "  View with: cat $HTML_FILE > /var/www/html/abuse_report.html"
fi

echo ""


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