# VaultServer

How k's Dell server, `vault`, is set up, and how to rebuild it. The vault software is in
[PDMLite](https://github.com/kkstr/PDMLite). The plan is in [CLAUDE.md](CLAUDE.md), and how the machines work together is in
[docs/ecosystem.md](docs/ecosystem.md).

**No CAD files or vault data belong here.**

## What the Dell does

**Today, nothing but wait to be used.** It answers SSH and is on Tailscale. Claude Code is installed. PDMLite is not.

It is meant to run the vault, k's automation and the AI agents.

## Addresses

| | |
| --- | --- |
| Name | `vault` |
| At home | `192.168.0.110`, handed out by the router. A reservation on the router has not been checked |
| Tailscale | `100.109.203.88` |
| Log in | `ssh krist@vault` |

`ssh krist@vault` goes over Tailscale SSH, which logs in without the SSH key. `ssh krist@192.168.0.110` uses the key, and
is the way in if Tailscale is down.

## Ports

Seen on 2026-12-23. The rules say that no ports are opened on the router. The router itself has not been checked.

| Port | What | Reachable from |
| --- | --- | --- |
| TCP 22 | SSH. OpenSSH at home, Tailscale SSH over Tailscale | Home network and Tailscale |
| UDP 41641 | Tailscale's connections | Home network |
| TCP, two high numbers | Tailscale's own, and they change | Tailscale |
| TCP and UDP 53, UDP 323 | Name lookup and clock | The Dell only |
| UDP 68 and 546 | Getting addresses from the router | |
| TCP 7300 | PDMLite. **Not installed yet** | Planned for Tailscale only |

The `ufw` firewall is turned off.

## Files

| File | What |
| --- | --- |
| [RESTORE.md](RESTORE.md) | Rebuild from a blank drive |
| [CHANGELOG.md](CHANGELOG.md) | What changed on the machine |
| [setup/record-machine.sh](setup/record-machine.sh) | Prints the facts recorded here. Only reads, needs no `sudo` |
| [setup/ssh-keys-only.sh](setup/ssh-keys-only.sh) | Turns SSH password logins off. Only checks, unless given `--apply` |
| [pdmlite/](pdmlite/README.md) | Which PDMLite commit runs, and its settings |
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
