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

# Function to print headers in bold and color
print_header() {
  tput bold
  tput setaf 6  # Cyan color
  echo -e "\n$1"
  tput sgr0  # Reset text formatting
}

# Function to print success messages in green
print_success() {
  tput setaf 2  # Green color
  echo -e "$1"
  tput sgr0
}

# Function to print warning messages in yellow
print_warning() {
  tput setaf 3  # Yellow color
  echo -e "$1"
  tput sgr0
}

# Function to print error messages in red
print_error() {
  tput setaf 1  # Red color
  echo -e "$1"
  tput sgr0
}

# Function to highlight log file paths
highlight_log_file() {
  tput bold
  tput setaf 5  # Magenta color for log file paths
  echo -e "$1"
  tput sgr0
}

# Function to fetch domains and check logs
fetch_and_check_domains() {
  print_header "Checking logs for domains and subdomains for user: $CPANEL_USER"

  # Fetch the list of domains using uapi
  domains_output=$(uapi --user="$CPANEL_USER" DomainInfo list_domains 2>/dev/null)

  if [[ $? -ne 0 ]]; then
    print_error "Error fetching domain information using uapi."
    exit 1
  fi

  # Extract the main domain, addon domains, and subdomains
  main_domain=$(echo "$domains_output" | grep 'main_domain:' | awk '{print $2}')
  addon_domains=$(echo "$domains_output" | grep -A 10 'addon_domains:' | grep '-' | awk '{print $2}')
  sub_domains=$(echo "$domains_output" | grep -A 10 'sub_domains:' | grep '-' | awk '{print $2}')

  # Display the fetched domains
  print_header "Domains and Subdomains for user: $CPANEL_USER"
  echo "Main Domain: $main_domain"

  if [ -n "$addon_domains" ]; then
    echo "Addon Domains:"
    echo "$addon_domains"
  else
    echo "Addon Domains: None"
  fi

  if [ -n "$sub_domains" ]; then
    echo "Subdomains:"
    echo "$sub_domains"
  else
    echo "Subdomains: None"
  fi

  # Now check logs for main domain
  check_logs_for_domain "$main_domain"

  # Check logs for each addon domain
  for addon in $addon_domains; do
    check_logs_for_domain "$addon"
  done

  # Check logs for each subdomain
  for sub in $sub_domains; do
    check_logs_for_domain "$sub"
  done
}

# Function to check logs within the document root of a domain
check_logs_for_domain() {
  local domain=$1

  if [ -z "$domain" ]; then
    print_warning "Skipping empty domain."
    return
  fi

  # Fetch the document root for the domain
  domain_data=$(uapi --user="$CPANEL_USER" DomainInfo single_domain_data domain="$domain" 2>/dev/null)

  if [[ $? -ne 0 ]]; then
    print_warning "Failed to fetch document root for domain: $domain."
    return
  fi

  document_root=$(echo "$domain_data" | grep 'documentroot:' | awk '{print $2}')

  if [ -d "$document_root" ]; then
    echo "Checking logs in $document_root for domain $domain"
    find "$document_root" -type f \( -name "error_log" -o -name "laravel.log" -o -name "debug.log" \) | while read log_file; do
      highlight_log_file "$log_file"
      tail -n 10 "$log_file"
    done
  else
    print_warning "No document root found for domain: $domain."
  fi
}

# Function to check LVE limits
check_lve_limits() {
  print_header "LVE Resource Summary for $CPANEL_USER"
  lvectl list-user | grep "$CPANEL_USER" || print_warning "No LVE limits found."
  print_success "LVE resource usage has been checked."
}

# Function to check CPU and memory usage
check_cpu_memory() {
  print_header "Identifying processes with high resource usage for user: $CPANEL_USER"
  ps -u "$USER_ID" --sort=-%cpu,-%mem -o pid,ppid,%cpu,%mem,cmd | head -n 10 || print_warning "No processes found."
  print_success "CPU/Memory usage checked."
}

# Function to check MySQL slow query logs
check_mysql_slow_queries() {
  MYSQL_SLOW_LOG="/var/lib/mysql/mysql_slow.log"
  if [ -f "$MYSQL_SLOW_LOG" ]; then
    print_header "Top MySQL slow queries for databases owned by $CPANEL_USER"
    grep "$CPANEL_USER" "$MYSQL_SLOW_LOG" | tail -n 10 || print_warning "No slow queries found."
  else
    print_warning "MySQL slow query log not found."
  fi
}

# New MySQL Active Queries Section
check_mysql_active_queries() {
  print_header "Checking active MySQL queries for user: $CPANEL_USER"
  
  # Use mysqladmin to fetch the current active MySQL queries for the user's databases
  active_queries=$(mysqladmin processlist | grep "$CPANEL_USER")
  
  if [ -z "$active_queries" ]; then
    print_warning "No active MySQL queries found for $CPANEL_USER."
  else
    echo "$active_queries"
  fi
}

# Check if the username is provided
if [ -z "$1" ]; then
  print_error "Usage: $0 <cPanel_username> [options]"
  exit 1
fi

CPANEL_USER="$1"
shift  # Shift past the username to parse options

# Get the user ID of the cPanel user
USER_ID=$(id -u "$CPANEL_USER" 2>/dev/null)

# Check if the user exists
if [ -z "$USER_ID" ]; then
  print_error "Error: User '$CPANEL_USER' does not exist."
  exit 1
fi

# Parse options and flags
RUN_ALL_CHECKS=true

while getopts ":lceam" option; do
  case $option in
    l) check_lve_limits; RUN_ALL_CHECKS=false ;;
    c) check_cpu_memory; RUN_ALL_CHECKS=false ;;
    e) fetch_and_check_domains; RUN_ALL_CHECKS=false ;;
    a) RUN_ALL_CHECKS=true ;;
    m) check_mysql_active_queries; RUN_ALL_CHECKS=false ;;
    *) print_error "Invalid option: -$OPTARG"; exit 1 ;;
  esac
done

# If no flags were passed, run all checks
if [ "$RUN_ALL_CHECKS" = true ]; then
  check_lve_limits
  check_cpu_memory
  fetch_and_check_domains
  check_mysql_slow_queries
  check_mysql_active_queries
fi

print_success "LVE resource investigation completed for user: $CPANEL_USER"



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