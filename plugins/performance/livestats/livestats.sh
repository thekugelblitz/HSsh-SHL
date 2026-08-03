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
# =============================================================================
# livestats.sh - Server Health Monitor Daemon & Live Dashboard
# For cPanel/WHM + CloudLinux + LiteSpeed/Apache servers
# Version: 1.0.0
# =============================================================================
# Usage:
#   livestats.sh install          Install as systemd service
#   livestats.sh start            Start the daemon
#   livestats.sh stop             Stop the daemon
#   livestats.sh restart          Restart the daemon
#   livestats.sh status           Show daemon status + quick stats
#   livestats.sh live             Live dashboard (5s refresh)
#   livestats.sh dashboard [30m|1h|3h|6h|12h|24h|7d|30d]
#   livestats.sh report   [30m|1h|3h|6h|12h|24h|7d|30d]
#   livestats.sh top              Top resource consumers right now
#   livestats.sh alerts           Show recent alerts
#   livestats.sh rotate           Manually rotate/purge old logs
# =============================================================================

set -eo pipefail
IFS=$'\n\t'

# =============================================================================
# CONFIGURATION
# =============================================================================
readonly VERSION="1.0.0"
readonly SCRIPT_NAME="livestats"
readonly SCRIPT_PATH="$(readlink -f "$0")"

# Paths
readonly DATA_DIR="/var/lib/livestats"
readonly LOG_DIR="/var/lib/livestats/data"
readonly CURRENT_DAT="${DATA_DIR}/current.dat"
readonly PREV_DAT="${DATA_DIR}/prev.dat"
readonly ALERTS_LOG="${DATA_DIR}/alerts.log"
readonly DAEMON_LOG="/var/log/livestats.log"
readonly PID_FILE="/var/run/livestats.pid"
readonly SERVICE_FILE="/etc/systemd/system/livestats.service"

# Tuning
readonly COLLECT_INTERVAL=30      # Seconds between collections
readonly FORCE_WRITE_INTERVAL=300 # Force log write every 5 minutes
readonly RETENTION_DAYS=30        # Delete data older than this
readonly ALERT_MAX_LINES=500      # Keep last N alerts
readonly DASHBOARD_REFRESH=5      # Dashboard refresh seconds

# Thresholds for change detection (skip write if delta < threshold)
readonly THRESH_LOAD="1.0"
readonly THRESH_CPU=5
readonly THRESH_MEM_GB="1"
readonly THRESH_SQL_CONN=10
readonly THRESH_SQL_QPS=100
readonly THRESH_LSPHP=15

# CSV header - defines all collected fields
readonly CSV_HEADER="ts,la1,la5,la15,cpu_us,cpu_sy,cpu_wa,cpu_id,cpu_ni,mem_total,mem_used,mem_free,mem_avail,swap_used,swap_total,disk_rkb,disk_wkb,disk_util,net_est,net_tw,net_syn,net_fin,sql_conn,sql_max_conn,sql_run,sql_qps,sql_slow,sql_created,lsphp_cnt,lsphp_top1_user,lsphp_top1_cnt,lsphp_top2_user,lsphp_top2_cnt,imunify_scan,maldet_scan,cron_cnt,wget_cnt,oom_count,csf_blocks,lve_top_cpu_user,lve_top_mem_user"

# Colors
if [ -t 1 ]; then
    RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
    CYAN='\033[0;36m'; BLUE='\033[0;34m'; MAGENTA='\033[0;35m'
    WHITE='\033[1;37m'; BOLD='\033[1m'; DIM='\033[2m'
    RESET='\033[0m'; BG_RED='\033[41m'; BG_GREEN='\033[42m'
    BG_BLUE='\033[44m'; BG_DARK='\033[0;100m'
else
    RED='' GREEN='' YELLOW='' CYAN='' BLUE='' MAGENTA=''
    WHITE='' BOLD='' DIM='' RESET='' BG_RED='' BG_GREEN=''
    BG_BLUE='' BG_DARK=''
fi

# =============================================================================
# UTILITY FUNCTIONS
# =============================================================================
_log() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*" >> "$DAEMON_LOG"; }
_err() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] ERROR: $*" >> "$DAEMON_LOG"; }

_ensure_dirs() {
    mkdir -p "$DATA_DIR" "$LOG_DIR"
    chmod 750 "$DATA_DIR" "$LOG_DIR"
}

_today_log() { echo "${LOG_DIR}/$(date '+%Y-%m-%d').csv"; }

_ts_to_log() {
    local ts="$1"
    date -d "@${ts}" '+%Y-%m-%d' 2>/dev/null || date -r "$ts" '+%Y-%m-%d' 2>/dev/null
}

_clamp() {
    local val="$1" min="$2" max="$3"
    awk -v v="$val" -v mn="$min" -v mx="$max" 'BEGIN{if(v<mn)v=mn;if(v>mx)v=mx;print v}'
}

# ASCII mini bar (0-100 -> 10 chars)
_bar() {
    local pct="${1:-0}"
    local width="${2:-10}"
    local filled
    filled=$(awk -v p="$pct" -v w="$width" 'BEGIN{x=int(p*w/100);if(x>w)x=w;print x}')
    local empty=$(( width - filled ))
    local bar=""
    local i
    for (( i=0; i<filled; i++ )); do bar="${bar}#"; done
    for (( i=0; i<empty; i++ )); do bar="${bar}."; done
    echo "$bar"
}

# Color a percentage value
_pct_color() {
    local val="${1:-0}"
    local warn="${2:-70}" crit="${3:-90}"
    local pct
    pct=$(echo "$val" | awk '{printf "%d", $1}')
    if [ "$pct" -ge "$crit" ] 2>/dev/null; then
        echo -e "${RED}${val}%${RESET}"
    elif [ "$pct" -ge "$warn" ] 2>/dev/null; then
        echo -e "${YELLOW}${val}%${RESET}"
    else
        echo -e "${GREEN}${val}%${RESET}"
    fi
}

_load_color() {
    local val="${1:-0}" cpus="${2:-32}"
    local warn crit
    warn=$(echo "$cpus" | awk '{print $1 * 0.7}')
    crit=$(echo "$cpus" | awk '{print $1 * 1.0}')
    local cmp
    cmp=$(awk -v v="$val" -v c="$crit" -v w="$warn" 'BEGIN{if(v>=c)print "crit";else if(v>=w)print "warn";else print "ok"}')
    case "$cmp" in
        crit) echo -e "${RED}${val}${RESET}" ;;
        warn) echo -e "${YELLOW}${val}${RESET}" ;;
        *)    echo -e "${GREEN}${val}${RESET}" ;;
    esac
}

# =============================================================================
# METRIC COLLECTION
# =============================================================================

# Global state for delta calculations
_PREV_CPU_TOTAL=0; _PREV_CPU_IDLE=0
_PREV_CPU_USER=0; _PREV_CPU_SYS=0; _PREV_CPU_WAIT=0; _PREV_CPU_NICE=0
_PREV_DISK_RSECT=0; _PREV_DISK_WSECT=0; _PREV_DISK_MS=0
_PREV_SQL_QUESTIONS=0; _PREV_SQL_TS=0
_PREV_OOM_COUNT=0
_LAST_WRITE_TS=0

_get_cpu_stats() {
    local line user nice sys idle wait irq sirq steal
    read -r _ user nice sys idle wait irq sirq steal _ < /proc/stat 2>/dev/null || {
        echo "0 0 0 0 0"; return
    }
    local total=$(( user + nice + sys + idle + wait + irq + sirq + steal ))
    local delta_total=$(( total - _PREV_CPU_TOTAL ))
    local delta_idle=$(( idle - _PREV_CPU_IDLE ))
    local delta_user=$(( user - _PREV_CPU_USER ))
    local delta_sys=$(( sys - _PREV_CPU_SYS ))
    local delta_wait=$(( wait - _PREV_CPU_WAIT ))
    local delta_nice=$(( nice - _PREV_CPU_NICE ))

    _PREV_CPU_TOTAL=$total; _PREV_CPU_IDLE=$idle
    _PREV_CPU_USER=$user; _PREV_CPU_SYS=$sys
    _PREV_CPU_WAIT=$wait; _PREV_CPU_NICE=$nice

    if [ "$delta_total" -le 0 ]; then echo "0 0 0 0 0"; return; fi

    awk -v dt="$delta_total" -v du="$delta_user" -v ds="$delta_sys" \
        -v dw="$delta_wait" -v dn="$delta_nice" -v di="$delta_idle" \
    'BEGIN {
        us=int(du*100/dt); sy=int(ds*100/dt)
        wa=int(dw*100/dt); ni=int(dn*100/dt)
        id=int(di*100/dt)
        print us, sy, wa, id, ni
    }'
}

