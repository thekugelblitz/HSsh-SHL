#!/bin/bash
set -euo pipefail
# File: remove_user_dbs.sh

MYSQL_DIR="/var/lib/mysql"
USER_LIST="/root/list_of_users-2025-07-05"    # Change this to your actual file path
LOGFILE="/var/log/remove_user_dbs-$(date +%F-%H%M%S).log"

echo "==== Deletion Started at $(date) ====" | tee -a "$LOGFILE"
cd "$MYSQL_DIR" || { echo "Failed to cd to $MYSQL_DIR"; exit 1; }

while read -r USER; do
    [[ -z "$USER" ]] && continue  # Skip empty lines

    echo "Processing user: $USER" | tee -a "$LOGFILE"
    # List all DB dirs/files for this user
    for db in ${USER}_*; do
        # Check existence and skip system or special files
        if [[ -e "$db" ]]; then
            # Double-check it's not a system file/dir
            case "$db" in
                mysql*|performance_schema*|information_schema*|aria_log*|ibdata*|ib_logfile*|tc.log|undo*|binlog.*|ibtmp1|*.pem|*.crt|*.key)
                    echo "  [SKIP] $db (system file/dir)" | tee -a "$LOGFILE"
                    ;;
                *)
                    echo "  [DELETE] $db" | tee -a "$LOGFILE"
                    rm -rf "$db"
                    if [[ $? -eq 0 ]]; then
                        echo "  [OK] Deleted $db" | tee -a "$LOGFILE"
                    else
                        echo "  [ERROR] Failed to delete $db" | tee -a "$LOGFILE"
                    fi
                    ;;
            esac
        fi
    done
done < "$USER_LIST"

echo "==== Deletion Finished at $(date) ====" | tee -a "$LOGFILE"
echo "Logfile: $LOGFILE"
