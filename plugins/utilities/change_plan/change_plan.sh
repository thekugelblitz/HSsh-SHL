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
#  cPanel Bulk Plan Migration Script
#  Changes all accounts on OLD_PLAN to NEW_PLAN via whmapi1
# ============================================================

# --- Colors ---
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
BOLD='\033[1m'
RESET='\033[0m'

echo -e "${CYAN}${BOLD}"
echo "=================================================="
echo "      cPanel Bulk Plan Migration Script           "
echo "=================================================="
echo -e "${RESET}"

# --- Prompt for plan names ---
read -rp "$(echo -e ${BOLD}Enter the OLD plan name: ${RESET})" OLD_PLAN
if [[ -z "$OLD_PLAN" ]]; then
    echo -e "${RED}[ERROR] Old plan name cannot be empty.${RESET}"
    exit 1
fi

read -rp "$(echo -e ${BOLD}Enter the NEW plan name: ${RESET})" NEW_PLAN
if [[ -z "$NEW_PLAN" ]]; then
    echo -e "${RED}[ERROR] New plan name cannot be empty.${RESET}"
    exit 1
fi

echo ""
echo -e "${YELLOW}Searching for accounts on plan: ${BOLD}${OLD_PLAN}${RESET}"

# --- Find all accounts with the old plan ---
ACCOUNTS=$(grep -l "^PLAN=${OLD_PLAN}" /var/cpanel/users/* 2>/dev/null | xargs -n1 basename)

if [[ -z "$ACCOUNTS" ]]; then
    echo -e "${RED}[INFO] No accounts found with plan '${OLD_PLAN}'. Exiting.${RESET}"
    exit 0
fi

# --- Show found accounts ---
ACCOUNT_COUNT=$(echo "$ACCOUNTS" | wc -l)
echo -e "${GREEN}Found ${BOLD}${ACCOUNT_COUNT}${RESET}${GREEN} account(s):${RESET}"
echo "$ACCOUNTS" | while read -r acct; do
    echo -e "  ${CYAN}→ ${acct}${RESET}"
done

echo ""
echo -e "${YELLOW}${BOLD}WARNING:${RESET}${YELLOW} All listed accounts will be migrated from '${OLD_PLAN}' to '${NEW_PLAN}'.${RESET}"
read -rp "$(echo -e ${BOLD}Proceed? [yes/no]: ${RESET})" CONFIRM

if [[ "$CONFIRM" != "yes" ]]; then
    echo -e "${RED}Aborted by user.${RESET}"
    exit 0
fi

echo ""
echo -e "${BOLD}Starting migration...${RESET}"
echo "--------------------------------------------------"

SUCCESS=0
FAILED=0
FAILED_LIST=()

# --- Loop through each account and change package ---
while IFS= read -r USERNAME; do
    echo -ne "  Changing plan for ${BOLD}${USERNAME}${RESET} ... "

    OUTPUT=$(whmapi1 --output=jsonpretty changepackage user="$USERNAME" pkg="$NEW_PLAN" 2>&1)
    RESULT=$(echo "$OUTPUT" | grep -o '"result" : [0-9]*' | awk '{print $3}')
    REASON=$(echo "$OUTPUT" | grep -o '"reason" : "[^"]*"' | cut -d'"' -f4)

    if [[ "$RESULT" == "1" && "$REASON" == "OK" ]]; then
        echo -e "${GREEN}SUCCESS${RESET}"
        ((SUCCESS++))
    else
        echo -e "${RED}FAILED${RESET} — ${REASON:-unknown error}"
        ((FAILED++))
        FAILED_LIST+=("$USERNAME")
    fi

done <<< "$ACCOUNTS"

# --- Summary ---
echo "--------------------------------------------------"
echo -e "${BOLD}Migration Complete.${RESET}"
echo -e "  ${GREEN}✔ Successful: ${SUCCESS}${RESET}"
echo -e "  ${RED}✘ Failed:     ${FAILED}${RESET}"

if [[ ${#FAILED_LIST[@]} -gt 0 ]]; then
    echo ""
    echo -e "${RED}Failed accounts:${RESET}"
    for acct in "${FAILED_LIST[@]}"; do
        echo -e "  ${RED}→ ${acct}${RESET}"
    done
fi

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