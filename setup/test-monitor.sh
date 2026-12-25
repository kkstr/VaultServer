#!/bin/bash
# Tests monitor.sh and the scripts it installs, with a stand-in for Gatus and made-up sensors and drive. Only for a
# throwaway machine: it installs packages and units.
# shellcheck disable=SC2024 # What sudo's commands say goes to files of the ordinary user, on purpose.
# shellcheck disable=SC2016 # Text in single quotes is meant as it is.
set -Eeuo pipefail
[ "${GITHUB_ACTIONS-}" = true ] || { echo "only for GitHub's throwaway machines" >&2; exit 1; }
trap 'echo "failed at line $LINENO: $BASH_COMMAND" >&2' ERR

here=$(cd "$(dirname "$0")" && pwd)
script=$here/monitor.sh
work=$(mktemp -d)
# The units see neither /tmp nor /home, so what stands in for the hardware goes here.
fake=/var/lib/monitor-test
token=$(head -c 24 /dev/urandom | od -An -tx1 | tr -d ' \n')
url=http://127.0.0.1:3002/api/v1/endpoints
config=/etc/vaultserver/report.conf
counts=/run/vaultserver-health/counts
stamp=/var/lib/vaultserver/last-backup-good

step() { printf '\n== %s\n' "$*"; }
fails() { if "$@"; then echo "this should have failed: $*" >&2; return 1; fi; }
has() { grep -F -- "$1" "$2" >/dev/null || { echo "not in $2: $1" >&2; cat "$2" >&2; return 1; }; }

sudo mkdir -p "$fake/bin" "$fake/sys/class/hwmon/hwmon0"

