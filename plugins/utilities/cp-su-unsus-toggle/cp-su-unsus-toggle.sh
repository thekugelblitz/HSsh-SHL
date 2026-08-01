#!/bin/bash
set -euo pipefail

# Script to suspend or unsuspend a cPanel account using native WHM scripts with --force
# Use option # Example usage:
# ./cpanel_sus_toggle.sh -sus testuser
# ./cpanel_sus_toggle.sh -unsus testuser
# Function to suspend account
suspend_account() {
    echo "📛 Forcing suspension of account: $1"
    /usr/local/cpanel/scripts/suspendacct "$1" --force
    if [ $? -eq 0 ]; then
        echo "✅ Account '$1' suspended successfully."
    else
        echo "❌ Failed to suspend account '$1'."
    fi
}

# Function to unsuspend account
unsuspend_account() {
    echo "🔓 Forcing unsuspension of account: $1"
    /usr/local/cpanel/scripts/unsuspendacct "$1" --force
    if [ $? -eq 0 ]; then
        echo "✅ Account '$1' unsuspended successfully."
    else
        echo "❌ Failed to unsuspend account '$1'."
    fi
}

# Help message
usage() {
    echo "Usage:"
    echo "  $0 -sus <cpanel_username>    # Suspend a cPanel account"
    echo "  $0 -unsus <cpanel_username>  # Unsuspend a cPanel account"
    exit 1
}

# Argument validation
if [ $# -ne 2 ]; then
    usage
fi

option="$1"
username="$2"

case "$option" in
    -sus)
        suspend_account "$username"
        ;;
    -unsus)
        unsuspend_account "$username"
        ;;
    *)
        usage
        ;;
esac

