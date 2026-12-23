# What changed on the Dell

Newest first. Add an entry in the same sitting as the change.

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
Tailscale, and no access to `/home/krist`. Not tried after a restart of the Dell.

Then k installed Docker and Pi-hole with `setup/pihole.sh --apply`. Checked from the main PC on both addresses. `agent` is still
kept off Tailscale.

Then k gave the Dell its own DNS, Quad9, with `setup/dell-own-dns.yaml` as `/etc/netplan/90-own-dns.yaml` and `netplan try`.
It still resolved names after the undo window, and `resolvectl` showed Quad9 for `enp0s31f6`.
