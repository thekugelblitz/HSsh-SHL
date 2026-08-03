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

DURATION=300
INTERVAL=5

TMP_PROC="/tmp/mysql_proc.$$"
TMP_QUERY="/tmp/mysql_query.$$"
TMP_DB="/tmp/mysql_db.$$"
TMP_USER="/tmp/mysql_user.$$"
TMP_TABLE="/tmp/mysql_table.$$"

echo "=============================================="
echo " MySQL Shared Hosting Abuse Investigator"
echo "=============================================="
echo "Monitoring Duration : $DURATION seconds"
echo "Sampling Interval   : $INTERVAL seconds"
echo "Started             : $(date)"
echo "=============================================="
echo

touch $TMP_PROC $TMP_QUERY $TMP_DB $TMP_USER $TMP_TABLE

END=$((SECONDS + DURATION))

while [ $SECONDS -lt $END ]
do

mysql -N -e "
SELECT USER,DB,COMMAND,INFO
FROM information_schema.processlist
WHERE USER NOT IN ('system user','event_scheduler')
AND INFO IS NOT NULL;" 2>/dev/null >> $TMP_QUERY

mysql -N -e "
SELECT USER,COMMAND
FROM information_schema.processlist
WHERE USER NOT IN ('system user','event_scheduler');" 2>/dev/null >> $TMP_PROC

sleep $INTERVAL

done

echo
echo "=============================================="
echo " MySQL Connection Summary"
echo "=============================================="

TOTAL=$(wc -l < $TMP_PROC)
SLEEP=$(grep -c Sleep $TMP_PROC)
QUERY=$(grep -c Query $TMP_PROC)

echo "Total Samples        : $TOTAL"
echo "Sleeping Connections : $SLEEP"
echo "Active Queries       : $QUERY"

echo
echo "=============================================="
echo " Top MySQL Users"
echo "=============================================="

awk '{print $1}' $TMP_PROC | sort | uniq -c | sort -nr | head -20

echo
echo "=============================================="
echo " Top Databases"
echo "=============================================="

awk '{print $2}' $TMP_QUERY | sort | uniq -c | sort -nr | head -20

echo
echo "=============================================="
echo " Top cPanel Accounts (DB Prefix)"
echo "=============================================="

awk '{print $2}' $TMP_QUERY | cut -d'_' -f1 | sort | uniq -c | sort -nr | head -20

echo
echo "=============================================="
echo " Top Query Types"
echo "=============================================="

awk '{print $4}' $TMP_QUERY | awk '{print $1}' | sort | uniq -c | sort -nr | head -20

echo
echo "=============================================="
echo " Top Tables Hit"
echo "=============================================="

grep -oP '(?<=from )\w+' $TMP_QUERY 2>/dev/null | sort | uniq -c | sort -nr | head -20

echo
echo "=============================================="
echo " Most Repeated Queries"
echo "=============================================="

cut -d' ' -f4- $TMP_QUERY | sed 's/[0-9]\+/N/g' | sort | uniq -c | sort -nr | head -20

echo
echo "=============================================="
echo " Possible WordPress Abuse Detection"
echo "=============================================="

grep -Ei "wp_|woocommerce|elementor|postmeta|options" $TMP_QUERY | wc -l | awk '{print "WordPress related queries :", $1}'

echo
echo "=============================================="
echo " Domain Level Analysis (Apache/LiteSpeed)"
echo "=============================================="

if [ -d /usr/local/apache/domlogs ]; then
    tail -n 20000 /usr/local/apache/domlogs/* 2>/dev/null | \
    awk '{print $1}' | sort | uniq -c | sort -nr | head -15
else
    echo "Domlogs not available"
fi

echo
echo "=============================================="
echo " Investigation Completed"
echo "=============================================="

rm -f $TMP_PROC $TMP_QUERY $TMP_DB $TMP_USER $TMP_TABLE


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