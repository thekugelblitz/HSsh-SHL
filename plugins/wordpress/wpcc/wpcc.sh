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

# === WordPress Core Checker & Restorer v22 (Universal WHM/cPanel) ===

EXCLUDES=( "wp-content" "wp-config.php" ".htaccess" "robots.txt" "readme.html" "license.txt" )

log() { echo -e "\033[1;36m[+] $*\033[0m"; }

get_cpanel_user() {
    local domain=$1

    # Try WHM API
    local user
    user=$(whmapi1 listaccts --output=json 2>/dev/null | jq -r --arg domain "$domain" '.data.acct[] | select(.domain==$domain) | .user')
    [[ -n "$user" ]] && echo "$user" && return

    # Fallback to userdata lookup
    for user in /var/cpanel/userdata/*; do
        grep -q "$domain" "$user"/* 2>/dev/null && basename "$user" && return
    done
}

get_docroot() {
    local user=$1
    local domain=$2

    # Search through all userdata files
    for file in /var/cpanel/userdata/$user/*; do
        grep -q -w "$domain" "$file" || continue
        grep -m1 -i "documentroot:" "$file" | awk '{print $2}'
        return
    done
}

detect_wp_version() {
    local path="$1"
    local version=""
    [[ -f "$path/wp-includes/version.php" ]] && version=$(grep -E "^\s*\$wp_version\s*=" "$path/wp-includes/version.php" | cut -d"'" -f2)
    [[ -z "$version" ]] && read -rp "➡️ Enter WP version manually (e.g., 6.8.1): " version
    echo "$version"
}

download_wp_zip() {
    local version=$1
    local temp_dir="/tmp/wpcc_$version"
    local archive="/tmp/wordpress-$version.zip"

    rm -rf "$temp_dir" "$archive"
    mkdir -p "$temp_dir"

    log "Downloading WordPress ZIP for version $version..."
    curl -sL "https://wordpress.org/wordpress-$version.zip" -o "$archive" || {
        echo "❌ Failed to download ZIP"
        exit 1
    }

    unzip -q "$archive" -d "$temp_dir" || {
        echo "❌ Failed to unzip archive"
        exit 1
    }

    # Move files from wordpress/ to temp_dir/
    if [[ -d "$temp_dir/wordpress" ]]; then
        mv "$temp_dir/wordpress/"* "$temp_dir/"
        rmdir "$temp_dir/wordpress"
    fi

    [[ ! -f "$temp_dir/index.php" || ! -f "$temp_dir/wp-includes/version.php" ]] && {
        echo "❌ Core files missing after extraction"
        exit 1
    }
}

is_excluded() {
    local rel=$1
    for ex in "${EXCLUDES[@]}"; do
        [[ "$rel" == "$ex"* ]] && return 0
    done
    return 1
}

compare_files() {
    local src=$1 dst=$2
    local -n mod=$3
    local -n miss=$4

    while IFS= read -r -d '' file; do
        rel="${file#$src/}"
        [[ -d "$file" ]] && continue
        is_excluded "$rel" && continue

        if [[ -f "$dst/$rel" ]]; then
            if ! cmp -s "$file" "$dst/$rel"; then
                mod+=("$rel")
            fi
        else
            miss+=("$rel")
        fi
    done < <(find "$src" -type f -print0)
}

replace_files() {
    local label=$1 src=$2 dst=$3
    local -n list=$4
    local count=${#list[@]}

    if [[ $count -eq 0 ]]; then
        echo "✅ No $label files to restore."
        return
    fi

    echo -e "\n📌 $label files:"
    for i in "${!list[@]}"; do echo "$((i+1))) ${list[$i]}"; done

    read -rp "➡️ Replace all $label files? [y/N]: " confirm
    [[ "${confirm,,}" != "y" ]] && { echo "❌ Skipped $label files."; return; }

    for rel in "${list[@]}"; do
        src_file="$src/$rel"
        dst_file="$dst/$rel"
        mkdir -p "$(dirname "$dst_file")"
        [[ -f "$dst_file" ]] && cp -p "$dst_file" "$dst_file.bak"
        cp -p "$src_file" "$dst_file" && echo "✔ Restored: $rel"
    done
}

### ==== MAIN ==== ###

[[ $# -ne 1 ]] && { echo "Usage: $0 domain.com"; exit 1; }
command -v jq >/dev/null || { echo "❌ jq not found. Install it: yum install -y jq"; exit 1; }

DOMAIN=$1
USER=$(get_cpanel_user "$DOMAIN") || { echo "❌ Domain not found."; exit 1; }
DOCROOT=$(get_docroot "$USER" "$DOMAIN") || { echo "❌ Document root not found."; exit 1; }
[[ ! -d "$DOCROOT" ]] && { echo "❌ Document root does not exist."; exit 1; }

VERSION=$(detect_wp_version "$DOCROOT")

log "Domain: $DOMAIN"
log "User: $USER"
log "DocumentRoot: $DOCROOT"
log "WP Version: $VERSION"

download_wp_zip "$VERSION"
TEMP_DIR="/tmp/wpcc_$VERSION"

declare -a MODIFIED MISSING
compare_files "$TEMP_DIR" "$DOCROOT" MODIFIED MISSING
replace_files "Modified" "$TEMP_DIR" "$DOCROOT" MODIFIED
replace_files "Missing" "$TEMP_DIR" "$DOCROOT" MISSING

log "Cleaning up..."
rm -rf "$TEMP_DIR" "/tmp/wordpress-$VERSION.zip"
log "Done."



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