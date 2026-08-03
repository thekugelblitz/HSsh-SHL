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
# =============================================================================
# wpcrondis.sh - WordPress WP-Cron Manager for cPanel Servers
# =============================================================================
# Usage:
#   wpcrondis.sh -d <user>             Disable WP-Cron for a specific user
#   wpcrondis.sh -e <user>             Enable  WP-Cron for a specific user
#   wpcrondis.sh -d --all              Disable WP-Cron for ALL cPanel users
#   wpcrondis.sh -e --all              Enable  WP-Cron for ALL cPanel users
#   wpcrondis.sh -d <user> --dry-run   Preview only, no changes made
#   wpcrondis.sh -e --all  --dry-run   Preview for all users
#   wpcrondis.sh --help                Show this help
#
# Requirements : Must be run as root on a cPanel server
# Log file      : /var/log/wpcrondis.log
# =============================================================================

set -eo pipefail
IFS=$'\n\t'

# =============================================================================
# CONFIGURATION
# =============================================================================
readonly SCRIPT_VERSION="1.0.1"
readonly SCRIPT_NAME="$(basename "$0")"
readonly LOG_FILE=${HSSH_JOB_LOG:-/dev/stdout}
readonly CPANEL_USERS_DIR="/var/cpanel/users"
readonly HOME_BASE="/home"
readonly SESSION_ID="$(date '+%Y%m%d%H%M%S')_$$"

# Colours (auto-disabled when not a terminal)
if [ -t 1 ]; then
    RED='\033[0;31m'
    GREEN='\033[0;32m'
    YELLOW='\033[1;33m'
    CYAN='\033[0;36m'
    BOLD='\033[1m'
    DIM='\033[2m'
    RESET='\033[0m'
    BLUE='\033[0;34m'
    MAGENTA='\033[0;35m'
else
    RED='' GREEN='' YELLOW='' CYAN='' BOLD='' DIM='' RESET='' BLUE='' MAGENTA=''
fi

# Runtime state
ACTION=""
TARGET_USER=""
DRY_RUN=false
ALL_USERS=false

# Counters
COUNT_FOUND=0
COUNT_ALREADY=0
COUNT_MODIFIED=0
COUNT_SKIPPED=0
COUNT_ERRORS=0

# =============================================================================
# LOGGING
# =============================================================================
_ensure_log() {
    if [ ! -f "$LOG_FILE" ]; then
        touch "$LOG_FILE" 2>/dev/null || {
            echo "ERROR: Cannot create log file at $LOG_FILE" >&2
            exit 1
        }
        chmod 640 "$LOG_FILE"
    fi
}

_logf() {
    local level="$1"
    shift
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] [${level}] [${SESSION_ID}] $*" >> "$LOG_FILE"
}

log_info()    { echo -e "${GREEN}[OK]${RESET}  $*";           _logf "INFO " "$*"; }
log_warn()    { echo -e "${YELLOW}[!!]${RESET}  $*";          _logf "WARN " "$*"; }
log_error()   { echo -e "${RED}[ERR]${RESET} $*" >&2;         _logf "ERROR" "$*"; }
log_skip()    { echo -e "${DIM}[ - ]${RESET} $*";             _logf "SKIP " "$*"; }
log_dry()     { echo -e "${CYAN}[DRY]${RESET} ${DIM}$*${RESET}"; _logf "DRY  " "$*"; }
log_section() {
    echo ""
    echo -e "${BOLD}${BLUE}--- $* ${RESET}"
    _logf "----" "--- $* ---"
}

# =============================================================================
# USAGE
# =============================================================================
usage() {
    cat <<EOF

${BOLD}WP-Cron Manager v${SCRIPT_VERSION}${RESET}

${BOLD}Usage:${RESET}
  $SCRIPT_NAME -d <user>              Disable WP-Cron for a cPanel user
  $SCRIPT_NAME -e <user>              Enable  WP-Cron for a cPanel user
  $SCRIPT_NAME -d --all               Disable WP-Cron for ALL cPanel users
  $SCRIPT_NAME -e --all               Enable  WP-Cron for ALL cPanel users
  $SCRIPT_NAME -d <user> --dry-run    Preview changes (no files modified)
  $SCRIPT_NAME -e --all  --dry-run    Preview for all users (no files modified)
  $SCRIPT_NAME --help                 Show this help message

${BOLD}Examples:${RESET}
  $SCRIPT_NAME -d bluee
  $SCRIPT_NAME -e wiredfa1
  $SCRIPT_NAME -d --all --dry-run
  $SCRIPT_NAME -e --all

${BOLD}Notes:${RESET}
  - Must be run as root
  - Log file: $LOG_FILE
  - Disable sets: define('DISABLE_WP_CRON', true);
  - Enable  sets: define('DISABLE_WP_CRON', false);
  - A timestamped backup is created before every edit

EOF
}

