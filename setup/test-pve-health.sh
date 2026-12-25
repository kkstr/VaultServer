#!/bin/bash
# Tests what the health scripts do when a command hangs, and the check of a disk that is handed to a container. With stand-ins and
# made-up files in a folder of its own, so it needs no root and can run anywhere. test-monitor.sh tests the rest, installed for real.
# shellcheck disable=SC2016 # Text in single quotes is meant as it is.
set -Eeuo pipefail
trap 'echo "failed at line $LINENO: $BASH_COMMAND" >&2; cat "$T/out" >&2' ERR
here=$(cd "$(dirname "$0")" && pwd)
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
export T
step() { echo "== $*"; }
stand_in() { printf '#!/bin/bash\n%s\n' "$2" >"$T/bin/$1"; chmod 755 "$T/bin/$1"; }

mkdir -p "$T"/{bin,guests/qemu-server,guests/lxc,proc/4242}
bash "$here/../monitor/pve-health.sh" --name >/dev/null
# "hangs" names the commands that never answer.
cat >"$T/hang" <<'END'
if [ -e "$T/hangs" ] && grep -qxF -- "$1" "$T/hangs"; then exec sleep 60; fi
END
stand_in smartctl 'if [ "$1" = --scan ]; then . "$T/hang" scan; printf "%s\n" "/dev/sda -d scsi # x" "/dev/sdb -d scsi # x" "bus0 -d megaraid,0 # x"; exit; fi
. "$T/hang" "smartctl ${!#}"
echo "SMART overall-health self-assessment test result: PASSED"'
stand_in lsblk '. "$T/hang" lsblk; case $3 in /dev/sdb) echo sata ;; esac'
stand_in lvs '. "$T/hang" lvs; echo "data 1.0 1.0"'
stand_in qm '. "$T/hang" qm; echo " 100 vault running 1 1 1"'
stand_in pct '. "$T/hang" "pct $1"; case $1 in status) cat "$T/status" ;; list) echo "112 running nas" ;; df) echo "MP Volume Size Used Avail Use% Path" ;; esac'
stand_in lxc-info '. "$T/hang" lxc-info; [ "$*" = "-n 112 -pH" ] && echo 4242'
stand_in ipmitool '. "$T/hang" ipmitool; case $1 in sel) echo "SEL has no entries" ;; *) echo "Fan1 | 30h | ok | 7.1 | 720 RPM" ;; esac'
stand_in systemctl '. "$T/hang" systemctl'
stand_in df '. "$T/hang" df; printf "%s\n" "Filesystem x" "/dev/x 100 1 99 1% /"'
stand_in findmnt '. "$T/hang" findmnt; [ -s "$T/mounted" ] && cat "$T/mounted"'
stand_in corosync-quorumtool '. "$T/hang" corosync; printf "%s\n" "Quorate: Yes" "Total votes: 1"'
printf 'hostname: nas\nonboot: 1\nmp0: local-lvm:vm-112-disk-1,mp=/srv/files,size=500G\nmp1: /mnt/bulk,mp=/srv/bulk\n[before]\nmp1: /mnt/bulk,mp=/srv/old\n' >"$T/guests/lxc/112.conf"
echo 'onboot: 1' >"$T/guests/qemu-server/100.conf"
echo 'quorum_votes: 1' >"$T/guests/corosync.conf"
export PATH=$T/bin:$PATH HEALTH_TIME_LIMIT=1 HEALTH_GUESTS=$T/guests HEALTH_DRIVES=2 HEALTH_IPMI=$T/bin HEALTH_CASE_SEEN=$T/seen/case HEALTH_NODE=pve \
    HEALTH_FSTAB=$T/fstab HEALTH_PROC=$T/proc HEALTH_STATE=$T/counts VAULTSERVER_CONFIG=$T/none