_get_mem_stats() {
    awk '
    /^MemTotal/  {total=$2}
    /^MemFree/   {free=$2}
    /^MemAvailable/ {avail=$2}
    /^Buffers/   {buf=$2}
    /^Cached/    {cache=$2}
    /^SwapTotal/ {stotal=$2}
    /^SwapFree/  {sfree=$2}
    END {
        used = total - free - buf - cache
        sused = stotal - sfree
        printf "%.1f %.1f %.1f %.1f %.1f %.1f\n",
            total/1048576, used/1048576, free/1048576,
            avail/1048576, sused/1048576, stotal/1048576
    }' /proc/meminfo 2>/dev/null || echo "0 0 0 0 0 0"
}

_get_disk_stats() {
    # Find main disk (sda or vda or nvme0n1)
    local disk
    disk=$(lsblk -nd --output NAME,TYPE 2>/dev/null | awk '$2=="disk"{print $1;exit}')
    [ -z "$disk" ] && disk="sda"

    local line
    line=$(grep " ${disk} " /proc/diskstats 2>/dev/null | head -1)
    if [ -z "$line" ]; then echo "0 0 0"; return; fi

    local rsect wsect ms_io
    rsect=$(echo "$line" | awk '{print $6}')
    wsect=$(echo "$line" | awk '{print $10}')
    ms_io=$(echo "$line" | awk '{print $13}')

    local d_r=$(( rsect - _PREV_DISK_RSECT ))
    local d_w=$(( wsect - _PREV_DISK_WSECT ))
    local d_ms=$(( ms_io - _PREV_DISK_MS ))

    _PREV_DISK_RSECT=$rsect; _PREV_DISK_WSECT=$wsect; _PREV_DISK_MS=$ms_io

    awk -v dr="$d_r" -v dw="$d_w" -v dms="$d_ms" -v interval="$COLLECT_INTERVAL" \
    'BEGIN {
        rkb = (dr * 512) / 1024 / interval
        wkb = (dw * 512) / 1024 / interval
        util = (dms / (interval * 1000)) * 100
        if(util > 100) util = 100
        printf "%d %d %d\n", rkb, wkb, util
    }'
}

_get_net_stats() {
    local est tw syn fin
    est=0; tw=0; syn=0; fin=0
    if command -v ss &>/dev/null; then
        local ss_out
        ss_out=$(ss -tn state all 2>/dev/null | awk 'NR>1{print $1}')
        est=$(echo "$ss_out" | grep -c "^ESTAB" 2>/dev/null || echo 0)
        tw=$(echo "$ss_out"  | grep -c "^TIME-WAIT" 2>/dev/null || echo 0)
        syn=$(echo "$ss_out" | grep -c "^SYN-RECV" 2>/dev/null || echo 0)
        fin=$(echo "$ss_out" | grep -c "^FIN-WAIT" 2>/dev/null || echo 0)
    fi
    echo "$est $tw $syn $fin"
}

_get_mysql_stats() {
    local status
    if ! status=$(mysqladmin status 2>/dev/null); then
        echo "0 0 0 0 0 0 0"
        return
    fi
    local conn threads_run slow created
    conn=$(echo "$status"        | grep -oP 'Threads:\s+\K[0-9]+' || echo 0)
    threads_run=$(mysql -Nse "SHOW GLOBAL STATUS LIKE 'Threads_running'" 2>/dev/null | awk '{print $2}' || echo 0)
    slow=$(echo "$status"        | grep -oP 'Slow queries:\s+\K[0-9]+' || echo 0)
    created=$(mysql -Nse "SHOW GLOBAL STATUS LIKE 'Threads_created'" 2>/dev/null | awk '{print $2}' || echo 0)
    local questions
    questions=$(mysql -Nse "SHOW GLOBAL STATUS LIKE 'Questions'" 2>/dev/null | awk '{print $2}' || echo 0)
    local max_conn
    max_conn=$(mysql -Nse "SHOW VARIABLES LIKE 'max_connections'" 2>/dev/null | awk '{print $2}' || echo 500)

    local now_ts
    now_ts=$(date +%s)
    local qps=0
    if [ "$_PREV_SQL_TS" -gt 0 ] 2>/dev/null && [ "$_PREV_SQL_QUESTIONS" -gt 0 ] 2>/dev/null; then
        local d_q=$(( questions - _PREV_SQL_QUESTIONS ))
        local d_t=$(( now_ts - _PREV_SQL_TS ))
        [ "$d_t" -gt 0 ] && qps=$(( d_q / d_t ))
    fi
    _PREV_SQL_QUESTIONS=$questions
    _PREV_SQL_TS=$now_ts

    echo "$conn $max_conn $threads_run $qps $slow $created"
}

_get_lsphp_stats() {
    local total top1_user top1_cnt top2_user top2_cnt
    total=$(ps aux 2>/dev/null | grep -c '[l]sphp' || echo 0)

    local top_users
    top_users=$(ps aux 2>/dev/null | grep '[l]sphp' | awk '{print $1}' | sort | uniq -c | sort -rn | head -3)
    top1_user=$(echo "$top_users" | awk 'NR==1{print $2}')
    top1_cnt=$(echo "$top_users"  | awk 'NR==1{print $1}')
    top2_user=$(echo "$top_users" | awk 'NR==2{print $2}')
    top2_cnt=$(echo "$top_users"  | awk 'NR==2{print $1}')

    top1_user="${top1_user:-none}"; top1_cnt="${top1_cnt:-0}"
    top2_user="${top2_user:-none}"; top2_cnt="${top2_cnt:-0}"

    echo "$total $top1_user $top1_cnt $top2_user $top2_cnt"
}

_get_security_stats() {
    # Imunify360 active scan
    local imunify_scan=0 maldet_scan=0 csf_blocks=0

    if ps aux 2>/dev/null | grep -q '[a]i-bolit.*--resident'; then
        imunify_scan=1
    fi

    if ps aux 2>/dev/null | grep -q '[m]aldet.*-b '; then
        maldet_scan=1
    fi

    if command -v csf &>/dev/null; then
        csf_blocks=$(csf -l 2>/dev/null | grep -c "^IP:" || echo 0)
    fi

    echo "$imunify_scan $maldet_scan $csf_blocks"
}

_get_oom_count() {
    local count
    count=$(dmesg 2>/dev/null | grep -c 'oom-kill' || echo 0)
    local delta=$(( count - _PREV_OOM_COUNT ))
    [ "$delta" -lt 0 ] && delta=0
    _PREV_OOM_COUNT=$count
    echo "$delta"
}

_get_lve_stats() {
    local top_cpu_user="none" top_mem_user="none"
    if command -v lveinfo &>/dev/null; then
        local info
        info=$(lveinfo --period=5m --display-username --limit=3 2>/dev/null || echo "")
        if [ -n "$info" ]; then
            top_cpu_user=$(echo "$info" | awk 'NR>2 && $2!="aCPU"{print $2; exit}' || echo "none")
            top_mem_user=$(echo "$info" | awk 'NR>2 && $11!="PMemF"{gsub(/[^0-9]/,"",$11); if($11+0>0){print $2; exit}}' || echo "none")
        fi
    fi
    echo "$top_cpu_user $top_mem_user"
}

_get_cron_stats() {
    local cron_cnt wget_cnt
    cron_cnt=$(ps aux 2>/dev/null | grep -c '[C]ROND\|/crond ' || echo 0)
    wget_cnt=$(ps aux 2>/dev/null | grep -c '[w]get' || echo 0)
    echo "$cron_cnt $wget_cnt"
}

