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

# Set the suspension reason
SUSPENSION_REASON="Overdue on Payment"

# Create a log file with the current date and time
current_datetime=$(date +"%Y%m%d%H%M%S")
log_file=${HSSH_JOB_LOG:-/dev/stdout}

# Initialize counters
root_owned_deleted=0
failed_to_delete=0

# Start timestamp
start_time=$(date +%s)

# Interrupt handler
function cleanup() {
    end_time=$(date +%s)
    execution_time=$((end_time - start_time))

    echo ""
    echo "Deletion process completed."
    echo "$root_owned_deleted root-owned accounts deleted."
    echo "$failed_to_delete accounts failed to delete."
    echo "Execution time: $execution_time seconds."
    echo "Log saved in $log_file."
    exit
}

trap cleanup INT

# Create or append to the log file
touch "$log_file"

# Display a header
echo "Auto-Terminate Script"
echo "Suspension Reason: $SUSPENSION_REASON"
echo "----------------------------------"

# List all suspended accounts and show ownership type
echo "Suspended Accounts:"
for account_file in /var/cpanel/suspended/*; do
    # Extract the account username from the file name
    account=$(basename "$account_file")

    # Use 'whmapi1' to get account ownership information
    account_info=$(whmapi1 accountsummary user="$account")

    # Check if the line 'owner: root' is present in the response
    if [[ "$account_info" =~ 'owner: root' ]]; then
        # Display a real-time message
        echo "Deleting root-owned account: $account..."

        # Use 'yes' command to provide a default answer of 'y' (yes)
        yes | /usr/local/cpanel/scripts/removeacct "$account"

        # Check if the deletion was successful
        if [ $? -eq 0 ]; then
            # Increment the deleted count for root-owned accounts
            ((root_owned_deleted++))
            # Log the deleted account
            echo "Root-owned account $account deleted due to suspension reason '$SUSPENSION_REASON'." >> "$log_file"
        else
            # Increment the failed count
            ((failed_to_delete++))
            echo "Failed to delete root-owned account: $account" >> "$log_file"
        fi
    else
        # Account is reseller-owned, do not delete
        echo "Skipping reseller-owned account: $account" >> "$log_file"
    fi
done

# Cleanup and exit
cleanup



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