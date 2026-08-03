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

# Get the directory of the script
SCRIPT_DIR="$(dirname "$0")"
LOG_FILE=${HSSH_JOB_LOG:-/dev/stdout}
TMPWATCH_CMD="/usr/sbin/tmpwatch"
MAX_LOG_SIZE=$((100 * 1024 * 1024))  # 100 MB
MAX_RETRIES=1  # Maximum number of retries after cleaning
MOUNT_POINT="/tmp"
FORCE_CLEAN=0  # Default value to control forced cleaning
MTIME_DAYS=0  # Default mtime value for cron jobs

# Function to check if tmpwatch is installed, if not install it
check_and_install_tmpwatch() {
    if ! command -v tmpwatch &> /dev/null; then
        echo "tmpwatch not found, attempting to install..."
        
        # Detect package manager and install tmpwatch
        if [ -x "$(command -v yum)" ]; then
            sudo yum install -y tmpwatch
        elif [ -x "$(command -v apt)" ]; then
            sudo apt update && sudo apt install -y tmpwatch
        else
            echo "Unsupported package manager. Please install tmpwatch manually."
            exit 1
        fi
    fi
}

# Function to check if the partition is temporary (tmp or temp)
is_tmp_partition() {
    mount | grep -E "on $MOUNT_POINT type (tmpfs|ext[234]|xfs)" > /dev/null
}

# Function to check tmp partition usage
check_tmp_usage() {
    df -h "$MOUNT_POINT" | awk 'NR==2 {print $5}' | sed 's/%//'
}

# Function to log the result
log_action() {
    local action_result=$1
    local timestamp=$(date +"%Y-%m-%d %H:%M:%S")
    
    # Ensure log file exists and is writable
    if [ ! -e "$LOG_FILE" ]; then
        echo "Creating log file $LOG_FILE"
        touch "$LOG_FILE"
        chmod 666 "$LOG_FILE"
    fi
    
    # Log action
    echo "$timestamp - Clean tmp partition: $action_result" >> "$LOG_FILE"
    
    # Log disk usage details
    echo "Current disk usage:" >> "$LOG_FILE"
    df -h "$MOUNT_POINT" >> "$LOG_FILE"
    
    # Check if log file exceeds 100MB
    if [ $(stat -c%s "$LOG_FILE") -ge $MAX_LOG_SIZE ]; then
        echo "Log file size exceeded 100MB, recreating." >> "$LOG_FILE"
        rm -f "$LOG_FILE"
        touch "$LOG_FILE"
        chmod 666 "$LOG_FILE"
    fi
}

# Main function to clean tmp partition
clean_tmp_partition() {
    if ! is_tmp_partition; then
        log_action "Failed: $MOUNT_POINT is not a recognized tmp partition"
        exit 1
    fi

    local usage=$(check_tmp_usage)
    
    # Check if we are in force clean mode or if usage exceeds 90%
    if [ "$FORCE_CLEAN" -eq 1 ] || [ "$usage" -ge 90 ]; then
        # Clean tmp partition with the specified or default mtime value
        $TMPWATCH_CMD --mtime "$MTIME_DAYS" "$MOUNT_POINT"
        echo "Cleaning command executed with mtime $MTIME_DAYS days."
        
        # Recheck space, limited retries to avoid infinite loop
        local retries=0
        while [ "$retries" -lt "$MAX_RETRIES" ]; do
            sleep 5  # Add a small delay before rechecking
            local new_usage=$(check_tmp_usage)
            echo "New usage: $new_usage%"  # Debug statement
            if [ "$new_usage" -lt "$usage" ]; then
                log_action "Yes"
                break
            else
                retries=$((retries + 1))
            fi
        done

        # If it still hasn't cleaned after retrying
        if [ "$retries" -ge "$MAX_RETRIES" ]; then
            log_action "Failed"
        fi
    else
        echo "Usage below threshold, no cleaning needed."
    fi
}

# Check if force clean argument and mtime value are passed
while getopts "f:" opt; do
  case ${opt} in
    f )
      FORCE_CLEAN=1
      MTIME_DAYS=$OPTARG
      # Validate mtime value
      if ! [[ "$MTIME_DAYS" =~ ^[0-9]+$ ]] || [ "$MTIME_DAYS" -lt 0 ] || [ "$MTIME_DAYS" -gt 730 ]; then
        echo "Invalid mtime value. It must be an integer between 0 and 730."
        exit 1
      fi
      ;;
    \? )
      echo "Invalid option: -$OPTARG" 1>&2
      exit 1
      ;;
  esac
done

# Ensure tmpwatch is installed before running
check_and_install_tmpwatch

# Run the script
clean_tmp_partition

# If `-f` was used, ensure the log is updated
if [ "$FORCE_CLEAN" -eq 1 ]; then
    log_action "Forced clean initiated with mtime $MTIME_DAYS days"
fi

# Display the location of the log file
echo "Log file location: $LOG_FILE"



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