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
#  USER QUERY ANALYZER
#  For: cPanel / WHM / MariaDB / CloudLinux / LiteSpeed
#  Usage: bash query_analyzer.sh <cpanel_username>
#  What it does:
#    - Live running processes for the user
#    - Active MySQL queries right now
#    - Slow query log analysis (last 2 days)
#    - Full table scans / missing indexes
#    - Explains WHY each query is a problem
#    - Gives exact fix SQL for each issue
# ============================================================

RED='\033[0;31m'
YELLOW='\033[1;33m'
GREEN='\033[0;32m'
CYAN='\033[0;36m'
MAGENTA='\033[0;35m'
BOLD='\033[1m'
RESET='\033[0m'
DIM='\033[2m'

# ── Helpers ──────────────────────────────────────────────────
section() {
  echo ""
  echo -e "${BOLD}${CYAN}╔══════════════════════════════════════════════════════════╗${RESET}"
  echo -e "${BOLD}${CYAN}║  $1${RESET}"
  echo -e "${BOLD}${CYAN}╚══════════════════════════════════════════════════════════╝${RESET}"
}
subsection() { echo -e "\n  ${BOLD}${YELLOW}▶ $1${RESET}"; }
alert()      { echo -e "  ${RED}${BOLD}🚨 $1${RESET}"; }
warn()       { echo -e "  ${YELLOW}⚠  $1${RESET}"; }
good()       { echo -e "  ${GREEN}✓  $1${RESET}"; }
info()       { echo -e "  ${DIM}$1${RESET}"; }
kv()         { printf "  ${BOLD}%-28s${RESET}${CYAN}%s${RESET}\n" "$1" "$2"; }
divider()    { echo -e "  ${DIM}────────────────────────────────────────────────────${RESET}"; }
explain()    { echo -e "  ${MAGENTA}  💡 WHY: $1${RESET}"; }
fix()        { echo -e "  ${GREEN}  🔧 FIX: $1${RESET}"; }
sql_fix()    { echo -e "  ${CYAN}  ┌─ SQL ─────────────────────────────────────────${RESET}"; \
               echo -e "  ${CYAN}  │  ${YELLOW}$1${RESET}"; \
               echo -e "  ${CYAN}  └───────────────────────────────────────────────${RESET}"; }

# ── Input validation ─────────────────────────────────────────
if [ -z "$1" ]; then
  echo -e "\n${RED}${BOLD}  Usage: bash query_analyzer.sh <cpanel_username>${RESET}"
  echo -e "  ${DIM}Example: bash query_analyzer.sh santoshs${RESET}\n"
  exit 1
fi

USERNAME="$1"
HOMEDIR="/home/$USERNAME"
SLOW_LOG="/var/lib/mysql/mysql_slow.log"
REPORT_DATE=$(date '+%Y-%m-%d %H:%M:%S')
DB_PREFIX_GUESS="${USERNAME:0:8}"
ISSUES_FOUND=0

# Validate user exists
if [ ! -d "$HOMEDIR" ]; then
  echo -e "\n${RED}  Error: /home/$USERNAME not found.${RESET}"
  echo -e "  ${DIM}Check with: ls /home/ | grep $USERNAME${RESET}\n"
  exit 1
fi

# ── Banner ────────────────────────────────────────────────────
clear
echo -e "${BOLD}${CYAN}"
echo "  ╔══════════════════════════════════════════════════════════╗"
echo "  ║          USER QUERY ANALYZER                             ║"
echo "  ║     cPanel · MariaDB · CloudLinux · LiteSpeed            ║"
echo "  ╚══════════════════════════════════════════════════════════╝"
echo -e "${RESET}"
kv "  Analyzing user:" "$USERNAME"
kv "  Report time:"    "$REPORT_DATE"
kv "  Home dir:"       "$HOMEDIR"
echo ""

# ════════════════════════════════════════════════════════════
#  SECTION 1 — LIVE RUNNING PROCESSES
# ════════════════════════════════════════════════════════════
section "1.  LIVE RUNNING PROCESSES"

PROCS=$(ps aux | awk -v u="$USERNAME" '$1==u' | grep -v grep)
PROC_COUNT=$(echo "$PROCS" | grep -c "[a-z]" || echo 0)
CPU_SUM=$(echo "$PROCS"   | awk '{s+=$3} END{printf "%.1f",s+0}')
MEM_SUM_KB=$(echo "$PROCS" | awk '{s+=$6} END{print s+0}')
MEM_SUM_MB=$(( MEM_SUM_KB / 1024 ))
LSPHP_COUNT=$(echo "$PROCS" | grep -c "lsphp" || echo 0)
PHP_ART=$(echo "$PROCS"   | grep -c "artisan" || echo 0)
WPCRON=$(echo "$PROCS"    | grep -c "wp-cron" || echo 0)

