# VaultServer

How k's Dell server, `vault`, is set up, and everything needed to rebuild it from a blank drive. It is private and only about
this one machine. The vault software itself is in [PDMLite](https://github.com/kkstr/PDMLite).

Read [docs/ecosystem.md](docs/ecosystem.md) first, unless the same text is already loaded from the folder above. It has the
rules for every machine, and how the Dell, the main PC and the Pi work together.

**Despite the name, no CAD files or vault data belong here.** They live in the vault and its backups.

**Current stage: the machine is recorded, and Pi-hole runs on it. PDMLite does not yet.** k set up the Dell by hand. `RESTORE.md` says how to
do it again, and none of its steps has been tried. Docker and Pi-hole were
installed on 2026-12-23 with `setup/pihole.sh`.

## The Dell as last seen (2026-12-23)

Seen on the machine, read-only and without `sudo`. `setup/record-machine.sh` prints it again. Check it before relying on it.

| | |
| --- | --- |
| Hardware | OptiPlex 5000 SFF, i5-12500T (12 threads), 16 GB memory, one 256 GB NVMe drive. k says Dell's published size doesn't match this unit |
| System | Ubuntu Server 26.04.1, kernel 7.0.0-56, host name `vault`, user `krist` with `sudo`, Secure Boot on, Australia/Sydney |
| Disk | The root volume is 253 GB of the 256 GB drive, with nothing left in the volume group: 8 GB used, 213 GB free. Not encrypted |
| Users | `root`, `krist` and `agent` (for unattended agents, no `sudo`) have a login shell. There is no user `optiplex` |
| Addresses | `192.168.0.110` at home, by DHCP. `100.109.203.88` on Tailscale |
| Network ports | `enp0s31f6`, wired, in use. Wi-Fi `wlp0s20f3` is there and down |
| SSH | Keys only, set in `/etc/ssh/sshd_config.d/00-keys-only.conf`. At home it offered only key login |
| Tailscale | 1.106.6, updates itself, key expiry off. Tailscale SSH is on, so Tailscale logins don't use the SSH key |
| Firewall | `ufw` is turned off |
| Updates | Automatic security updates on, without automatic restart. None waiting |
| Claude Code | 2.1.357, installed for `krist` |
| PDMLite, Docker, n8n, Rust | Not installed |

**Not confirmed:** whether the router reserves the home address or has any port opened, what the SSH settings in effect are
(`50-cloud-init.conf` and `sshd -T` need `sudo`), which firewall rules are loaded, the drive's health, what the BIOS does when
power comes back, and whether Wi-Fi is set up.

## What k has decided

- The Dell runs the vault, k's automation and the AI agents together.
- The host is called `vault`. SSH passwords are off.
- Backups can wait, but must be easy to connect. No NAS for now.
- The Dell and the Pi each have their own repository, for restoring and documentation.
- Unattended agents get their own user, `agent`, without `sudo` or Tailscale (2026-12-23). `setup/agent-user.sh` makes it.
- Pi-hole runs on the Dell, and the Pi only monitors (2026-12-23).

Everything else below is Claude's proposal.

## Planned layout

```text
VaultServer/
├─ CLAUDE.md         this file
├─ README.md         what the Dell does, its addresses and ports
├─ RESTORE.md        rebuild from a blank drive, then restore the data
├─ CHANGELOG.md      what changed on the machine, when and why
├─ docs/ecosystem.md how all the machines work together (master copy)
├─ setup/            scripts for the user, SSH, Tailscale, disk and updates
├─ pdmlite/          which PDMLite commit runs, and its settings
├─ services/         one Docker Compose folder per service: pihole, later n8n
├─ backup/           the USB drive's mount, and how to set up the cloud copy
└─ .env.example      names of the secrets needed, with no values
```

## What to build, in order

### 1. Record the machine

- Look at it with read-only commands and correct the table above.
- Add a `.gitignore` for `.env` files, keys, databases and CAD files before anything else is committed.
- Write `setup/` scripts that are safe to run twice, and `RESTORE.md`. Say in `RESTORE.md` which steps have been tried.
- **Done when** someone could rebuild the Dell, without data, from this repository and Dashlane alone.

### Alongside: Pi-hole

- Installed by k on 2026-12-23. No device uses it yet, as far as is known. See [services/pihole/README.md](services/pihole/README.md).
- It listens on the home and Tailscale addresses only, and leaves the Dell's own DNS alone.
- **Open:** whether the whole house uses it. Then nobody in the house can look up names while the Dell is down.
- **Done when** one device is blocked through it, also after a restart of the Dell.

### 2. Install PDMLite

Follow [its install guide](https://github.com/kkstr/PDMLite/blob/main/deploy/README.md). Don't copy that guide or its scripts here.

```bash
cd ~/PDMLite && git pull && cargo build --release
sudo deploy/install.sh --listen 100.109.203.88:7300
```

- Start with a throwaway vault and new test parts.
- **Test a restart.** `pdmlite.service` waits for the network but not for Tailscale. The Tailscale address may not exist yet when it
  starts, and systemd can give up after several quick failures. The retry fix (`StartLimitIntervalSec=0` in
  `deploy/pdmlite.service`, so that systemd keeps trying) is in PDMLite once its pull request ([#18](https://github.com/kkstr/PDMLite/pull/18)) is merged. Check that the commit
  being installed has it. **The restart must still be tested on the Dell.** If it doesn't come back, fix it in PDMLite if anyone
  using `--listen` would hit it, and otherwise with a systemd drop-in kept in `pdmlite/`.
- Make one key per computer, such as `sudo pdmlite key-add MAIN-PC`. It prints the key once. k saves it, not Claude.
- Record the PDMLite commit and the settings from `/etc/pdmlite.conf` in `pdmlite/`.
- **Done when** `http://vault:7300/health` answers from the main PC, also after a restart. Then tell k that the Pi can watch it.

### 3. Move the vault from the main PC

1. Check everything in, then stop the server in WSL so that nothing changes during the move.
2. Back up there, copy the backup over, and restore it using "Restore, or move to another machine" in the install guide.
3. Compare file counts and run `sudo pdmlite verify`.
4. In SOLIDWORKS, change the server address in **Tools > PDMLite > Settings**. Keys move with the vault.
5. Leave the old vault untouched, and its server off, until k says that it can go. Two running servers would mean two histories.

**Done when** k has checked a test part out and in from SOLIDWORKS against the Dell.

### 4. Backups, when k says so

- The plan is a 2 TB USB drive every night and an encrypted cloud copy. The drive isn't recorded as bought, and no provider is chosen.
- PDMLite already has the backup jobs, timers and warnings. This repository only adds the drive's mount and the settings.
- Mount the drive by its UUID with `nofail`, so that the Dell still starts without it. Then run
  `sudo deploy/install.sh --backups FOLDER`.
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
  `ssh -t krist@vault "sudo bash ~/VaultServer/setup/NAME.sh"`.
- Never change SSH, Tailscale and the firewall in one go. Keep a second session open, because a mistake means a trip to the
  Dell with a screen and keyboard.
- If the change isn't in this repository, it isn't finished.
