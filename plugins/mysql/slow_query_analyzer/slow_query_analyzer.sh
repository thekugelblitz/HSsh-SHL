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
#  SLOW QUERY ANALYZER
#  For: cPanel / WHM / MariaDB servers
#  Usage: bash slow_query_analyzer.sh [username] [--top N] [--min-time S]
#  Reads: /var/lib/mysql/mysql_slow.log (your server's log path)
#  Output: Ranked slow queries with optimization advice
# ============================================================

RED='\033[0;31m'; YELLOW='\033[1;33m'; GREEN='\033[0;32m'
CYAN='\033[0;36m'; BOLD='\033[1m'; RESET='\033[0m'

section() {
  echo -e "\n${BOLD}${CYAN}══════════════════════════════════════════════════${RESET}"
  echo -e "${BOLD}${CYAN}  $1${RESET}"
  echo -e "${BOLD}${CYAN}══════════════════════════════════════════════════${RESET}"
}
info()    { echo -e "  $1"; }
good()    { echo -e "  ${GREEN}✓  $1${RESET}"; }
warn()    { echo -e "  ${YELLOW}⚠  $1${RESET}"; }
alert()   { echo -e "  ${RED}🚨 $1${RESET}"; }
divider() { echo -e "  ${CYAN}──────────────────────────────────────────────────${RESET}"; }
kv()      { printf "  ${BOLD}%-30s${RESET} %s\n" "$1" "$2"; }

# ── Defaults ─────────────────────────────────────────────────
SLOW_LOG="/var/lib/mysql/mysql_slow.log"
FILTER_USER=""
TOP_N=20
MIN_TIME=2
REPORT_DATE=$(date '+%Y-%m-%d %H:%M:%S')

# ── Argument parsing ─────────────────────────────────────────
while [[ $# -gt 0 ]]; do
  case "$1" in
    --top)      TOP_N="$2";    shift 2 ;;
    --top=*)    TOP_N="${1#*=}"; shift ;;
    --min-time) MIN_TIME="$2"; shift 2 ;;
    --min-time=*) MIN_TIME="${1#*=}"; shift ;;
    --log)      SLOW_LOG="$2"; shift 2 ;;
    --log=*)    SLOW_LOG="${1#*=}"; shift ;;
    -*)         echo "Unknown option: $1"; exit 1 ;;
    *)          FILTER_USER="$1"; shift ;;
  esac
done

# ── Header ───────────────────────────────────────────────────
clear
echo -e "${BOLD}${CYAN}"
echo "  ╔══════════════════════════════════════════════════╗"
echo "  ║        SLOW QUERY ANALYZER                       ║"
echo "  ║     MariaDB / cPanel / LiteSpeed                 ║"
echo "  ╚══════════════════════════════════════════════════╝"
echo -e "${RESET}"
echo -e "  Report : $REPORT_DATE"
echo -e "  Filter : ${FILTER_USER:-all users}"
echo -e "  Top    : $TOP_N queries"
echo -e "  Min    : ${MIN_TIME}s query time"

# ── Validate log file ────────────────────────────────────────
if [ ! -f "$SLOW_LOG" ]; then
  alert "Slow query log not found: $SLOW_LOG"
  info ""
  info "Enable it now:"
  info '  mysql -e "SET GLOBAL slow_query_log=ON;"'
  info '  mysql -e "SET GLOBAL long_query_time=2;"'
  info "  mysql -e \"SET GLOBAL slow_query_log_file='/var/lib/mysql/mysql_slow.log';\""
  info ""
  info "Or add to /etc/my.cnf:"
  info "  slow_query_log          = 1"
  info "  slow_query_log_file     = /var/lib/mysql/mysql_slow.log"
  info "  long_query_time         = 2"
  exit 1
fi

LOG_SIZE=$(du -sh "$SLOW_LOG" 2>/dev/null | awk '{print $1}')
kv "Log file:"  "$SLOW_LOG"
kv "Log size:"  "$LOG_SIZE"