# =============================================================================
# HELPERS
# =============================================================================
check_root() {
    if [ "$(id -u)" -ne 0 ]; then
        echo "ERROR: This script must be run as root." >&2
        exit 1
    fi
}

validate_cpanel_user() {
    local user="$1"
    if [ ! -f "${CPANEL_USERS_DIR}/${user}" ] && [ ! -d "${HOME_BASE}/${user}" ]; then
        log_error "cPanel user '${user}' does not exist."
        exit 1
    fi
}

get_all_cpanel_users() {
    if [ -d "$CPANEL_USERS_DIR" ]; then
        find "$CPANEL_USERS_DIR" -maxdepth 1 -type f ! -name ".*" \
            -exec basename {} \; | sort
    else
        find "$HOME_BASE" -maxdepth 1 -mindepth 1 -type d \
            -exec basename {} \; \
            | grep -v -E '^(lost\+found|cpanel|tmp)$' \
            | sort
    fi
}

find_wp_configs() {
    local user="$1"
    local home_dir="${HOME_BASE}/${user}"
    [ -d "$home_dir" ] || return 0
    find "$home_dir" \
        -maxdepth 8 \
        -name "wp-config.php" \
        ! -path "*/cache/*" \
        ! -path "*/.trash/*" \
        ! -path "*/backup*" \
        ! -path "*/.cpanel/*" \
        ! -path "*/tmp/*" \
        ! -path "*/logs/*" \
        2>/dev/null | sort
}

is_real_wp_config() {
    local file="$1"
    grep -q "DB_NAME" "$file" 2>/dev/null
}

