# The Dell's reports to the Pi

**On the Dell since 2026-12-24.** Its reports arrive on the Pi and say that all is well, so it reads the real drive too. Faults have
only been tried on GitHub's throwaway machines, with a stand-in for Gatus and made-up sensors and drive.

The Dell calls Gatus on the Pi, which sends the email. Gatus is set up by VaultAssist.
Reporting through Gatus and the two reports below are what k asked for. **The limits are Claude's proposal.**

| Report | How often | Gatus sends an email |
| --- | --- | --- |
| `_vault-health` | every 5 minutes | at once on a fault, and after 20 to 40 minutes of silence |
| `_vault-backup` | every hour, **off until backups are connected** | the same, if the last good backup is over 26 hours old |
| `_pve-health` from `pve`, `_pve2-health` from `pve2` | every 5 minutes, since 2026-12-24 | the same as `_vault-health` |
| `_pve-case` from `pve`: its case was opened. On `pve` since 2026-12-24. On the Pi since 2026-12-25. k opened it that day at 09:22, and the email came | every 5 minutes | at once, every day while it stays open, and once it is over |

## What counts as a fault

A fault is reported once it has been there for **three checks in a row**, about 15 minutes, so that a short spike sends no
email.

| Checked | Fault | Why this limit |
| --- | --- | --- |
| Space on `/` and `/boot` | 85% full or more | The vault keeps a full copy of every version, so this leaves time to act. A full `/boot` stops updates |
| CPU temperature, not on a virtual machine | 90 C or more | The processor slows itself at about 100 C |
| Drive temperature, not on a virtual machine | 70 C or more | Well above normal, and below where an NVMe drive slows down |
| Drive health (SMART) | not passed, any critical warning, 90% worn, spare blocks at their threshold, any media error, or unreadable | Each is a reason to replace the drive or look at it |
| systemd units | any failed | Something that should run doesn't |

Updates waiting for a restart are only a note in the journal, not a fault.

The reason sent is at most 100 characters, such as `/ 92% full; CPU 91 C`. It can name failed units.

## The Proxmox servers (on both since 2026-12-24)

`vault` is a virtual machine and can't see the machine under it. On a machine with Proxmox, the same `setup/monitor.sh`
installs `pve-health.sh`. It only reads. With `--print`, it was tried on both, `pve` and `pve2` (2026-12-24), and said "all well".

| Checked | Fault | Why this limit |
| --- | --- | --- |
| Space on `/`, and in the storage for virtual machines | 85% full or more | When that storage is full, every machine on it stops writing |
| Each drive behind the RAID controller | not `OK`, unreadable, any place that couldn't be corrected, 20 defects, 55 C | The drives switch off at 65 C. All had no defects on 2026-12-24 |
| A SATA drive beside the controller, such as the 4 TB one in `pve` since 2026-12-25 | the same, with moved places counted as defects | It has no RAID, so a warning is all there is |
| A disk of its own that a container gets, the 4 TB one in `pve` | not connected on the node, read-only there, or not seen by the container | Otherwise the container quietly has the empty folder on the node's own drive. Only on a node whose `/etc/fstab` has `/mnt/bulk` |
| Number of drives | fewer than when it was installed | A dead drive disappears from the list |
| Sensors of the iDRAC | critical, or a word such as "Drive Fault" or "AC lost" | Fans, temperatures, power supplies, the RAID battery, drive bays |
| The disks inside running containers | 85% full or more, or unreadable | The files of `nas` are on one. A virtual machine reports its own |
| Virtual machines and containers that start by themselves | not running | One without "Start at boot" is left out |
| systemd units | any failed | Something that should run doesn't |

**A command that never answers,** as when a drive dies in the middle of something, is given up after 30 seconds. That counts as a fault, and the other
faults are still reported. The same goes for `vault`'s report.

### The case of `pve` was opened

The PowerEdge T630 has a switch under its side panel. Its iDRAC writes each opening and closing in its own event log, and `ipmitool`,
which is there already, reads that. `pve2` has no such chip, so it says nothing about its case.

- **One opened and closed between two checks is found too,** because the log is read and not only the switch. On 2026-12-24 the
  log already had six openings.
- **It is reported at once,** not after three checks, as `case opened 1 time(s), last 12/24/26 22:33:32 AEDT`. That text is on the page of
  Gatus, not in the email. Until Gatus knows `pve case`, the ordinary report of `pve` says it, after three checks.
- **The alarm ends by itself** (k, 2026-12-25), and the next opening sends an email again. That takes a closed case, two reports that the Pi
  accepted, and 8 minutes of internet on the Pi, so that the email has surely gone. Mostly it is over about 10 minutes after the first report.
  Nothing has to be done on `pve`.
- **While the case is open, the alarm stays on.** An opening that the Pi hasn't heard of stays new, however long the Pi is away.
- **Opened again while the alarm is still on:** the next check ends the alarm and starts it again, so that one sends an email too. Several
  openings between two checks share one email, and the page counts them.