kv "  Total processes:" "$PROC_COUNT"
kv "  lsphp workers:"   "$LSPHP_COUNT"
kv "  Total CPU:"       "${CPU_SUM}%"
kv "  Total RAM:"       "${MEM_SUM_MB} MB"

# Severity flags
CPU_INT=${CPU_SUM%.*}; CPU_INT=${CPU_INT:-0}
[[ "$CPU_INT" =~ ^[0-9]+$ ]] || CPU_INT=0
[ "$CPU_INT"    -ge 100 ] && alert "CPU is CRITICAL — ${CPU_SUM}% used by this one account"
[ "$CPU_INT"    -ge 50  ] && [ "$CPU_INT" -lt 100 ] && warn "CPU is HIGH — ${CPU_SUM}%"
[ "$LSPHP_COUNT" -ge 10 ] && alert "$LSPHP_COUNT simultaneous lsphp workers — likely bot traffic or no caching"
[ "$LSPHP_COUNT" -ge 5  ] && [ "$LSPHP_COUNT" -lt 10 ] && warn "$LSPHP_COUNT lsphp workers active"
[ "$WPCRON"      -ge 1  ] && warn "$WPCRON wp-cron.php process(es) running externally"
[ "$PHP_ART"     -ge 1  ] && warn "$PHP_ART php artisan process(es) running — check for stuck jobs"

if [ "$PROC_COUNT" -gt 0 ]; then
  subsection "Process detail (sorted by CPU)"
  printf "  ${BOLD}%-7s %-6s %-7s %-8s %-10s %-s${RESET}\n" \
    "PID" "CPU%" "MEM%" "RSS MB" "RUNTIME" "SCRIPT"
  divider
  echo "$PROCS" | sort -k3 -rn | while read -r u pid cpu mem vsz rss tty stat start time cmd; do
    rss_mb=$(( ${rss:-0} / 1024 ))
    script=$(echo "$cmd" | grep -oP '(?<=lsphp:)[^ ]+' | head -1)
    [ -z "$script" ] && script=$(echo "$cmd" | awk '{print $1}' | xargs basename 2>/dev/null)
    printf "  %-7s %-6s %-7s %-8s %-10s %s\n" \
      "$pid" "$cpu" "$mem" "$rss_mb" "$time" "$script"

    # Flag specific bad patterns
    if echo "$cmd" | grep -q "wp-cron.php"; then
      explain "wp-cron triggered externally — each HTTP request spawns a PHP worker"
      fix "Add to wp-config.php: define('DISABLE_WP_CRON', true); and use server cron instead"
    fi
    if echo "$cmd" | grep -q "xmlrpc.php"; then
      explain "xmlrpc.php is being hit — brute force or pingback flood"
      fix "Block it: echo '<Files xmlrpc.php>\\nDeny from all\\n</Files>' >> $HOMEDIR/public_html/.htaccess"
    fi
    if echo "$cmd" | grep -q "artisan"; then
      ARTISAN_CMD=$(echo "$cmd" | grep -oP 'artisan \S+')
      explain "Laravel artisan job '$ARTISAN_CMD' running for $time — may be stuck in a loop"
      fix "Check crontab -u $USERNAME -l and add time limits or error handling"
    fi
  done
else
  good "No processes currently running for $USERNAME"
fi

# ════════════════════════════════════════════════════════════
#  SECTION 2 — LIVE MYSQL QUERIES RIGHT NOW
# ════════════════════════════════════════════════════════════
section "2.  LIVE MYSQL QUERIES RIGHT NOW"

# Find all DB users belonging to this cPanel account
DB_USERS=$(mysql -e "SELECT user FROM mysql.user WHERE user LIKE '${DB_PREFIX_GUESS}%';" \
  -s -N 2>/dev/null | tr '\n' '|' | sed 's/|$//')

if [ -z "$DB_USERS" ]; then
  warn "No MySQL users found matching prefix: ${DB_PREFIX_GUESS}"
else
  kv "  MySQL users found:" "$(echo "$DB_USERS" | tr '|' ' ')"
fi