# =============================================================================
# CORE - Process one wp-config.php file
# =============================================================================
process_wp_config() {
    local config_file="$1"
    local action="$2"
    local user="$3"
    local set_value

    [ "$action" = "disable" ] && set_value="true" || set_value="false"

    COUNT_FOUND=$((COUNT_FOUND + 1))

    # Security: ensure the file is actually within the user's home directory
    local real_file
    real_file="$(realpath "$config_file" 2>/dev/null || echo "$config_file")"
    if [[ "$real_file" != "${HOME_BASE}/${user}/"* ]]; then
        log_error "SECURITY SKIP - file outside user home: $config_file"
        COUNT_ERRORS=$((COUNT_ERRORS + 1))
        return
    fi

    # Skip if not a real WordPress config
    if ! is_real_wp_config "$config_file"; then
        log_skip "No DB_NAME found (not a real wp-config): $config_file"
        COUNT_SKIPPED=$((COUNT_SKIPPED + 1))
        return
    fi

    # Detect current state
    local current_state="not_set"
    if grep -qiE "define[[:space:]]*\([[:space:]]*['\"]DISABLE_WP_CRON['\"]" "$config_file" 2>/dev/null; then
        if grep -qiE "define[[:space:]]*\([[:space:]]*['\"]DISABLE_WP_CRON['\"][[:space:]]*,[[:space:]]*(true|1)[[:space:]]*\)" "$config_file" 2>/dev/null; then
            current_state="disabled"
        else
            current_state="enabled"
        fi
    fi

    local state_label="[current: ${current_state}]"

    # Already in desired state - nothing to do
    if { [ "$action" = "disable" ] && [ "$current_state" = "disabled" ]; } || \
       { [ "$action" = "enable"  ] && [ "$current_state" = "enabled"  ]; }; then
        log_skip "Already ${current_state} ${state_label}: $config_file"
        COUNT_ALREADY=$((COUNT_ALREADY + 1))
        return
    fi

    # Dry run - report and return
    if [ "$DRY_RUN" = true ]; then
        log_dry "Would ${action} ${state_label}: $config_file"
        COUNT_MODIFIED=$((COUNT_MODIFIED + 1))
        return
    fi

    # Create backup before any edit
    local backup_file="${config_file}.wpcronbak.$(date '+%Y%m%d%H%M%S')"
    if ! cp "$config_file" "$backup_file" 2>/dev/null; then
        log_error "Cannot create backup - skipping: $config_file"
        COUNT_ERRORS=$((COUNT_ERRORS + 1))
        return
    fi

    local edit_ok=false

    if [ "$current_state" = "not_set" ]; then
        # INSERT new define
        local new_line="define('DISABLE_WP_CRON', ${set_value});"
        if grep -q "That's all, stop editing" "$config_file" 2>/dev/null; then
            sed -i "/That's all, stop editing/i ${new_line}" "$config_file" && edit_ok=true
        elif grep -q "^?>" "$config_file" 2>/dev/null; then
            sed -i "/^?>/i ${new_line}" "$config_file" && edit_ok=true
        else
            printf '\n%s\n' "$new_line" >> "$config_file" && edit_ok=true
        fi

        if [ "$edit_ok" = true ]; then
            log_info "${action^^} [inserted] ${state_label}: $config_file"
            _logf "INFO " "Action=${action} User=${user} Change=inserted File=${config_file}"
            COUNT_MODIFIED=$((COUNT_MODIFIED + 1))
        else
            log_error "Failed to insert define - restoring backup: $config_file"
            cp "$backup_file" "$config_file"
            COUNT_ERRORS=$((COUNT_ERRORS + 1))
        fi
    else
        # UPDATE existing define - case-insensitive, handles true/false/1/0
        sed -i -E \
            "s/define[[:space:]]*\([[:space:]]*(['\"])DISABLE_WP_CRON\1[[:space:]]*,[[:space:]]*(true|false|TRUE|FALSE|1|0)[[:space:]]*\)/define('DISABLE_WP_CRON', ${set_value})/I" \
            "$config_file" 2>/dev/null && edit_ok=true

        if [ "$edit_ok" = true ]; then
            log_info "${action^^} [updated] ${state_label}: $config_file"
            _logf "INFO " "Action=${action} User=${user} Change=updated File=${config_file}"
            COUNT_MODIFIED=$((COUNT_MODIFIED + 1))
        else
            log_error "Failed to update define - restoring backup: $config_file"
            cp "$backup_file" "$config_file"
            COUNT_ERRORS=$((COUNT_ERRORS + 1))
        fi
    fi

    # Remove backup on success; keep it for forensics on failure
    if [ "$edit_ok" = true ]; then
        rm -f "$backup_file"
    else
        log_warn "Backup retained at: $backup_file"
    fi
}

# =============================================================================
# PROCESS ONE USER
# =============================================================================
process_user() {
    local user="$1"
    local action="$2"

    log_section "User: ${user}"

    local configs=()
    while IFS= read -r line; do
        [ -n "$line" ] && configs+=("$line")
    done < <(find_wp_configs "$user")

    if [ "${#configs[@]}" -eq 0 ]; then
        log_skip "No wp-config.php files found for user: $user"
        _logf "SKIP " "User=${user} no wp-config.php found"
        return
    fi

    echo -e "  ${DIM}Found ${#configs[@]} wp-config.php file(s) for ${user}${RESET}"
    _logf "INFO " "User=${user} found=${#configs[@]} wp-config files"

    for config in "${configs[@]}"; do
        process_wp_config "$config" "$action" "$user"
    done
}

# =============================================================================
# SUMMARY
# =============================================================================
print_summary() {
    local action="$1"
    local dry_note=""
    [ "$DRY_RUN" = true ] && dry_note=" (DRY RUN - no changes made)"

    echo ""
    echo -e "${BOLD}${BLUE}--- Summary${dry_note} ---${RESET}"
    echo -e "  Action          : ${BOLD}${action^^}${RESET}"
    echo -e "  wp-config found : ${BOLD}${COUNT_FOUND}${RESET}"
    echo -e "  ${GREEN}Modified${RESET}        : ${BOLD}${COUNT_MODIFIED}${RESET}"
    echo -e "  ${DIM}Already set${RESET}     : ${BOLD}${COUNT_ALREADY}${RESET}"
    echo -e "  ${DIM}Skipped${RESET}         : ${BOLD}${COUNT_SKIPPED}${RESET}"
    echo -e "  ${RED}Errors${RESET}          : ${BOLD}${COUNT_ERRORS}${RESET}"
    echo -e "  Log             : ${DIM}${LOG_FILE}${RESET}"
    echo ""

    _logf "INFO " "=== SUMMARY === Action=${action} Found=${COUNT_FOUND} Modified=${COUNT_MODIFIED} Already=${COUNT_ALREADY} Skipped=${COUNT_SKIPPED} Errors=${COUNT_ERRORS} DryRun=${DRY_RUN}"
}

