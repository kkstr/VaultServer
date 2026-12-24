# VaultServer

How k's Dell server, `vault`, is set up, and how to rebuild it. The vault software is in
[PDMLite](https://github.com/kkstr/PDMLite). The plan is in [CLAUDE.md](CLAUDE.md), and how the machines work together is in
[docs/ecosystem.md](docs/ecosystem.md).

**No CAD files or vault data belong here.**

## What the Dell does

**It is a virtual machine since 2026-12-24,** number 100 on k's Proxmox server, `pve`: see [docs/proxmox.md](docs/proxmox.md).
"The Dell" in this repository means this system, `vault`.

**Today it runs Pi-hole,** an ad blocker for name lookups, and the whole house uses it, so **names in the house
depend on the Dell**: see [services/pihole/](services/pihole/README.md). A container of its own on `pve2` is ready to take that over, and the switch has not been done. **It also runs PDMLite** since 2026-12-24, with k's templates and settings in the vault: see [pdmlite/](pdmlite/README.md). Backups are not connected, so k keeps copies of anything important. It answers SSH and is on Tailscale. Docker and Claude Code are installed.

It is meant to run the vault, k's automation, and the AI agents too.

## Addresses

| | |
| --- | --- |
| Name | `vault` |
| At home | `192.168.0.110`, set in the system itself. The modem still reserves it for the OptiPlex's network card. It becomes `192.168.0.12` when Pi-hole moves out: see [the switch](services/pihole/README.md#the-switch) |
| Tailscale | `100.109.203.88` |
| Log in | `ssh krist@vault` |

`ssh krist@vault` goes over Tailscale SSH, which logs in without the SSH key. `ssh krist@192.168.0.110` uses the key, and
is the way in if Tailscale is down.

## The Dell as last seen

Seen on the machine, read-only and without `sudo`, on 2026-12-23, and most of it again on 2026-12-24.
`setup/record-machine.sh` prints it again (see [Files](#files)). Check it before relying on it.

| | |
| --- | --- |
| Hardware | Virtual: 8 threads, 14 GB memory, a 245 GB disk, on `pve`. Until 2026-12-24 it was an OptiPlex 5000 SFF (i5-12500T, 16 GB, 256 GB NVMe), now off |
| System | Ubuntu Server 26.04.1, kernel 7.0.0-56, host name `vault`, user `krist` with `sudo`, Secure Boot on, Australia/Sydney |
| Disk | The root volume is 253 GB of the 256 GB drive, with nothing left in the volume group: 8 GB used, 213 GB free. Not encrypted |
| Users | `root`, `krist` and `agent` (for unattended agents, no `sudo`) have a login shell. There is no user `optiplex` |
| Its own DNS | Quad9, not the router's, set by `/etc/netplan/90-own-dns.yaml` (2026-12-23). Still so after a restart on 2026-12-24 |
| Network ports | `enp0s31f6`, virtual, on the T630's `vmbr0`. It keeps the old name on purpose |
| SSH | Keys only, set in `/etc/ssh/sshd_config.d/00-keys-only.conf`. At home it offered only key login |
| Tailscale | 1.106.6, updates itself, key expiry off. Tailscale SSH is on, so Tailscale logins don't use the SSH key |
| Firewall | `ufw` is turned off |
| Updates | Automatic security updates on, without automatic restart. None waiting |
| Claude Code | 2.1.357, installed for `krist` |
| Docker | Installed, running Pi-hole |
| PDMLite | Commit `2dfe0df`, with password sign-in, as the system user `pdmlite`. Backups off, weekly damage check on |
| Reports to the Pi | Its health, every 5 minutes, since 2026-12-24: see [monitor/](monitor/README.md) |
| n8n, Rust | Not installed |

**Not confirmed:** whether the modem has any port opened, what the SSH settings in effect are
(`50-cloud-init.conf` and `sshd -T` need `sudo`), which firewall rules are loaded, the drive's health, what the BIOS does when
power comes back, and whether Wi-Fi is set up.

## Ports

Seen on 2026-12-23. The rules say that no ports are opened on the router. Whether any is has not been checked.

| Port | What | Reachable from |
| --- | --- | --- |
| TCP 22 | SSH. OpenSSH at home, Tailscale SSH over Tailscale | Home network and Tailscale |
| UDP 41641 | Tailscale's connections | Home network |
| TCP, two high numbers | Tailscale's own, and they change | Tailscale |
| TCP and UDP 53 on `127.0.0.53` and `.54`, UDP 323 | Name lookup and clock | The Dell only |
| TCP and UDP 53, TCP 8080 | Pi-hole and its admin page | Home network and Tailscale |
| UDP 68 and 546 | Getting addresses from the router | |
| TCP 7300 | PDMLite, plain HTTP. Added 2026-12-24 | Tailscale only |

The `ufw` firewall is turned off.

The Dell's own lookups go to Quad9, not to Pi-hole or the router: see [setup/dell-own-dns.yaml](setup/dell-own-dns.yaml).

## The user for agents

`agent` is for AI agents that run unattended, on the Dell. It has no `sudo`, no password and no way onto Tailscale.
It logs in over the home network only, with its own key for each machine. **On the Dell since 2026-12-23.** The script also
works on the Pi, and `agent-raspi.pub` is its key there, but neither is used: no agents run on the Pi. After a restart of the Dell on 2026-12-24 it still had no Tailscale, Docker or `sudo` rights. It can reach PDMLite's `/health` on the Dell itself, as intended: the vault needs a key. From the main PC, log in with `ssh vault-agent`.

To make the user, k first copies the files, from this folder on the main PC:

```powershell
ssh krist@vault "mkdir -p VaultServer"
scp -r setup krist@vault:VaultServer/
```

Then k logs in to the Dell (`ssh krist@vault`) and runs:

```bash
sudo bash ~/VaultServer/setup/agent-user.sh --apply --key ~/VaultServer/setup/agent-vault.pub
```

What it does not do:

- **It does not limit an agent on the main PC**, which can still log in as `krist`.
- `agent` can still reach the internet and the home network.
- Tailscale SSH lets the main PC log in *as* `agent` without the key. That is set in Tailscale's access rules.

**To undo it** (not part of making the user), on the Dell: `sudo systemctl disable --now agent-guard`, delete the three files named at the top of the script, run
`sudo systemctl daemon-reload` and `sudo nft delete table inet agent_guard`, then `sudo userdel agent`, which leaves its files.

## Files

| File | What |
| --- | --- |
| [RESTORE.md](RESTORE.md) | Rebuild from a blank drive |
| [CHANGELOG.md](CHANGELOG.md) | What changed on the machine |
| [setup/record-machine.sh](setup/record-machine.sh) | Prints the facts recorded here. Only reads, needs no `sudo` |
| [setup/ssh-keys-only.sh](setup/ssh-keys-only.sh) | Turns SSH password logins off. Only checks, unless given `--apply` |
| [setup/agent-user.sh](setup/agent-user.sh) | Makes the user `agent` for unattended agents. Only checks, unless given `--apply` |
| `setup/agent-vault.pub`, `setup/agent-raspi.pub` | The public keys that `agent` logs in with. The private ones are on the main PC |
| [setup/docker.sh](setup/docker.sh) | Installs Docker. Only checks, unless given `--apply` |
| [setup/pihole.sh](setup/pihole.sh) | Installs and checks Pi-hole. Only checks, unless given `--apply` |
| [setup/pihole-moves-out.sh](setup/pihole-moves-out.sh) | Moves `vault` off `192.168.0.110`, so that Pi-hole's container can take it. Only checks, unless given `--apply` or `--back` |
| [proxmox/pihole-container.sh](proxmox/pihole-container.sh) | Makes Pi-hole's container on `pve2`, and checks it. Only checks, unless given `--apply` |
| [proxmox/pihole-switch.sh](proxmox/pihole-switch.sh) | Gives that container `192.168.0.110`, or takes it away again |
| [setup/dell-own-dns.yaml](setup/dell-own-dns.yaml) | Keeps the Dell's own lookups off Pi-hole. On the Dell since 2026-12-23, also after a restart |
| [setup/pdmlite.sh](setup/pdmlite.sh) | Installs or upgrades PDMLite, and checks it. Only checks, unless given `--apply`, `--upgrade` or `--go-back` |
| [setup/monitor.sh](setup/monitor.sh) | Sets up the reports to the Pi. Only checks, unless given `--apply` |
| [monitor/](monitor/README.md) | The Dell's health report and, later, the backup report |
| [services/pihole/](services/pihole/README.md) | Pi-hole: install, use, update, remove |
| [pdmlite/](pdmlite/README.md) | PDMLite: which commit, install, check, remove, and settings |
| [.env.example](.env.example) | Names of the secrets, with no values |

To record the machine again, first copy the script, from this folder on the main PC:

```powershell
ssh krist@vault "mkdir -p VaultServer"
scp -r setup krist@vault:VaultServer/
```

Then log in to the Dell (`ssh krist@vault`) and run:

```bash
bash ~/VaultServer/setup/record-machine.sh
```

Tailscale, the disk and updates are a few commands each, so they are in `RESTORE.md` and have no scripts.
