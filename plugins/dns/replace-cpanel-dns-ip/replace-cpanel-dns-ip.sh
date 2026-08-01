#!/bin/bash
set -euo pipefail

# Replace IP in all cPanel DNS zone files

OLD_IP="103.171.45.166"
NEW_IP="103.171.45.137"

ZONE_DIR="/var/named"
BACKUP_DIR="/var/named/backup_$(date +%F_%T)"
mkdir -p "$BACKUP_DIR"

echo "Backing up DNS zone files to: $BACKUP_DIR"
echo "Replacing $OLD_IP → $NEW_IP"

# Loop through all .db files
find "$ZONE_DIR" -type f -name "*.db" | while read -r ZONE_FILE; do
    echo "Processing: $ZONE_FILE"

    # Backup file
    cp "$ZONE_FILE" "$BACKUP_DIR/"

    # Replace IP in zone file
    sed -i "s/$OLD_IP/$NEW_IP/g" "$ZONE_FILE"
done

# Rebuild DNS zones
echo "Rebuilding DNS zone configs..."
/scripts/rebuilddnsconfig

# Reload BIND
echo "Restarting named..."
/scripts/restartsrv_named

echo "Done."

