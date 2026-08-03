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

LOG_FILE=${HSSH_JOB_LOG:-/dev/stdout}
TMP_FILE="/tmp/suspend_entries.$$"
> "$LOG_FILE"

echo "📥 Enter usernames, domains, or subdomains (comma or newline separated)."
echo "➡️ Press Ctrl+D when done:"
cat > "$TMP_FILE"

entries=$(cat "$TMP_FILE" | tr ',' '\n' | sed 's/^[ \t]*//;s/[ \t]*$//' | sort -u)

echo -e "\n🔎 Processing entries..."

for entry in $entries; do
    if [[ -z "$entry" ]]; then continue; fi

    echo -e "\n🔍 Resolving: $entry" | tee -a "$LOG_FILE"

    # Step 1: Try resolving by domain
    USER=$(whmapi1 listaccts search="$entry" searchtype=domain --output=json | jq -r '.data.acct[0].user // empty')

    # Step 2: Try by username
    if [[ -z "$USER" ]]; then
        USER=$(whmapi1 listaccts search="$entry" searchtype=user --output=json | jq -r '.data.acct[0].user // empty')
    fi

    # Step 3: Fallback search by partial match (subdomain, addon, etc.)
    if [[ -z "$USER" ]]; then
        USER=$(whmapi1 listaccts --output=json | jq -r --arg entry "$entry" '.data.acct[] | select(.domain == $entry or .user == $entry or (.domain | contains($entry))) | .user' | head -n 1)
    fi

    if [[ -n "$USER" ]]; then
        echo "✅ Found user: $USER" | tee -a "$LOG_FILE"
        echo "⏳ Running: /usr/local/cpanel/scripts/suspendacct $USER --force"

        /usr/local/cpanel/scripts/suspendacct "$USER" --force >> "$LOG_FILE" 2>&1
        if [[ $? -eq 0 ]]; then
            echo "✔️ Suspended: $USER" | tee -a "$LOG_FILE"
        else
            echo "❌ Suspension failed: $USER" | tee -a "$LOG_FILE"
        fi
    else
        echo "❌ Could not resolve user for entry: $entry" | tee -a "$LOG_FILE"
    fi
done

rm -f "$TMP_FILE"
echo -e "\n📄 All done. Check log: $LOG_FILE"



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