#!/bin/bash
set -euo pipefail
# Kill all MySQL Sleep processes (except system/replication)
# No logging, no output, minimal footprint

SQL=$(mysql -Nse "
  SELECT CONCAT('KILL ', id, ';')
  FROM information_schema.processlist
  WHERE command = 'Sleep'
    AND user NOT IN ('system user', 'replication');
")

[ -n "$SQL" ] && mysql -e "$SQL"