# Main collection function - returns pipe-delimited metric string
collect_metrics() {
    local ts
    ts=$(date +%s)

    local la1 la5 la15
    read -r la1 la5 la15 _ _ < /proc/loadavg

    local cpu_us cpu_sy cpu_wa cpu_id cpu_ni
    read -r cpu_us cpu_sy cpu_wa cpu_id cpu_ni < <(_get_cpu_stats)

    local mem_total mem_used mem_free mem_avail swap_used swap_total
    read -r mem_total mem_used mem_free mem_avail swap_used swap_total < <(_get_mem_stats)

    local disk_rkb disk_wkb disk_util
    read -r disk_rkb disk_wkb disk_util < <(_get_disk_stats)

    local net_est net_tw net_syn net_fin
    read -r net_est net_tw net_syn net_fin < <(_get_net_stats)

    local sql_conn sql_max sql_run sql_qps sql_slow sql_created
    read -r sql_conn sql_max sql_run sql_qps sql_slow sql_created < <(_get_mysql_stats)

    local lsphp_cnt lsphp_t1u lsphp_t1c lsphp_t2u lsphp_t2c
    read -r lsphp_cnt lsphp_t1u lsphp_t1c lsphp_t2u lsphp_t2c < <(_get_lsphp_stats)

    local imunify_scan maldet_scan csf_blocks
    read -r imunify_scan maldet_scan csf_blocks < <(_get_security_stats)

    local cron_cnt wget_cnt
    read -r cron_cnt wget_cnt < <(_get_cron_stats)

    local oom_count
    oom_count=$(_get_oom_count)

    local lve_cpu_user lve_mem_user
    read -r lve_cpu_user lve_mem_user < <(_get_lve_stats)

    # Write current.dat for live dashboard reads
    cat > "${CURRENT_DAT}.tmp" <<EOF
ts=${ts}
la1=${la1}
la5=${la5}
la15=${la15}
cpu_us=${cpu_us}
cpu_sy=${cpu_sy}
cpu_wa=${cpu_wa}
cpu_id=${cpu_id}
cpu_ni=${cpu_ni}
mem_total=${mem_total}
mem_used=${mem_used}
mem_free=${mem_free}
mem_avail=${mem_avail}
swap_used=${swap_used}
swap_total=${swap_total}
disk_rkb=${disk_rkb}
disk_wkb=${disk_wkb}
disk_util=${disk_util}
net_est=${net_est}
net_tw=${net_tw}
net_syn=${net_syn}
net_fin=${net_fin}
sql_conn=${sql_conn}
sql_max=${sql_max}
sql_run=${sql_run}
sql_qps=${sql_qps}
sql_slow=${sql_slow}
sql_created=${sql_created}
lsphp_cnt=${lsphp_cnt}
lsphp_top1_user=${lsphp_t1u}
lsphp_top1_cnt=${lsphp_t1c}
lsphp_top2_user=${lsphp_t2u}
lsphp_top2_cnt=${lsphp_t2c}
imunify_scan=${imunify_scan}
maldet_scan=${maldet_scan}
cron_cnt=${cron_cnt}
wget_cnt=${wget_cnt}
oom_count=${oom_count}
csf_blocks=${csf_blocks}
lve_top_cpu_user=${lve_cpu_user}
lve_top_mem_user=${lve_mem_user}
EOF
    mv "${CURRENT_DAT}.tmp" "$CURRENT_DAT"

    # Return as CSV line
    echo "${ts},${la1},${la5},${la15},${cpu_us},${cpu_sy},${cpu_wa},${cpu_id},${cpu_ni},${mem_total},${mem_used},${mem_free},${mem_avail},${swap_used},${swap_total},${disk_rkb},${disk_wkb},${disk_util},${net_est},${net_tw},${net_syn},${net_fin},${sql_conn},${sql_max},${sql_run},${sql_qps},${sql_slow},${sql_created},${lsphp_cnt},${lsphp_t1u},${lsphp_t1c},${lsphp_t2u},${lsphp_t2c},${imunify_scan},${maldet_scan},${cron_cnt},${wget_cnt},${oom_count},${csf_blocks},${lve_cpu_user},${lve_mem_user}"
}

# Check if metrics changed enough to justify a log write
_should_write() {
    local new_line="$1"
    local now_ts
    now_ts=$(date +%s)

    # Force write every FORCE_WRITE_INTERVAL seconds (heartbeat)
    local elapsed=$(( now_ts - _LAST_WRITE_TS ))
    [ "$elapsed" -ge "$FORCE_WRITE_INTERVAL" ] && return 0

    [ ! -f "$PREV_DAT" ] && return 0

    local prev_line
    prev_line=$(cat "$PREV_DAT" 2>/dev/null || echo "")
    [ -z "$prev_line" ] && return 0

    # Compare key fields using awk
    awk -v new="$new_line" -v old="$prev_line" \
        -v tla="$THRESH_LOAD" -v tcpu="$THRESH_CPU" \
        -v tmem="$THRESH_MEM_GB" -v tsql="$THRESH_SQL_CONN" \
        -v tqps="$THRESH_SQL_QPS" -v tlsp="$THRESH_LSPHP" \
    'BEGIN {
        n=split(new,na,","); m=split(old,oa,",")
        # la1=2, cpu_us=5, mem_used=11, sql_conn=23, sql_qps=26, lsphp=29
        # imunify=34, maldet=35, oom=38
        d_la   = na[2]+0 - oa[2]+0; if(d_la<0)d_la=-d_la
        d_cpu  = na[5]+0 - oa[5]+0; if(d_cpu<0)d_cpu=-d_cpu
        d_mem  = na[11]+0 - oa[11]+0; if(d_mem<0)d_mem=-d_mem
        d_conn = na[23]+0 - oa[23]+0; if(d_conn<0)d_conn=-d_conn
        d_qps  = na[26]+0 - oa[26]+0; if(d_qps<0)d_qps=-d_qps
        d_lsp  = na[29]+0 - oa[29]+0; if(d_lsp<0)d_lsp=-d_lsp
        d_imu  = na[34]+0 - oa[34]+0; if(d_imu<0)d_imu=-d_imu
        d_mld  = na[35]+0 - oa[35]+0; if(d_mld<0)d_mld=-d_mld
        d_oom  = na[38]+0
        if(d_la>=tla+0 || d_cpu>=tcpu+0 || d_mem>=tmem+0 ||
           d_conn>=tsql+0 || d_qps>=tqps+0 || d_lsp>=tlsp+0 ||
           d_imu>0 || d_mld>0 || d_oom>0) {
            exit 0  # changed - should write
        }
        exit 1  # no change - skip
    }' && return 0 || return 1
}

# Write alert to alerts log
_write_alert() {
    local severity="$1" msg="$2"
    local ts
    ts=$(date '+%Y-%m-%d %H:%M:%S')
    echo "${ts}|${severity}|${msg}" >> "$ALERTS_LOG"

    # Trim to last ALERT_MAX_LINES lines
    if [ -f "$ALERTS_LOG" ]; then
        local lines
        lines=$(wc -l < "$ALERTS_LOG")
        if [ "$lines" -gt "$ALERT_MAX_LINES" ]; then
            tail -n "$ALERT_MAX_LINES" "$ALERTS_LOG" > "${ALERTS_LOG}.tmp"
            mv "${ALERTS_LOG}.tmp" "$ALERTS_LOG"
        fi
    fi
}

# Check metric thresholds and generate alerts
_check_alerts() {
    [ ! -f "$CURRENT_DAT" ] && return
    source "$CURRENT_DAT" 2>/dev/null || return

    # Load alert
    local cpus
    cpus=$(nproc 2>/dev/null || echo 32)
    local load_crit
    load_crit=$(awk -v c="$cpus" 'BEGIN{print c*1.5}')
    if awk -v l="${la1:-0}" -v c="$load_crit" 'BEGIN{exit (l+0 < c+0)}'; then
        _write_alert "CRIT" "Load average critically high: ${la1} (${cpus} CPUs)"
    fi

    # Swap alert
    if awk -v s="${swap_used:-0}" 'BEGIN{exit (s+0 < 2)}'; then
        _write_alert "WARN" "Swap usage high: ${swap_used}GB used"
    fi

    # OOM alert
    if [ "${oom_count:-0}" -gt 0 ]; then
        _write_alert "CRIT" "OOM killer fired ${oom_count} times in last ${COLLECT_INTERVAL}s"
    fi

    # MySQL connection alert
    local conn_pct
    if [ "${sql_max:-0}" -gt 0 ] && [ "${sql_conn:-0}" -gt 0 ]; then
        conn_pct=$(awk -v c="${sql_conn}" -v m="${sql_max}" 'BEGIN{printf "%d", c*100/m}')
        if [ "$conn_pct" -ge 85 ]; then
            _write_alert "WARN" "MySQL connections high: ${sql_conn}/${sql_max} (${conn_pct}%)"
        fi
    fi

    # Active security scans during business hours
    local hour
    hour=$(date +%H)
    if [ "${imunify_scan:-0}" -eq 1 ] && [ "$hour" -ge 8 ] && [ "$hour" -le 20 ]; then
        _write_alert "INFO" "Imunify360 scan active during business hours (load impact)"
    fi

    # wget flood
    if [ "${wget_cnt:-0}" -gt 50 ]; then
        _write_alert "WARN" "High wget process count: ${wget_cnt} (possible cron flood)"
    fi
}