# ════════════════════════════════════════════════════════════
#  SECTION 1 — LIVE SLOW QUERIES RIGHT NOW
# ════════════════════════════════════════════════════════════
section "1. SLOW QUERIES RUNNING RIGHT NOW"

LIVE=$(mysql -e "
SELECT
  id,
  user,
  db,
  time AS seconds,
  state,
  LEFT(info, 150) AS query
FROM information_schema.processlist
WHERE command != 'Sleep'
  AND time > $MIN_TIME
  $([ -n "$FILTER_USER" ] && echo "AND user LIKE '${FILTER_USER:0:8}%'")
ORDER BY time DESC;" 2>/dev/null)

if [ -n "$LIVE" ] && echo "$LIVE" | grep -q "[0-9]"; then
  alert "Active slow queries found:"
  echo "$LIVE" | while IFS=$'\t' read -r id user db secs state query; do
    [ "$id" = "id" ] && continue
    echo ""
    kv "  Query ID:"   "$id"
    kv "  DB User:"    "$user"
    kv "  Database:"   "$db"
    kv "  Running:"    "${secs}s"
    kv "  State:"      "$state"
    info "  Query: ${YELLOW}$query${RESET}"
    echo -e "  ${RED}Kill: mysql -e \"KILL $id;\"${RESET}"
    divider
  done
else
  good "No slow queries running right now (above ${MIN_TIME}s)"
fi

# ════════════════════════════════════════════════════════════
#  SECTION 2 — PARSE SLOW QUERY LOG
# ════════════════════════════════════════════════════════════
section "2. TOP $TOP_N SLOWEST QUERIES FROM LOG"

# Use mysqldumpslow if available — most reliable parser
if command -v mysqldumpslow &>/dev/null; then
  info "${BOLD}Using mysqldumpslow parser:${RESET}\n"

  DUMP_ARGS="-s t -t $TOP_N"
  [ -n "$FILTER_USER" ] && DUMP_ARGS="$DUMP_ARGS -u $FILTER_USER"

  DUMP_OUTPUT=$(mysqldumpslow $DUMP_ARGS "$SLOW_LOG" 2>/dev/null)

  if [ -n "$DUMP_OUTPUT" ]; then
    # Parse and display each query entry
    echo "$DUMP_OUTPUT" | awk '
    /^Count:/ {
      if (query != "") {
        print "ENTRY"
        print "count=" count
        print "time=" time
        print "lock=" lock
        print "rows=" rows
        print "query=" query
        print "ENDENTRY"
      }
      count=$2
      # Extract time
      match($0, /Time: ([0-9.]+)/, arr); time=arr[1]
      match($0, /Lock: ([0-9.]+)/, arr); lock=arr[1]
      match($0, /Rows: ([0-9.]+)/, arr); rows=arr[1]
      query=""
    }
    /^  (SELECT|INSERT|UPDATE|DELETE|REPLACE|CREATE|ALTER|DROP|SHOW|SET|CALL)/ {
      query=$0
    }
    END {
      if (query != "") {
        print "ENTRY"
        print "count=" count
        print "time=" time
        print "lock=" lock
        print "rows=" rows
        print "query=" query
        print "ENDENTRY"
      }
    }' | while IFS= read -r line; do
      case "$line" in
        ENTRY) c=""; t=""; l=""; r=""; q="" ;;
        count=*) c="${line#count=}" ;;
        time=*) t="${line#time=}" ;;
        lock=*) l="${line#lock=}" ;;
        rows=*) r="${line#rows=}" ;;
        query=*) q="${line#query=}" ;;
        ENDENTRY)
          echo ""
          printf "  ${BOLD}${RED}%-6s executions${RESET}  avg ${YELLOW}%ss${RESET}  lock %ss  rows %s\n" "$c" "$t" "$l" "$r"
          echo -e "  ${CYAN}$q${RESET}"
          divider
          ;;
      esac
    done
  else
    warn "No slow queries found in log matching criteria"
  fi

else
  # Manual parser fallback
  info "${BOLD}Parsing slow query log manually:${RESET}\n"

  python3 - "$SLOW_LOG" "$TOP_N" "$FILTER_USER" "$MIN_TIME" << 'PYEOF'
