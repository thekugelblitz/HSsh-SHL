#!/bin/bash
set -euo pipefail
while IFS= read -r userfile; do
  user=$(basename "$userfile")
  echo "Fixing $user…"
  # Force-clear the suspended flag in the user file
  sed -i 's/^SUSPENDED=.*/SUSPENDED=0/' "$userfile"
  # Re-run the cPanel unsuspend script
  /usr/local/cpanel/scripts/unsuspendacct "$user" "User transferred to another server"
done < <(grep -l '^SUSPENDED=1$' /var/cpanel/users/*)

