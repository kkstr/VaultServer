#!/bin/bash
# Checks the Dell and reports to the Pi: well, or not well with a short reason. It runs every 5 minutes from
# vaultserver-health.timer. If it or the Dell stops, the missing report is the alarm.
#
#   dell-health.sh            check and report
#   dell-health.sh --print    check and print, report nothing
set -euo pipefail
export LC_ALL=C
export PATH="$PATH:/usr/local/sbin:/usr/sbin:/sbin"
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=monitor/report.sh
. "$here/report.sh"

# The limits, explained in monitor/README.md. The variables are there so that the test can set off each one.
disk_limit=${HEALTH_DISK_LIMIT:-85}
cpu_limit=${HEALTH_CPU_LIMIT:-90}
drive_limit=${HEALTH_DRIVE_LIMIT:-70}
# Something must be wrong this many checks in a row before it is reported as a fault.
times=${HEALTH_TIMES:-3}
read -r -a mounts <<<"${HEALTH_MOUNTS:-/ /boot}"
drive=${HEALTH_DRIVE:-/dev/nvme0}
sys=${HEALTH_SYS:-/sys}
state=${HEALTH_STATE:-/run/vaultserver-health/counts}
reboot_file=${HEALTH_REBOOT_FILE:-/var/run/reboot-required}
# A virtual machine has no temperature or drive health of its own. The machine it runs on has.
virtual=${HEALTH_VIRTUAL:-$(systemd-detect-virt --quiet --vm && echo yes || echo no)}

found=() # "kind: reason", one for each thing that is wrong now
wrong() { found+=("$1: $2"); }

check_disks() {
    local m used
    for m in "${mounts[@]}"; do
        used=$(df -P "$m" 2>/dev/null | awk 'NR==2 {sub("%", "", $5); print $5}') || used=
        if [ -z "$used" ]; then wrong "disk$m" "can't read space on $m"
        elif [ "$used" -ge "$disk_limit" ]; then wrong "disk$m" "$m ${used}% full"; fi
    done
}

check_cpu() {
    local h input heat hottest=''
    for h in "$sys"/class/hwmon/hwmon*; do
        [ "$(cat "$h/name" 2>/dev/null)" = coretemp ] || continue
        for input in "$h"/temp*_input; do
            heat=$(cat "$input" 2>/dev/null) || continue
            if [ -z "$hottest" ] || [ "$heat" -gt "$hottest" ]; then hottest=$heat; fi
        done
    done
    if [ -z "$hottest" ]; then wrong cpu "can't read CPU temperature"
    elif [ $((hottest / 1000)) -ge "$cpu_limit" ]; then wrong cpu "CPU $((hottest / 1000)) C"; fi
}

# The number after "NAME:" in smartctl's report.
smart_number() { sed -n "s/^$1:[[:space:]]*\([0-9][0-9a-fA-Fx,]*\).*/\1/p" <<<"$smart" | tr -d , | sed -n 1p; }

check_drive() {
    local health warning used spare least errors heat
    smart=$(smartctl -H -A "$drive" 2>&1) || true
    health=$(sed -n 's/^SMART overall-health self-assessment test result: //p' <<<"$smart")
    if [ -z "$health" ]; then wrong drive "can't read the drive's health"; return; fi
    [ "$health" = PASSED ] || wrong drive "drive health is not PASSED"
    warning=$(smart_number 'Critical Warning')
    used=$(smart_number 'Percentage Used')
    spare=$(smart_number 'Available Spare')
    least=$(smart_number 'Available Spare Threshold')
    errors=$(smart_number 'Media and Data Integrity Errors')
    heat=$(smart_number 'Temperature')
    [ -z "$warning" ] || [ $((warning)) -eq 0 ] || wrong warning "drive warning $warning"
    [ -z "$used" ] || [ "$used" -lt 90 ] || wrong wear "drive ${used}% worn"
    [ -z "$spare" ] || [ -z "$least" ] || [ "$spare" -gt "$least" ] || wrong spare "drive spare blocks low"
    [ -z "$errors" ] || [ "$errors" -eq 0 ] || wrong errors "drive has $errors media errors"
    [ -z "$heat" ] || [ "$heat" -lt "$drive_limit" ] || wrong heat "drive $heat C"
}

check_units() {
    local units
    if ! units=$(systemctl list-units --state=failed --plain --no-legend 2>/dev/null); then
        wrong units "can't list failed units"
        return
    fi
    # Not the reports themselves: they fail when the Pi can't be reached, which is no fault of the Dell.
    units=$(awk '$1 !~ /^vaultserver-(health|backup-report)\.service$/ {print $1}' <<<"$units" | paste -s -d ' ' -)
    [ -z "$units" ] || wrong units "failed: $units"
}

check_disks
if [ "$virtual" != yes ]; then check_cpu; check_drive; fi
check_units
# A note for the journal only: updates waiting for a restart are no fault.
[ ! -e "$reboot_file" ] || echo "note: updates are waiting for a restart"

if [ "${1-}" = --print ]; then
    [ "${#found[@]}" -gt 0 ] || { echo "all well"; exit 0; }
    printf '%s\n' "${found[@]}"
    exit 3
fi

# How many checks in a row each kind of fault has been there. A damaged or missing file counts from nothing.
declare -A before=()
if [ -r "$state" ]; then
    while read -r kind count; do
        [[ $kind =~ ^[a-z/]+$ && $count =~ ^[0-9]{1,6}$ ]] || continue
        before[$kind]=$((10#$count))
    done < <(tr -d '\0' < "$state")
fi
reasons='' counts=''
for f in "${found[@]+"${found[@]}"}"; do
    kind=${f%%:*} reason=${f#*: }
    n=$((${before[$kind]-0} + 1))
    counts+="$kind $n"$'\n'
    echo "found: $reason ($n in a row)"
    [ "$n" -lt "$times" ] || reasons+="${reasons:+; }$reason"
done
printf '%s' "$counts" > "$state.new"
mv "$state.new" "$state"

if [ -z "$reasons" ]; then report _dell-health true; else report _dell-health false "$reasons"; fi
