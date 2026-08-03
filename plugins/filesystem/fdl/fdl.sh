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

# Function to handle script termination gracefully
cleanup() {
    echo -e "\nScript interrupted. Exiting gracefully..." | tee -a "$log_file"
    exit 1
}

# Trap SIGINT (Ctrl+C) to call the cleanup function
trap cleanup SIGINT

# Create a log file with the current date and time
log_file=${HSSH_JOB_LOG:-/dev/stdout}
echo "Log file created: $log_file" | tee -a "$log_file"

# Detect all home-like directories dynamically and sort them by available space (lowest first)
echo "Detecting directories..." | tee -a "$log_file"

# Detect directories with a separate /home or treat / as /home if /home is not separately mounted
search_dirs=($(df --output=target,avail | awk '$1 ~ /^\/home/ {print $1}' | sort -k2n))

# Check if /home exists and is part of the root filesystem /
if [ -d "/home" ]; then
    home_fs=$(df --output=source /home | tail -1)
    root_fs=$(df --output=source / | tail -1)

    if [[ "$home_fs" == "$root_fs" ]]; then
        search_dirs+=("/")
        echo "Root filesystem (/) detected as containing /home." | tee -a "$log_file"
    fi
fi

# Re-sort search_dirs array based on available space to ensure proper order
search_dirs=($(for dir in "${search_dirs[@]}"; do
    avail_space=$(df --output=avail "$dir" | tail -1)
    echo "$avail_space $dir"
done | sort -n | awk '{print $2}'))

# Check if any directories were found
if [ ${#search_dirs[@]} -eq 0 ]; then
    echo "No directories found to process. Exiting." | tee -a "$log_file"
    exit 0
fi

# Display detected directories and their execution order
echo "Detected directories in execution order (based on available free space):" | tee -a "$log_file"
for dir in "${search_dirs[@]}"; do
    echo "$dir" | tee -a "$log_file"
done

# Define the file types you want to delete
file_types=("*.wpress" "*.bkup" "*.tar" "*.tar.gz" "*.log" "error_log" "laravel.log")
zip_file_condition="*.zip"

# Get the initial disk usage stats
initial_df=$(df -h)
initial_inodes=$(df -i)

# Start time of the script
start_time=$(date +%s)

# Initialize the total freed space and file count variables
total_freed_space=0
total_files_deleted=0

# Function to get the cPanel username and owner from a file path
get_cpanel_info() {
    local file_path="$1"
    local user_info
    user_info=$(stat -c "%U %G" "$file_path" 2>/dev/null) # Suppress errors if stat fails
    echo "$user_info"
}

# Function to get the size of the file in MB
get_file_size() {
    local file_path="$1"
    local size
    size=$(du -m "$file_path" 2>/dev/null | cut -f1) # Suppress errors if du fails
    echo "$size"
}

# Function to log and delete files, excluding specific files from log output
process_file() {
    local file="$1"
    local size="$2"
    local cpanel_user="$3"
    local cpanel_owner="$4"

    # Exclude 'dovecot.mailbox.log', '*.log', 'laravel.log', and 'error_log' from being logged
    if [[ $(basename "$file") == "dovecot.mailbox.log" || $(basename "$file") == *.log || $(basename "$file") == "laravel.log" || $(basename "$file") == "error_log" ]]; then
        rm -f "$file"
        return
    fi

    # Log the deletion information to both the terminal and log file
    echo "Deleted file: $file" | tee -a "$log_file"
    echo "cPanel User: $cpanel_user, cPanel Owner: $cpanel_owner, Path: $file, Size: ${size}MB" | tee -a "$log_file"

    # Add the file size to the total freed space
    total_freed_space=$((total_freed_space + size))
    total_files_deleted=$((total_files_deleted + 1))

    # Delete the file
    rm -f "$file"
}

# Loop through the directories and run the find command to locate and delete files
for dir in "${search_dirs[@]}"; do
    echo "Processing directory: $dir" | tee -a "$log_file"

    # Set search path correctly if root is being treated as /home
    search_path="$dir"
    if [ "$dir" == "/" ]; then
        search_path="/home"
    fi

    # Combined find command for all file types except .zip files
    find "$search_path" \( -name "*.wpress" -o -name "*.bkup" -o -name "*.tar" -o -name "*.tar.gz" -o -name "*.log" -o -name "error_log" -o -name "laravel.log" \) -type f -print0 | while IFS= read -r -d $'\0' file; do
        # Verify file exists before proceeding
        if [ -f "$file" ]; then
            # Get cPanel user and owner
            cpanel_info=$(get_cpanel_info "$file")
            cpanel_user=$(echo "$cpanel_info" | awk '{print $1}')
            cpanel_owner=$(echo "$cpanel_info" | awk '{print $2}')

            # Get file size in MB
            file_size=$(get_file_size "$file")

            # Process the file: log and delete, excluding specified files from logs
            process_file "$file" "$file_size" "$cpanel_user" "$cpanel_owner"
        fi
    done

    # Special handling for .zip files larger than 200MB
    find "$search_path" -name "$zip_file_condition" -type f -print0 | while IFS= read -r -d $'\0' zip_file; do
        # Verify file exists before proceeding
        if [ -f "$zip_file" ]; then
            # Get file size in MB
            zip_file_size=$(get_file_size "$zip_file")

            if (( zip_file_size > 200 )); then
                # Get cPanel user and owner
                cpanel_info=$(get_cpanel_info "$zip_file")
                cpanel_user=$(echo "$cpanel_info" | awk '{print $1}')
                cpanel_owner=$(echo "$cpanel_info" | awk '{print $2}')

                # Process the file: log and delete
                process_file "$zip_file" "$zip_file_size" "$cpanel_user" "$cpanel_owner"
            fi
        fi
    done
done

# Get the final disk usage stats
final_df=$(df -h)
final_inodes=$(df -i)

# End time of the script
end_time=$(date +%s)

# Calculate the total execution time
execution_time=$((end_time - start_time))

# Log the disk usage stats before and after cleanup
echo -e "\nDisk usage before cleanup:\n$initial_df" | tee -a "$log_file"
echo -e "\nDisk usage after cleanup:\n$final_df" | tee -a "$log_file"

# Log the inode usage stats before and after cleanup
echo -e "\nInode usage before cleanup:\n$initial_inodes" | tee -a "$log_file"
echo -e "\nInode usage after cleanup:\n$final_inodes" | tee -a "$log_file"

# Calculate and log the difference in freed space
echo "Total freed space: ${total_freed_space}MB" | tee -a "$log_file"
echo "Total files deleted: $total_files_deleted" | tee -a "$log_file"
echo "Script execution time: ${execution_time} seconds" | tee -a "$log_file"

# Display a completion message
echo "Deleted specified files in home directories." | tee -a "$log_file"
echo "Log file created: $log_file" | tee -a "$log_file"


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