import sys, re, collections

log_file  = sys.argv[1]
top_n     = int(sys.argv[2])
filter_u  = sys.argv[3] if len(sys.argv) > 3 else ""
min_time  = float(sys.argv[4]) if len(sys.argv) > 4 else 2.0

queries = collections.defaultdict(lambda: {"count":0,"total_time":0,"max_time":0,"lock_time":0,"rows":0,"example":""})

try:
    with open(log_file, "r", errors="replace") as f:
        content = f.read()
except Exception as e:
    print(f"  Cannot read log: {e}")
    sys.exit(1)

# Split into query blocks
blocks = re.split(r'# Time:', content)

for block in blocks:
    lines = block.strip().split("\n")
    qtime   = 0.0
    ltime   = 0.0
    rows    = 0
    user    = ""
    query   = ""

    for line in lines:
        m = re.search(r'Query_time:\s*([\d.]+)\s+Lock_time:\s*([\d.]+)\s+Rows_sent:\s*(\d+)', line)
        if m:
            qtime = float(m.group(1))
            ltime = float(m.group(2))
            rows  = int(m.group(3))
        m2 = re.search(r'User@Host:\s*(\S+)', line)
        if m2:
            user = m2.group(1)
        if re.match(r'\s*(SELECT|INSERT|UPDATE|DELETE|REPLACE|ALTER|CREATE|DROP|SHOW)', line, re.I):
            query = line.strip()

    if qtime < min_time or not query:
        continue
    if filter_u and filter_u[:8].lower() not in user.lower():
        continue

    # Normalize query (replace literals with placeholders)
    norm = re.sub(r"'[^']*'", "'?'", query)
    norm = re.sub(r'\b\d+\b', 'N', norm)
    norm = re.sub(r'\s+', ' ', norm).strip()

    key = norm[:200]
    queries[key]["count"]      += 1
    queries[key]["total_time"] += qtime
    queries[key]["max_time"]    = max(queries[key]["max_time"], qtime)
    queries[key]["lock_time"]  += ltime
    queries[key]["rows"]       += rows
    if not queries[key]["example"]:
        queries[key]["example"]  = query

if not queries:
    print("  No slow queries found matching criteria")
    sys.exit(0)

# Sort by total time descending
sorted_q = sorted(queries.items(), key=lambda x: x[1]["total_time"], reverse=True)

CYAN  = '\033[0;36m'
YELLOW= '\033[1;33m'
RED   = '\033[0;31m'
BOLD  = '\033[1m'
RESET = '\033[0m'

for i, (norm, stats) in enumerate(sorted_q[:top_n], 1):
    avg_t = stats["total_time"] / stats["count"]
    avg_l = stats["lock_time"]  / stats["count"]
    avg_r = stats["rows"]       / stats["count"]

    print(f"\n  {BOLD}{RED}#{i}{RESET}  Executed {BOLD}{stats['count']}x{RESET}  "
          f"total={stats['total_time']:.1f}s  "
          f"avg={YELLOW}{avg_t:.2f}s{RESET}  "
          f"max={RED}{stats['max_time']:.2f}s{RESET}  "
          f"lock={avg_l:.3f}s  rows={avg_r:.0f}")
    print(f"  {CYAN}{norm[:300]}{RESET}")
    print(f"  {'─'*50}")

PYEOF
fi

# ════════════════════════════════════════════════════════════
#  SECTION 3 — QUERIES WITHOUT INDEXES
# ════════════════════════════════════════════════════════════
section "3. QUERIES NOT USING INDEXES (from log)"

NO_INDEX=$(grep -c "No index used" "$SLOW_LOG" 2>/dev/null || echo 0)
NO_GOOD_INDEX=$(grep -c "No good index" "$SLOW_LOG" 2>/dev/null || echo 0)
kv "No index used:"       "$NO_INDEX queries"
kv "No good index found:" "$NO_GOOD_INDEX queries"

