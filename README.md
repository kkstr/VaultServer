# VaultServer

How k's Dell server, `vault`, is set up, and how to rebuild it. The vault software is in
[PDMLite](https://github.com/kkstr/PDMLite). The plan is in [CLAUDE.md](CLAUDE.md), and how the machines work together is in
[docs/ecosystem.md](docs/ecosystem.md).

**No CAD files or vault data belong here.**

## What the Dell does

**Today it runs Pi-hole,** an ad blocker for name lookups, and the whole house uses it, so **names in the house
depend on the Dell**: see [services/pihole/](services/pihole/README.md). It answers SSH and is
on Tailscale. Docker and Claude Code are installed. PDMLite is not: [pdmlite/](pdmlite/README.md) says how to install it, with a
throwaway vault. Backups are not connected.

It is meant to run the vault, k's automation, and the AI agents too.

## Addresses

| | |
| --- | --- |
| Name | `vault` |
| At home | `192.168.0.110`, reserved on the modem |
| Tailscale | `100.109.203.88` |
| Log in | `ssh krist@vault` |

`ssh krist@vault` goes over Tailscale SSH, which logs in without the SSH key. `ssh krist@192.168.0.110` uses the key, and
is the way in if Tailscale is down.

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
| TCP 7300 | PDMLite. **Not installed yet** | Planned for Tailscale only |

The `ufw` firewall is turned off.

The Dell's own lookups go to Quad9, not to Pi-hole or the router: see [setup/dell-own-dns.yaml](setup/dell-own-dns.yaml).

## The user for agents

`agent` is for AI agents that run unattended, on the Dell and the Pi. It has no `sudo`, no password and no way onto Tailscale.
It logs in over the home network only, with its own key for each machine. **On the Dell since 2026-12-23, and not on the Pi
yet.** After a restart of the Dell on 2026-12-24 it still had no Tailscale, Docker or `sudo` rights. From the main PC, log in with `ssh vault-agent`. k runs this, from this folder on the main PC:

```powershell
scp setup/agent-user.sh setup/agent-vault.pub krist@vault:
ssh -t krist@vault "sudo bash agent-user.sh --apply --key agent-vault.pub"
scp setup/agent-user.sh setup/agent-raspi.pub krist@raspi:
ssh -t krist@raspi "sudo bash agent-user.sh --apply --key agent-raspi.pub"
```

What it does not do:

- **It does not limit an agent on the main PC**, which can still log in as `krist`.
- `agent` can still reach the internet and the home network.
- Tailscale SSH lets the main PC log in *as* `agent` without the key. That is set in Tailscale's access rules.

To undo it: `sudo systemctl disable --now agent-guard`, delete the three files named at the top of the script, run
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
| [setup/dell-own-dns.yaml](setup/dell-own-dns.yaml) | Keeps the Dell's own lookups off Pi-hole. On the Dell since 2026-12-23, also after a restart |
| [setup/pdmlite.sh](setup/pdmlite.sh) | Installs PDMLite with a new, empty vault, and checks it. Only checks, unless given `--apply` |
| [services/pihole/](services/pihole/README.md) | Pi-hole: install, use, update, remove |
| [pdmlite/](pdmlite/README.md) | PDMLite: which commit, install, check, remove, and settings |
| [.env.example](.env.example) | Names of the secrets, with no values |

To record the machine again, from this folder on the main PC, in Git Bash:

```bash
ssh krist@vault bash -s < setup/record-machine.sh
```

In PowerShell, which has no `<`:

```powershell
Get-Content -Raw setup/record-machine.sh | ssh krist@vault bash -s
```

Tailscale, the disk and updates are a few commands each, so they are in `RESTORE.md` and have no scripts.