cat > "$work/gatus.py" <<'PY'
import http.server, json, os, sys, urllib.parse
token, log = sys.argv[1], sys.argv[2]
work = os.path.dirname(log)
alarms = set() # As Gatus does it: an email when an alarm begins, and none again until it has ended.
class H(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        u = urllib.parse.urlsplit(self.path)
        q = urllib.parse.parse_qs(u.query)
        ok = self.headers.get('Authorization') == 'Bearer ' + token
        name = u.path.split('/')[-2]
        code = 401 if not ok else 404 if name.endswith('-case') and os.path.exists(work + '/no-case') else 200
        with open(log, 'a') as f:
            f.write('%s %s success=%s error=%s\n' % (code, name, q['success'][0],
                                                     q.get('error', [''])[0]))
        if code == 200 and q['success'][0] == 'true':
            alarms.discard(name)
        elif code == 200 and name not in alarms and not os.path.exists(work + '/no-internet'):
            alarms.add(name)
            with open(work + '/mails', 'a') as f:
                f.write(name + '\n')
        self.send_response(code)
        self.end_headers()
    def do_GET(self): # The Pi's checks of its internet, in the words of Gatus v5.38.0.
        u = urllib.parse.urlsplit(self.path)
        n = int(urllib.parse.parse_qs(u.query)['pageSize'][0]) if u.path.endswith('/_internet/statuses') else 0
        if os.path.exists(work + '/just-started'): n = 3
        good = [i != 1 or not os.path.exists(work + '/internet-was-down') for i in range(n)]
        body = json.dumps({'name': 'Internet', 'key': '_internet', 'results': [
            {'hostname': '1.1.1.1', 'duration': 6453043, 'conditionResults': [{'condition': '[CONNECTED] == true', 'success': g}],
             'success': g, 'timestamp': '2026-12-24T22:40:36.999207429Z'} for g in good],
            'events': [{'type': 'HEALTHY', 'timestamp': '2026-12-24T22:05:36.992411586Z'}]}, separators=(',', ':')).encode()
        self.send_response(200 if n else 404)
        self.end_headers()
        self.wfile.write(body)
    def log_message(self, *a): pass
http.server.HTTPServer(('127.0.0.1', 3002), H).serve_forever()
PY
gatus_log=$work/gatus.log
start_gatus() {
    python3 "$work/gatus.py" "$token" "$gatus_log" & gatus=$!
    for _ in $(seq 50); do ! (: </dev/tcp/127.0.0.1/3002) 2>/dev/null || return 0; sleep 0.1; done
    return 1
}
trap 'kill "${gatus:-0}" 2>/dev/null || true' EXIT
start_gatus

# Types the answers, as k would.
cat > "$work/apply.exp" <<'EXP'
set timeout 300
spawn -noecho sudo bash {*}$argv
expect {
    "Address of the reports" { send -- "$env(ADDRESS)\r"; exp_continue }
    "Token from the Pi" { send -- "$env(TOKEN)\r"; exp_continue }
    eof
}
exit [lindex [wait] 3]
EXP
apply() { # ADDRESS TOKEN [ARGUMENTS]
    ADDRESS=$1 TOKEN=$2 expect -f "$work/apply.exp" "$script" "${@:3}"
}

step "Checking changes nothing"
rc=0; bash "$script" > "$work/out" || rc=$?
[ "$rc" = 3 ]
has 'Nothing was changed' "$work/out"
[ ! -e /usr/local/lib/vaultserver ]

step "Without a terminal, or with a wrong token: refused, and nothing is changed"
fails sudo setsid -w bash "$script" --apply > "$work/out" 2>&1
has 'run it there, in a terminal' "$work/out"
fails apply "$url" not-a-token --apply > "$work/out"
has 'the token is 48 characters' "$work/out"
[ ! -e /usr/local/lib/vaultserver ] && [ ! -e /etc/vaultserver ]

step "Install. The token is neither shown nor logged"
sudo systemctl reset-failed
apply "$url" "$token" --apply > "$work/out"
cat "$work/out"
has 'The first report was accepted' "$work/out"
has 'Done.' "$work/out"
fails grep -F "$token" "$work/out"
sudo journalctl --no-pager > "$work/journal"
fails grep -F "$token" "$work/journal" >/dev/null
[ "$(sudo stat -c '%a %U' "$config")" = '600 root' ]
has '200 _vault-health success=true' "$gatus_log"
sudo bash "$script" > "$work/out"
sudo bash "$script" --apply > "$work/out"
has 'Done.' "$work/out"

step "Made-up sensors and drive"
sudo systemctl stop vaultserver-health.timer
sudo mkdir -p /etc/systemd/system/vaultserver-health.service.d
printf '%s\n' '[Unit]' 'StartLimitIntervalSec=0' '[Service]' \
    "Environment=PATH=$fake/bin:/usr/sbin:/usr/bin HEALTH_SYS=$fake/sys HEALTH_REBOOT_FILE=$fake/reboot HEALTH_VIRTUAL=no" \
    "EnvironmentFile=-$fake/limits" |
    sudo tee /etc/systemd/system/vaultserver-health.service.d/test.conf >/dev/null
printf '#!/bin/sh\ncat %s/smart\n' "$fake" | sudo tee "$fake/bin/smartctl" >/dev/null
sudo chmod 755 "$fake/bin/smartctl"
echo coretemp | sudo tee "$fake/sys/class/hwmon/hwmon0/name" >/dev/null
heat() { echo "$1" | sudo tee "$fake/sys/class/hwmon/hwmon0/temp1_input" >/dev/null; }
drive() { # HEALTH WARNING TEMPERATURE SPARE USED ERRORS
    printf '%s\n' "SMART overall-health self-assessment test result: $1" "Critical Warning:                   $2" \
        "Temperature:                        $3 Celsius" "Available Spare:                    $4%" \
        "Available Spare Threshold:          5%" "Percentage Used:                    $5%" \
        "Media and Data Integrity Errors:    $6" | sudo tee "$fake/smart" >/dev/null
}
well() {
    heat 40000; drive PASSED 0x00 40 100 1 0
    sudo rm -f "$fake/limits" "$fake/reboot"
    sudo systemctl reset-failed stand-in-broken.service 2>/dev/null || true
}
sudo systemctl daemon-reload
run() { : > "$gatus_log"; sudo systemctl start vaultserver-health.service; cat "$gatus_log"; }

well
run
has '200 _vault-health success=true error=' "$gatus_log"

# A fault is only reported when it has been there three times in a row.
alarms() { # REASON
    run; has 'success=true' "$gatus_log"
    run; has 'success=true' "$gatus_log"
    run; has "success=false error=$1" "$gatus_log"
    well
    run; has 'success=true' "$gatus_log"
}

step "Each fault is reported after three checks, and clears"
heat 91000; alarms 'CPU 91 C'
drive 'FAILED!' 0x00 40 100 1 0; alarms 'drive health is not PASSED'
drive PASSED 0x04 40 100 1 0; alarms 'drive warning 0x04'
drive PASSED 0x00 75 100 1 0; alarms 'drive 75 C'
drive PASSED 0x00 40 3 1 0; alarms 'drive spare blocks low'
drive PASSED 0x00 40 100 95 0; alarms 'drive 95% worn'
drive PASSED 0x00 40 100 1 '1,204'; alarms 'drive has 1204 media errors'
echo 'Permission denied' | sudo tee "$fake/smart" >/dev/null; alarms "can't read the drive's health"
printf 'HEALTH_DISK_LIMIT=0\nHEALTH_MOUNTS=/\n' | sudo tee "$fake/limits" >/dev/null; alarms '/ '
fails sudo systemd-run --wait --unit=stand-in-broken false
alarms 'failed: stand-in-broken.service'

step "A pending restart is only a note, and a long reason is cut to 100 characters"
sudo systemctl reset-failed
well
sudo touch "$fake/reboot"
run; has 'success=true' "$gatus_log"
sudo journalctl -u vaultserver-health --no-pager -n 20 > "$work/journal"
has 'waiting for a restart' "$work/journal"
well
heat 99000; drive 'FAILED!' 0x04 80 1 99 123456
run; run; run
[ "$(sed -n 's/.*error=//p' "$gatus_log" | awk '{print length($0)}')" = 100 ]
well

step "A damaged state file, and a power cut while writing it"
printf 'garbage\n\0\0\0cpu 99999999999999999999\ncpu x[$(id)]\n' | sudo tee "$counts" >/dev/null
sudo truncate -s 3 "$counts"
echo 'cpu 2' | sudo tee "$counts.new" >/dev/null
heat 91000
run; has 'success=true' "$gatus_log"
run; run; has 'success=false error=CPU 91 C' "$gatus_log"
well

step "The Pi unreachable, or refusing the token: the run fails and says why"
run
kill "$gatus"; wait "$gatus" || true
fails sudo systemctl start vaultserver-health.service
sudo journalctl -u vaultserver-health --no-pager -n 20 > "$work/journal"
has 'could not report _vault-health: answer 000' "$work/journal"
start_gatus
sudo systemctl reset-failed
apply "$url" "$(printf '0%.0s' {1..48})" --apply --new-token > "$work/out"
has 'refused the token (401)' "$work/out"
apply "$url" "$token" --apply --new-token > "$work/out"
has 'The first report was accepted' "$work/out"
sudo systemctl stop vaultserver-health.timer

step "A test alarm"
: > "$gatus_log"
sudo bash "$script" --test-alarm
has '200 _vault-health success=false error=test alarm sent on purpose' "$gatus_log"

step "Backups: off until asked for, and only once one has succeeded"
fails systemctl is-enabled --quiet vaultserver-backup-report.timer
fails sudo bash "$script" --apply --with-backup > "$work/out" 2>&1
has 'no good backup has been recorded' "$work/out"
backup_does() {
    printf '%s\n' '[Service]' 'Type=oneshot' "ExecStart=$1" |
        sudo tee /etc/systemd/system/pdmlite-backup.service >/dev/null
    sudo systemctl daemon-reload
}
backup_does /bin/false
fails sudo systemctl start pdmlite-backup.service
sleep 2
[ ! -e "$stamp" ]
sudo systemctl reset-failed
backup_does /bin/true
sudo systemctl start pdmlite-backup.service
for _ in $(seq 50); do [ ! -e "$stamp" ] || break; sleep 0.2; done
[ -e "$stamp" ]
: > "$gatus_log"
sudo bash "$script" --apply --with-backup > "$work/out"
systemctl is-enabled --quiet vaultserver-backup-report.timer
sudo systemctl start vaultserver-backup-report.service
has '200 _vault-backup success=true' "$gatus_log"
sudo touch -d '27 hours ago' "$stamp"
: > "$gatus_log"
sudo systemctl start vaultserver-backup-report.service
has 'success=false error=last good backup 27 hours old' "$gatus_log"
# The note failing must not fail the backup.
printf '%s\n' '[Service]' 'ExecStart=' 'ExecStart=/bin/false' | {
    sudo mkdir -p /etc/systemd/system/vaultserver-backup-good.service.d
    sudo tee /etc/systemd/system/vaultserver-backup-good.service.d/test.conf >/dev/null
}
sudo systemctl daemon-reload
sudo systemctl start pdmlite-backup.service

step "Undo, twice"
sudo rm -f /etc/systemd/system/vaultserver-health.service.d/test.conf \
    /etc/systemd/system/vaultserver-backup-good.service.d/test.conf
sudo bash "$script" --undo
sudo bash "$script" --undo
[ ! -e /usr/local/lib/vaultserver ] && [ ! -e /etc/vaultserver ] && [ ! -e "$stamp" ]
[ ! -e /etc/systemd/system/pdmlite-backup.service.d ]
fails systemctl is-active --quiet vaultserver-health.timer

step "On a Proxmox server: the same script installs the other check. Its commands are stand-ins"
sudo mkdir -p "$fake/pve/qemu-server" "$fake/pve/lxc"
stand_in() { printf '#!/bin/sh\n%s\n' "$2" | sudo tee "/usr/local/bin/$1" >/dev/null; sudo chmod 755 "/usr/local/bin/$1"; }
stand_in pveversion 'echo pve-manager'
stand_in qm "cat $fake/qm"
stand_in pct "case \$1 in df) cat $fake/df\$2 ;; *) cat $fake/pct ;; esac"
stand_in corosync-quorumtool "cat $fake/quorum"
stand_in lvs "cat $fake/lvs"
stand_in ipmitool "case \$1 in sel) cat $fake/sel; [ ! -e $fake/sel-later ] || { cat $fake/sel-later >>$fake/sel; rm $fake/sel-later; } ;; *) cat $fake/ipmi ;; esac"
stand_in smartctl "case \$1 in --scan) cat $fake/scan ;; *) for last; do :; done; cat $fake/\$last ;; esac"
stand_in lsblk "case \$3 in /dev/sdb) echo sata ;; esac"
sudo mkdir -p "$fake/dev"
sudo mkdir -p /etc/systemd/system/vaultserver-pve-health.service.d
printf '%s\n' '[Unit]' 'StartLimitIntervalSec=0' '[Service]' "Environment=HEALTH_GUESTS=$fake/pve" \
    "EnvironmentFile=-$fake/limits" | sudo tee /etc/systemd/system/vaultserver-pve-health.service.d/test.conf >/dev/null
put() { sudo tee "$fake/$1" >/dev/null; } # FILE
sas() { # HEALTH TEMPERATURE DEFECTS UNREADABLE
    printf '%s\n' "SMART Health Status: $1" "Current Drive Temperature:     $2 C" "Drive Trip Temperature:        65 C" \
        "Elements in grown defect list: $3" 'read:          0   126647    126647    126647    2657717    1069964.850           0' \
        "write:         0        6         6         6          7      70669.322           $4" | put bus0
}
# As the T630 words them.
opened() { echo "   $1 | 12/24/26 | 22:33:3$1 AEDT | Physical Security Intrusion | General Chassis intrusion () | Asserted" | sudo tee -a "$fake/sel" >/dev/null; }
closed() { echo "   $1 | 12/24/26 | 22:33:3$1 AEDT | Physical Security Intrusion | General Chassis intrusion () | Deasserted" | sudo tee -a "$fake/sel" >/dev/null; }
emptied() { echo '   1 |  Pre-Init  |0000000351| Event Logging Disabled SEL | Log area reset/cleared | Asserted' | put sel; }
switch() { # STATUS OPEN CABLE
    printf '%s\n' 'Fan1             | 30h | ok  |  7.1 | 720 RPM' "Intrusion        | 73h | $1  |  7.1 | $2" \
        "Intrusion Cable  | 7Ch | ok  |  7.1 | $3" | put ipmi
}
sensors() { { cat; printf '%s\n' 'Intrusion        | 73h | ok  |  7.1 | ' 'Intrusion Cable  | 7Ch | ok  |  7.1 | Connected'; } | put ipmi; } # The switch is closed.
is_open='General Chassis intrusion'
sudo touch /dev/ipmi0
emptied
opened 2
closed 3
disks() { # PERCENT PERCENT
    printf '%s\n' 'MP     Volume                    Size   Used  Avail Use% Path' "rootfs local-lvm:vm-110-disk-0   7.8G 949.9M   6.4G $1 /" \
        "mp0    local-lvm:vm-110-disk-1 491.1G   2.1M 466.1G  $2 /srv/files" | put df110
}
proxmox_well() {
    printf '%s\n' '/dev/sda -d scsi # /dev/sda, SCSI device' "bus0 -d megaraid,0 # x" "bus0 -d megaraid,1 # x" | put scan
    sas OK 39 0 0
    printf '%s\n' 'Fan1             | 30h | ok  |  7.1 | 720 RPM' 'PCH Heatsink     | 44h | ns  |  7.1 | No Reading' \
        'USB Over-current | 1Dh | ns  | 34.1 | No Reading' 'Status           | 62h | ok  | 10.1 | Presence detected' \
        'Drive 0          | A0h | ok  |  7.1 | Drive Present' 'Intrusion        | 73h | ok  |  7.1 | ' \
        'Intrusion Cable  | 7Ch | ok  |  7.1 | Connected' | put ipmi
    echo '  data 1.85 0.26' | put lvs
    printf '%s\n' 'Quorate:          Yes' 'Total votes:      3' | put quorum
    printf '%s\n' ' VMID NAME STATUS MEM(MiB) BOOTDISK(GiB) PID' ' 100 vault running 14336 245.00 9529' ' 900 test stopped 1 1 0' | put qm
    printf '%s\n' 'VMID       Status     Lock         Name' '110        running                 pihole' | put pct
    disks 11.9 0.0
    printf 'name: vault\nonboot: 1\n' | put pve/qemu-server/100.conf
    printf 'name: test\n[before]\nonboot: 1\n' | put pve/qemu-server/900.conf
    echo 'onboot: 1' | put pve/lxc/110.conf
    sudo rm -f "$fake/limits"
    sudo systemctl reset-failed stand-in-broken.service 2>/dev/null || true
}
sudo systemctl reset-failed # The backup note above failed on purpose.
proxmox_well
fails sudo bash "$script" --apply --with-backup > "$work/out" 2>&1
apply "$url" "$token" --apply > "$work/out"
cat "$work/out"
has 'It expects the 2 drives' "$work/out"
has 'Acknowledged these openings' "$work/out" # From before it was installed.
has '22:33:32' "$work/out"
has 'Done.' "$work/out"
[ ! -e /usr/local/lib/vaultserver/dell-health.sh ] && [ ! -e /etc/systemd/system/pdmlite-backup.service.d ]
[ "$(sudo stat -c '%a %U' "$config")" = '600 root' ]
sudo bash "$script" --apply > "$work/out"
[ "$(sudo grep -c '^DRIVES=2$' "$config")" = 1 ]
# A drive that died isn't taken for the new normal, unless that is said.
sudo sed -i 's/^DRIVES=2$/DRIVES=3/' "$config"
sudo bash "$script" --apply > "$work/out" 2>&1
has 'only 2 of 3 drives' "$work/out"
# Nor when the token is typed in again, as after a rebuild of the Pi.
apply "$url" "$token" --apply --new-token > "$work/out"
has 'only 2 of 3 drives' "$work/out"
[ "$(sudo grep -c '^DRIVES=3$' "$config")" = 1 ]
sudo bash "$script" --apply --fewer-drives > "$work/out"
[ "$(sudo grep -c '^DRIVES=2$' "$config")" = 1 ]
sudo systemctl stop vaultserver-pve-health.timer
run() { : > "$gatus_log"; sudo systemctl start vaultserver-pve-health.service; cat "$gatus_log"; }
well() { proxmox_well; }
run
has "200 _$(hostname | tr '[:upper:]' '[:lower:]')-health success=true error=" "$gatus_log"

[ "$(HEALTH_NODE=pve "$here/../monitor/pve-health.sh" --name)" = _pve-health ]
[ "$(HEALTH_NODE=pve2 "$here/../monitor/pve-health.sh" --name)" = _pve2-health ]

echo "Each fault"
sas 'FAILURE PREDICTION THRESHOLD EXCEEDED' 39 0 0; alarms 'drive 0 is failing'
sas OK 55 0 0; alarms 'drive 0 55 C'
sas OK 39 20 0; alarms 'drive 0 has 20 defects'
sas OK 39 0 3; alarms 'drive 0 has 3 unreadable places'
echo 'INQUIRY failed' | put bus0; alarms "can't read drive 0"
echo 'bus0 -d megaraid,0 # x' | put scan; alarms '1 of 2 drives left'
# A SATA drive beside the controller: a table instead of the lines of a SAS drive.
sata() { # HEALTH MOVED UNCORRECTED PENDING TEMPERATURE
    printf '%s\n' '/dev/sda -d scsi # x' 'bus0 -d megaraid,0 # x' 'bus0 -d megaraid,1 # x' '/dev/sdb -d scsi # x' | put scan
    printf '%s\n' "SMART overall-health self-assessment test result: $1" \
        "  5 Reallocated_Sector_Ct   0x0033   100   100   010    Pre-fail  Always       -       $2" \
        "187 Reported_Uncorrect      0x0032   100   100   000    Old_age   Always       -       $3" \
        "194 Temperature_Celsius     0x0022   027   046   000    Old_age   Always       -       $5 (0 11 0 0 0)" \
        "197 Current_Pending_Sector  0x0012   100   100   000    Old_age   Always       -       $4" | put dev/sdb
}
sata PASSED 0 0 0 27; run; has 'success=true error=' "$gatus_log"
sata 'FAILED!' 0 0 0 27; alarms 'drive sdb is failing'
sata PASSED 20 0 0 27; alarms 'drive sdb has 20 defects'
sata PASSED 0 1 2 27; alarms 'drive sdb has 3 unreadable places'
sata PASSED 0 0 0 55; alarms 'drive sdb 55 C'
: | put scan; alarms "can't list the drives"
echo 'Fan1             | 30h | cr  |  7.1 | 0 RPM' | sensors; alarms 'hardware: Fan1'
echo 'Status           | 62h | ok  | 10.1 | Presence detected, Power Supply AC lost' | sensors; alarms 'hardware: Status'
echo 'Drive 1          | A1h | ok  |  7.1 | Drive Present, Drive Fault' | sensors; alarms 'hardware: Drive 1'
echo '  data 85.00 0.26' | put lvs; alarms 'storage data 85% full'
echo '  data 1.00 91.10' | put lvs; alarms 'storage data index 91% full'
printf '%s\n' ' 100 vault stopped 14336 245.00 0' | put qm; alarms 'not running: 100'
printf '%s\n' '110        stopped                 pihole' | put pct; alarms 'not running: 110'
disks 11.9 85.0; alarms 'pihole /srv/files 85% full'
disks 91.4 99.9; alarms 'pihole / 91% full, pihole /srv/files 99% full'
disks 84.9 84.9; run; run; run; has 'success=true' "$gatus_log"; well
sudo rm "$fake/df110"; alarms "can't read the disks of pihole"
fails sudo systemd-run --wait --unit=stand-in-broken false
alarms 'failed: stand-in-broken.service'
echo 'Quorate:          No' | put quorum; run; has 'success=true' "$gatus_log" # Not in a cluster.
echo | put pve/corosync.conf; alarms 'no majority in the cluster'
# Two nodes and the Pi's vote.
printf '%s\n' '    quorum_votes: 1' '    quorum_votes: 1' '  device {' '    votes: 1' '  }' | put pve/corosync.conf
votes() { printf '%s\n' 'Quorate:          Yes' "Total votes:      $1" '         1          1    A,V,NMW pve (local)' "         0          $2            Qdevice" | put quorum; }
votes 3 1; run; has 'success=true' "$gatus_log"
votes 2 0; alarms "2 of 3 votes in the cluster, the Pi's is missing"
votes 2 1; run; run; run; has 'error=2 of 3 votes in the cluster' "$gatus_log"; fails grep "the Pi's" "$gatus_log"
well; run; has 'success=true' "$gatus_log"

step "The case: an opening is reported at once, under its own name, and the alarm ends by itself"
node=_$(hostname | tr '[:upper:]' '[:lower:]')
health=/usr/local/lib/vaultserver/pve-health.sh
seen=/var/lib/vaultserver/case-acknowledged
told=/var/lib/vaultserver/case-reported
case_well() { run; has "200 $node-case success=true" "$gatus_log"; fails grep -- '-case success=false' "$gatus_log"; has "200 $node-health success=true" "$gatus_log"; }
case_alarm() { run; has "200 $node-case success=false error=$1" "$gatus_log"; has "200 $node-health success=true" "$gatus_log"; }
case_same() { case_alarm "$1"; fails grep -- '-case success=true' "$gatus_log"; } # The alarm didn't end in between.
mails() { [ "$(grep -c -- "$node-case" "$work/mails")" = "$1" ] || { cat "$work/mails" >&2; return 1; }; } # Since no_mails.
no_mails() { : > "$work/mails"; }
ack() { sudo "$health" --acknowledge > "$work/out" 2>&1; }
no_mails
case_well
[ "$(sudo cat "$seen")" = "$(tail -n 1 "$fake/sel" | sed 's/^ *//')"$'\nclosed' ] # As the first version wrote it.
# Opened and closed between two checks. Two reports, and then it ends.
opened 4; closed 5
case_same 'case opened 1 time(s), last 12/24/26 22:33:34 AEDT'
case_same 'case opened 1 time(s)'
case_well; case_well; mails 1
sudo grep -q '^5 .*Deasserted$' "$seen"; sudo test ! -e "$told"
# The next one sends an email again. --print only prints.
opened 6; closed 7; case_same 'case opened 1 time(s), last 12/24/26 22:33:36 AEDT'; mails 2
: > "$gatus_log"; rc=0; before=$(sudo sha256sum "$seen" "$told")
sudo env HEALTH_GUESTS="$fake/pve" "$health" --print > "$work/out" || rc=$?
[ "$rc" = 3 ] && has 'opened: case opened 1 time(s)' "$work/out" && [ ! -s "$gatus_log" ]
[ "$(sudo sha256sum "$seen" "$told")" = "$before" ]
# Bringing it up to date doesn't end the alarm. It checks once itself.
: > "$gatus_log"; sudo bash "$script" --apply > "$work/out"; sudo systemctl stop vaultserver-pve-health.timer
has "200 $node-case success=false error=case opened 1 time(s)" "$gatus_log"
case_well; mails 2

echo "Opened again while the alarm is on: an email of its own"
no_mails; emptied; opened 1; closed 2; case_alarm 'case opened 1 time(s)'; mails 1
opened 3; closed 4; opened 5; closed 6; case_alarm 'case opened 3 time(s), last 12/24/26 22:33:35 AEDT'; mails 2
[ "$(grep -- -case "$gatus_log" | cut -d' ' -f3 | paste -sd' ')" = 'success=true success=false' ]
case_same 'case opened 3 time(s)'; case_well; mails 2

echo "Left open: one alarm that goes on, and ends once the case is closed"
no_mails; opened 7; switch ok "$is_open" Connected
for _ in 1 2 3 4; do case_same 'case is open now; case opened 1 time(s)'; done
closed 8; switch ok '' Connected; case_well; mails 1
# Open, though the log says nothing.
switch ok "$is_open" Connected; case_same 'case is open now'; switch ok '' Connected; case_well; mails 2

echo "Opened right after the log was read: found by the next check"
no_mails; opened 9; case_same 'case opened 1 time(s)'; case_same 'case opened 1 time(s)'
echo '   a | 12/24/26 | 22:34:10 AEDT | Physical Security Intrusion | General Chassis intrusion () | Asserted' | put sel-later
case_well; [ ! -e "$fake/sel-later" ]; mails 1
case_same 'case opened 1 time(s), last 12/24/26 22:34:10 AEDT'; mails 2
case_same 'case opened 1 time(s)'; case_well

echo "No email can go: the alarm stays on until one has"
no_mails; emptied; opened 1; closed 2; touch "$work/no-internet" "$work/internet-was-down"
for _ in 1 2 3 4; do case_same 'case opened 1 time(s)'; done; mails 0
rm "$work/no-internet"; case_same 'case opened 1 time(s)'; mails 1
rm "$work/internet-was-down"; touch "$work/just-started"; case_same 'case opened 1 time(s)'
rm "$work/just-started"; sudo touch -d '-10 min' "$told"; case_same 'case opened 1 time(s)' # The checks stood still.
case_well; mails 1

echo "The Pi is away: nothing counts as seen"
no_mails; before=$(sudo cat "$seen"); opened 3; closed 4
kill "$gatus"; wait "$gatus" 2>/dev/null || true
away() { fails sudo systemctl start vaultserver-pve-health.service; }
for _ in 1 2 3; do away; done
[ "$(sudo cat "$seen")" = "$before" ]; sudo test ! -e "$told"
start_gatus; run; has "200 $node-case success=false error=case opened 1 time(s)" "$gatus_log"; mails 1
sudo rm "$counts"; case_same 'case opened 1 time(s)'
# It goes away just before the alarm would end, and the case is opened meanwhile.
kill "$gatus"; wait "$gatus" 2>/dev/null || true
away; [ "$(sudo cat "$seen")" = "$before" ]
opened 5; closed 6; away; no_mails
start_gatus; sudo rm -f "$counts"; case_alarm 'case opened 2 time(s)'; mails 1
case_same 'case opened 2 time(s)'; case_well

echo "A power cut while writing, and a folder that can't be written"
no_mails; echo half | sudo tee "$seen.new" "$told.new" >/dev/null; case_well; mails 0
opened 7; closed 8; case_same 'case opened 1 time(s)'
: | sudo tee "$told" >/dev/null; case_alarm 'case opened 1 time(s)'; case_same 'case opened 1 time(s)'; case_well
: | sudo tee "$seen" >/dev/null; case_same 'case opened 4 time(s)'; case_same 'case opened 4 time(s)'; case_well
no_mails; opened 9; sudo rm -f "$told.new"; sudo mkdir "$told.new"
case_same 'case opened 1 time(s)'; case_same 'case opened 1 time(s)'
run; has "$node-health success=false error=can't write in /var/lib/vaultserver" "$gatus_log"; mails 1
sudo rmdir "$told.new"; case_same 'case opened 1 time(s)'; case_same 'case opened 1 time(s)'; case_well; mails 1

echo "Acknowledged by hand, for a case that stays open"
fails "$health" --acknowledge
no_mails; emptied; opened 6; switch ok "$is_open" Connected; case_alarm 'case is open now; case opened 1 time(s)'
ack; has '22:33:36' "$work/out"; has 'The case is open.' "$work/out"; case_well; case_well
closed 7; switch ok '' Connected; case_well; mails 1
opened 8; closed 9; case_alarm 'case opened 1 time(s)'; ack; has 'The case is closed.' "$work/out"
# Opened again before the next check.
echo '   a | 12/24/26 | 22:34:10 AEDT | Physical Security Intrusion | General Chassis intrusion () | Asserted' | sudo tee -a "$fake/sel" >/dev/null
case_alarm 'case opened 1 time(s), last 12/24/26 22:34:10 AEDT'; mails 3; ack; case_well

echo "The event log was emptied: what is in it is new, and that it was emptied is said too"
no_mails; emptied; opened 2; case_same 'case opened 1 time(s), last 12/24/26 22:33:32 AEDT; the log of openings was emptied'
echo 'SEL has no entries' | put sel; case_alarm 'the log of openings was emptied'; mails 2
case_same 'the log of openings was emptied'; case_well
opened 1; case_same 'case opened 1 time(s)'; mails 3; case_same 'case opened 1 time(s)'; case_well
# A Pi that doesn't know the name: the ordinary report says it.
touch "$work/no-case"; opened 2
run; run; run; has "200 $node-health success=false error=case opened 1 time(s)" "$gatus_log"
rm "$work/no-case"; case_same 'case opened 1 time(s)'; case_same 'case opened 1 time(s)'; case_well

echo "What can't be read is never taken for closed"
unread() { run; run; run; has "$node-health success=false error=$1" "$gatus_log"; fails grep -- "-case success=true" "$gatus_log"; well; case_well; }
switch ns 'No Reading' Connected; unread "the case's switch gives no reading"
switch ok '' Disconnected; unread "the case's switch is unplugged"
opened 3; switch ok '' Disconnected; for _ in 1 2 3 4; do run; has "$node-case success=false error=case opened 1" "$gatus_log"; done; well; case_well
echo 'Fan1             | 30h | ok  |  7.1 | 720 RPM' | put ipmi; unread "can't read whether the case was opened"
sudo rm /dev/ipmi0; run; run; run; has "can't read whether the case was opened" "$gatus_log"
fails ack
echo "A machine that never had the switch says nothing about it"
sudo rm "$seen"; run; has "$node-health success=true" "$gatus_log"; fails grep -- -case "$gatus_log"
sudo touch /dev/ipmi0; echo 'Fan1             | 30h | ok  |  7.1 | 720 RPM' | put ipmi
run; run; run; has "$node-health success=true" "$gatus_log"; fails grep -- -case "$gatus_log"
ack; [ ! -e "$seen" ]
well; ack; case_well

sudo bash "$script" --test-alarm
has "200 _$(hostname | tr '[:upper:]' '[:lower:]')-health success=false error=test alarm sent on purpose" "$gatus_log"
sudo rm -r /etc/systemd/system/vaultserver-pve-health.service.d
sudo touch "$told" "$told.new"
sudo bash "$script" --undo
[ ! -e /usr/local/lib/vaultserver ] && [ ! -e /etc/vaultserver ] && [ ! -e /etc/systemd/system/vaultserver-pve-health.timer ] && [ ! -e "$seen" ] && [ ! -e "$told" ]
echo
echo "all passed"