# =============================================================================
# DATA STORAGE & RETRIEVAL
# =============================================================================

_write_log() {
    local line="$1"
    local log_file
    log_file=${HSSH_JOB_LOG:-/dev/stdout}

    # Write header if new file
    if [ ! -f "$log_file" ]; then
        echo "$CSV_HEADER" > "$log_file"
    fi

    echo "$line" >> "$log_file"
    echo "$line" > "$PREV_DAT"
    _LAST_WRITE_TS=$(date +%s)
}

# Get log files covering a time period
_get_log_files_for_period() {
    local period="$1"
    local now_ts
    now_ts=$(date +%s)
    local start_ts

    case "$period" in
        30m) start_ts=$(( now_ts - 1800 )) ;;
        1h)  start_ts=$(( now_ts - 3600 )) ;;
        3h)  start_ts=$(( now_ts - 10800 )) ;;
        6h)  start_ts=$(( now_ts - 21600 )) ;;
        12h) start_ts=$(( now_ts - 43200 )) ;;
        24h) start_ts=$(( now_ts - 86400 )) ;;
        7d)  start_ts=$(( now_ts - 604800 )) ;;
        30d) start_ts=$(( now_ts - 2592000 )) ;;
        *)   start_ts=$(( now_ts - 3600 )) ;;
    esac

    # Find relevant log files
    find "$LOG_DIR" -name "*.csv" -newer /dev/null 2>/dev/null | sort | while read -r f; do
        local fdate
        fdate=$(basename "$f" .csv)
        local fts
        fts=$(date -d "$fdate 00:00:00" +%s 2>/dev/null || echo 0)
        local fts_end=$(( fts + 86400 ))
        # Include file if its date range overlaps our period
        if [ "$fts_end" -ge "$start_ts" ] && [ "$fts" -le "$now_ts" ]; then
            echo "$f"
        fi
    done

    echo "$start_ts"  # Last line is start_ts for awk filtering
}

# Aggregate stats for a period - returns key stats
_aggregate_period() {
    local period="$1"
    local now_ts
    now_ts=$(date +%s)
    local start_ts

    case "$period" in
        30m) start_ts=$(( now_ts - 1800 )) ;;
        1h)  start_ts=$(( now_ts - 3600 )) ;;
        3h)  start_ts=$(( now_ts - 10800 )) ;;
        6h)  start_ts=$(( now_ts - 21600 )) ;;
        12h) start_ts=$(( now_ts - 43200 )) ;;
        24h) start_ts=$(( now_ts - 86400 )) ;;
        7d)  start_ts=$(( now_ts - 604800 )) ;;
        30d) start_ts=$(( now_ts - 2592000 )) ;;
        *)   start_ts=$(( now_ts - 3600 )) ;;
    esac

    # Find and aggregate log files
    find "$LOG_DIR" -name "*.csv" 2>/dev/null | sort | xargs cat 2>/dev/null | \
    awk -v st="$start_ts" -v nt="$now_ts" -F',' '
    NR==1 || $1=="ts" { next }  # skip headers
    $1+0 < st+0 || $1+0 > nt+0 { next }  # filter by time
    {
        n++
        la1_sum  += $2+0; if($2+0 > la1_max)  la1_max=$2+0;
        cpu_sum  += $5+0; if($5+0 > cpu_max)  cpu_max=$5+0;
        wa_sum   += $7+0; if($7+0 > wa_max)   wa_max=$7+0;
        mem_sum  += $11+0; if($11+0 > mem_max) mem_max=$11+0;
        sw_sum   += $14+0; if($14+0 > sw_max)  sw_max=$14+0;
        rkb_sum  += $16+0; if($16+0 > rkb_max) rkb_max=$16+0;
        wkb_sum  += $17+0; if($17+0 > wkb_max) wkb_max=$17+0;
        net_est_sum += $19+0; if($19+0 > net_max) net_max=$19+0;
        tw_sum   += $20+0; if($20+0 > tw_max)  tw_max=$20+0;
        conn_sum += $23+0; if($23+0 > conn_max) conn_max=$23+0;
        run_sum  += $25+0; if($25+0 > run_max)  run_max=$25+0;
        qps_sum  += $26+0; if($26+0 > qps_max)  qps_max=$26+0;
        lsp_sum  += $29+0; if($29+0 > lsp_max)  lsp_max=$29+0;
        oom_total += $38+0;
        if($34+0>0) imu_active++;
        if($35+0>0) mld_active++;
        ts_first = (n==1 ? $1 : ts_first)
        ts_last  = $1
    }
    END {
        if(n==0){print "NO_DATA"; exit}
        printf "samples=%d\n", n
        printf "ts_first=%s\n", ts_first
        printf "ts_last=%s\n", ts_last
        printf "la1_avg=%.2f la1_max=%.2f\n", la1_sum/n, la1_max
        printf "cpu_avg=%d cpu_max=%d\n", cpu_sum/n, cpu_max
        printf "iowait_avg=%d iowait_max=%d\n", wa_sum/n, wa_max
        printf "mem_avg=%.1f mem_max=%.1f\n", mem_sum/n, mem_max
        printf "swap_avg=%.1f swap_max=%.1f\n", sw_sum/n, sw_max
        printf "disk_rkb_avg=%d disk_rkb_max=%d\n", rkb_sum/n, rkb_max
        printf "disk_wkb_avg=%d disk_wkb_max=%d\n", wkb_sum/n, wkb_max
        printf "net_est_avg=%d net_est_max=%d\n", net_est_sum/n, net_max
        printf "net_tw_avg=%d net_tw_max=%d\n", tw_sum/n, tw_max
        printf "sql_conn_avg=%d sql_conn_max=%d\n", conn_sum/n, conn_max
        printf "sql_run_avg=%d sql_run_max=%d\n", run_sum/n, run_max
        printf "sql_qps_avg=%d sql_qps_max=%d\n", qps_sum/n, qps_max
        printf "lsphp_avg=%d lsphp_max=%d\n", lsp_sum/n, lsp_max
        printf "oom_total=%d\n", oom_total
        printf "imunify_scan_pct=%d\n", (n>0 ? imu_active*100/n : 0)
        printf "maldet_scan_pct=%d\n", (n>0 ? mld_active*100/n : 0)
    }'
}

# =============================================================================
# LOG ROTATION
# =============================================================================
rotate_logs() {
    local deleted=0
    local cutoff_ts
    cutoff_ts=$(date -d "${RETENTION_DAYS} days ago" +%s 2>/dev/null || \
                date -v -"${RETENTION_DAYS}"d +%s 2>/dev/null || echo 0)

    find "$LOG_DIR" -name "*.csv" 2>/dev/null | while read -r f; do
        local fdate
        fdate=$(basename "$f" .csv)
        local fts
        fts=$(date -d "$fdate" +%s 2>/dev/null || echo 0)
        if [ "$fts" -lt "$cutoff_ts" ] && [ "$fts" -gt 0 ]; then
            rm -f "$f"
            _log "Rotated old log: $f"
            deleted=$(( deleted + 1 ))
        fi
    done

    # Compress files older than 7 days
    find "$LOG_DIR" -name "*.csv" -mtime +7 2>/dev/null | while read -r f; do
        gzip -f "$f" 2>/dev/null && _log "Compressed: $f"
    done

    echo "Log rotation complete. Files older than ${RETENTION_DAYS} days removed."
}

# =============================================================================
# DAEMON MANAGEMENT
# =============================================================================
daemon_start() {
    if [ -f "$PID_FILE" ]; then
        local old_pid
        old_pid=$(cat "$PID_FILE" 2>/dev/null)
        if kill -0 "$old_pid" 2>/dev/null; then
            echo "Daemon already running (PID $old_pid)"
            exit 1
        fi
        rm -f "$PID_FILE"
    fi

    _ensure_dirs

    # Fork to background
    (
        echo $$ > "$PID_FILE"
        _log "Daemon started (PID $$, interval=${COLLECT_INTERVAL}s)"

        # Warm up CPU delta by doing one throwaway read
        _get_cpu_stats > /dev/null
        _get_disk_stats > /dev/null
        sleep 2

        local cycle=0
        while true; do
            local line
            line=$(collect_metrics 2>/dev/null || echo "")

            if [ -n "$line" ]; then
                if _should_write "$line"; then
                    _write_log "$line"
                fi
                _check_alerts
            fi

            # Rotate logs once per day (on cycle ~midnight)
            local hour minute
            hour=$(date +%H); minute=$(date +%M)
            if [ "$hour" -eq 0 ] && [ "$minute" -eq 5 ] && (( cycle % 60 == 0 )); then
                rotate_logs >> "$DAEMON_LOG" 2>&1
            fi

            cycle=$(( cycle + 1 ))
            sleep "$COLLECT_INTERVAL"
        done
    ) &

    disown
    echo "LiveStats daemon started (PID $!)"
    echo "Log: $DAEMON_LOG"
    echo "Data: $LOG_DIR"
}

