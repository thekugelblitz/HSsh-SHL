#!/bin/bash
set -euo pipefail

# Set the suspension reason
SUSPENSION_REASON="Overdue on Payment"

# Create a log file with the current date and time
current_datetime=$(date +"%Y%m%d%H%M%S")
log_file="auto-terminate-log-$current_datetime.txt"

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