[ "$NO_INDEX" -gt 0 ] && alert "These queries do full table scans — biggest performance killers"

# Show sample no-index queries
if [ "$NO_INDEX" -gt 0 ]; then
  info "\n  ${BOLD}Sample queries missing indexes:${RESET}"
  grep -B5 "No index used" "$SLOW_LOG" 2>/dev/null | \
    grep -E "^SELECT|^UPDATE|^DELETE|^INSERT" | \
    sort -u | head -10 | while read -r q; do
      warn "  $q"
    done
fi

# ════════════════════════════════════════════════════════════
#  SECTION 4 — PER-DATABASE BREAKDOWN
# ════════════════════════════════════════════════════════════
section "4. PER-DATABASE SLOW QUERY BREAKDOWN"

info "${BOLD}Slow queries grouped by database:${RESET}"
grep "^use " "$SLOW_LOG" 2>/dev/null | \
  awk '{print $2}' | tr -d ';' | sort | uniq -c | sort -rn | head -20 | \
  while read -r count db; do
    printf "  %6s slow queries in  %s\n" "$count" "$db"
    # Map database to cPanel account
    cpanel_user=$(echo "$db" | cut -d'_' -f1)
    [ -d "/home/$cpanel_user" ] && printf "  %6s                  → cPanel account: %s\n" "" "$cpanel_user"
  done

# ════════════════════════════════════════════════════════════
#  SECTION 5 — QUERY PATTERN ANALYSIS & OPTIMIZATION ADVICE
# ════════════════════════════════════════════════════════════
section "5. OPTIMIZATION ADVICE PER QUERY PATTERN"

info "${BOLD}Analyzing query patterns from slow log...${RESET}\n"

# SELECT * queries
SELECT_STAR=$(grep -c "SELECT \*" "$SLOW_LOG" 2>/dev/null || echo 0)
if [ "$SELECT_STAR" -gt 0 ]; then
  alert "SELECT * found $SELECT_STAR times in slow log"
  info "  ${YELLOW}Fix:${RESET} Replace SELECT * with specific column names"
  info "  ${YELLOW}Example:${RESET} SELECT id, title, status FROM wp_posts WHERE..."
  divider
fi

# No LIMIT queries
NO_LIMIT=$(grep -iE "^SELECT" "$SLOW_LOG" 2>/dev/null | grep -icv "LIMIT" || echo 0)
if [ "$NO_LIMIT" -gt 0 ]; then
  alert "Queries without LIMIT found: $NO_LIMIT times"
  info "  ${YELLOW}Fix:${RESET} Always add LIMIT to SELECT queries fetching post/product lists"
  info "  ${YELLOW}Example:${RESET} SELECT id FROM wp_posts WHERE post_type='post' LIMIT 100"
  divider
fi

# WooCommerce stock queries (common on your server)
WOO_STOCK=$(grep -c "meta_key.*_stock\|meta_key.*stock_status" "$SLOW_LOG" 2>/dev/null || echo 0)
if [ "$WOO_STOCK" -gt 0 ]; then
  alert "WooCommerce stock queries in slow log: $WOO_STOCK"
  info "  ${YELLOW}Fix:${RESET} Add index on postmeta(meta_key, meta_value)"
  info "  ${YELLOW}SQL:${RESET}"
  info "    ALTER TABLE wp_postmeta ADD INDEX idx_meta_key_val (meta_key, meta_value(20));"
  divider
fi

# wp_options autoload queries
WP_OPTIONS=$(grep -c "wp.*_options.*autoload\|option_name" "$SLOW_LOG" 2>/dev/null || echo 0)
if [ "$WP_OPTIONS" -gt 0 ]; then
  alert "wp_options queries in slow log: $WP_OPTIONS — install Redis object cache"
  info "  ${YELLOW}Fix:${RESET} Redis object cache eliminates nearly all wp_options queries"
  info "  ${YELLOW}SQL check:${RESET}"
  info "    SELECT COUNT(*), SUM(LENGTH(option_value)) FROM wp_options WHERE autoload='yes';"
  divider
fi

