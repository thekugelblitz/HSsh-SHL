#!/bin/bash
set -euo pipefail

# === rgs.sh ===
# Usage: ./rgs.sh <cpanel_username>
# Fully restores global_priv and GRANTs

USER="$1"
YAML="/var/cpanel/databases/grants_${USER}.yaml"
SQL="/tmp/rgs_sql_${USER}.sql"

if [[ -z "$USER" ]]; then
    echo "❌ Usage: $0 <cpanel_username>"
    exit 1
fi

if [[ ! -f "$YAML" ]]; then
    echo "❌ YAML not found: $YAML"
    exit 2
fi

echo "🔧 Generating SQL for user: $USER"
> "$SQL"

awk -v sqlfile="$SQL" '
# Remove escape sequences like \_
function fix(val) {
    gsub("\\\\_", "_", val)
    gsub("`", "", val)
    return val
}

# 1. Create INSERT INTO global_priv
/- GRANT USAGE ON \*\.\* TO / && /IDENTIFIED BY PASSWORD/ {
    split($0, parts, " IDENTIFIED BY PASSWORD ")
    split(parts[0], p1, "TO ")
    gsub("\x27", "", p1[2])
    split(p1[2], creds, "@")
    user = creds[1]
    host = creds[2]
    hash = parts[1 + 1]
    printf("INSERT IGNORE INTO mysql.global_priv (Host, User, Priv) VALUES (\"%s\", \"%s\", JSON_OBJECT(\"plugin\",\"mysql_native_password\",\"authentication_string\",\"%s\",\"access\",JSON_OBJECT(\"all\",true)));\n", host, user, hash) >> sqlfile
}

# 2. Add GRANT statements
/- GRANT ALL PRIVILEGES ON / {
    split($0, parts, " ON ")
    split(parts[1 + 1], right, " TO ")
    db = fix(right[1])
    gsub("\\*", "", db)
    gsub(" ", "", db)
    gsub("\x27", "", right[2])
    split(right[2], creds, "@")
    user = creds[1]
    host = creds[2]
    printf("GRANT ALL PRIVILEGES ON `%s`.* TO '%s'@'%s';\n", db, user, host) >> sqlfile
}
' "$YAML"

echo "FLUSH PRIVILEGES;" >> "$SQL"

echo "🚀 Applying SQL to MySQL..."
cat "$SQL" | tee /tmp/rgs_mysql_debug_${USER}.sql | mysql -u root 2>&1 | tee /tmp/rgs_mysql_log_${USER}.txt

echo "✅ Restoration complete for: $USER"
echo "📝 SQL:  /tmp/rgs_mysql_debug_${USER}.sql"
echo "📄 Log: /tmp/rgs_mysql_log_${USER}.txt"

