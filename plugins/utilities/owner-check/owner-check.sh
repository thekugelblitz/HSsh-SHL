#!/bin/bash
set -euo pipefail

# Function to check the owner of a cPanel account
function check_account_owner() {
    local username="$1"
    local account_info=$(whmapi1 accountsummary user="$username")

    # Check if the line 'owner: root' is present in the response
    if [[ "$account_info" =~ 'owner: root' ]]; then
        echo "Account '$username' is owned by root."
    else
        echo "Account '$username' is not owned by root (Reseller owned)."
    fi
}

# Prompt the user for the cPanel username
echo -n "Enter the cPanel username: "
read username

# Call the function to check the account owner
check_account_owner "$username"