# actionscheduler queries (very common — seen in your processlist)
ACTION_SCHED=$(grep -c "actionscheduler" "$SLOW_LOG" 2>/dev/null || echo 0)
if [ "$ACTION_SCHED" -gt 0 ]; then
  alert "WooCommerce ActionScheduler queries: $ACTION_SCHED — needs pruning"
  info "  ${YELLOW}Fix:${RESET} Add these indexes and prune old actions:"
  info "    ALTER TABLE wp_actionscheduler_actions"
  info "      ADD INDEX idx_status_scheduled (status, scheduled_date_gmt),"
  info "      ADD INDEX idx_hook_status (hook, status);"
  info "    DELETE FROM wp_actionscheduler_actions"
  info "      WHERE status='complete' AND scheduled_date_gmt < NOW() - INTERVAL 7 DAY"
  info "      LIMIT 10000;"
  divider
fi

# postmeta queries (most common WP bottleneck)
POSTMETA=$(grep -c "postmeta" "$SLOW_LOG" 2>/dev/null || echo 0)
if [ "$POSTMETA" -gt 0 ]; then
  alert "wp_postmeta slow queries: $POSTMETA"
  info "  ${YELLOW}Fix:${RESET} Ensure these indexes exist on all WP databases:"
  info "    ALTER TABLE wp_postmeta"
  info "      ADD INDEX idx_post_id_meta_key (post_id, meta_key),"
  info "      ADD INDEX idx_meta_key (meta_key);"
  divider
fi

# SQL_CALC_FOUND_ROWS (expensive — seen on your server)
CALC_ROWS=$(grep -c "SQL_CALC_FOUND_ROWS" "$SLOW_LOG" 2>/dev/null || echo 0)
if [ "$CALC_ROWS" -gt 0 ]; then
  alert "SQL_CALC_FOUND_ROWS found: $CALC_ROWS times — very expensive"
  info "  ${YELLOW}Fix:${RESET} This forces a full table scan even with LIMIT."
  info "  Use two separate queries: COUNT(*) then SELECT with LIMIT"
  info "  Or enable: wp-config.php → define('WP_USE_THEMES', false) for API requests"
  divider
fi

# ════════════════════════════════════════════════════════════
#  SECTION 6 — INDEX HEALTH CHECK (LIVE)
# ════════════════════════════════════════════════════════════
section "6. INDEX HEALTH CHECK — MISSING INDEXES"

info "${BOLD}Checking key WordPress tables for missing indexes...${RESET}"

# Build list of databases to check
if [ -n "$FILTER_USER" ]; then
  DBS=$(mysql -e "SHOW DATABASES;" -s -N 2>/dev/null | grep "^${FILTER_USER:0:8}")
else
  DBS=$(mysql -e "SHOW DATABASES;" -s -N 2>/dev/null | grep -v "^information_schema\|^performance_schema\|^mysql\|^sys")
fi

CHECKED=0
ISSUES=0

for db in $DBS; do
  # Find wp_postmeta equivalent (any prefix)
  TABLES=$(mysql -e "SHOW TABLES FROM \`$db\`;" -s -N 2>/dev/null | grep "postmeta$")
  for table in $TABLES; do
    # Check if meta_key index exists
    HAS_IDX=$(mysql -e "SHOW INDEX FROM \`$db\`.\`$table\` WHERE Column_name='meta_key';" 2>/dev/null | wc -l)
    if [ "${HAS_IDX:-0}" -le 1 ]; then
      warn "Missing meta_key index: $db.$table"
      echo -e "  ${CYAN}Fix: mysql -e \"ALTER TABLE \`$db\`.\`$table\` ADD INDEX idx_meta_key (meta_key);\"${RESET}"
      ((ISSUES++))
    fi
    ((CHECKED++))
  done

  # Check wp_options autoload index
  OPT_TABLES=$(mysql -e "SHOW TABLES FROM \`$db\`;" -s -N 2>/dev/null | grep "options$")
  for table in $OPT_TABLES; do
    HAS_AL=$(mysql -e "SHOW INDEX FROM \`$db\`.\`$table\` WHERE Column_name='autoload';" 2>/dev/null | wc -l)
    if [ "${HAS_AL:-0}" -le 1 ]; then
      warn "Missing autoload index: $db.$table"
      echo -e "  ${CYAN}Fix: mysql -e \"ALTER TABLE \`$db\`.\`$table\` ADD INDEX idx_autoload (autoload);\"${RESET}"
      ((ISSUES++))
    fi
    ((CHECKED++))
  done