daemon_stop() {
    if [ ! -f "$PID_FILE" ]; then
        echo "Daemon not running (no PID file)"
        return 1
    fi
    local pid
    pid=$(cat "$PID_FILE" 2>/dev/null)
    if kill -0 "$pid" 2>/dev/null; then
        kill "$pid" 2>/dev/null
        sleep 1
        kill -0 "$pid" 2>/dev/null && kill -9 "$pid" 2>/dev/null
        rm -f "$PID_FILE"
        echo "Daemon stopped (PID $pid)"
    else
        rm -f "$PID_FILE"
        echo "Daemon was not running (stale PID removed)"
    fi
}

daemon_status() {
    echo ""
    if [ -f "$PID_FILE" ]; then
        local pid
        pid=$(cat "$PID_FILE" 2>/dev/null)
        if kill -0 "$pid" 2>/dev/null; then
            echo -e "  Status : ${GREEN}RUNNING${RESET} (PID $pid)"
        else
            echo -e "  Status : ${RED}STOPPED${RESET} (stale PID file)"
        fi
    else
        echo -e "  Status : ${RED}NOT RUNNING${RESET}"
    fi

    if [ -f "$CURRENT_DAT" ]; then
        local age
        age=$(( $(date +%s) - $(stat -c %Y "$CURRENT_DAT" 2>/dev/null || echo 0) ))
        echo -e "  Last update: ${age}s ago"
        echo -e "  Data dir: $LOG_DIR"
        echo -e "  Log files: $(find "$LOG_DIR" -name "*.csv" 2>/dev/null | wc -l) daily files"
        local total_size
        total_size=$(du -sh "$LOG_DIR" 2>/dev/null | cut -f1)
        echo -e "  Storage: $total_size"
    fi
    echo ""
}

# =============================================================================
# LIVE DASHBOARD
# =============================================================================
_read_current() {
    [ -f "$CURRENT_DAT" ] || return 1
    # shellcheck disable=SC1090
    source "$CURRENT_DAT" 2>/dev/null
}

_header_line() {
    local width="${1:-80}"
    printf '+'; printf '%*s' "$((width-2))" '' | tr ' ' '-'; printf '+\n'
}

_section_line() {
    local width="${1:-80}"
    printf '+'; printf '%*s' "$((width-2))" '' | tr ' ' '-'; printf '+\n'
}

_pad_right() {
    local str="$1" width="$2"
    # Strip ANSI codes for length calculation
    local clean
    clean=$(echo -e "$str" | sed 's/\x1b\[[0-9;]*m//g')
    local pad=$(( width - ${#clean} ))
    [ "$pad" -lt 0 ] && pad=0
    printf '%s%*s' "$str" "$pad" ''
}

show_live_dashboard() {
    # Check for data
    if [ ! -f "$CURRENT_DAT" ]; then
        echo -e "${RED}No data available. Is the daemon running?${RESET}"
        echo "Run: $SCRIPT_NAME start"
        return 1
    fi

    local cpus
    cpus=$(nproc 2>/dev/null || echo 32)
    local hostname
    hostname=$(hostname -s 2>/dev/null || echo "server")

    tput civis 2>/dev/null  # hide cursor
    trap 'tput cnorm 2>/dev/null; echo ""' EXIT INT TERM

    while true; do
        _read_current 2>/dev/null || { sleep 2; continue; }

        local now
        now=$(date '+%Y-%m-%d %H:%M:%S')
        local uptime_str
        uptime_str=$(uptime -p 2>/dev/null | sed 's/up //' || echo "?")

        # Terminal width
        local tw
        tw=$(tput cols 2>/dev/null || echo 110)
        [ "$tw" -lt 90 ] && tw=90

        tput clear 2>/dev/null

        # === HEADER ===
        local title=" LIVESTATS v${VERSION}  |  ${hostname}  |  ${now}  |  up ${uptime_str} "
        echo -e "${BG_BLUE}${WHITE}${BOLD}$(printf '%-*s' "$tw" "$title")${RESET}"

        local half=$(( (tw - 3) / 2 ))

        # === ROW 1: SYSTEM | MYSQL ===
        _header_line "$tw"

        # Load bar
        local la1_pct
        la1_pct=$(awk -v l="${la1:-0}" -v c="$cpus" 'BEGIN{printf "%d", l*100/c}')
        local la1_col
        la1_col=$(_load_color "${la1:-0}" "$cpus")

        local mem_pct
        mem_pct=$(awk -v u="${mem_used:-0}" -v t="${mem_total:-1}" 'BEGIN{printf "%d", u*100/t}')

        # SQL connection pct
        local sql_pct
        sql_pct=$(awk -v c="${sql_conn:-0}" -v m="${sql_max:-500}" 'BEGIN{if(m>0)printf "%d", c*100/m; else print 0}')

        printf "| ${BOLD}%-*s${RESET}  |  ${BOLD}%-*s${RESET}|\n" \
               $(( half - 4 )) "SYSTEM" $(( half - 3 )) "MYSQL / DATABASE"

        printf "| Load: %-6s [%-10s] %3s%%   " \
               "${la1:-?}" "$(_bar "$la1_pct" 10)" "$la1_pct"
        printf "| Conn: %4s/%-4s [%-8s] %3s%%  |\n" \
               "${sql_conn:-0}" "${sql_max:-500}" "$(_bar "$sql_pct" 8)" "$sql_pct"

        printf "| CPU:  us=%3s%% sy=%3s%% wa=%3s%%    " \
               "${cpu_us:-0}" "${cpu_sy:-0}" "${cpu_wa:-0}"
        local run_col
        run_col="${sql_run:-0}"
        [ "${sql_run:-0}" -gt 10 ] && run_col="${YELLOW}${sql_run}${RESET}"
        printf "| Threads_running: %-4s  QPS: %-6s|\n" \
               "$run_col" "${sql_qps:-0}"

        printf "| RAM:  %5.1fG/%-5.1fG [%-10s] %3s%% " \
               "${mem_used:-0}" "${mem_total:-0}" "$(_bar "$mem_pct" 10)" "$mem_pct"
        printf "| Slow queries total: %-12s|\n" "${sql_slow:-0}"

        local swap_pct=0
        if awk -v st="${swap_total:-0}" 'BEGIN{exit (st+0 > 0)}'; then
            swap_pct=0
        else
            swap_pct=$(awk -v u="${swap_used:-0}" -v t="${swap_total:-1}" \
                       'BEGIN{printf "%d", u*100/t}')
        fi
        printf "| Swap: %5.1fG/%-5.1fG [%-10s] %3s%%  " \
               "${swap_used:-0}" "${swap_total:-0}" "$(_bar "$swap_pct" 10)" "$swap_pct"

        local sql_created_note=""
        [ "${sql_created:-0}" -gt 1000 ] && sql_created_note="${YELLOW}HIGH${RESET}"
        printf "| Threads_created: %-6s %6s   |\n" "${sql_created:-0}" "$sql_created_note"

        # === ROW 2: DISK | NETWORK ===
        _section_line "$tw"
        printf "| ${BOLD}%-*s${RESET}  |  ${BOLD}%-*s${RESET}|\n" \
               $(( half - 4 )) "DISK I/O" $(( half - 3 )) "NETWORK CONNECTIONS"

        local disk_util_color="${disk_util:-0}"
        [ "${disk_util:-0}" -ge 80 ] && disk_util_color="${RED}${disk_util}${RESET}"
        [ "${disk_util:-0}" -ge 50 ] && [ "${disk_util:-0}" -lt 80 ] && disk_util_color="${YELLOW}${disk_util}${RESET}"

        printf "| Read:  %7d KB/s   [%-10s]    " \
               "${disk_rkb:-0}" "$(_bar "${disk_util:-0}" 10)"
        printf "| ESTABLISHED: %-8s                 |\n" "${net_est:-0}"

        printf "| Write: %7d KB/s   Util: %3s%%       " \
               "${disk_wkb:-0}" "$disk_util_color"

        local tw_col="${net_tw:-0}"
        [ "${net_tw:-0}" -gt 1000 ] && tw_col="${YELLOW}${net_tw}${RESET}"
        printf "| TIME_WAIT:   %-8s SYN_RECV: %-4s |\n" "$tw_col" "${net_syn:-0}"

        # === ROW 3: LITESPEED/PHP | SECURITY ===
        _section_line "$tw"
        printf "| ${BOLD}%-*s${RESET}  |  ${BOLD}%-*s${RESET}|\n" \
               $(( half - 4 )) "LITESPEED / PHP WORKERS" $(( half - 3 )) "SECURITY"

        local lsp_col="${lsphp_cnt:-0}"
        [ "${lsphp_cnt:-0}" -gt 300 ] && lsp_col="${RED}${lsphp_cnt}${RESET}"
        [ "${lsphp_cnt:-0}" -gt 200 ] && [ "${lsphp_cnt:-0}" -le 300 ] && lsp_col="${YELLOW}${lsphp_cnt}${RESET}"

        printf "| lsphp workers: %-5s                   " "$lsp_col"

        local imu_status="${DIM}idle${RESET}"
        [ "${imunify_scan:-0}" -eq 1 ] && imu_status="${YELLOW}ACTIVE${RESET}"
        printf "| Imunify360 scan: %-20s |\n" "$imu_status"

        printf "| Top user 1: %-12s (%3s workers)  " \
               "${lsphp_top1_user:-none}" "${lsphp_top1_cnt:-0}"

        local mld_status="${DIM}idle${RESET}"
        [ "${maldet_scan:-0}" -eq 1 ] && mld_status="${YELLOW}ACTIVE${RESET}"
        printf "| Maldet scan:     %-20s |\n" "$mld_status"

        printf "| Top user 2: %-12s (%3s workers)  " \
               "${lsphp_top2_user:-none}" "${lsphp_top2_cnt:-0}"

        local csf_col="${csf_blocks:-0}"
        [ "${csf_blocks:-0}" -gt 100 ] && csf_col="${RED}${csf_blocks}${RESET}"
        printf "| CSF blocked IPs: %-20s |\n" "$csf_col"

        printf "| Cron procs: %-4s   wget procs: %-6s  " \
               "${cron_cnt:-0}" "${wget_cnt:-0}"

        local oom_col="${DIM}none${RESET}"
        [ "${oom_count:-0}" -gt 0 ] && oom_col="${RED}${oom_count} EVENTS${RESET}"
        printf "| OOM kills (last %ds): %-14s |\n" "$COLLECT_INTERVAL" "$oom_col"

        # === ROW 4: LVE | ALERTS ===
        _section_line "$tw"
        printf "| ${BOLD}%-*s${RESET}  |  ${BOLD}%-*s${RESET}|\n" \
               $(( half - 4 )) "LVE / CLOUDLINUX" $(( half - 3 )) "RECENT ALERTS"

        printf "| Top CPU fault user: %-22s " "${lve_top_cpu_user:-none}"

        local last_alert
        last_alert=$(tail -1 "$ALERTS_LOG" 2>/dev/null | cut -d'|' -f1,3 || echo "none")
        printf "| %-*s|\n" $(( half - 2 )) "${last_alert:0:$((half-3))}"

        printf "| Top MEM fault user: %-22s " "${lve_top_mem_user:-none}"

        local second_alert
        second_alert=$(tail -2 "$ALERTS_LOG" 2>/dev/null | head -1 | cut -d'|' -f1,3 || echo "")
        printf "| %-*s|\n" $(( half - 2 )) "${second_alert:0:$((half-3))}"

        # === FOOTER ===
        _section_line "$tw"
        local data_age=$(( $(date +%s) - ${ts:-0} ))
        printf "| ${DIM}Data age: %3ds  |  Interval: %ds  |  " \
               "$data_age" "$COLLECT_INTERVAL"
        printf "[l]ive  [q]uit  [1]30m [2]1h [3]3h [4]6h [5]12h [6]24h [7]7d [8]30d${RESET}"
        printf '%*s|\n' $(( tw - 104 )) ''
        _header_line "$tw"

        # Non-blocking key read (5s timeout)
        local key=""
        if read -t "$DASHBOARD_REFRESH" -sn1 key 2>/dev/null; then
            case "$key" in
                q|Q) tput cnorm 2>/dev/null; echo ""; return 0 ;;
                1) show_history_dashboard "30m"; return ;;
                2) show_history_dashboard "1h"; return ;;
                3) show_history_dashboard "3h"; return ;;
                4) show_history_dashboard "6h"; return ;;
                5) show_history_dashboard "12h"; return ;;
                6) show_history_dashboard "24h"; return ;;
                7) show_history_dashboard "7d"; return ;;
                8) show_history_dashboard "30d"; return ;;
            esac
        fi
    done
}