# Active queries now
LIVE_QUERIES=$(mysql -e "
SELECT
  id,
  user,
  db,
  time,
  state,
  command,
  info AS query
FROM information_schema.processlist
WHERE user REGEXP '${DB_PREFIX_GUESS}'
ORDER BY time DESC;" 2>/dev/null | tail -n +2)

LIVE_COUNT=$(echo "$LIVE_QUERIES" | grep -c "[a-z0-9]" || echo 0)

if [ "$LIVE_COUNT" -gt 0 ]; then
  kv "  Active connections:" "$LIVE_COUNT"
  echo ""

  while IFS=$'\t' read -r qid quser qdb qtime qstate qcmd qinfo; do
    [ -z "$qid" ] && continue
    divider
    kv "    Query ID:"  "$qid"
    kv "    DB User:"   "$quser"
    kv "    Database:"  "$qdb"
    kv "    Running:"   "${qtime}s"
    kv "    State:"     "$qstate"
    kv "    Command:"   "$qcmd"

    # Show the query
    if [ -n "$qinfo" ] && [ "$qinfo" != "NULL" ]; then
      echo -e "\n  ${BOLD}    Query:${RESET}"
      echo -e "  ${YELLOW}    $qinfo${RESET}\n"

      # ── Analyze the live query ──────────────────────────────
      Q_UPPER=$(echo "$qinfo" | tr '[:lower:]' '[:upper:]')

      # Sleeping connections
      if [ "$qcmd" = "Sleep" ]; then
        if [ "${qtime:-0}" -gt 30 ]; then
          warn "Idle connection sleeping for ${qtime}s — wasting a connection slot"
          explain "PHP opened this DB connection but never closed it properly"
          fix "Ensure wp-config.php uses persistent connections or add connection pooling"
        fi

      # Long running active query
      elif [ "${qtime:-0}" -ge 10 ]; then
        ((ISSUES_FOUND++))
        alert "Query running for ${qtime}s — KILLING RECOMMENDED"
        echo -e "  ${RED}  Kill command: mysql -e \"KILL ${qid};\"${RESET}"

        # Diagnose type
        if echo "$Q_UPPER" | grep -q "SELECT \*"; then
          explain "SELECT * fetches ALL columns including large TEXT/BLOB fields — very expensive"
          fix "Replace SELECT * with only the columns you need: SELECT id, title, status"
        fi
        if echo "$Q_UPPER" | grep -q "SQL_CALC_FOUND_ROWS"; then
          explain "SQL_CALC_FOUND_ROWS forces a full table scan EVEN WITH a LIMIT clause"
          fix "Replace with two queries: COUNT(*) for total, then SELECT with LIMIT"
        fi
        if echo "$Q_UPPER" | grep -q "LIKE '%"; then
          explain "LIKE '%...' with a leading wildcard cannot use indexes — full table scan"
          fix "Use a fulltext index or search plugin instead of LIKE '%keyword%'"
        fi
        if echo "$Q_UPPER" | grep -qv "LIMIT"; then
          if echo "$Q_UPPER" | grep -q "^SELECT"; then
            explain "SELECT with no LIMIT on a large table can return thousands of rows"
            fix "Add LIMIT to all SELECT queries that fetch lists"
          fi
        fi

      # Locked/waiting state
      elif echo "$qstate" | grep -qi "lock\|wait"; then
        ((ISSUES_FOUND++))
        alert "Query is BLOCKED — waiting for a lock from another query"
        explain "Another process holds a lock on this table. This query is stuck in queue"
        fix "Find the blocking query: mysql -e \"SELECT * FROM sys.innodb_lock_waits;\""

      # Sending data state (usually index miss)
      elif echo "$qstate" | grep -qi "Sending data\|Copying to tmp"; then
        warn "Query in '$qstate' state — possible full table scan or large result"
        explain "This state means MySQL is reading lots of rows — usually a missing index"
        fix "Run: mysql -e \"EXPLAIN $qinfo\" to check if indexes are being used"
      fi

      # Run EXPLAIN on SELECT queries
      if echo "$Q_UPPER" | grep -qE "^SELECT"; then
        subsection "EXPLAIN output for this query:"
        EXPLAIN_OUT=$(mysql -e "EXPLAIN $qinfo" 2>/dev/null)
        if [ -n "$EXPLAIN_OUT" ]; then
          echo "$EXPLAIN_OUT" | while IFS= read -r line; do
            echo "    $line"
          done
          # Check for full table scan in EXPLAIN
          if echo "$EXPLAIN_OUT" | grep -q "ALL"; then
            ((ISSUES_FOUND++))
            alert "EXPLAIN shows type=ALL — FULL TABLE SCAN — no index used"
            explain "MySQL reads every single row in the table to find matches"
            # Extract table name for index suggestion
            TNAME=$(echo "$qinfo" | grep -oiP '(?<=FROM\s)\`?\w+\`?' | head -1 | tr -d '`')
            WCOL=$(echo "$qinfo" | grep -oiP '(?<=WHERE\s)\w+' | head -1)
            if [ -n "$TNAME" ] && [ -n "$WCOL" ]; then
              sql_fix "ALTER TABLE \`$qdb\`.\`$TNAME\` ADD INDEX IF NOT EXISTS idx_${WCOL} (${WCOL});"
            fi
          fi
          if echo "$EXPLAIN_OUT" | grep -q "rows.*[0-9][0-9][0-9][0-9][0-9]"; then
            warn "EXPLAIN shows query scanning 10,000+ rows — needs index optimization"
          fi
        fi
      fi
    fi
  done <<< "$LIVE_QUERIES"
else
  good "No active MySQL queries right now for $USERNAME"
fi

# ════════════════════════════════════════════════════════════
#  SECTION 3 — SLOW QUERY LOG (LAST 2 DAYS)
# ════════════════════════════════════════════════════════════
section "3.  SLOW QUERY LOG — LAST 2 DAYS"

if [ ! -f "$SLOW_LOG" ]; then
  warn "Slow query log not found at: $SLOW_LOG"
  info "Enable with:"
  info '  mysql -e "SET GLOBAL slow_query_log=ON; SET GLOBAL long_query_time=2;"'
  info "  mysql -e \"SET GLOBAL slow_query_log_file='$SLOW_LOG';\""
else
  LOG_SIZE=$(du -sh "$SLOW_LOG" 2>/dev/null | awk '{print $1}')
  kv "  Log file:"  "$SLOW_LOG"
  kv "  Log size:"  "$LOG_SIZE"

  # Extract last 2 days into temp file
  TMPLOG=$(mktemp /tmp/slow_user_XXXXXX.log)

  python3 - "$SLOW_LOG" "$TMPLOG" "$DB_PREFIX_GUESS" << 'PYEXTRACT'
import sys, re
from datetime import datetime, timedelta

log_in   = sys.argv[1]
log_out  = sys.argv[2]
user_pfx = sys.argv[3].lower()
cutoff   = datetime.now() - timedelta(days=2)

written = 0
block   = []
in_block= False
block_time = None

try:
    with open(log_in, "r", errors="replace") as f:
        for line in f:
            if line.startswith("# Time:"):
                if block and block_time and block_time >= cutoff:
                    written += 1
                block = [line]
                try:
                    ts = re.search(r'(\d{6}\s+\d+:\d+:\d+|\d{4}-\d{2}-\d{2}[T ]\d+:\d+:\d+)', line)
                    if ts:
                        for fmt in ('%y%m%d %H:%M:%S','%Y-%m-%dT%H:%M:%S','%Y-%m-%d %H:%M:%S'):
                            try:
                                block_time = datetime.strptime(ts.group(1).strip(), fmt)
                                break
                            except:
                                pass
                    else:
                        block_time = None
                except:
                    block_time = None
            else:
                if block is not None:
                    block.append(line)

        # last block
        if block and block_time and block_time >= cutoff:
            written += 1

except Exception as e:
    print(f"Error reading log: {e}", file=sys.stderr)
    sys.exit(1)

# Re-parse writing matched blocks
try:
    with open(log_in, "r", errors="replace") as fin, \
         open(log_out, "w") as fout:
        block = []
        block_time = None
        for line in fin:
            if line.startswith("# Time:"):
                # flush previous block
                if block and block_time and block_time >= cutoff:
                    # check user filter
                    block_text = "".join(block)
                    if not user_pfx or user_pfx in block_text.lower():
                        fout.write(block_text)
                block = [line]
                try:
                    ts = re.search(r'(\d{6}\s+\d+:\d+:\d+|\d{4}-\d{2}-\d{2}[T ]\d+:\d+:\d+)', line)
                    if ts:
                        for fmt in ('%y%m%d %H:%M:%S','%Y-%m-%dT%H:%M:%S','%Y-%m-%d %H:%M:%S'):
                            try:
                                block_time = datetime.strptime(ts.group(1).strip(), fmt)
                                break
                            except:
                                pass
                    else:
                        block_time = None
                except:
                    block_time = None
            else:
                if block is not None:
                    block.append(line)
        # last block
        if block and block_time and block_time >= cutoff:
            block_text = "".join(block)
            if not user_pfx or user_pfx in block_text.lower():
                fout.write(block_text)
except Exception as e:
    print(f"Error writing filtered log: {e}", file=sys.stderr)
    sys.exit(1)
PYEXTRACT

  FILTERED_COUNT=$(grep -c "^# Time:" "$TMPLOG" 2>/dev/null || echo 0)
  kv "  Queries (last 2d):" "$FILTERED_COUNT for $USERNAME"

  if [ "$FILTERED_COUNT" -eq 0 ]; then
    good "No slow queries logged for $USERNAME in the last 2 days"
    rm -f "$TMPLOG"
  else
    warn "$FILTERED_COUNT slow queries found — analyzing..."

    # ── Parse and rank with Python ──────────────────────────
    python3 << PYANALYZE
import re, sys, collections

log_file = "${HSSH_JOB_LOG:-$TMPLOG}"
user_pfx = "$DB_PREFIX_GUESS"

# Storage for query stats
queries  = collections.defaultdict(lambda: {
    "count":0, "total_time":0.0, "max_time":0.0,
    "lock_time":0.0, "rows_examined":0, "rows_sent":0,
    "no_index":0, "example":"", "example_time":0.0,
    "databases": set(), "timestamps":[]
})

RED     = '\033[0;31m'
YELLOW  = '\033[1;33m'
GREEN   = '\033[0;32m'
CYAN    = '\033[0;36m'
MAGENTA = '\033[0;35m'
BOLD    = '\033[1m'
DIM     = '\033[2m'
RESET   = '\033[0m'

def normalize(q):
    q = re.sub(r"'[^']*'",     "'?'",  q)
    q = re.sub(r'\b\d+\b',     'N',    q)
    q = re.sub(r'IN\s*\([^)]+\)', 'IN (?)', q, flags=re.I)
    q = re.sub(r'\s+',          ' ',    q)
    return q.strip()[:250]

def why_slow(q, qtime, lock, rows_ex, rows_sent, no_index):
    reasons = []
    q_up = q.upper()

    if no_index:
        reasons.append(("CRITICAL","No index used — full table scan on every execution"))
    if qtime >= 30:
        reasons.append(("CRITICAL",f"Extremely slow: {qtime:.1f}s average execution time"))
    elif qtime >= 10:
        reasons.append(("HIGH",    f"Very slow: {qtime:.1f}s average — blocks PHP workers"))
    elif qtime >= 3:
        reasons.append(("MEDIUM",  f"Slow: {qtime:.1f}s average — adds up under load"))

    if rows_ex > 100000:
        reasons.append(("HIGH",    f"Examines {rows_ex:,} rows to return {rows_sent:,} — huge waste"))
    elif rows_ex > 10000:
        reasons.append(("MEDIUM",  f"Examines {rows_ex:,} rows — missing index likely"))

    if 'SELECT *' in q_up:
        reasons.append(("MEDIUM",  "SELECT * fetches all columns including large TEXT/BLOB fields"))
    if 'SQL_CALC_FOUND_ROWS' in q_up:
        reasons.append(("HIGH",    "SQL_CALC_FOUND_ROWS forces full scan even with LIMIT"))
    if re.search(r"LIKE\s+'%", q_up):
        reasons.append(("HIGH",    "LIKE '%...' leading wildcard — indexes cannot be used"))
    if 'ORDER BY' in q_up and 'LIMIT' not in q_up:
        reasons.append(("MEDIUM",  "ORDER BY without LIMIT sorts the entire result set"))
    if lock >= 1.0:
        reasons.append(("HIGH",    f"High lock time {lock:.2f}s — blocking other queries"))
    if 'ACTIONSCHEDULER' in q_up:
        reasons.append(("MEDIUM",  "WooCommerce ActionScheduler table — needs pruning + indexing"))
    if 'POSTMETA' in q_up and 'META_KEY' not in q_up:
        reasons.append(("HIGH",    "wp_postmeta query without meta_key in WHERE — full scan"))
    if 'WP_OPTIONS' in q_up or '_OPTIONS' in q_up:
        reasons.append(("MEDIUM",  "wp_options hit — Redis object cache would eliminate this"))
    if 'DISTINCT' in q_up and rows_ex > 1000:
        reasons.append(("MEDIUM",  "DISTINCT on large dataset is expensive — consider index"))

    return reasons

def fix_advice(q):
    fixes = []
    q_up  = q.upper()

    tbl   = re.search(r'(?:FROM|INTO|UPDATE|TABLE)\s+[`"]?(\w+)[`"]?', q, re.I)
    tname = tbl.group(1) if tbl else None

    wcol  = re.search(r'WHERE\s+[`"]?(\w+)[`"]?\s*[=<>]', q, re.I)
    wname = wcol.group(1) if wcol else None

    if 'SELECT *' in q_up:
        fixes.append("Replace SELECT * with explicit column list: SELECT id, title, post_status")
    if 'SQL_CALC_FOUND_ROWS' in q_up:
        fixes.append("Split into: SELECT COUNT(*) for total + SELECT ... LIMIT N for data")
    if re.search(r"LIKE\s+'%", q_up):
        fixes.append("Use FULLTEXT index: ALTER TABLE t ADD FULLTEXT(col); then MATCH() AGAINST()")
    if 'ACTIONSCHEDULER' in q_up:
        fixes.append("DELETE FROM wp_actionscheduler_actions WHERE status='complete' AND scheduled_date_gmt < NOW()-INTERVAL 7 DAY LIMIT 50000")
        fixes.append("ALTER TABLE wp_actionscheduler_actions ADD INDEX IF NOT EXISTS idx_status_sched (status, scheduled_date_gmt)")
    if 'POSTMETA' in q_up:
        prefix = re.search(r'(\w+)postmeta', q, re.I)
        pfx    = prefix.group(1) if prefix else "wp_"
        fixes.append(f"ALTER TABLE {pfx}postmeta ADD INDEX IF NOT EXISTS idx_meta_key (meta_key)")
        fixes.append(f"ALTER TABLE {pfx}postmeta ADD INDEX IF NOT EXISTS idx_pk_mk (post_id, meta_key)")
    if ('_OPTIONS' in q_up or 'WP_OPTIONS' in q_up) and 'AUTOLOAD' in q_up:
        fixes.append("Install Redis object cache plugin — eliminates wp_options queries entirely")
    if tname and wname and 'INDEX' not in q_up:
        fixes.append(f"ALTER TABLE {tname} ADD INDEX IF NOT EXISTS idx_{wname} ({wname})")
    if 'ORDER BY' in q_up and 'LIMIT' not in q_up:
        fixes.append("Add LIMIT N to this query to prevent full-result sorting")
    if not fixes:
        fixes.append("Run EXPLAIN on this query to identify the exact bottleneck")

    return fixes

# ── Parse log file ────────────────────────────────────────────
try:
    with open(log_file, "r", errors="replace") as f:
        content = f.read()
except:
    print(f"  Cannot read temp log")
    sys.exit(0)

blocks = re.split(r'(?=# Time:)', content)

for block in blocks:
    if not block.strip():
        continue

    qtime   = 0.0
    lock    = 0.0
    rows_ex = 0
    rows_s  = 0
    db      = ""
    ts      = ""
    no_idx  = 0
    query   = ""

    for line in block.split("\n"):
        m = re.search(r'Query_time:\s*([\d.]+)\s+Lock_time:\s*([\d.]+)\s+Rows_sent:\s*(\d+)\s+Rows_examined:\s*(\d+)', line)
        if m:
            qtime   = float(m.group(1))
            lock    = float(m.group(2))
            rows_s  = int(m.group(3))
            rows_ex = int(m.group(4))
        if re.search(r'No index used', line, re.I):
            no_idx = 1
        m2 = re.search(r'^use\s+(\S+)', line, re.I)
        if m2:
            db = m2.group(1).strip(';')
        m3 = re.search(r'# Time:\s*(.+)', line)
        if m3:
            ts = m3.group(1).strip()
        if re.match(r'\s*(SELECT|INSERT|UPDATE|DELETE|REPLACE|ALTER|CALL)', line, re.I):
            query = line.strip()

    if not query or qtime < 1:
        continue

    key = normalize(query)
    q   = queries[key]
    q["count"]        += 1
    q["total_time"]   += qtime
    q["lock_time"]    += lock
    q["rows_examined"]+= rows_ex
    q["rows_sent"]    += rows_s
    q["no_index"]     += no_idx
    if qtime > q["example_time"]:
        q["example"]       = query
        q["example_time"]  = qtime
    q["max_time"]      = max(q["max_time"], qtime)
    if db:
        q["databases"].add(db)
    if ts:
        q["timestamps"].append(ts)

if not queries:
    print(f"\n  {GREEN}✓  No slow queries found for this user in the last 2 days{RESET}")
    sys.exit(0)

# Sort by total_time desc
ranked = sorted(queries.items(), key=lambda x: x[1]["total_time"], reverse=True)

print(f"\n  {BOLD}Found {len(ranked)} unique slow query patterns — ranked by total time wasted:{RESET}\n")

for rank, (norm, s) in enumerate(ranked[:25], 1):
    avg_t  = s["total_time"]  / s["count"]
    avg_l  = s["lock_time"]   / s["count"]
    avg_re = s["rows_examined"]/ s["count"]
    avg_rs = s["rows_sent"]   / s["count"]
    dbs    = ", ".join(list(s["databases"])[:3])
    last_seen = s["timestamps"][-1] if s["timestamps"] else "unknown"

    # Severity colour
    if avg_t >= 10 or s["no_index"] > 0:
        sev = f"{RED}{BOLD}CRITICAL{RESET}"
    elif avg_t >= 5 or avg_re > 50000:
        sev = f"{YELLOW}{BOLD}HIGH{RESET}"
    else:
        sev = f"{CYAN}MEDIUM{RESET}"

    print(f"  {'─'*60}")
    print(f"  {BOLD}#{rank}{RESET}  Severity: {sev}")
    print(f"  {BOLD}{'Executions:':<20}{RESET}{CYAN}{s['count']}x in 2 days{RESET}")
    print(f"  {BOLD}{'Avg time:':<20}{RESET}{YELLOW}{avg_t:.2f}s{RESET}   "
          f"max: {RED}{s['max_time']:.2f}s{RESET}   "
          f"total wasted: {RED}{s['total_time']:.0f}s{RESET}")
    print(f"  {BOLD}{'Lock time avg:':<20}{RESET}{avg_l:.3f}s")
    print(f"  {BOLD}{'Rows examined:':<20}{RESET}{avg_re:,.0f} avg   "
          f"rows returned: {avg_rs:.0f} avg   "
          f"{'(BAD ratio)' if avg_re > avg_rs * 100 else '(ok ratio)'}")
    print(f"  {BOLD}{'No-index count:':<20}{RESET}"
          f"{'🚨 '+str(s['no_index'])+' times — full table scan' if s['no_index'] else '0'}")
    print(f"  {BOLD}{'Databases:':<20}{RESET}{dbs}")
    print(f"  {BOLD}{'Last seen:':<20}{RESET}{last_seen}")

    # Show normalized query
    print(f"\n  {BOLD}Query pattern:{RESET}")
    print(f"  {YELLOW}{norm[:300]}{RESET}")

    # Show raw example
    print(f"\n  {DIM}Actual example:{RESET}")
    print(f"  {DIM}{s['example'][:300]}{RESET}")

    # Why it is slow
    reasons = why_slow(norm, avg_t, avg_l, avg_re, avg_rs, s["no_index"])
    if reasons:
        print(f"\n  {MAGENTA}{BOLD}💡 WHY THIS IS SLOW:{RESET}")
        for severity, reason in reasons:
            icon = "🚨" if severity=="CRITICAL" else "⚠ " if severity=="HIGH" else "→ "
            col  = RED if severity=="CRITICAL" else YELLOW if severity=="HIGH" else CYAN
            print(f"  {col}  {icon} {reason}{RESET}")

    # Fix advice
    fixes = fix_advice(s["example"])
    if fixes:
        print(f"\n  {GREEN}{BOLD}🔧 HOW TO FIX:{RESET}")
        for i, f in enumerate(fixes, 1):
            print(f"  {GREEN}  {i}. {f}{RESET}")

    print()

# Summary
total_wasted = sum(s["total_time"] for _, s in ranked)
critical     = sum(1 for _, s in ranked if s["total_time"]/s["count"] >= 10 or s["no_index"] > 0)
no_idx_total = sum(s["no_index"] for _, s in ranked)

print(f"\n  {'═'*60}")
print(f"  {BOLD}SUMMARY:{RESET}")
print(f"  {BOLD}{'Unique patterns:':<30}{RESET}{len(ranked)}")
print(f"  {BOLD}{'Total time wasted:':<30}{RESET}{RED}{total_wasted:.0f} seconds in 2 days{RESET}")
print(f"  {BOLD}{'Critical queries:':<30}{RESET}{RED}{critical}{RESET}")
print(f"  {BOLD}{'Full table scans:':<30}{RESET}{RED}{no_idx_total} executions{RESET}")

PYANALYZE

    rm -f "$TMPLOG"
  fi
fi

# ════════════════════════════════════════════════════════════
#  SECTION 4 — INDEX HEALTH CHECK FOR THIS USER'S DATABASES
# ════════════════════════════════════════════════════════════
section "4.  INDEX HEALTH CHECK"

DBS=$(mysql -e "SHOW DATABASES;" -s -N 2>/dev/null | grep "^${DB_PREFIX_GUESS}")
DB_COUNT=$(echo "$DBS" | grep -c "[a-z]" || echo 0)
kv "  Databases found:" "$DB_COUNT"

if [ "$DB_COUNT" -gt 0 ]; then
  for db in $DBS; do
    subsection "Database: $db"

    # Check postmeta
    for tbl in $(mysql -e "SHOW TABLES FROM \`$db\`;" -s -N 2>/dev/null | grep "postmeta$"); do
      HAS_MK=$(mysql -e "SHOW INDEX FROM \`$db\`.\`$tbl\` WHERE Column_name='meta_key';" \
        2>/dev/null | wc -l)
      if [ "${HAS_MK:-0}" -le 1 ]; then
        ((ISSUES_FOUND++))
        alert "MISSING INDEX on $db.$tbl (meta_key)"
        explain "Every postmeta query does a full table scan — extremely common on WooCommerce sites"
        sql_fix "ALTER TABLE \`$db\`.\`$tbl\` ADD INDEX IF NOT EXISTS idx_meta_key (meta_key), ADD INDEX IF NOT EXISTS idx_pk_mk (post_id, meta_key);"
      else
        good "$db.$tbl — meta_key index exists"
      fi
    done

    # Check options autoload
    for tbl in $(mysql -e "SHOW TABLES FROM \`$db\`;" -s -N 2>/dev/null | grep "options$"); do
      HAS_AL=$(mysql -e "SHOW INDEX FROM \`$db\`.\`$tbl\` WHERE Column_name='autoload';" \
        2>/dev/null | wc -l)
      if [ "${HAS_AL:-0}" -le 1 ]; then
        ((ISSUES_FOUND++))
        warn "Missing autoload index on $db.$tbl"
        explain "WordPress checks autoload=yes on every page load — index makes this instant"
        sql_fix "ALTER TABLE \`$db\`.\`$tbl\` ADD INDEX IF NOT EXISTS idx_autoload (autoload);"
      else
        good "$db.$tbl — autoload index exists"
      fi

      # Check autoload bloat
      AUTOLOAD_MB=$(mysql -e "
        SELECT ROUND(SUM(LENGTH(option_value))/1024/1024,2)
        FROM \`$db\`.\`$tbl\`
        WHERE autoload='yes';" -s -N 2>/dev/null)
      AUTOLOAD_MB=${AUTOLOAD_MB:-0}
      AL_INT=${AUTOLOAD_MB%.*}; AL_INT=${AL_INT:-0}
      if [ "$AL_INT" -ge 2 ]; then
        ((ISSUES_FOUND++))
        alert "${AUTOLOAD_MB}MB of autoloaded options in $db.$tbl — BLOATED"
        explain "Every WP page load reads ALL autoloaded options into memory. ${AUTOLOAD_MB}MB is excessive"
        fix "Find the bloat: SELECT option_name, ROUND(LENGTH(option_value)/1024,1) AS kb FROM \`$db\`.\`$tbl\` WHERE autoload='yes' ORDER BY LENGTH(option_value) DESC LIMIT 20;"
        fix "Disable autoload for large plugin data that doesn't need to load on every page"
      fi
    done

    # Check posts table index
    for tbl in $(mysql -e "SHOW TABLES FROM \`$db\`;" -s -N 2>/dev/null | grep -E "^.+posts$"); do
      HAS_PT=$(mysql -e "SHOW INDEX FROM \`$db\`.\`$tbl\` WHERE Column_name='post_type';" \
        2>/dev/null | wc -l)
      if [ "${HAS_PT:-0}" -le 1 ]; then
        warn "Missing post_type index on $db.$tbl"
        explain "Queries filtering by post_type (common in WooCommerce) do full scans"
        sql_fix "ALTER TABLE \`$db\`.\`$tbl\` ADD INDEX IF NOT EXISTS idx_type_status (post_type, post_status);"
      fi
    done

    # ActionScheduler bloat check
    for tbl in $(mysql -e "SHOW TABLES FROM \`$db\`;" -s -N 2>/dev/null | grep "actionscheduler_actions$"); do
      AS_COUNT=$(mysql -e "
        SELECT COUNT(*) FROM \`$db\`.\`$tbl\`
        WHERE status IN ('complete','failed');" -s -N 2>/dev/null)
      AS_COUNT=${AS_COUNT:-0}
      [[ "$AS_COUNT" =~ ^[0-9]+$ ]] || AS_COUNT=0
      if [ "$AS_COUNT" -gt 10000 ]; then
        ((ISSUES_FOUND++))
        alert "$AS_COUNT completed/failed ActionScheduler rows in $db — needs pruning"
        explain "WooCommerce ActionScheduler accumulates millions of old rows, slowing every job query"
        sql_fix "DELETE FROM \`$db\`.\`$tbl\` WHERE status IN ('complete','failed') AND scheduled_date_gmt < NOW()-INTERVAL 7 DAY LIMIT 50000;"
        fix "Run the DELETE above weekly via cron, or enable WooCommerce → Status → Tools → Clean up ActionScheduler"
      fi
    done
  done
else
  warn "No databases found with prefix: $DB_PREFIX_GUESS"
fi

# ════════════════════════════════════════════════════════════
#  SECTION 5 — FINAL SUMMARY
# ════════════════════════════════════════════════════════════
section "5.  FINAL SUMMARY"

echo ""
kv "  User:"              "$USERNAME"
kv "  Issues found:"      "$ISSUES_FOUND"
kv "  Active processes:"  "$PROC_COUNT"
kv "  CPU usage:"         "${CPU_SUM}%"
kv "  RAM usage:"         "${MEM_SUM_MB}MB"
echo ""

if [ "$ISSUES_FOUND" -eq 0 ]; then
  good "No critical issues found for $USERNAME"
else
  alert "$ISSUES_FOUND issue(s) found — review sections above for fixes"
fi

echo ""
echo -e "  ${BOLD}Quick actions:${RESET}"
echo -e "  ${DIM}# Kill all processes for this user${RESET}"
echo -e "  ${CYAN}  pkill -9 -u $USERNAME${RESET}"
echo ""
echo -e "  ${DIM}# Tighten LVE limits${RESET}"
echo -e "  ${CYAN}  lvectl set $USERNAME --speed=50 --pmem=256M --maxEntryProcs=5 && lvectl apply $USERNAME${RESET}"
echo ""
echo -e "  ${DIM}# Scan for malware${RESET}"
echo -e "  ${CYAN}  imunify360-agent malware scan --username $USERNAME${RESET}"
echo ""
echo -e "  ${DIM}# Suspend if needed${RESET}"
echo -e "  ${CYAN}  /scripts/suspendacct $USERNAME${RESET}"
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