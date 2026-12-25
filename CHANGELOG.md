# What changed on the Dell

Newest first. Add an entry in the same sitting as the change.

## 2026-12-26

**n8n can read the vault and ask Claude** (k). k made it a read-only key, `n8n`, and ran `setup/n8n-claude.sh`: Claude Code for `agent`, a token for k's subscription that
lasts a year, and an SSH key that can only ask questions. Both worked from n8n. n8n itself runs in container 113: see [Automation](https://github.com/kkstr/Automation).

## 2026-12-25

**k upgraded PDMLite from `3129f02` to `2277002`** with `--upgrade`, at 22:32. It has the fixes from the code review. `/health` and `/health/jobs` answered `ok`
afterwards, and the script's own check passed. The add-in on the main PC was installed from the same commit at 22:49,
and from `cd09c76` at 23:20, which changes only the Windows side. k had the last SOLIDWORKS tests of that one skipped: 764 checks had passed.

**The newest health report runs on `vault` too,** since the same evening (k ran `monitor.sh --apply`). `pve` and `pve2` had it already.

**`pve2` is on Tailscale, and takes no SSH passwords any more,** since the evening. ServerDocumentation has the logins of every machine.

**`pve` also reports the health of its 4 TB SATA disk,** since the afternoon. The disk is beside the RAID controller, so the check had
skipped it. It now expects 10 drives.

**`pve` was off from about 12:33 to 14:20 for maintenance** (k). `vault` started by itself afterwards, and `/health` and `/health/jobs`
answered `ok`. The alarm about the case sent its email at 14:24 and ended by itself at 14:34. That was the new version's first real opening.

**The alarm about the case ends by itself** (k asked for it), on `pve` since about 10:15: once the case is closed and the email has surely gone. Before,
somebody had to run `--acknowledge`. k opened the case at 09:22 as a test, and that email arrived.

**`pve` and `pve2` also report a disk inside a container that is 85% full,** since the same morning.

**k upgraded PDMLite from `9799ab2` to `3129f02`** with `--upgrade`, finished at 09:06. `/health` and `/health/jobs` answered `ok`
afterwards. This version can replace the latest version of a file, and its database can't be opened by an older server: going back
takes the copy that the script made. The add-in on the main PC was installed from the same commit at 09:07.

## 2026-12-24, night

**k upgraded PDMLite from `2dfe0df` to `9799ab2`** with `--upgrade`, finished at 22:23. `/health` and `/health/jobs` answered `ok`
afterwards. The add-in on the main PC was installed from the same commit at 22:26.

**The health reports have new names and checks**, on `vault`, `pve` and `pve2`. A Proxmox server also reports when the cluster has no majority, and running `monitor.sh --apply` again
no longer accepts a lost drive as normal (`--fewer-drives` does). The names are in VaultAssist's CHANGELOG.

## 2026-12-24

**Pi-hole was removed from the Dell.** k ran `remove-from-vault.sh`, after Pi-hole had moved to a container of its own: see
[ServerDocumentation](https://github.com/kkstr/ServerDocumentation/blob/main/guests/pihole/README.md). Its container, settings, history of lookups, image, password file and kernel setting
(`ip_nonlocal_bind`) are gone. Docker stays, because `setup/pdmlite.sh` builds PDMLite in it. From here on `setup/pdmlite.sh` no longer checks Pi-hole.

**The Dell's system now runs as a virtual machine.** k's Proxmox server, a Dell PowerEdge T630 called `pve`, runs it as VM 100,
`vault`, since 17:56. The OptiPlex is off, with its drive untouched, as the way back. How it was moved, and what is different, is
in [docs/proxmox.md](docs/proxmox.md). Checked afterwards: every vault file was the same as before, Pi-hole answered and
blocked, the addresses stayed the same, and all nine of the Pi's checks were OK.

The Pi went off at about the same time as the OptiPlex and k brought it back. Why isn't recorded.

k then upgraded PDMLite from `9db09de` to `2dfe0df` with `--upgrade`, finished at 19:12. The 15 files in the vault read back
unchanged. The add-in on the main PC was installed from the same commit at 19:15.

k upgraded PDMLite on the Dell from `5d9a615` to `9db09de` at 09:13, with `--upgrade`. Every check passed afterwards, Pi-hole
answered and blocked, and the Pi's dashboard said that everything is all right. The add-in on the main PC was installed from the
same commit at 08:39.

k then checked a test part in, out and in again from SOLIDWORKS, the first file in this vault. No errors were seen.

k installed the Dell's health reports to Gatus on the Pi, with `setup/monitor.sh` from commit `b2eee21`. The first reports arrived
and said that all is well. The backup report stays off until backups are connected.

k upgraded PDMLite on the Dell from `ad82777` to `5d9a615`, which adds username and password sign-in: `--upgrade` at 01:25,
`--go-back` at 01:27:35, and `--upgrade` again at 01:30:21. These were the first real runs of both. The Dell was healthy
after each. Why the first upgrade was undone isn't recorded. The copy from before the upgrade is in
`/var/lib/vaultserver/pdmlite-before/`.

The modem (Telstra Smart Modem 4) now hands out Pi-hole, `192.168.0.110`, to the whole house as the IPv4 DNS server; k
approved it. It was on DHCP before, handing out `192.168.0.1`. How it was set, and how to undo it, is in
[Pi-hole's notes](https://github.com/kkstr/ServerDocumentation/blob/main/guests/pihole/README.md). Checked: a renewed lease on the main PC got the address.

Lookups over IPv6 still went to the modem, so k had LAN IPv6 switched off on it. Checked on the main PC afterwards: ad names
were blocked through the normal lookup and ordinary sites loaded. The Dell, the Pi, Tailscale, Uptime Kuma and Pi-hole over
Tailscale still worked. The Dell loses its public IPv6 address from the modem once the old one expires.

The modem has reserved addresses for the Dell and the Pi. The Pi has its own DNS, Quad9, checked also after a restart.

k restarted the Dell at 00:13. Seen from the main PC within a minute, with nothing done by hand: Docker, Tailscale, SSH and
`agent-guard` active, no failed units, Pi-hole answering and blocking on both addresses, its admin page up, the Dell still on
Quad9, and `agent` still without Tailscale, Docker or `sudo` rights.

Then k installed PDMLite with `setup/pdmlite.sh --apply`, finished at 00:35: commit `ad82777`, on `100.109.203.88:7300`, with
a new, empty, throwaway vault. Backups are not connected. The script's check passed, and `/health` answered from the main PC.

k restarted the Dell. It started at 00:42:42, and `pdmlite.service` was active at 00:42:46 with no automatic restarts. Checked
from the main PC within a minute, with nothing done by hand: the script's check passed, `/health` answered over Tailscale,
Docker, Tailscale and `agent-guard` were active, no units had failed, Pi-hole answered and blocked on both addresses, the
Dell still asked Quad9, and `agent` still had no way onto Tailscale. It can reach the vault's `/health` on the Dell itself, as
intended. This was one restart: it doesn't show what happens after a power cut or when Tailscale is slow to start.

## 2026-12-23

Set up by hand by k, before this repository recorded anything. Worked out afterwards from the machine and k's notes, so the
list may be incomplete.

- Installed Ubuntu Server 26.04.1 with the OpenSSH server, host name `vault`, user `krist`.
- Upgraded the packages.
- Installed Tailscale from its own package source. Tailscale SSH is on.
- Turned SSH password logins off, in `/etc/ssh/sshd_config.d/00-keys-only.conf`.
- Installed Claude Code for `krist`.

Also found, without a record of when or how: the root volume covers the whole drive, and Tailscale key expiry is off.

Later the same day the machine was looked at, read-only. Nothing on it was changed.

After that, k made the user `agent` with `setup/agent-user.sh`. Checked by logging in as it: no `sudo`, no way to the Pi over
Tailscale, and no access to `/home/krist`. Tried after a restart the next day: see above.

Then k installed Docker and Pi-hole with `setup/pihole.sh --apply`. Checked from the main PC on both addresses. `agent` is still
kept off Tailscale.

Then k gave the Dell its own DNS, Quad9, with `setup/dell-own-dns.yaml` as `/etc/netplan/90-own-dns.yaml` and `netplan try`.
It still resolved names after the undo window, and `resolvectl` showed Quad9 for `enp0s31f6`.