# =============================================================================
# HISTORICAL DASHBOARD
# =============================================================================
show_history_dashboard() {
    local period="${1:-1h}"
    local tw
    tw=$(tput cols 2>/dev/null || echo 110)
    [ "$tw" -lt 90 ] && tw=90

    echo ""
    echo -e "${BG_BLUE}${WHITE}${BOLD}$(printf '%-*s' "$tw" " LIVESTATS - Historical View: $period ")${RESET}"
    echo ""
    echo -e "  ${DIM}Aggregating data for period: ${BOLD}${period}${RESET}${DIM} ...${RESET}"
    echo ""

    local data
    data=$(_aggregate_period "$period" 2>/dev/null)

    if echo "$data" | grep -q "^NO_DATA"; then
        echo -e "  ${YELLOW}No data available for period: ${period}${RESET}"
        echo -e "  ${DIM}The daemon may not have been running during this period.${RESET}"
        echo ""
        echo "Press any key to return..."
        read -sn1
        show_live_dashboard
        return
    fi

    # Parse aggregated data
    local cpus
    cpus=$(nproc 2>/dev/null || echo 32)

    eval "$data" 2>/dev/null || true

    local period_label
    case "$period" in
        30m) period_label="Last 30 Minutes" ;;
        1h)  period_label="Last 1 Hour" ;;
        3h)  period_label="Last 3 Hours" ;;
        6h)  period_label="Last 6 Hours" ;;
        12h) period_label="Last 12 Hours" ;;
        24h) period_label="Last 24 Hours" ;;
        7d)  period_label="Last 7 Days" ;;
        30d) period_label="Last 30 Days" ;;
    esac

    local half=$(( (tw - 3) / 2 ))

    _header_line "$tw"
    printf "| ${BOLD}PERIOD: %-*s${RESET} | ${BOLD}SAMPLES: %-*s${RESET}|\n" \
           $(( half - 11 )) "$period_label" $(( half - 11 )) "${samples:-0} data points"

    # System section
    _section_line "$tw"
    printf "| ${BOLD}%-*s${RESET}  |  ${BOLD}%-*s${RESET}|\n" \
           $(( half - 4 )) "SYSTEM (avg / peak)" $(( half - 3 )) "MYSQL (avg / peak)"

    local la_avg_pct
    la_avg_pct=$(awk -v l="${la1_avg:-0}" -v c="$cpus" 'BEGIN{printf "%d", l*100/c}')
    local la_max_pct
    la_max_pct=$(awk -v l="${la1_max:-0}" -v c="$cpus" 'BEGIN{printf "%d", l*100/c}')

    printf "| Load avg: %-6s  peak: %-6s         " \
           "${la1_avg:-0}" "${la1_max:-0}"
    printf "| Conn avg: %-6s  peak: %-6s         |\n" \
           "${sql_conn_avg:-0}" "${sql_conn_max:-0}"

    printf "| CPU%% avg: %-4s%%   peak: %-4s%%          " \
           "${cpu_avg:-0}" "${cpu_max:-0}"
    printf "| QPS  avg: %-6s  peak: %-6s         |\n" \
           "${sql_qps_avg:-0}" "${sql_qps_max:-0}"

    printf "| IOWait avg: %-3s%%   peak: %-3s%%          " \
           "${iowait_avg:-0}" "${iowait_max:-0}"
    printf "| Threads_running avg: %-3s  peak: %-3s    |\n" \
           "${sql_run_avg:-0}" "${sql_run_max:-0}"

    printf "| RAM avg: %5.1fGB  peak: %5.1fGB         " \
           "${mem_avg:-0}" "${mem_max:-0}"
    printf "| lsphp avg: %-5s  peak: %-5s          |\n" \
           "${lsphp_avg:-0}" "${lsphp_max:-0}"

    printf "| Swap avg: %4.1fGB  peak: %4.1fGB          " \
           "${swap_avg:-0}" "${swap_max:-0}"
    printf "| OOM events total: %-4s                  |\n" \
           "${oom_total:-0}"

    # Disk/Network section
    _section_line "$tw"
    printf "| ${BOLD}%-*s${RESET}  |  ${BOLD}%-*s${RESET}|\n" \
           $(( half - 4 )) "DISK I/O (avg / peak)" $(( half - 3 )) "NETWORK (avg / peak)"

    printf "| Read  avg: %7d KB/s  peak: %7d KB/s  " \
           "${disk_rkb_avg:-0}" "${disk_rkb_max:-0}"
    printf "| ESTAB avg: %-6s  peak: %-6s        |\n" \
           "${net_est_avg:-0}" "${net_est_max:-0}"

    printf "| Write avg: %7d KB/s  peak: %7d KB/s  " \
           "${disk_wkb_avg:-0}" "${disk_wkb_max:-0}"
    printf "| TIME_WAIT avg: %-6s  peak: %-6s    |\n" \
           "${net_tw_avg:-0}" "${net_tw_max:-0}"

    # Security section
    _section_line "$tw"
    printf "| ${BOLD}%-*s${RESET}|\n" $(( tw - 4 )) "SECURITY SCANNING"

    local imu_str="${DIM}not active${RESET}"
    [ "${imunify_scan_pct:-0}" -gt 0 ] && \
        imu_str="${YELLOW}active ${imunify_scan_pct}% of the time${RESET}"
    printf "| Imunify360: %-40s" "$imu_str"

    local mld_str="${DIM}not active${RESET}"
    [ "${maldet_scan_pct:-0}" -gt 0 ] && \
        mld_str="${YELLOW}active ${maldet_scan_pct}% of the time${RESET}"
    printf "  Maldet: %-35s|\n" "$mld_str"

    # Alerts for this period
    _section_line "$tw"
    printf "| ${BOLD}%-*s${RESET}|\n" $(( tw - 4 )) "ALERTS DURING PERIOD"

    if [ -f "$ALERTS_LOG" ]; then
        local alert_count
        alert_count=$(wc -l < "$ALERTS_LOG" 2>/dev/null || echo 0)
        if [ "$alert_count" -gt 0 ]; then
            tail -5 "$ALERTS_LOG" | while IFS='|' read -r ts sev msg; do
                printf "| [%s] ${YELLOW}%-4s${RESET} %-*s|\n" \
                       "$ts" "$sev" $(( tw - 26 )) "${msg:0:$((tw-26))}"
            done
        else
            printf "| %-*s|\n" $(( tw - 4 )) "  No alerts logged"
        fi
    else
        printf "| %-*s|\n" $(( tw - 4 )) "  No alert log found"
    fi

    _header_line "$tw"
    echo ""
    echo -e "  ${DIM}Press [l] for live dashboard, [q] to quit, or [1-8] for other periods${RESET}"

    local key
    read -sn1 key 2>/dev/null
    case "$key" in
        q|Q) return 0 ;;
        1) show_history_dashboard "30m" ;;
        2) show_history_dashboard "1h" ;;
        3) show_history_dashboard "3h" ;;
        4) show_history_dashboard "6h" ;;
        5) show_history_dashboard "12h" ;;
        6) show_history_dashboard "24h" ;;
        7) show_history_dashboard "7d" ;;
        8) show_history_dashboard "30d" ;;
        l|L|*) show_live_dashboard ;;
    esac
}