well() {
    rm -f "$T/hangs"
    printf '# /mnt/bulk\n/dev/pve/root / ext4 defaults 0 1\nUUID=BADCF170DCF12773 /mnt/bulk ntfs3 rw,nofail 0 0\n' >"$T/fstab"
    echo 'ntfs3 rw,nosuid,noatime' >"$T/mounted"
    echo 'status: running' >"$T/status"
    mounts ntfs3
}
mounts() { # TYPE, as the kernel lists them for a process in the container
    printf '%s\n' '900 800 252:9 / / rw,relatime shared:1 master:2 - ext4 /dev/mapper/pve-vm--112--disk--0 rw' \
        "910 900 8:17 / /srv/bulk rw,noatime shared:3 master:4 - $1 /dev/sdb1 rw" >"$T/proc/4242/mountinfo"
}
says() { # SECONDS LINES: all that it says, within that time
    local limit=$1 start=$SECONDS; shift
    rc=0; timeout 50 bash "$here/../monitor/pve-health.sh" --print >"$T/out" 2>&1 || rc=$?
    diff <(printf '%s\n' "$@" | sort) <(sort "$T/out")
    [ $((SECONDS - start)) -le "$limit" ] || { echo "it took $((SECONDS - start)) s" >&2; return 1; }
}

step "All well"
well; says 10 'all well'

step "The disk for the container"
: >"$T/mounted"; says 10 'bulk: the disk for /mnt/bulk is not connected'; well
echo 'ntfs3 ro,nosuid' >"$T/mounted"; says 10 'bulk: the disk in /mnt/bulk can only be read'; well
mounts ext4; says 10 "bulkguest: nas doesn't have the disk of /mnt/bulk"; well
rm "$T/proc/4242/mountinfo"; says 10 "bulkguest: nas doesn't have the disk of /mnt/bulk"; well
echo lxc-info >"$T/hangs"; says 10 "bulkguest: nas doesn't have the disk of /mnt/bulk"; well
echo 'status: stopped' >"$T/status"; mounts ext4; says 10 'all well'; well # The check of the guests is about that.
echo findmnt >"$T/hangs"; says 10 "bulk: can't read whether /mnt/bulk is connected"; well
# pve2, and any node without such a disk.
printf '# /mnt/bulk\n/dev/pve/root / ext4 defaults 0 1\n' >"$T/fstab"; : >"$T/mounted"; mounts ext4; says 10 'all well'; well

step "A command that never answers is a fault of its own, and hides no other"
hangs() { echo "$1" >"$T/hangs"; : >"$T/mounted"; says 20 "${@:2}"; well; }
off='bulk: the disk for /mnt/bulk is not connected'
hangs 'smartctl /dev/sdb' "healthb: can't read drive sdb" "$off"
hangs scan "drives: can't list the drives" "$off"
hangs lsblk 'drives: 1 of 2 drives left' "$off"
hangs lvs "pool: can't read the storage" "$off"
hangs qm "guests: can't list the virtual machines" "$off"
hangs 'pct df' "guestdisk: can't read the disks of nas" "$off"
hangs 'pct list' "guests: can't list the virtual machines" "$off"
hangs ipmitool "case: can't read whether the case was opened" "chip: can't read the hardware's sensors" "$off"
hangs systemctl "units: can't list failed units" "$off"
hangs df "disk/: can't read space on /" "$off"
hangs corosync "cluster: no majority in the cluster" "$off"

step "Nor does one that can't even be killed, as when the kernel waits for a dead drive"
stand_in timeout 'shift 3; exec "$@"'
hangs 'smartctl /dev/sdb' "healthb: can't read drive sdb" "$off"
rm "$T/bin/timeout"

step "Many of them at once: still a report, within the time that systemd gives it"
printf '%s\n' ipmitool lsblk 'smartctl bus0' lvs qm 'pct df' 'pct list' systemctl corosync findmnt >"$T/hangs"
rc=0; HEALTH_TIME_TOTAL=3 timeout 50 bash "$here/../monitor/pve-health.sh" --print >"$T/out" 2>&1 || rc=$?
[ "$rc" = 3 ]; grep -F "can't list failed units" "$T/out" >/dev/null
well

step "The Dell's own script"
export HEALTH_MOUNTS=/ HEALTH_REBOOT_FILE=$T/none HEALTH_VIRTUAL=no HEALTH_SYS=$T/sys HEALTH_DRIVE=/dev/nvme0
mkdir -p "$T/sys/class/hwmon/hwmon0"; echo coretemp >"$T/sys/class/hwmon/hwmon0/name"; echo 40000 >"$T/sys/class/hwmon/hwmon0/temp1_input"
echo 'smartctl /dev/nvme0' >"$T/hangs"
rc=0; timeout 20 bash "$here/../monitor/dell-health.sh" --print >"$T/out" 2>&1 || rc=$?
[ "$rc" = 3 ]; [ "$(cat "$T/out")" = "drive: can't read the drive's health" ]

echo; echo "all passed"
