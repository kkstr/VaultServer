#!/bin/bash
# Sets up a machine's reports to the Pi: its health every 5 minutes, and on `vault` later the age of the last backup. It is
# safe to run twice. On a Proxmox server it installs the Proxmox check instead, and no backup report.
#
#   bash monitor.sh                               check only, changes nothing (the default)
#   sudo bash monitor.sh --apply                  install, or bring up to date. Asks for the token the first time
#   sudo bash monitor.sh --apply --new-token      ask for the address and token again
#   sudo bash monitor.sh --apply --with-backup    also report backups. Only once they are connected
#   sudo bash monitor.sh --apply --fewer-drives   on a Proxmox server, after taking a drive out on purpose
#   sudo bash monitor.sh --test-alarm             send one fault on purpose, to see the email arrive
#   sudo bash monitor.sh --undo                   remove it all
#
# Exit status: 0 all is as it should be, 3 something is missing (check only), 1 refused or failed.
set -euo pipefail
export LC_ALL=C
export PATH="$PATH:/usr/local/sbin:/usr/sbin:/sbin"

# The Pi on Tailscale, where Gatus listens. Offered when the address is asked for.
default_url=http://100.98.174.6:3002/api/v1/endpoints

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
files=$here/../monitor
programs=/usr/local/lib/vaultserver
units=/etc/systemd/system
config=/etc/vaultserver/report.conf
kept=/var/lib/vaultserver
case_seen=$kept/case-acknowledged
drop_in=$units/pdmlite-backup.service.d/vaultserver.conf
scripts=(report.sh dell-health.sh backup-report.sh)
all_units=(vaultserver-health.service vaultserver-health.timer vaultserver-backup-report.service
    vaultserver-backup-report.timer vaultserver-backup-good.service)
timer=vaultserver-health name=_vault-health
proxmox=no
if command -v pveversion >/dev/null; then
    proxmox=yes
    scripts=(report.sh pve-health.sh)
    all_units=(vaultserver-pve-health.service vaultserver-pve-health.timer)
    timer=vaultserver-pve-health name=$(bash "$files/pve-health.sh" --name)
    # Without Tailscale, the Pi's address at home.
    command -v tailscale >/dev/null || default_url=http://192.168.0.221:3002/api/v1/endpoints
fi

fail() { echo "refused: $*" >&2; exit 1; }
usage() { echo "usage: monitor.sh [--apply [--new-token] [--with-backup] [--fewer-drives] | --test-alarm | --undo]" >&2; exit 2; }

mode=check new_token=no with_backup=no fewer=no
while [ $# -gt 0 ]; do
    case $1 in
        --apply | --undo | --test-alarm) [ "$mode" = check ] || usage; mode=${1#--} ;;
        --new-token) new_token=yes ;;
        --with-backup) with_backup=yes ;;
        --fewer-drives) fewer=yes ;;
        *) usage ;;
    esac
    shift
done
[ "$mode" = apply ] || [ "$new_token$with_backup$fewer" = nonono ] || usage
[ "$proxmox$with_backup" != yesyes ] || fail "the vault's backups are reported by the machine that runs the vault"

problems=0
result() { # OK? TEXT
    if [ "$1" = yes ]; then echo "ok:      $2"; else echo "MISSING: $2"; problems=$((problems + 1)); fi
}
# Some terminals, such as the shell in Proxmox's page, put ESC[200~ and ESC[201~ around what is pasted. Spaces go too.
pasted() { printf %s "$1" | sed 's/\x1b\{0,1\}\[20[01]~//g' | tr -d '[:space:][:cntrl:]'; }
yes_if() { if "$@" >/dev/null 2>&1; then echo yes; else echo no; fi; }
installed() {
    local f
    for f in "${scripts[@]}"; do cmp -s "$files/$f" "$programs/$f" || return 1; done
    for f in "${all_units[@]}"; do cmp -s "$files/$f" "$units/$f" || return 1; done
    [ "$proxmox" = yes ] || cmp -s "$files/pdmlite-backup-drop-in.conf" "$drop_in"
}
running() { systemctl is-active --quiet "$1" && systemctl is-enabled --quiet "$1"; }

check() {
    result "$(yes_if command -v smartctl)" "smartctl, which reads the drive's health"
    result "$(yes_if installed)" "the scripts and units are installed, as in this folder"
    # Only root can see into the folder.
    if [ "$(id -u)" -eq 0 ]; then
        result "$(yes_if test "$(stat -c '%a %U' "$config" 2>/dev/null)" = "600 root")" "the address and token, readable by root only"
    fi
    result "$(yes_if running "$timer.timer")" "the health check runs every 5 minutes"
    [ "$proxmox" = no ] || return 0
    if running vaultserver-backup-report.timer; then
        echo "ok:      backups are reported every hour"
    else
        echo "note:    backups are not reported. That is right until they are connected"
    fi
}

if [ "$mode" = check ]; then
    check
    echo "Nothing was changed."
    [ "$problems" -eq 0 ] || exit 3
    exit 0
fi

[ "$(id -u)" -eq 0 ] || fail "--$mode needs sudo"

