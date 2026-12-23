#!/bin/bash
# Reports to the Pi whether the vault's last good backup is recent. It runs every hour from
# vaultserver-backup-report.timer, which is only turned on once backups are connected.
set -euo pipefail
export LC_ALL=C
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=monitor/report.sh
. "$here/report.sh"

# Written each time pdmlite-backup.service succeeds. See vaultserver-backup-good.service.
stamp=${BACKUP_STAMP:-/var/lib/vaultserver/last-backup-good}
limit=$((26 * 3600))

if [ ! -e "$stamp" ]; then
    report _nightly-backup false "no good backup recorded"
else
    age=$(($(date +%s) - $(stat -c %Y "$stamp")))
    if [ "$age" -le "$limit" ]; then
        report _nightly-backup true
    else
        report _nightly-backup false "last good backup $((age / 3600)) hours old"
    fi
fi
