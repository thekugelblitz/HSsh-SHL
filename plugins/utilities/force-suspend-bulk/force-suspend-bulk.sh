#!/bin/bash
set -euo pipefail

LOG_FILE="/root/force_suspend.log"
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

