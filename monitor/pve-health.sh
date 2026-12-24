#!/bin/bash
# Checks a Proxmox server and reports to the Pi, the way dell-health.sh does on `vault`. It runs every 5 minutes from
# vaultserver-pve-health.timer. It only reads. If it or the server stops, the missing report is the alarm.
#
#   pve-health.sh            check and report
#   pve-health.sh --print    check and print, report nothing
#   pve-health.sh --name     print the name it reports under
set -euo pipefail
export LC_ALL=C
export PATH="$PATH:/usr/local/sbin:/usr/sbin:/sbin"
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
HEALTH_MOUNTS=${HEALTH_MOUNTS:-/} # Proxmox keeps /boot there too.
# shellcheck source=monitor/report.sh
. "$here/report.sh"

# Each server reports under its own name, which Gatus on the Pi has to know: _pve-health, _pve2-health.
node=${HEALTH_NODE:-$(hostname)}
name=_${node,,}-health
if [ "${1-}" = --name ]; then echo "$name"; exit 0; fi

# The limits, explained in monitor/README.md.
drive_limit=${HEALTH_DRIVE_LIMIT:-55}
defect_limit=${HEALTH_DEFECT_LIMIT:-20}
guests=${HEALTH_GUESTS:-/etc/pve}
# How many drives there should be, written by setup/monitor.sh. A drive that dies disappears from the list.
expected=${HEALTH_DRIVES:-$(setting DRIVES 2>/dev/null || true)}

# Kinds have only small letters, so a drive's number is written as a letter: drive 0 is "a".
letter() { printf '%b' "\\$(printf '%03o' $((97 + $1 % 26)))"; }

# The drives behind the RAID controller too. The controller's own made-up drive has no health.
drives() { smartctl --scan 2>/dev/null | awk '$3 ~ /^(megaraid,|nvme|sat)/ {print $1, $3}'; }

check_drives() {
    local list device type n=0 smart name k health heat defects lost worn
    list=$(drives) || list=
    while read -r device type; do
        [ -n "$device" ] || continue
        name="drive ${type#megaraid,}" k=$(letter "$n") n=$((n + 1))
        smart=$(smartctl -H -A -l error -d "$type" "$device" 2>&1) || true
        health=$(sed -n 's/^SMART \(overall-health self-assessment test result\|Health Status\): *//p' <<<"$smart")
        if [ -z "$health" ]; then wrong "health$k" "can't read $name"; continue; fi
        case $health in OK | PASSED) ;; *) wrong "health$k" "$name is failing" ;; esac
        heat=$(sed -n 's/^\(Current Drive Temperature\|Temperature\): *\([0-9]*\).*/\2/p' <<<"$smart" | sed -n 1p)
        defects=$(sed -n 's/^Elements in grown defect list: *\([0-9]*\).*/\1/p' <<<"$smart")
        # The last column of the SAS error table, or an NVMe drive's own count.
        lost=$(awk '/^(read|write|verify):/ {n += $NF} /^Media and Data Integrity Errors:/ {gsub(",", ""); n += $NF} END {print n + 0}' <<<"$smart")
        worn=$(sed -n 's/^Percentage Used: *\([0-9]*\)%.*/\1/p' <<<"$smart")
        [ -z "$heat" ] || [ "$heat" -lt "$drive_limit" ] || wrong "heat$k" "$name $heat C"
        [ -z "$defects" ] || [ "$defects" -lt "$defect_limit" ] || wrong "defects$k" "$name has $defects defects"
        [ "$lost" -eq 0 ] || wrong "lost$k" "$name has $lost unreadable places"
        [ -z "$worn" ] || [ "$worn" -lt 90 ] || wrong "worn$k" "$name ${worn}% worn"
    done <<<"$list"
    if [ "$n" -eq 0 ]; then wrong drives "can't list the drives"
    elif [ -n "$expected" ] && [ "$n" -lt "$expected" ]; then wrong drives "$n of $expected drives left"; fi
}

