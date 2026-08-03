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

# === Improved MySQL Core Backup Script v3 ===

BACKUP_DIR="/etc/cdbb"
RETENTION_DAYS=7
MYSQL_CNF="/root/.my.cnf"

# Colors
CYAN='\033[1;36m'
GREEN='\033[1;32m'
YELLOW='\033[1;33m'
RED='\033[1;31m'
NC='\033[0m' # No Color

show_banner() {
  echo -e "${CYAN}=========================================="
  echo -e "        Core DB Backup & Restore v3       "
  echo -e "==========================================${NC}"
}

show_usage() {
  echo -e "${YELLOW}Usage:${NC}"
  echo -e "  Backup:     ./cdbb.sh"
  echo -e "  Restore:    ./cdbb.sh -restore <foldername> <sqlfile>"
  exit 1
}

if [[ "$1" == "-restore" ]]; then
  if [[ -z "$2" || -z "$3" ]]; then
    show_usage
  fi

  FOLDER="$BACKUP_DIR/$2"
  SQLFILE="$3"

  if [[ ! -f "$FOLDER/$SQLFILE" ]]; then
    echo -e "${RED}❌ SQL file not found: $FOLDER/$SQLFILE${NC}"
    exit 1
  fi

  show_banner
  echo -e "${CYAN}🔄 Restoring $SQLFILE from $FOLDER...${NC}"
  mysql --defaults-file="$MYSQL_CNF" < "$FOLDER/$SQLFILE"

  if [[ $? -eq 0 ]]; then
    echo -e "${GREEN}✅ Restore completed successfully.${NC}"
  else
    echo -e "${RED}❌ Restore failed.${NC}"
  fi
  exit 0
fi

# Begin standard backup
DATESTAMP=$(date +'%F')
BACKUP_FOLDER="$BACKUP_DIR/cdbb-$DATESTAMP"
LOGFILE=${HSSH_JOB_LOG:-/dev/stdout}
MAIL_SCRIPT="/etc/cdbb/sendlog.php"

show_banner
echo -e "${CYAN}📦 Starting core database backup...${NC}"

# Check config
if [[ ! -f "$MYSQL_CNF" ]]; then
  echo -e "${RED}❌ MySQL config not found: $MYSQL_CNF${NC}"
  exit 1
fi

mkdir -p "$BACKUP_FOLDER"
echo "=== MySQL Core Backup Started at $(date) ===" > "$LOGFILE"

# Get core DBs
CORE_DBS=$(mysql --defaults-file="$MYSQL_CNF" -Nse "SHOW DATABASES WHERE \`Database\` IN ('mysql', 'performance_schema', 'sys');")

for db in $CORE_DBS; do
  echo -e "${CYAN}📤 Dumping: $db${NC}"
  DUMP_FILE="$BACKUP_FOLDER/$db.sql"
  mysqldump --defaults-file="$MYSQL_CNF" --single-transaction --quick --lock-tables=false "$db" > "$DUMP_FILE" 2>>"$LOGFILE"

  if [[ -s "$DUMP_FILE" ]]; then
    echo -e "${GREEN}✅ $db backed up.${NC}"
    echo "✅ $db backup successful." >> "$LOGFILE"
  else
    echo -e "${RED}❌ $db backup failed!${NC}"
    echo "❌ $db backup failed or file is empty!" >> "$LOGFILE"
  fi
done

# Save config
cp "$MYSQL_CNF" "$BACKUP_FOLDER/my.cnf.bak"

# Clean old
echo -e "${YELLOW}🧹 Cleaning old backups > $RETENTION_DAYS days...${NC}"
find "$BACKUP_DIR" -maxdepth 1 -type d -name 'cdbb-*' -mtime +$RETENTION_DAYS -exec rm -rf {} \; >> "$LOGFILE"

# Disk usage check
USAGE=$(df "$BACKUP_DIR" | awk 'NR==2 {print $5}' | sed 's/%//')
if (( USAGE > 80 )); then
  echo -e "${RED}⚠️ Disk usage: $USAGE%${NC}"
  echo "⚠️ Disk usage warning: $USAGE%" >> "$LOGFILE"
fi

# Create restore helper
cat <<EOF > "$BACKUP_FOLDER/restore.sh"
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
# Restore script for $DATESTAMP
for sql in *.sql; do
  echo "Restoring $sql..."
  mysql --defaults-file=/root/.my.cnf < "$sql"
done
EOF
chmod +x "$BACKUP_FOLDER/restore.sh"
echo -e "${GREEN}🛠️ Restore script saved: restore.sh${NC}"

# PHP Mail
cat <<PHP > "$MAIL_SCRIPT"
<?php
use PHPMailer\PHPMailer\PHPMailer;
require '/usr/local/bin/phpmailer/PHPMailer.php';
require '/usr/local/bin/phpmailer/SMTP.php';

\$mail = new PHPMailer();
\$mail->isSMTP();
\$mail->Host = 'smtp.example.com';
\$mail->SMTPAuth = true;
\$mail->Username = 'your@email.com';
\$mail->Password = 'yourpassword';
\$mail->SMTPSecure = 'tls';
\$mail->Port = 587;

\$mail->setFrom('backup@example.com', 'MySQL Backup');
\$mail->addAddress('you@example.com');
\$mail->Subject = 'MySQL Core Backup Log for 2025-06-07';
\$mail->Body = file_get_contents('$LOGFILE');
\$mail->send();
?>
PHP

php "$MAIL_SCRIPT" >/dev/null 2>&1

echo -e "${GREEN}✅ Backup completed. Log: $LOGFILE${NC}"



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