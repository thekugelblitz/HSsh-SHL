#!/bin/bash
set -euo pipefail
echo "════════ SERVER HEALTH $(date) ════════"
echo ""
echo "─── CPU / RAM ───"
top -bn1 | head -5

echo ""
echo "─── LVE Top Abusers ───"
lvectl list | sort -k3 -rn | head -10

echo ""
echo "─── MySQL Connections ───"
mysql -e "SELECT COUNT(*) total, SUM(command='Sleep') sleeping, SUM(command!='Sleep') active FROM information_schema.processlist;" 2>/dev/null

echo ""
echo "─── MySQL Slow Queries ───"
mysql -e "SHOW STATUS LIKE 'Slow_queries';" 2>/dev/null

echo ""
echo "─── Redis Status ───"
redis-cli info stats 2>/dev/null | grep -E "keyspace_hits|keyspace_misses|connected_clients"

echo ""
echo "─── LiteSpeed Processes ───"
ps aux | grep lsphp | grep -v grep | wc -l | xargs echo "Active lsphp workers:"

echo ""
echo "─── Mail Queue ───"
exim -bpc 2>/dev/null | xargs echo "Queued emails:"
