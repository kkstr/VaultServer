# The Dell's reports to the Pi

**On the Dell since 2026-12-24.** Its reports arrive on the Pi and say that all is well, so it reads the real drive too. Faults have
only been tried on GitHub's throwaway machines, with a stand-in for Gatus and made-up sensors and drive.

The Dell calls Gatus on the Pi, which sends the email. Gatus is set up by VaultAssist.
Reporting through Gatus and the two reports below are what k asked for. **The limits are Claude's proposal.**

| Report | How often | Gatus sends an email |
| --- | --- | --- |
| `_dell-health` | every 5 minutes | at once on a fault, and after 20 to 40 minutes of silence |
| `_nightly-backup` | every hour, **off until backups are connected** | the same, if the last good backup is over 26 hours old |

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

## Set it up

From the VaultServer folder on the main PC, copy the files:

```powershell
ssh krist@vault "mkdir -p VaultServer"
scp -r setup monitor krist@vault:VaultServer/
```

Show the token in k's own window, not through Claude. Log in to the Pi (`ssh krist@raspi`) and run:

```bash
sudo bash ~/VaultAssist/setup/gatus.sh --show-dell-token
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
It installs `smartmontools`. It doesn't restart Docker, Pi-hole or PDMLite.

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
3. Switch `_nightly-backup` on in Gatus (VaultAssist).

## Change how it reports

[report.sh](report.sh) is the only file that knows about Gatus. Change `send_report` there.

## Remove

Only to take the reports away, on the Dell: `sudo bash ~/VaultServer/setup/monitor.sh --undo`. `smartmontools` stays.
