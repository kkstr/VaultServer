#!/bin/bash
# Checks a Proxmox server and reports to the Pi, the way dell-health.sh does on `vault`. It runs every 5 minutes from
# vaultserver-pve-health.timer. It only reads. If it or the server stops, the missing report is the alarm.
#
#   pve-health.sh            check and report
#   pve-health.sh --print    check and print, report nothing
#   pve-health.sh --name     print the name it reports under
#   pve-health.sh --acknowledge   as root: the openings of the case so far are known, so stop the alarm about them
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

# The switch under the server's side panel. The management chip writes each opening in its event log, so one that was opened and
# closed between two checks is seen too. An opening stays an alarm until --acknowledge. The log itself is never changed.
#
# case_seen has the log's last line when the openings were last acknowledged, or "none", and then whether the case was open.
# Lines are compared, not times, because the chip's clock can be wrong.
case_seen=${HEALTH_CASE_SEEN:-/var/lib/vaultserver/case-acknowledged}
case_known=no case_reason='' case_unread='' case_log='' case_now='' case_new=''
read_case() {
    local sensors last open=no seen=none seen_open=no n
    # A machine that never had the switch says nothing. One that had it and lost it does.
    if [ ! -e "${HEALTH_IPMI:-/dev/ipmi0}" ]; then
        [ ! -e "$case_seen" ] || case_unread="can't read whether the case was opened"
        return 0
    fi
    # Not through a pipe, which would hide a failure. An empty log says so in words, without a "|".
    if ! sensors=$(ipmitool sdr elist all 2>/dev/null) || ! case_log=$(ipmitool sel elist 2>/dev/null); then
        case_unread="can't read whether the case was opened"
        return 0
    fi
    if ! grep -q '^Intrusion  *|' <<<"$sensors"; then
        [ ! -e "$case_seen" ] || case_unread="can't read whether the case was opened"
        return 0
    fi
    case_log=$(sed -n '/|/ {s/^ *//; s/ *$//; p}' <<<"$case_log")
    # "ok" with nothing after it is closed. Any other status is no reading.
    case_now=$(awk -F'|' '/^Intrusion  *[|]/ {gsub(/ /, "", $3); gsub(/^ +| +$/, "", $5); print ($3 != "ok" ? "unread" : $5 == "" ? "closed" : "open"); exit}' <<<"$sensors")
    if [ "$case_now" = unread ]; then case_unread="the case's switch gives no reading"
    elif grep '^Intrusion Cable  *|' <<<"$sensors" | grep -Evq '[|] *Connected *$'; then case_unread="the case's switch is unplugged"; fi
    [ "$case_now" != open ] || open=yes
    case_known=yes
    if [ -r "$case_seen" ]; then { read -r seen && read -r seen_open; } <"$case_seen" || true; fi
    if [ "$seen" = none ]; then case_new=$case_log
    elif grep -Fxq -- "$seen" <<<"$case_log"; then case_new=$(seen=$seen awk 'found; $0 == ENVIRON["seen"] {found = 1}' <<<"$case_log")
    else
        case_new=$case_log
        case_reason="the log of openings was emptied"
    fi
    case_new=$(awk -F'|' '$4 ~ /Physical Security/ && $6 ~ /^ *Asserted$/' <<<"$case_new")
    if [ -n "$case_new" ]; then
        n=$(wc -l <<<"$case_new")
        last=$(tail -n 1 <<<"$case_new" | awk -F'|' '{gsub(/^ +| +$/, "", $2); gsub(/^ +| +$/, "", $3); print $2, $3}')
        case_reason="case opened $n time(s), last $last${case_reason:+; $case_reason}"
    fi
    if [ "$open" = yes ] && { [ -n "$case_new" ] || [ "$seen_open" != open ]; }; then
        case_reason="case is open now${case_reason:+; $case_reason}"
    fi
}

# Under a name of its own, because Gatus leaves the reason out of its emails, and a fault that lasts would hide this one. It goes at
# once, without waiting for three checks: the event log doesn't make up short spikes.
check_case() {
    read_case
    [ -z "$case_unread" ] || wrong case "$case_unread"
    [ "$case_known" = yes ] || return 0
    if [ "${1-}" = --print ]; then [ -z "$case_reason" ] || wrong opened "$case_reason"
    elif [ -n "$case_reason" ]; then
        # If the Pi doesn't know that name yet, the ordinary report has to say it.
        report "${name%-health}-case" false "$case_reason" || wrong opened "$case_reason"
    elif [ -z "$case_unread" ]; then report "${name%-health}-case" true || true; fi
}

acknowledge_case() {
    [ "$(id -u)" -eq 0 ] || { echo "refused: --acknowledge needs root" >&2; exit 1; }
    read_case
    if [ "$case_known" != yes ]; then
        [ -z "$case_unread" ] || { echo "refused: $case_unread" >&2; exit 1; }
        echo "This machine has no switch on its case."
        return 0
    fi
    install -d -m 755 "${case_seen%/*}"
    printf '%s\n' "$(tail -n 1 <<<"${case_log:-none}")" "$case_now" >"$case_seen.new"
    mv "$case_seen.new" "$case_seen"
    if [ -n "$case_new" ]; then echo "Acknowledged these openings of the case:"; echo "$case_new"
    else echo "No new openings of the case."; fi
    echo "The case is $case_now."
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

# The disks inside the running containers. A virtual machine has to report its own, as `vault` does.
check_container_disks() {
    local list id host table full=''
    list=$(pct list 2>/dev/null | awk '$2 == "running" {print $1, $NF}') || return 0 # check_guests says so.
    while read -r id host; do
        [ -n "$id" ] || continue
        # MP, volume, size, used, available, percent, path. A path can have spaces, so it is all that follows.
        if ! table=$(pct df "$id" 2>/dev/null </dev/null); then wrong guestdisk "can't read the disks of $host"; continue; fi
        full+=$(awk -v host="$host" -v limit="$disk_limit" 'NR > 1 && $6 + 0 >= limit {
            percent = int($6); $1 = $2 = $3 = $4 = $5 = $6 = ""; sub(/^ +/, ""); printf ", %s %s %d%% full", host, $0, percent}' <<<"$table")
    done <<<"$list"
    [ -z "$full" ] || wrong guestdisks "${full#, }"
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
if [ "${1-}" = --acknowledge ]; then acknowledge_case; exit 0; fi
check_case "${1-}"
check_disks
check_drives
check_hardware
check_pools
check_guests
check_container_disks
check_cluster
check_units
finish "$name" "${1-}"
