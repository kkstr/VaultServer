# VaultServer

How k's Dell server, `vault`, is set up, and everything needed to rebuild it from a blank drive. It is only about
this one machine. The vault software itself is in [PDMLite](https://github.com/kkstr/PDMLite).

Read [docs/ecosystem.md](docs/ecosystem.md) first, unless the same text is already loaded from the folder above. It has the
rules for every machine, and how the Dell, the main PC and the Pi work together.

**Despite the name, no CAD files or vault data belong here.** They live in the vault and its backups.

**Current stage (2026-12-24): PDMLite runs on the Dell, in a virtual machine on k's Proxmox server.** See
[docs/proxmox.md](docs/proxmox.md). "The Dell" in these notes means that system, `vault`. The vault holds k's templates and
settings. Backups are not connected. It is the only vault. The add-in on the main PC works with it: k checked a test part in, out and in again. k set up the Dell by hand. `RESTORE.md` says how to do it
again, and it has not been tried as a rebuild. [README.md](README.md) records the machine as last seen. Check it before relying on it.

**Pi-hole is not on the Dell** since 2026-12-24. It has a container of its own: see [ServerDocumentation](https://github.com/kkstr/ServerDocumentation/blob/main/guests/pihole/README.md).

## What k has decided

- `vault` moves to the Proxmox server that k already had, a Dell T630, and the OptiPlex then becomes a second node (2026-12-24).
  Both are done.
- The Dell runs the vault, k's automation and the AI agents together. Changed for n8n on 2026-12-26: k asked for it in a container of its own on
  `pve`, with its own repository (k, 2026-12-26).
- The host is called `vault`. SSH passwords are off.
- Backups can wait, but must be easy to connect. No NAS for now.
- The Dell and the Pi each have their own repository, for restoring and documentation.
- Unattended agents get their own user, `agent`, without `sudo` or Tailscale (2026-12-23). `setup/agent-user.sh` makes it.
- One program per guest in Proxmox. Pi-hole is off the Dell and has its own container, and no repository of its own (2026-12-24). The Pi monitors, and is the backup way into the home network (2026-12-24).
- LAN IPv6 is off on the modem, so that no lookup skips Pi-hole that way (2026-12-24).
- The Dell's vault is the only one. k had the vault in WSL on the main PC deleted (2026-12-24). It held one test part.

Everything else below is Claude's proposal.

## What to build, in order

`setup/`, `monitor/`, `pdmlite/`, `RESTORE.md` and `CHANGELOG.md` are there. Still to come: `backup/` for
the USB drive's mount and the cloud copy.

### 1. Record the machine

- **Done when** someone could rebuild the Dell, without data, from this repository and Dashlane alone. `RESTORE.md` is written
  and not tried.

### 2. Install PDMLite

[pdmlite/README.md](pdmlite/README.md) has the commands. `setup/pdmlite.sh` builds a pinned commit in a container and runs
[PDMLite's own installer](https://github.com/kkstr/PDMLite/blob/main/deploy/README.md). Don't copy that installer or its
guide here.

- **Done on 2026-12-24:** installed at commit `ad82777` with a throwaway vault. It answered from the main PC, also after a
  restart of the Dell. A power cut has not been tried.
- Use new test parts only. Backups are not connected.
- k sets the password and makes the keys, not Claude.
- **Upgraded on 2026-12-24** to `5d9a615`, with password sign-in, at 01:30, to `9db09de` at 09:13, to `2dfe0df` at 19:12, and to `9799ab2` at 22:23. **On 2026-12-25** to `3129f02` at 09:06, and to `2277002`, which runs now, at 22:32: see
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

**Not on the Dell** (k, 2026-12-26). It runs in container 113 on `pve`, and [Automation](https://github.com/kkstr/Automation) has how it is made.

- Made on 2026-12-26. k connected it to Tailscale and made its owner's account the same day. There is no copy of its data.
- It reaches the vault's port 7300 (k, 2026-12-26). k makes its key: `sudo pdmlite key-add n8n --read-only`. It listed the files the same day.
- It asks Claude Code here as `agent`, with k's subscription (k, 2026-12-26). `setup/n8n-claude.sh` sets that up. k ran it, and Claude answered in n8n the same day.
- **Done when** a test workflow waits for k's approval before it does anything. Not done.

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