done

[ "$CHECKED" -eq 0 ] && info "  No databases to check"
[ "$ISSUES"  -eq 0 ] && [ "$CHECKED" -gt 0 ] && good "All checked tables have required indexes"
kv "Tables checked:" "$CHECKED"
kv "Issues found:"   "$ISSUES"

# ════════════════════════════════════════════════════════════
#  SECTION 7 — SUMMARY & COPY-PASTE FIX SQL
# ════════════════════════════════════════════════════════════
section "7. COPY-PASTE FIX SQL"

info "${BOLD}Run these SQL fixes for the most common WP slow query patterns:${RESET}"
echo ""

cat << 'SQLEOF'
  -- ── 1. Add missing postmeta indexes (replace PREFIX_ with your table prefix)
  ALTER TABLE PREFIX_postmeta
    ADD INDEX IF NOT EXISTS idx_meta_key     (meta_key),
    ADD INDEX IF NOT EXISTS idx_meta_key_val (meta_key, meta_value(20));

  -- ── 2. Add options autoload index
  ALTER TABLE PREFIX_options
    ADD INDEX IF NOT EXISTS idx_autoload (autoload);

  -- ── 3. Add post_type + post_status index (fixes rentapgc-style full scans)
  ALTER TABLE PREFIX_posts
    ADD INDEX IF NOT EXISTS idx_type_status (post_type, post_status);

  -- ── 4. Prune ActionScheduler (WooCommerce) — run weekly
  DELETE FROM PREFIX_actionscheduler_actions
    WHERE status IN ('complete','failed')
    AND scheduled_date_gmt < NOW() - INTERVAL 7 DAY
    LIMIT 50000;

  -- ── 5. Add ActionScheduler indexes
  ALTER TABLE PREFIX_actionscheduler_actions
    ADD INDEX IF NOT EXISTS idx_status_sched (status, scheduled_date_gmt),
    ADD INDEX IF NOT EXISTS idx_hook_status  (hook, status);

  -- ── 6. Check autoloaded options bloat (should be under 1MB total)
  SELECT
    COUNT(*) AS autoload_count,
    ROUND(SUM(LENGTH(option_value))/1024/1024, 2) AS total_mb
  FROM PREFIX_options
  WHERE autoload = 'yes';

  -- ── 7. Find top 20 largest autoloaded options (plugins causing bloat)
  SELECT option_name,
    ROUND(LENGTH(option_value)/1024, 1) AS size_kb,
    autoload
  FROM PREFIX_options
  ORDER BY LENGTH(option_value) DESC
  LIMIT 20;

SQLEOF

info "${BOLD}To run these on a specific database:${RESET}"
echo -e "  ${CYAN}mysql DATABASE_NAME < fixes.sql${RESET}"
echo -e "  ${CYAN}# or interactively:${RESET}"
echo -e "  ${CYAN}mysql -e \"USE database_name; ALTER TABLE wp_postmeta ADD INDEX ...;\"${RESET}"

# ── Footer ───────────────────────────────────────────────────
section "SCAN COMPLETE"
info "Slow query log: $SLOW_LOG"
info "Finished at:    $(date '+%Y-%m-%d %H:%M:%S')"
info ""
info "${BOLD}Rerun options:${RESET}"
info "  bash slow_query_analyzer.sh                    # all users"
info "  bash slow_query_analyzer.sh santoshs           # one account"
info "  bash slow_query_analyzer.sh --top 50           # top 50 queries"
info "  bash slow_query_analyzer.sh --min-time 5       # only 5s+ queries"
info ""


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