# =============================================================================
# TEXT REPORT
# =============================================================================
show_report() {
    local period="${1:-1h}"
    local data
    data=$(_aggregate_period "$period" 2>/dev/null)

    echo ""
    echo "=========================================="
    echo " LIVESTATS REPORT - Period: $period"
    echo " Generated: $(date '+%Y-%m-%d %H:%M:%S')"
    echo " Server: $(hostname)"
    echo "=========================================="

    if echo "$data" | grep -q "^NO_DATA"; then
        echo ""
        echo "  No data available for period: $period"
        echo "  Ensure the daemon is running: $SCRIPT_NAME start"
        echo ""
        return 1
    fi

    eval "$data" 2>/dev/null || true

    echo ""
    echo "-- DATA COVERAGE -------------------------"
    echo "  Samples:    ${samples:-0}"
    local start_str end_str
    start_str=$(date -d "@${ts_first:-0}" '+%Y-%m-%d %H:%M:%S' 2>/dev/null || echo "?")
    end_str=$(date -d "@${ts_last:-0}"  '+%Y-%m-%d %H:%M:%S' 2>/dev/null || echo "?")
    echo "  From:       $start_str"
    echo "  To:         $end_str"

    echo ""
    echo "-- SYSTEM --------------------------------"
    echo "  Load avg (avg/peak):     ${la1_avg:-0} / ${la1_max:-0}"
    echo "  CPU user% (avg/peak):    ${cpu_avg:-0}% / ${cpu_max:-0}%"
    echo "  IO wait% (avg/peak):     ${iowait_avg:-0}% / ${iowait_max:-0}%"
    echo "  RAM used (avg/peak):     ${mem_avg:-0}GB / ${mem_max:-0}GB"
    echo "  Swap used (avg/peak):    ${swap_avg:-0}GB / ${swap_max:-0}GB"
    echo "  OOM events:              ${oom_total:-0}"

    echo ""
    echo "-- DISK I/O ------------------------------"
    echo "  Read  (avg/peak):  ${disk_rkb_avg:-0} KB/s / ${disk_rkb_max:-0} KB/s"
    echo "  Write (avg/peak):  ${disk_wkb_avg:-0} KB/s / ${disk_wkb_max:-0} KB/s"

    echo ""
    echo "-- NETWORK -------------------------------"
    echo "  ESTABLISHED (avg/peak):  ${net_est_avg:-0} / ${net_est_max:-0}"
    echo "  TIME_WAIT   (avg/peak):  ${net_tw_avg:-0} / ${net_tw_max:-0}"

    echo ""
    echo "-- MYSQL ---------------------------------"
    echo "  Connections (avg/peak):  ${sql_conn_avg:-0} / ${sql_conn_max:-0}"
    echo "  Threads_run (avg/peak):  ${sql_run_avg:-0} / ${sql_run_max:-0}"
    echo "  QPS         (avg/peak):  ${sql_qps_avg:-0} / ${sql_qps_max:-0}"

    echo ""
    echo "-- LITESPEED/PHP -------------------------"
    echo "  lsphp workers (avg/peak): ${lsphp_avg:-0} / ${lsphp_max:-0}"

    echo ""
    echo "-- SECURITY ------------------------------"
    echo "  Imunify360 scan active:  ${imunify_scan_pct:-0}% of period"
    echo "  Maldet scan active:      ${maldet_scan_pct:-0}% of period"

    echo ""
    echo "-- RECENT ALERTS -------------------------"
    if [ -f "$ALERTS_LOG" ]; then
        tail -10 "$ALERTS_LOG" | while IFS='|' read -r ts sev msg; do
            echo "  [$ts] $sev: $msg"
        done
    else
        echo "  No alerts logged"
    fi

    echo ""
    echo "=========================================="
    echo ""
}

