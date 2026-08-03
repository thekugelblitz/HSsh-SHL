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

# WordPress Core Restoration Script with Verbose Output

set -eo pipefail
IFS=$'\n\t'

RED="\033[0;31m"
GREEN="\033[0;32m"
CYAN="\033[0;36m"
YELLOW="\033[1;33m"
RESET="\033[0m"

log_file=${HSSH_JOB_LOG:-/dev/stdout}

# Check for bash usage
if [ -z "$BASH_VERSION" ]; then
    echo -e "${RED}Please run this script using 'bash', not 'sh'.${RESET}"
    exit 1
fi

if [ -z "${1:-}" ]; then
    echo -e "${RED}Usage: $0 /path/to/wordpress${RESET}"
    exit 1
fi

TARGET_DIR="${1%/}"

if [ ! -d "$TARGET_DIR" ]; then
    echo -e "${RED}Directory not found: $TARGET_DIR${RESET}"
    exit 1
fi

# Check version file
if [ ! -f "$TARGET_DIR/wp-includes/version.php" ]; then
    echo -e "${RED}Not a valid WordPress installation (version.php missing).${RESET}"
    exit 1
fi

# Extract WordPress version
WP_VERSION=$(grep "\$wp_version =" "$TARGET_DIR/wp-includes/version.php" | awk -F"'" '{print $2}')

if [[ -z "$WP_VERSION" ]]; then
    echo -e "${RED}Could not detect WordPress version.${RESET}"
    exit 1
fi

# Skip dev/nightly versions
if [[ "$WP_VERSION" == *"alpha"* || "$WP_VERSION" == *"beta"* || "$WP_VERSION" == *"RC"* ]]; then
    echo -e "${YELLOW}Development version detected: $WP_VERSION${RESET}"
    echo -e "${RED}Only stable releases are supported. Exiting.${RESET}"
    exit 1
fi

echo -e "${CYAN}Detected WordPress version: $WP_VERSION${RESET}"

TMPDIR="/tmp/wp_restore_$RANDOM"
mkdir -p "$TMPDIR"
cd "$TMPDIR"

echo -e "${CYAN}Downloading WordPress ${WP_VERSION}...${RESET}"
curl -sO "https://wordpress.org/wordpress-${WP_VERSION}.zip"

if ! unzip -q "wordpress-${WP_VERSION}.zip"; then
    echo -e "${RED}Failed to unzip wordpress-${WP_VERSION}.zip. Exiting.${RESET}"
    rm -rf "$TMPDIR"
    exit 1
fi

EXCLUDE_LIST=("wp-content" "wp-config.php" ".htaccess" "robots.txt")

restore_list=()
while IFS= read -r file; do
    rel_path="${file#"$TMPDIR/wordpress/"}"
    dest_file="$TARGET_DIR/$rel_path"

    skip=0
    for exclude in "${EXCLUDE_LIST[@]}"; do
        [[ "$rel_path" == $exclude* ]] && skip=1 && break
    done

    if [ $skip -eq 0 ]; then
        if [ ! -f "$dest_file" ] || [ ! -s "$dest_file" ]; then
            restore_list+=("$rel_path")
        fi
    fi
done < <(find "$TMPDIR/wordpress" -type f)

if [ ${#restore_list[@]} -eq 0 ]; then
    echo -e "${GREEN}All core files are intact. Nothing to restore.${RESET}"
    rm -rf "$TMPDIR"
    exit 0
fi

echo -e "${YELLOW}The following ${#restore_list[@]} file(s) will be restored:${RESET}"
for f in "${restore_list[@]}"; do
    echo "  - $f"
done

read -rp $'\nDo you want to proceed with restoring these files? (y/n): ' confirm
[[ "$confirm" =~ ^[Yy]$ ]] || { echo -e "${RED}Aborted by user.${RESET}"; rm -rf "$TMPDIR"; exit 1; }

# Start restoring
echo -e "\n${CYAN}Restoring files...${RESET}"
for rel_path in "${restore_list[@]}"; do
    src_file="$TMPDIR/wordpress/$rel_path"
    dest_file="$TARGET_DIR/$rel_path"

    mkdir -p "$(dirname "$dest_file")"
    cp -f "$src_file" "$dest_file"
    echo "$rel_path" >> "$log_file"
    echo -e "${GREEN}✔ Restored:${RESET} $rel_path"
done

echo -e "\n${GREEN}Restoration complete.${RESET}"
echo -e "Restored: ${YELLOW}${#restore_list[@]} file(s)${RESET}"
echo -e "Log saved to: ${CYAN}${log_file}${RESET}"

rm -rf "$TMPDIR"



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