# What the server's own management chip (iDRAC) says: fans, temperatures, power supplies, the RAID battery and drive bays.
check_hardware() {
    local all bad
    [ -e "${HEALTH_IPMI:-/dev/ipmi0}" ] || return 0 # An ordinary PC has none.
    all=$(ipmitool sdr elist all 2>/dev/null) || { wrong chip "can't read the hardware's sensors"; return; }
    bad=$(awk -F'|' '
        { name = $1; status = $3; gsub(/^ +| +$/, "", name); gsub(/ /, "", status) }
        status ~ /^(nc|cr|nr|lnc|lcr|lnr|unc|ucr|unr)$/ ||
            (status == "ok" && $5 ~ /[Ff]ail|[Ff]ault|AC lost|Low|Redundancy Lost|Non-Redundant|In Critical Array|Rebuild/) {
            printf "%s%s", (n++ ? ", " : ""), name
        }' <<<"$all")
    [ -z "$bad" ] || wrong hardware "hardware: $bad"
}

# Space handed out to virtual machines. A full pool stops all of them at once.
check_pools() {
    local pools pool data meta
    pools=$(lvs --noheadings --separator ' ' -o lv_name,data_percent,metadata_percent -S 'lv_attr=~^t' 2>/dev/null) ||
        { wrong pool "can't read the storage"; return; }
    while read -r pool data meta; do
        [ -n "$pool" ] || continue
        [ "${data%.*}" -lt "$disk_limit" ] || wrong pool "storage $pool ${data%.*}% full"
        [ "${meta%.*}" -lt "$disk_limit" ] || wrong poolmeta "storage $pool index ${meta%.*}% full"
    done <<<"$pools"
}

# Every virtual machine and container that is set to start by itself should be running. Others are nobody's fault.
check_guests() {
    local running conf id stopped=''
    running=$({ qm list && pct list; } 2>/dev/null | awk '$2 == "running" || $3 == "running" {print $1}') ||
        { wrong guests "can't list the virtual machines"; return; }
    for conf in "$guests"/qemu-server/*.conf "$guests"/lxc/*.conf; do
        [ -e "$conf" ] || continue
        # Only what applies now. Snapshots follow, each under its [name].
        grep -qx 'onboot: 1' <<<"$(sed '/^\[/,$d' "$conf")" || continue
        id=$(basename "$conf" .conf)
        grep -qx "$id" <<<"$running" || stopped+=" $id"
    done
    [ -z "$stopped" ] || wrong guests "not running:$stopped"
}

# Without a majority of votes nothing can be started or changed in the cluster, while what runs goes on as if nothing were wrong.
check_cluster() {
    local conf=$guests/corosync.conf said have want lost=''
    [ -e "$conf" ] || return 0 # A server on its own.
    said=$(corosync-quorumtool -s 2>/dev/null) || true # It also fails when votes are short.
    if ! grep -q '^Quorate: *Yes' <<<"$said"; then wrong cluster "no majority in the cluster"; return; fi
    # From the settings, because corosync itself expects fewer after it started alone. The Pi's third vote is lost silently otherwise.
    want=$(awk '/^ *(quorum_)?votes:/ {n += $2} END {print n + 0}' "$conf")
    have=$(awk '/^Total votes:/ {print $3}' <<<"$said")
    [ "${have:-0}" -lt "$want" ] || return 0
    if grep -q '^ *device *{' "$conf" && ! grep -Eq '^ *0 +1 +Qdevice' <<<"$said"; then lost=", the Pi's is missing"; fi
    wrong cluster "${have:-0} of $want votes in the cluster$lost"
}

if [ "${1-}" = --count-drives ]; then drives | wc -l; exit 0; fi
check_disks
check_drives
check_hardware
check_pools
check_guests
check_cluster
check_units
finish "$name" "${1-}"