- **If the case has to stay open,** end the alarm on `pve`, as root. It shows what it acknowledges, and the next check reports it:

  ```bash
  /usr/local/lib/vaultserver/pve-health.sh --acknowledge
  ```

- `/var/lib/vaultserver` has two small files for this: `case-acknowledged`, up to where the log was seen, and `case-reported`, there only while the alarm is on.
- Installing it acknowledges what is in the log by then. Running `--apply` again doesn't acknowledge anything.
- **If the switch can't be read** or is unplugged, the ordinary report says so. It is never taken for closed.
- An emptied event log is reported as well. The scripts never empty it. Leave it alone: on 2026-12-24 it was 1% full.
- The times come from the iDRAC's clock. Some of the first entries are hours off, so the order counts, not the time.
- **What it can't see:** what happens while `pve` is off is reported only after it starts, if the iDRAC recorded it. That has not been
  tried. Someone who is root on `pve` can acknowledge it.

**What the report of `pve` can't see:** the state of the RAID array itself. That takes Dell's `perccli`, which isn't installed. A dead drive shows
as a missing one or as a fault in its bay. How the iDRAC here words a drive fault has not been seen.

After adding a drive, run `--apply` again, so that it counts afresh. After taking one out on purpose, `--apply --fewer-drives`: without
that, it goes on expecting the old number, because the missing one could have died. Before turning off a virtual machine
for longer than 15 minutes, expect an email.

**To set it up,** first bring Gatus up to date on the Pi (VaultAssist), which has to know the names `pve health` and
`pve2 health`. It sends an email if nothing arrives within 20 minutes. Log in to each of the two as root, with the folders `setup` and `monitor` in `/root/VaultServer`,
and run:

```bash
bash /root/VaultServer/monitor/pve-health.sh --print
bash /root/VaultServer/setup/monitor.sh --apply
```

Both report to the Pi over Tailscale, which encrypts the token. A server that isn't on Tailscale is offered the Pi's home address instead, unencrypted:
someone listening at home could then send false reports with the token, but do nothing else with it. After connecting one to Tailscale, move its reports, as root on it:

```bash
sed -i 's#^REPORT_URL=http://192.168.0.221:#REPORT_URL=http://100.98.174.6:#' /etc/vaultserver/report.conf
systemctl start vaultserver-pve-health.service && echo accepted
```

The token is the one that `vault` uses. `pve` holds the whole disk of `vault`, so a second token would protect nothing.

## Set it up

From the VaultServer folder on the main PC, copy the files:

```powershell
ssh krist@vault "mkdir -p VaultServer"
scp -r setup monitor krist@vault:VaultServer/
```

Show the token in k's own window, not through Claude. Log in to the Pi (`ssh krist@raspi`) and run:

```bash
sudo bash ~/VaultAssist/setup/gatus.sh --show-report-token
```

Then log in to the Dell (`ssh krist@vault`) and run this. It asks for the address (Enter takes the Pi's) and the token, which
doesn't show as it's typed:

```bash
sudo bash ~/VaultServer/setup/monitor.sh --apply
```

The token is kept in `/etc/vaultserver/report.conf`, readable by root only. A new one:
`--apply --new-token`. Until Gatus runs on the Pi, the first report is not accepted and the script says so. It goes on
trying.

The programs are copied to `/usr/local/lib/vaultserver/`, so after a change here, copy the files and run `--apply` again.
It installs `smartmontools`. It doesn't restart Docker or PDMLite.

## Look at it

On the Dell:

```bash
sudo journalctl -u vaultserver-health -n 20
sudo /usr/local/lib/vaultserver/dell-health.sh --print
```

## Test the alarms

Nothing is broken by these. Run them on the Dell.

- **A fault:** `sudo bash ~/VaultServer/setup/monitor.sh --test-alarm`. An email comes at once, and the next check reports the
  real state again.
- **Silence:** `sudo systemctl stop vaultserver-health.timer`. An email comes after 20 to 40 minutes. Start it again with
  `sudo systemctl start vaultserver-health.timer`.

## Backups, later

`--apply` already notes each good backup: `pdmlite-backup.service` starts another unit when it succeeds (`OnSuccess=`),
which can't make the backup fail. Only the nightly backup to the drive is noted, not the cloud copy.

Once backups are connected:

1. `sudo systemctl start pdmlite-backup`, so that there is one good backup.
2. `sudo bash ~/VaultServer/setup/monitor.sh --apply --with-backup`
3. Switch `_vault-backup` on in Gatus (VaultAssist).

## Change how it reports

[report.sh](report.sh) is the only file that knows about Gatus. Change `send_report` there.

## Remove

Only to take the reports away, on the Dell: `sudo bash ~/VaultServer/setup/monitor.sh --undo`. `smartmontools` stays.
