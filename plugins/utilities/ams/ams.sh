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

RAND_ID=$((RANDOM % 90 + 10))
SCREEN_NAME="ams$RAND_ID"
WORKDIR="/root/ams_sessions"
mkdir -p "$WORKDIR"
SESSION_FILE="$WORKDIR/session_$SCREEN_NAME.sh"

cat > "$SESSION_FILE" <<'EOF'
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
LOGDIR="/root/ams_logs"
mkdir -p "$LOGDIR"
LOGFILE=${HSSH_JOB_LOG:-/dev/stdout}

log() {
    echo -e "[`date '+%F %T'`] $*" | tee -a "$LOGFILE"
}

check_csf() {
    if [ -x "/usr/sbin/csf" ] && grep -q "^TESTING = \"0\"" /etc/csf/csf.conf; then
        return 0
    else
        return 1
    fi
}

whitelist_ip() {
    local ip="$1"
    local reason="$2"
    if check_csf; then
        /usr/sbin/csf -a "$ip" "$reason - $(date '+%F %T')" >> "$LOGFILE" 2>&1
        log "✅ CSF: Whitelisted IP [$ip] - $reason"
    else
        log "⚠️ CSF not detected or disabled - Skipping whitelist"
    fi
}

get_ip_from_host() {
    local input="$1"
    echo "$input" | grep -Eo '([0-9]{1,3}\.){3}[0-9]{1,3}' || dig +short "$input" | grep -Eo '([0-9]{1,3}\.){3}[0-9]{1,3}' | head -n1
}

select_owner() {
    echo -e "\n🔐 Choose ownership for migrated account:"
    echo "0) root"
    local i=1
    mapfile -t resellers < <(awk -F: '{print $1}' /var/cpanel/resellers)
    for user in "${resellers[@]}"; do
        echo "$i) $user"
        ((i++))
    done
    echo "$i) Create new reseller with same username"
    read -p "Your choice: " choice
    if [[ "$choice" == "0" ]]; then
        echo "root"
    elif [[ "$choice" -ge 1 && "$choice" -le "${#resellers[@]}" ]]; then
        echo "${resellers[$((choice-1))]}"
    else
        echo "newreseller"
    fi
}

manual_restore() {
    read -p "Enter full filename (e.g., /cpmove-user.tar.gz): " file
    [[ ! -f "$file" ]] && { log "❌ File $file not found"; return; }
    owner=$(select_owner)
    /scripts/restorepkg --force "$file" >> "$LOGFILE" 2>&1
    [[ "$owner" != "root" ]] && /usr/local/cpanel/scripts/moduserowners "$owner" "${file/*cpmove-/}" >> "$LOGFILE"
    log "✅ Restore completed for $file"
}

transfer_remote_cpanel() {
    read -p "Remote Hostname/IP: " remote
    read -p "cPanel Username: " user
    read -s -p "Password: " pass; echo

    remote_clean=$(echo "$remote" | sed 's/:.*//g')
    ip=$(get_ip_from_host "$remote_clean")
    whitelist_ip "$ip" "Remote cPanel Transfer"

    SESSION_ID="ams_transfer_$(date +%Y%m%d%H%M%S)$RANDOM"
    log "🚀 Transferring $user from $remote via WHM..."
    /usr/local/cpanel/bin/transfer_account \
        --remote-hostname="$remote_clean" \
        --remote-user="$user" \
        --remote-pass="$pass" \
        --remote-root=0 \
        --overwrite \
        --preserve-home \
        --session="$SESSION_ID" >> "$LOGFILE" 2>&1

    log "🔗 Track at: https://$(hostname -f):2087/scripts5/transfer_session?transfer_session_id=$SESSION_ID"
}

download_cpmove_and_restore() {
    read -p "Remote IP/Host: " remote
    read -p "Remote cPanel Username: " user
    read -s -p "Password: " pass; echo
    read -p "Exact path of cpmove file on remote (/home/cpmove-user.tar.gz): " remfile

    ip=$(get_ip_from_host "$remote")
    whitelist_ip "$ip" "Download cpmove from remote"

    TMPNAME="/cpmove-$user.tar.gz"
    log "⬇️ Downloading $remfile from $remote to $TMPNAME..."

    curl -u "$user:$pass" "ftp://$remote/$remfile" -o "$TMPNAME"
    if [[ $? -eq 0 && -f "$TMPNAME" ]]; then
        log "✅ Download complete. Starting restore..."
        manual_restore "$TMPNAME"
    else
        log "❌ Download failed"
    fi
}

bulk_reseller_migrate() {
    read -p "Enter path to reseller migration file: " file
    [[ ! -f "$file" ]] && { log "❌ File not found: $file"; return; }

    mapfile -t lines < "$file"
    remote="${lines[0]}"
    pass="${lines[1]}"
    reseller="${lines[2]}"
    accounts=("${lines[@]:3}")

    ip=$(get_ip_from_host "$remote")
    whitelist_ip "$ip" "Bulk migration: $reseller"

    for acct in "${accounts[@]}"; do
        (
            SESSION_ID="reseller_${reseller}_${acct}_$(date +%s)$RANDOM"
            log "➡️ Migrating $acct..."
            /usr/local/cpanel/bin/transfer_account \
                --remote-hostname="$remote" \
                --remote-user="$acct" \
                --remote-pass="$pass" \
                --remote-root=0 \
                --overwrite \
                --preserve-home \
                --session="$SESSION_ID" >> "$LOGFILE" 2>&1

            log "🔗 https://$(hostname -f):2087/scripts5/transfer_session?transfer_session_id=$SESSION_ID"
        ) &
        [[ $(jobs -r -p | wc -l) -ge 5 ]] && wait -n
    done
    wait
    log "✅ Bulk migration complete."
}

menu() {
    while true; do
        echo -e "\n========== 💻 WHM Migration Menu =========="
        echo "1) Manual cpmove restore (already uploaded)"
        echo "2) Transfer from Remote cPanel Account (via WHM)"
        echo "3) Bulk WHM Reseller Migration (via file)"
        echo "4) Download cpmove file from remote server & restore"
        echo "5) Exit"
        echo "==========================================="
        read -p "Select an option [1-5]: " opt
        case "$opt" in
            1) manual_restore ;;
            2) transfer_remote_cpanel ;;
            3) bulk_reseller_migrate ;;
            4) download_cpmove_and_restore ;;
            5) log "Exiting..."; break ;;
            *) log "❌ Invalid option selected." ;;
        esac
    done
}

menu
EOF

chmod +x "$SESSION_FILE"
screen -dmS "$SCREEN_NAME" bash "$SESSION_FILE"
echo "✅ AMS launched in screen: $SCREEN_NAME"
echo "➡️ Attach using: screen -r $SCREEN_NAME"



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