# =============================================================================
# TOP PROCESSES VIEW
# =============================================================================
show_top() {
    echo ""
    echo -e "${BOLD}${CYAN}=== TOP RESOURCE CONSUMERS ===${RESET}  ($(date '+%H:%M:%S'))"
    echo ""

    echo -e "${BOLD}TOP CPU:${RESET}"
    ps aux --sort=-%cpu 2>/dev/null | head -12 | \
    awk 'NR==1{print "  ",$0; next} {printf "  %-12s %5s%% %5s%% %-50s\n", $1, $3, $4, substr($11" "$12" "$13,1,50)}'

    echo ""
    echo -e "${BOLD}TOP RAM:${RESET}"
    ps aux --sort=-%mem 2>/dev/null | head -8 | \
    awk 'NR==1{next} {printf "  %-12s %5s%% %5s%% %-50s\n", $1, $3, $4, substr($11" "$12" "$13,1,50)}'

    echo ""
    echo -e "${BOLD}TOP PHP USERS:${RESET}"
    ps aux 2>/dev/null | grep '[l]sphp' | awk '{print $1}' | sort | uniq -c | sort -rn | head -10 | \
    awk '{printf "  %-20s %4d workers\n", $2, $1}'

    echo ""
    echo -e "${BOLD}ACTIVE SECURITY SCANS:${RESET}"
    if ps aux 2>/dev/null | grep -q '[a]i-bolit'; then
        echo -e "  ${YELLOW}Imunify360 ai-bolit: RUNNING${RESET}"
        ps aux 2>/dev/null | grep '[a]i-bolit' | grep -oP '\-\-path \K\S+' | \
        while read -r p; do echo "    Scanning: $p"; done
    else
        echo -e "  ${DIM}Imunify360: idle${RESET}"
    fi
    if ps aux 2>/dev/null | grep -q '[m]aldet.*-b'; then
        echo -e "  ${YELLOW}Maldet: RUNNING${RESET}"
    else
        echo -e "  ${DIM}Maldet: idle${RESET}"
    fi

    echo ""
    echo -e "${BOLD}ACTIVE CRON/WGET FLOOD CHECK:${RESET}"
    local wget_count
    wget_count=$(ps aux 2>/dev/null | grep -c '[w]get' || echo 0)
    if [ "$wget_count" -gt 20 ]; then
        echo -e "  ${YELLOW}WARNING: $wget_count wget processes running${RESET}"
        ps aux 2>/dev/null | grep '[w]get' | awk '{print $NF}' | sort | uniq -c | sort -rn | head -5 | \
        awk '{printf "  %4dx  %s\n", $1, $2}'
    else
        echo "  wget processes: $wget_count (normal)"
    fi

    echo ""
    echo -e "${BOLD}OOM EVENTS (last 50 dmesg lines):${RESET}"
    local oom_count
    oom_count=$(dmesg 2>/dev/null | tail -200 | grep -c 'oom-kill' || echo 0)
    if [ "$oom_count" -gt 0 ]; then
        echo -e "  ${RED}$oom_count OOM kill events in recent dmesg${RESET}"
        dmesg 2>/dev/null | grep 'oom-kill' | tail -3 | \
        awk '{print "  " $0}'
    else
        echo -e "  ${GREEN}No recent OOM events${RESET}"
    fi
    echo ""
}

# =============================================================================
# ALERTS VIEW
# =============================================================================
show_alerts() {
    local lines="${1:-50}"
    echo ""
    echo -e "${BOLD}${CYAN}=== RECENT ALERTS ===${RESET}"
    echo ""
    if [ ! -f "$ALERTS_LOG" ] || [ ! -s "$ALERTS_LOG" ]; then
        echo -e "  ${DIM}No alerts logged yet.${RESET}"
    else
        tail -"$lines" "$ALERTS_LOG" | while IFS='|' read -r ts sev msg; do
            local col="${RESET}"
            case "$sev" in
                CRIT*) col="${RED}" ;;
                WARN*) col="${YELLOW}" ;;
                INFO*) col="${CYAN}" ;;
            esac
            echo -e "  ${DIM}${ts}${RESET}  ${col}${sev}${RESET}  ${msg}"
        done
    fi
    echo ""
}

# =============================================================================
# SERVICE INSTALLATION
# =============================================================================
install_service() {
    echo ""
    echo "Installing LiveStats as systemd service..."

    # Copy script to /usr/local/bin
    cp "$SCRIPT_PATH" "/usr/local/bin/${SCRIPT_NAME}.sh"
    chmod 750 "/usr/local/bin/${SCRIPT_NAME}.sh"

    # Create symlink
    ln -sf "/usr/local/bin/${SCRIPT_NAME}.sh" "/usr/local/bin/${SCRIPT_NAME}" 2>/dev/null || true

    # Write systemd unit
    cat > "$SERVICE_FILE" <<EOF
[Unit]
Description=LiveStats Server Health Monitor Daemon
After=network.target mysqld.service mariadb.service
Wants=network.target

[Service]
Type=forking
ExecStart=/usr/local/bin/${SCRIPT_NAME}.sh _daemon_run
ExecStop=/usr/local/bin/${SCRIPT_NAME}.sh stop
PIDFile=${PID_FILE}
Restart=on-failure
RestartSec=10
StandardOutput=append:${DAEMON_LOG}
StandardError=append:${DAEMON_LOG}
TimeoutStartSec=30
TimeoutStopSec=10

[Install]
WantedBy=multi-user.target
EOF

    systemctl daemon-reload 2>/dev/null || true
    systemctl enable livestats 2>/dev/null || true

    echo -e "  ${GREEN}Service installed: $SERVICE_FILE${RESET}"
    echo -e "  ${GREEN}Script installed: /usr/local/bin/${SCRIPT_NAME}.sh${RESET}"
    echo ""
    echo "  To start:   systemctl start livestats"
    echo "              OR: livestats start"
    echo "  To enable:  systemctl enable livestats"
    echo "  Dashboard:  livestats live"
    echo ""
    _ensure_dirs
}

# =============================================================================
# USAGE
# =============================================================================
usage() {
    cat <<EOF

${BOLD}LiveStats v${VERSION} - Server Health Monitor${RESET}

${BOLD}Usage:${RESET}
  $SCRIPT_NAME install                  Install as systemd service
  $SCRIPT_NAME start                    Start the collection daemon
  $SCRIPT_NAME stop                     Stop the daemon
  $SCRIPT_NAME restart                  Restart the daemon
  $SCRIPT_NAME status                   Show daemon status
  $SCRIPT_NAME live                     Live dashboard (refreshes every ${DASHBOARD_REFRESH}s)
  $SCRIPT_NAME dashboard [period]       Historical dashboard for period
  $SCRIPT_NAME report    [period]       Text report for period
  $SCRIPT_NAME top                      Top resource consumers now
  $SCRIPT_NAME alerts [N]               Show last N alerts (default 50)
  $SCRIPT_NAME rotate                   Manually rotate/purge old logs

${BOLD}Period options:${RESET}  30m  1h  3h  6h  12h  24h  7d  30d

${BOLD}Examples:${RESET}
  $SCRIPT_NAME live
  $SCRIPT_NAME dashboard 6h
  $SCRIPT_NAME report 24h
  $SCRIPT_NAME alerts 100

${BOLD}Data:${RESET}
  Logs:     $LOG_DIR/YYYY-MM-DD.csv
  Current:  $CURRENT_DAT
  Alerts:   $ALERTS_LOG
  Daemon:   $DAEMON_LOG
  Retention: ${RETENTION_DAYS} days

EOF
}

# =============================================================================
# MAIN
# =============================================================================
main() {
    local cmd="${1:-help}"
    shift 2>/dev/null || true

    # Ensure root for daemon operations
    case "$cmd" in
        install|start|stop|restart|_daemon_run)
            if [ "$(id -u)" -ne 0 ]; then
                echo "ERROR: Must be run as root for daemon operations." >&2
                exit 1
            fi
            ;;
    esac

    case "$cmd" in
        install)
            install_service
            ;;
        start)
            _ensure_dirs
            daemon_start
            ;;
        stop)
            daemon_stop
            ;;
        restart)
            daemon_stop 2>/dev/null || true
            sleep 1
            _ensure_dirs
            daemon_start
            ;;
        status)
            daemon_status
            if [ -f "$CURRENT_DAT" ]; then
                _read_current 2>/dev/null && show_top
            fi
            ;;
        live)
            show_live_dashboard
            ;;
        dashboard)
            local period="${1:-1h}"
            show_history_dashboard "$period"
            ;;
        report)
            local period="${1:-1h}"
            show_report "$period"
            ;;
        top)
            show_top
            ;;
        alerts)
            local n="${1:-50}"
            show_alerts "$n"
            ;;
        rotate)
            _ensure_dirs
            rotate_logs
            ;;
        _daemon_run)
            # Called by systemd - runs in foreground
            _ensure_dirs
            _log "Daemon started via systemd (PID $$, interval=${COLLECT_INTERVAL}s)"
            echo $$ > "$PID_FILE"
            _get_cpu_stats > /dev/null
            _get_disk_stats > /dev/null
            sleep 2
            while true; do
                local line
                line=$(collect_metrics 2>/dev/null || echo "")
                if [ -n "$line" ]; then
                    _should_write "$line" && _write_log "$line"
                    _check_alerts
                fi
                local hour minute
                hour=$(date +%H); minute=$(date +%M)
                if [ "$hour" -eq 0 ] && [ "$minute" -eq 5 ]; then
                    rotate_logs >> "$DAEMON_LOG" 2>&1
                fi
                sleep "$COLLECT_INTERVAL"
            done
            ;;
        help|--help|-h|"")
            usage
            ;;
        *)
            echo "Unknown command: $cmd"
            usage
            exit 1
            ;;
    esac
}

main "$@"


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