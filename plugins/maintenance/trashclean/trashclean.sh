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

#############################################
# cPanel Trash Cleaner
# Cleans ONLY:
#  - Email .Trash folders
#  - cPanel File Manager .trash
#############################################

DATE=$(date +"%Y%m%d-%H%M%S")
LOGFILE=${HSSH_JOB_LOG:-/dev/stdout}

echo "=========================================" | tee -a $LOGFILE
echo "cPanel Trash Cleanup Started: $(date)" | tee -a $LOGFILE
echo "=========================================" | tee -a $LOGFILE

TOTAL_BEFORE=0
TOTAL_AFTER=0
TOTAL_SAVED=0

# Detect all home partitions dynamically
HOME_PARTITIONS=$(awk '$3 ~ /^ext|xfs/ && $2 ~ /^\/home/ {print $2}' /proc/mounts | sort -u)

# If /home not detected in mount list, add manually
if ! echo "$HOME_PARTITIONS" | grep -q "^/home$"; then
    HOME_PARTITIONS="/home $HOME_PARTITIONS"
fi

for HOME in $HOME_PARTITIONS
do
    echo "" | tee -a $LOGFILE
    echo "Scanning partition: $HOME" | tee -a $LOGFILE

    for USERDIR in $HOME/*
    do
        [ -d "$USERDIR" ] || continue

        USER=$(basename "$USERDIR")

        BEFORE_SIZE=$(du -sb "$USERDIR" 2>/dev/null | awk '{print $1}')
        BEFORE_SIZE=${BEFORE_SIZE:-0}

        echo "Processing user: $USER" | tee -a $LOGFILE

        ##################################
        # Clean Email Trash
        ##################################
        MAILPATH="$USERDIR/mail"

        if [ -d "$MAILPATH" ]; then
            find "$MAILPATH" -type d -name ".Trash" 2>/dev/null | while read TRASHDIR
            do
                echo "  Cleaning Mail Trash: $TRASHDIR" | tee -a $LOGFILE

                chmod -R u+w "$TRASHDIR" 2>/dev/null

                rm -rf "$TRASHDIR/cur/"* "$TRASHDIR/new/"* "$TRASHDIR/tmp/"* 2>>$LOGFILE
            done
        fi

        ##################################
        # Clean cPanel File Manager Trash
        ##################################
        FM_TRASH="$USERDIR/.trash"

        if [ -d "$FM_TRASH" ]; then
            echo "  Cleaning File Manager Trash: $FM_TRASH" | tee -a $LOGFILE

            chmod -R u+w "$FM_TRASH" 2>/dev/null
            rm -rf "$FM_TRASH/"* 2>>$LOGFILE
        fi

        ##################################
        # Calculate space reclaimed
        ##################################
        AFTER_SIZE=$(du -sb "$USERDIR" 2>/dev/null | awk '{print $1}')
        AFTER_SIZE=${AFTER_SIZE:-0}

        SAVED=$((BEFORE_SIZE-AFTER_SIZE))
        [ $SAVED -lt 0 ] && SAVED=0

        TOTAL_BEFORE=$((TOTAL_BEFORE+BEFORE_SIZE))
        TOTAL_AFTER=$((TOTAL_AFTER+AFTER_SIZE))
        TOTAL_SAVED=$((TOTAL_SAVED+SAVED))

        SAVED_MB=$(awk "BEGIN {printf \"%.2f\", $SAVED/1024/1024}")

        echo "  Freed: ${SAVED_MB} MB" | tee -a $LOGFILE

    done
done

TOTAL_MB=$(awk "BEGIN {printf \"%.2f\", $TOTAL_SAVED/1024/1024/1024}")

echo "" | tee -a $LOGFILE
echo "=========================================" | tee -a $LOGFILE
echo "Cleanup Completed: $(date)" | tee -a $LOGFILE
echo "Total Space Freed: $TOTAL_MB GB" | tee -a $LOGFILE
echo "Log File: $LOGFILE" | tee -a $LOGFILE
echo "=========================================" | tee -a $LOGFILE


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