# VaultServer

How k's Dell server, `vault`, is set up, and everything needed to rebuild it from a blank drive. It is private and only about
this one machine. The vault software itself is in [PDMLite](https://github.com/kkstr/PDMLite).

Read [docs/ecosystem.md](docs/ecosystem.md) first, unless the same text is already loaded from the folder above. It has the
rules for every machine, and how the Dell, the main PC and the Pi work together.

**Despite the name, no CAD files or vault data belong here.** They live in the vault and its backups.

**Current stage (2026-12-24): Pi-hole and PDMLite run on the Dell, in a virtual machine on k's Proxmox server.** See
[docs/proxmox.md](docs/proxmox.md). "The Dell" in these notes means that system, `vault`. The vault holds k's templates and
settings. Backups are not connected. It is the only vault. The add-in on the main PC works with it: k checked a test part in, out and in again. k set up the Dell by hand. `RESTORE.md` says how to do it
again, and it has not been tried as a rebuild. [README.md](README.md) records the machine as last seen. Check it before relying on it.

**The modem** hands out this Pi-hole to the whole house, so the names in the house depend on the Dell. Say so before anything
that restarts the Dell or Docker. See [services/pihole/README.md](services/pihole/README.md).

## What k has decided

- `vault` moves to the Proxmox server that k already had, a Dell T630, and the OptiPlex then becomes a second node (2026-12-24).
  The move is done. The OptiPlex is not wiped yet: ask k first.
- The Dell runs the vault, k's automation and the AI agents together.
- The host is called `vault`. SSH passwords are off.
- Backups can wait, but must be easy to connect. No NAS for now.
- The Dell and the Pi each have their own repository, for restoring and documentation.
- Unattended agents get their own user, `agent`, without `sudo` or Tailscale (2026-12-23). `setup/agent-user.sh` makes it.
- Pi-hole moves off `vault` and into a Linux container on Proxmox (2026-12-24). The container is ready, and the switch has not been done.
  Until then it runs on the Dell, not on the Pi (2026-12-23). The Pi monitors, and is the backup way into the home network (2026-12-24).
- The modem hands out Pi-hole to the whole house (2026-12-24).
- LAN IPv6 is off on the modem, so that no lookup skips Pi-hole that way (2026-12-24).
- The Dell's vault is the only one. k had the vault in WSL on the main PC deleted (2026-12-24). It held one test part.

Everything else below is Claude's proposal.

## What to build, in order

`setup/`, `services/`, `pdmlite/`, `RESTORE.md` and `CHANGELOG.md` are there. Still to come: `services/n8n/`, and `backup/` for
the USB drive's mount and the cloud copy.

### 1. Record the machine

- **Done when** someone could rebuild the Dell, without data, from this repository and Dashlane alone. `RESTORE.md` is written
  and not tried.

### Alongside: Pi-hole

Installed, and used by the whole house. [services/pihole/README.md](services/pihole/README.md) has the rest.

### 2. Install PDMLite

[pdmlite/README.md](pdmlite/README.md) has the commands. `setup/pdmlite.sh` builds a pinned commit in a container and runs
[PDMLite's own installer](https://github.com/kkstr/PDMLite/blob/main/deploy/README.md). Don't copy that installer or its
guide here.

- **Done on 2026-12-24:** installed at commit `ad82777` with a throwaway vault. It answered from the main PC, also after a
  restart of the Dell. A power cut has not been tried.
- Use new test parts only. Backups are not connected.
- k sets the password and makes the keys, not Claude.
- **Upgraded on 2026-12-24** to `5d9a615`, with password sign-in, at 01:30, to `9db09de` at 09:13, and to `2dfe0df`, which runs now, at 19:12: see
  [pdmlite/README.md](pdmlite/README.md#what-has-been-tried).
- The Pi watches `/health`, and the Dell reports its own health to it (2026-12-24).

### 3. Connect the add-in to the Dell

The steps are in [pdmlite/README.md](pdmlite/README.md#connect-the-add-in-to-the-dell). **Done on 2026-12-24.**

**Done when** k has checked a test part out and in from SOLIDWORKS against the Dell.

### 4. Backups, when k says so

- The plan is a 2 TB USB drive every night and an encrypted cloud copy. The drive isn't recorded as bought, and no provider is chosen.
- PDMLite already has the backup jobs, timers and warnings. This repository only adds the drive's mount and the settings.
- Mount the drive by its UUID with `nofail`, so that the Dell still starts without it.
- **Turning backups on needs building first.** PDMLite does it with `deploy/install.sh --backups FOLDER`, which needs the
  source and built programs beside it, and the Dell keeps neither. `setup/pdmlite.sh` has to get a way to pass the folder on.
- Save the cloud password in Dashlane first. Without it, the cloud copy can't be read.
- Tell VaultAssist, so that the Pi can warn when a backup doesn't happen.
- **Done when** a restore from the drive and one from the cloud have both been tried on a spare folder or machine.

### 5. Automation: n8n

- Run it with Docker Compose, with a pinned version, from `services/n8n/`. `setup/docker.sh` installs Docker.
- Publish its port only on `127.0.0.1` or the Tailscale address. Ports that Docker publishes
  [bypass the `ufw` firewall](https://docs.docker.com/engine/network/packet-filtering-firewalls/).
- Keep n8n's own data in the backup. Its encryption key is a secret.
- Set memory limits, so that a runaway job can't starve the vault.
- **Done when** a test workflow waits for k's approval before it does anything.

### 6. Agents

- Claude Code runs on the Dell as the user `agent` when it runs unattended. MCP servers run in Docker.
- They reach the vault only through its API, with a key made with `--read-only`. They never read `/var/lib/pdmlite`.
- Add write access one action at a time, only when k asks. Released files stay read-only, and deleting always needs k.
- **`krist` has `sudo` and k's logins,** so unattended agents never run as `krist`. Claude Code has to be installed and signed in for
  `agent` separately.
- **Done when** an agent can list files and history, and a check-out attempt with its key is refused.

### 7. Jobs for the main PC

- Wake it over the network, then let a worker on the PC collect jobs from a queue here. This way the Dell needs no login on the PC.
- The Wake-on-LAN settings in the PC's BIOS and Windows haven't been checked.
- Where the worker's code lives is k's choice. Ask before building it.

## Before real CAD files go in

- The restore test in step 4 has passed, or k keeps other copies.
- The power has been cut on purpose during a check-in, with test files, and the vault was fine afterwards.
- k knows whether the house UPS covers this power point, switches over fast enough, and can warn the Dell.
- The drive is big enough. Every version is a full copy of the file. A second SSD as a mirror is planned, not bought.

## Working here

- Look before changing, and show k each change to the machine before it is made.
- Anything that needs `sudo` goes in a script here for k to read and run, for example
  `sudo bash ~/VaultServer/setup/NAME.sh`, logged in to the Dell. k wants Linux commands to run there, not PowerShell ones
  (2026-12-24).
- Never change SSH, Tailscale and the firewall in one go. Keep a second session open, because a mistake means a trip to the
  Dell with a screen and keyboard.
- If the change isn't in this repository, it isn't finished.
