#!/bin/bash
set -euo pipefail
# Define the URL for the cleanup script
CLEANUP_SCRIPT_URL="https://apps.hostingspell.com/public_scripts/acs/auto_cleanup_script.sh"
# Define the cleanup script location
CLEANUP_SCRIPT="/root/auto_cleanup_script.sh"
# Download the cleanup script and make it executable
wget -O "$CLEANUP_SCRIPT" "$CLEANUP_SCRIPT_URL"
chmod +x "$CLEANUP_SCRIPT"
# Add the cron job to run the cleanup script every Sunday at 3 AM
(crontab -l ; echo "0 3 * * 0 $CLEANUP_SCRIPT") | crontab -
# Display a message indicating the setup is complete
echo "Auto Cleanup Script setup complete."