if [ "$mode" = undo ]; then
    for u in "$timer.timer" vaultserver-backup-report.timer; do
        systemctl disable --now "$u" >/dev/null 2>&1 || true
    done
    # One file at a time, each by name.
    for u in "${all_units[@]}"; do rm -f "${units:?}/${u:?}"; done
    for f in "${scripts[@]}"; do rm -f "${programs:?}/${f:?}"; done
    rm -f /etc/systemd/system/pdmlite-backup.service.d/vaultserver.conf /etc/vaultserver/report.conf \
        /etc/vaultserver/report.conf.new /var/lib/vaultserver/last-backup-good /run/vaultserver-health/counts \
        /run/vaultserver-health/counts.new "$case_seen" "$case_seen.new" \
        "$kept/case-reported" "$kept/case-reported.new"
    rmdir /etc/systemd/system/pdmlite-backup.service.d /usr/local/lib/vaultserver /etc/vaultserver \
        /run/vaultserver-health 2>/dev/null || true
    systemctl daemon-reload
    echo "Removed. smartmontools stays installed."
    exit 0
fi

if [ "$mode" = test-alarm ]; then
    [ -r "$programs/report.sh" ] || fail "run --apply first"
    # shellcheck source=monitor/report.sh
    . "$programs/report.sh"
    report "$name" false "test alarm sent on purpose" || fail "the test alarm was not accepted"
    echo "Sent. An email should arrive. The next check, within 5 minutes, reports the real state again."
    exit 0
fi

# Everything that could stop the job is checked before anything is changed.
for f in "${scripts[@]}" "${all_units[@]}" pdmlite-backup-drop-in.conf; do
    [ -r "$files/$f" ] || fail "$files/$f is missing. Copy the monitor folder too"
done
[ "$with_backup" = no ] || [ -e "$kept/last-backup-good" ] ||
    fail "no good backup has been recorded. Connect backups, run --apply, then: sudo systemctl start pdmlite-backup"
ask=no
if [ "$new_token" = yes ] || [ ! -s "$config" ]; then
    ask=yes
    { : </dev/tty; } 2>/dev/null || fail "the token has to be typed in: log in to this machine and run it there, in a terminal"
fi

if [ "$ask" = yes ]; then
    url='' token=''
    trap '{ stty echo </dev/tty; } 2>/dev/null || true' EXIT
    printf 'Address of the reports, or just Enter for %s: ' "$default_url" >/dev/tty
    IFS= read -r url </dev/tty
    url=$(pasted "$url")
    url=${url:-$default_url}
    [[ $url =~ ^https?://[A-Za-z0-9._:/-]+$ ]] || fail "that is not a web address. Nothing was changed"
    # Off before the prompt is shown, so that nothing typed or sent straight after it can appear.
    stty -echo </dev/tty
    printf 'Token from the Pi (nothing shows as you type): ' >/dev/tty
    IFS= read -r token </dev/tty
    token=$(pasted "$token")
    stty echo </dev/tty
    echo >/dev/tty
    [[ $token =~ ^[0-9a-f]{48}$ ]] || fail "the token is 48 characters, 0-9 and a-f. Nothing was changed"
fi

command -v smartctl >/dev/null || {
    apt-get update -q
    # Without the recommended packages, which would bring a mail server.
    DEBIAN_FRONTEND=noninteractive apt-get install -y -q --no-install-recommends smartmontools
}

install -d -m 755 "$programs"
[ "$proxmox" = yes ] || install -d -m 755 "$kept" "${drop_in%/*}"
install -m 644 "$files/report.sh" "$programs/report.sh"
for f in "${scripts[@]:1}"; do install -m 755 "$files/$f" "$programs/$f"; done
for u in "${all_units[@]}"; do install -m 644 "$files/$u" "$units/$u"; done
[ "$proxmox" = yes ] || install -m 644 "$files/pdmlite-backup-drop-in.conf" "$drop_in"
if [ "$ask" = yes ]; then
    install -d -m 700 "${config%/*}"
    # The number of drives stays, because a new token is no reason to forget one that died.
    drives_line=$(sed -n '/^DRIVES=/p' "$config" 2>/dev/null | tail -n 1) || drives_line=''
    (umask 077; printf 'REPORT_URL=%s\nREPORT_TOKEN=%s\n%s' "$url" "$token" "${drives_line:+$drives_line$'\n'}" > "$config.new")
    sync "$config.new"
    mv "$config.new" "$config"
    unset token
fi
if [ "$proxmox" = yes ]; then
    # Written again each time, so run --apply after adding a drive. One less can be a drive that died, and counting again would
    # end its alarm.
    drives=$("$programs/pve-health.sh" --count-drives)
    known=$(sed -n 's/^DRIVES=\([0-9]*\)$/\1/p' "$config" | tail -n 1)
    if [ "$fewer" = no ] && [ -n "$known" ] && [ "$drives" -lt "$known" ]; then
        echo "WARNING: only $drives of $known drives are here. It goes on expecting $known. If you took one out, add --fewer-drives." >&2
        drives=$known
    fi
    sed -i '/^DRIVES=/d' "$config"
    echo "DRIVES=$drives" >> "$config"
    echo "It expects the $drives drives."
    # The openings before the first installation count as known, and are shown. Never again after that: it would end an alarm.
    [ -e "$case_seen" ] || "$programs/pve-health.sh" --acknowledge
fi
systemctl daemon-reload
systemctl enable --quiet --now "$timer.timer"
if [ "$with_backup" = yes ]; then systemctl enable --quiet --now vaultserver-backup-report.timer; fi

# One check now, to show whether the Pi takes the report. It not answering is no reason to fail: Gatus may not be
# there yet, and the timer tries again.
if systemctl start "$timer.service"; then
    echo "The first report was accepted. What the check said:"
else
    echo "warning: the first report was not accepted. What the check said:" >&2
fi
journalctl -u "$timer" --no-pager -n 8 -o cat || true

check
[ "$problems" -eq 0 ] || fail "not everything is as it should be"
echo "Done."