# =============================================================================
# ARGUMENT PARSING
# =============================================================================
parse_args() {
    if [ $# -eq 0 ]; then
        usage
        exit 0
    fi

    local positional=()

    while [ $# -gt 0 ]; do
        case "$1" in
            -d|--disable)
                ACTION="disable"
                shift
                ;;
            -e|--enable)
                ACTION="enable"
                shift
                ;;
            --all)
                ALL_USERS=true
                shift
                ;;
            --dry-run|--dryrun|-n)
                DRY_RUN=true
                shift
                ;;
            --help|-h)
                usage
                exit 0
                ;;
            -*)
                echo "ERROR: Unknown option: $1" >&2
                usage
                exit 1
                ;;
            *)
                positional+=("$1")
                shift
                ;;
        esac
    done

    # Resolve positional argument
    if [ "${#positional[@]}" -gt 0 ]; then
        local arg="${positional[0]}"
        if [ "$arg" = "--all" ]; then
            ALL_USERS=true
        else
            TARGET_USER="$arg"
        fi
    fi

    if [ -z "$ACTION" ]; then
        echo "ERROR: Specify an action: -d (disable) or -e (enable)" >&2
        usage
        exit 1
    fi

    if [ "$ALL_USERS" = false ] && [ -z "$TARGET_USER" ]; then
        echo "ERROR: Specify a cPanel username or --all" >&2
        usage
        exit 1
    fi

    # --all takes precedence
    if [ "$ALL_USERS" = true ]; then
        TARGET_USER=""
    fi
}

# =============================================================================
# MAIN
# =============================================================================
main() {
    parse_args "$@"
    check_root
    _ensure_log

    echo ""
    echo -e "${BOLD}${MAGENTA}  WP-Cron Manager v${SCRIPT_VERSION}${RESET}"
    echo -e "  =================================================="

    local target_label
    if [ "$ALL_USERS" = true ]; then
        target_label="ALL cPanel users"
    else
        target_label="$TARGET_USER"
    fi

    local dry_label=""
    [ "$DRY_RUN" = true ] && dry_label=" [DRY RUN]"

    echo -e "  Action  : ${BOLD}${ACTION^^}${RESET} WP-Cron${dry_label}"
    echo -e "  Target  : ${BOLD}${target_label}${RESET}"
    echo -e "  Started : $(date '+%Y-%m-%d %H:%M:%S')"
    echo -e "  Log     : $LOG_FILE"
    echo ""

    _logf "INFO " "========== SESSION START =========="
    _logf "INFO " "Script=v${SCRIPT_VERSION} Action=${ACTION} Target=${target_label} DryRun=${DRY_RUN} User=$(id -un) PID=$$"

    # Confirmation for live --all runs
    if [ "$ALL_USERS" = true ] && [ "$DRY_RUN" = false ]; then
        local total_users
        total_users=$(get_all_cpanel_users | wc -l)
        echo -e "${YELLOW}  WARNING: About to ${ACTION^^} WP-Cron for ALL ${total_users} cPanel users.${RESET}"
        echo -ne "  Type 'yes' to continue: "
        read -r confirm
        if [ "$confirm" != "yes" ]; then
            echo "Aborted."
            _logf "INFO " "Aborted by user at confirmation prompt."
            exit 0
        fi
        echo ""
    fi

    if [ "$ALL_USERS" = true ]; then
        local users=()
        while IFS= read -r u; do
            [ -n "$u" ] && users+=("$u")
        done < <(get_all_cpanel_users)

        _logf "INFO " "Processing ${#users[@]} cPanel users"

        for user in "${users[@]}"; do
            process_user "$user" "$ACTION"
        done
    else
        validate_cpanel_user "$TARGET_USER"
        process_user "$TARGET_USER" "$ACTION"
    fi

    print_summary "$ACTION"
    _logf "INFO " "========== SESSION END =========="
}

main "$@"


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