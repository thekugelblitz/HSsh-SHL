#!/bin/bash
set -euo pipefail

echo "========================================"
echo " Installing HostingSpell SH (hssh) "
echo "========================================"

if [[ $EUID -ne 0 ]]; then
   echo "This script must be run as root" 
   exit 1
fi

# Ensure bin exists
mkdir -p /usr/local/bin
mkdir -p /etc/hssh
mkdir -p /var/lib/hssh/data
mkdir -p /var/lib/hssh/plugins
mkdir -p /var/log/hssh/jobs

echo "-> Stopping existing daemon..."
systemctl stop hsshd 2>/dev/null || true

echo "-> Copying binaries..."
cp hssh /usr/local/bin/
cp hsshd /usr/local/bin/
chmod +x /usr/local/bin/hssh
chmod +x /usr/local/bin/hsshd

echo "-> Copying configuration..."
if [ ! -f /etc/hssh/hssh.yaml ]; then
    cp config/hssh.yaml /etc/hssh/hssh.yaml
else
    echo "  Config already exists, skipping."
fi

echo "-> Copying plugins..."
cp -r plugins/* /var/lib/hssh/plugins/
find /var/lib/hssh/plugins/ -type f -name "*.sh" -exec chmod +x {} \;

echo "-> Installing systemd service..."
cp scripts/hsshd.service /etc/systemd/system/
systemctl daemon-reload
systemctl enable hsshd
systemctl start hsshd

echo "========================================"
echo " Installation Complete! "
echo "========================================"
echo "Run 'hssh' to open the dashboard."
echo "View daemon status with 'systemctl status hsshd'."
