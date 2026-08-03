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

LOG_DIR="/usr/local/apache/domlogs"
LINES=5000
DATE=$(date)

print_header() {
echo "=================================================="
echo " Hosting Server Load / DDoS Diagnostic"
echo " Timestamp: $DATE"
echo "=================================================="
echo
}

server_info() {

echo "Server IP Addresses"
hostname -I
echo

echo "System Resources"

CORES=$(nproc)
LOAD=$(uptime | awk -F'load average:' '{print $2}' | awk -F',' '{print $1}')
LOAD_PER_CORE=$(echo "$LOAD $CORES" | awk '{printf "%.2f",$1/$2}')

echo "CPU Cores          : $CORES"
echo "Load Average       : $LOAD"
echo "Load per CPU Core  : $LOAD_PER_CORE"
echo

MEM_TOTAL=$(free -m | awk '/Mem:/ {print $2}')
MEM_USED=$(free -m | awk '/Mem:/ {print $3}')
MEM_AVAIL=$(free -m | awk '/Mem:/ {print $7}')

echo "Memory Total       : ${MEM_TOTAL} MB"
echo "Memory Used        : ${MEM_USED} MB"
echo "Memory Available   : ${MEM_AVAIL} MB"
echo

if (( $(echo "$LOAD_PER_CORE > 1" | bc -l) )); then
    STATUS="HIGH"
else
    STATUS="NORMAL"
fi

echo "Server Load Status : $STATUS"
echo
}

connections() {

echo "Web Traffic"

CONN=$(ss -tn state established '( sport = :80 or sport = :443 )' | wc -l)
echo "Active HTTP/HTTPS Connections: $CONN"

if [ "$CONN" -gt 2000 ]; then
echo "Connection level: HIGH"
else
echo "Connection level: NORMAL"
fi

echo
}

top_ips() {

echo "Top Client IPs"

tail -n $LINES $LOG_DIR/* 2>/dev/null \
| awk '{print $1}' \
| sort | uniq -c | sort -nr | head -20

echo
}

requests_per_ip() {

echo "Top IPs by Requests"

tail -n $LINES $LOG_DIR/* 2>/dev/null \
| awk '{print $1}' \
| sort | uniq -c | sort -nr | head -20

echo
}

top_urls() {

echo "Top Requested URLs"

tail -n $LINES $LOG_DIR/* 2>/dev/null \
| awk '{print $7}' \
| sort | uniq -c | sort -nr | head -20

echo
}

top_domains() {

echo "Domains generating most traffic"

tail -n $LINES $LOG_DIR/* 2>/dev/null \
| awk -F/ '{print $5}' \
| sort | uniq -c | sort -nr | head -20

echo
}

wordpress_attacks() {

echo "WordPress Attack Indicators"

grep -hE "xmlrpc.php|wp-login.php|wp-cron.php" $LOG_DIR/* \
| wc -l

echo
}

network_traffic() {

echo "Network Traffic"

sar -n DEV 1 1 2>/dev/null | grep -E "eth|ens|enp"

echo
}

syn_flood() {

echo "SYN_RECV connections"

netstat -ant | grep SYN_RECV | wc -l

echo
}

mysql_load() {

echo "MySQL Running Queries"

mysqladmin processlist 2>/dev/null | wc -l

echo
}

disk_io() {

echo "Disk IO"

iostat -x 1 1 2>/dev/null

echo
}

lsphp_usage() {

echo "Top lsphp CPU Consumers"

ps -eo user,pid,pcpu,pmem,args --sort=-pcpu \
| grep lsphp | grep -v grep | head -10

echo
}

csf_suggestions() {

echo "Suggested Temporary CSF Blocks"

tail -n $LINES $LOG_DIR/* 2>/dev/null \
| awk '{print $1}' \
| sort | uniq -c | sort -nr | head -10 \
| awk '{print "csf -td "$2" 3600"}'

echo
}

run_all() {

print_header
server_info
connections
top_ips
top_urls
top_domains
requests_per_ip
wordpress_attacks
network_traffic
syn_flood
mysql_load
disk_io
lsphp_usage
csf_suggestions

echo "Scan completed at $(date)"
}

interactive_menu() {

print_header

echo "Select diagnostic options:"
echo
echo "1) Server resources"
echo "2) Web connections"
echo "3) Top client IPs"
echo "4) Requests per IP"
echo "5) Top URLs"
echo "6) Top domains"
echo "7) WordPress attack detection"
echo "8) Network traffic"
echo "9) SYN flood check"
echo "10) MySQL load"
echo "11) Disk IO"
echo "12) Top lsphp usage"
echo "13) CSF block suggestions"
echo "14) Run FULL scan"
echo

read -p "Enter numbers separated by space: " choices

for i in $choices; do
case $i in
1) server_info ;;
2) connections ;;
3) top_ips ;;
4) requests_per_ip ;;
5) top_urls ;;
6) top_domains ;;
7) wordpress_attacks ;;
8) network_traffic ;;
9) syn_flood ;;
10) mysql_load ;;
11) disk_io ;;
12) lsphp_usage ;;
13) csf_suggestions ;;
14) run_all ;;
*) echo "Invalid option: $i" ;;
esac
done
}

case "$1" in

-all)
run_all
;;

-resources)
server_info
;;

-connections)
connections
;;

-ips)
top_ips
;;

-urls)
top_urls
;;

-domains)
top_domains
;;

-wordpress)
wordpress_attacks
;;

-network)
network_traffic
;;

-syn)
syn_flood
;;

-mysql)
mysql_load
;;

-disk)
disk_io
;;

-php)
lsphp_usage
;;

-csf)
csf_suggestions
;;

"")

interactive_menu
;;

*)

echo "Usage:"
echo "./hostdiag.sh -all"
echo "./hostdiag.sh -resources"
echo "./hostdiag.sh -connections"
echo "./hostdiag.sh -ips"
echo "./hostdiag.sh -urls"
echo "./hostdiag.sh -domains"
echo "./hostdiag.sh -wordpress"
echo "./hostdiag.sh -network"
echo "./hostdiag.sh -syn"
echo "./hostdiag.sh -mysql"
echo "./hostdiag.sh -disk"
echo "./hostdiag.sh -php"
echo "./hostdiag.sh -csf"

;;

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