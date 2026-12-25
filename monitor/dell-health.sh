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
cpu_limit=${HEALTH_CPU_LIMIT:-90}
drive_limit=${HEALTH_DRIVE_LIMIT:-70}
drive=${HEALTH_DRIVE:-/dev/nvme0}
sys=${HEALTH_SYS:-/sys}
reboot_file=${HEALTH_REBOOT_FILE:-/var/run/reboot-required}
# A virtual machine has no temperature or drive health of its own. The machine it runs on has.
virtual=${HEALTH_VIRTUAL:-$(systemd-detect-virt --quiet --vm && echo yes || echo no)}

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
    smart=$(limited smartctl -H -A "$drive") || true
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

check_disks
if [ "$virtual" != yes ]; then check_cpu; check_drive; fi
check_units
# A note for the journal only: updates waiting for a restart are no fault.
[ ! -e "$reboot_file" ] || echo "note: updates are waiting for a restart"

finish _vault-health "${1-}"
