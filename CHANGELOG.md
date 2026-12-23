# What changed on the Dell

Newest first. Add an entry in the same sitting as the change.

## 2026-12-24

The modem (Telstra Smart Modem 4) now hands out Pi-hole, `192.168.0.110`, to the whole house as the IPv4 DNS server; k
approved it. It was on DHCP before, handing out `192.168.0.1`. How it was set, and how to undo it, is in
[services/pihole/README.md](services/pihole/README.md). Checked: a renewed lease on the main PC got the address.

Lookups over IPv6 still went to the modem, so k had LAN IPv6 switched off on it. Checked on the main PC afterwards: ad names
were blocked through the normal lookup and ordinary sites loaded. The Dell, the Pi, Tailscale, Uptime Kuma and Pi-hole over
Tailscale still worked. The Dell loses its public IPv6 address from the modem once the old one expires.

The modem has reserved addresses for the Dell and the Pi. The Pi has its own DNS, Quad9, checked also after a restart.

k restarted the Dell at 00:13. Seen from the main PC within a minute, with nothing done by hand: Docker, Tailscale, SSH and
`agent-guard` active, no failed units, Pi-hole answering and blocking on both addresses, its admin page up, the Dell still on
Quad9, and `agent` still without Tailscale, Docker or `sudo` rights.

Then k installed PDMLite with `setup/pdmlite.sh --apply`, finished at 00:35: commit `ad82777`, on `100.109.203.88:7300`, with
a new, empty, throwaway vault. Backups are not connected. The script's check passed, and `/health` answered from the main PC.
Not tried after a restart.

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
