# PDMLite on the Dell

**Running commit: `ad82777`. Installed by k on 2026-12-24** with `setup/pdmlite.sh`, with a new, empty, throwaway vault.
The script, the choice of commit and the settings are Claude's proposal.

| | |
| --- | --- |
| Commit | `ad82777b85e7f48765e19a16e6c5db845a467abd`, PDMLite's `main` on 2026-12-23, after its pull request #24. Build the add-in from the same commit |
| Its tree (checksum of all its files) | `a81c981150f488a5a3ff934ce282ee64f44d2aba` |
| Built with | `rust:1.100.1-slim-trixie`, pinned by checksum, in a container that is removed afterwards |

To pin another commit, change `commit` and `tree` in the script and here. `git rev-parse COMMIT "COMMIT^{tree}"` prints both.
The script then refuses on a Dell that has another commit: see [Upgrades](#upgrades).

> **Backups are not connected. Put only throwaway files in this vault:** new test parts, or copies that you also keep
> elsewhere. A dead drive loses all of it.

## How the programs get onto the Dell

The Dell has no Rust, and PDMLite is private. So the main PC fetches the source of the pinned commit, as one file, and
the Dell builds it in a container and then runs PDMLite's own `deploy/install.sh`. The Dell needs no GitHub login and no
token, and no compiler is installed on it.

The other ways: GitHub could build it, but neither repository publishes programs, and fetching them would need a token on
the Dell. WSL on the main PC could build it (the same Ubuntu), but another vault server runs there, and the
programs would then depend on what is installed there.

## Install

In your own PowerShell window on the main PC. First copy the files, which changes nothing but two folders in your home
folders. It uses a new, temporary clone of PDMLite, and needs the Git login you already have:

```powershell
cd C:\Users\krist\Documents\VSC\VaultServer
git pull
$clone = "$env:TEMP\pdmlite-$(Get-Random)"
git clone -q https://github.com/kkstr/PDMLite.git $clone
git -C $clone -c core.autocrlf=false -c core.eol=lf archive -o "$clone\pdmlite-source.tar" ad82777b85e7f48765e19a16e6c5db845a467abd
ssh krist@vault "mkdir -p VaultServer"
scp -r setup services krist@vault:VaultServer/
scp "$clone\pdmlite-source.tar" krist@vault:VaultServer/
Remove-Item -Recurse -Force $clone
```

Then the one command that installs. Keep a second session to the Dell open. It restarts neither the Dell nor a running
Docker, which matters because the house's name lookups go through Pi-hole on it:

```powershell
ssh -t krist@vault "sudo bash VaultServer/setup/pdmlite.sh --apply"
```

It asks for the `sudo` password. It takes a few minutes, mostly building. It ends with `Done`, or says what is `MISSING`.
If it stops half way, run it again. It refuses if there is a vault that it did not make, and never removes one.

Before changing anything it checks port 7300, the two addresses, 10 GB of free disk and the source file. The script
installs Docker only if it is missing or stopped. Afterwards it checks that:

- `/health` answers on `100.109.203.88:7300` and nothing answers on `192.168.0.110:7300`;
- a request without a key, or with a wrong one, is refused;
- Pi-hole still answers and blocks, and Docker's containers, Tailscale, the `agent_guard` rule and the Dell's DNS are as
  before.

## Keys

Make one key for each computer, **in your own PowerShell window, not through Claude**. It is printed once. Save it in
Dashlane and type it into the add-in. The script never makes or sees a key.

```powershell
ssh -t krist@vault "sudo pdmlite key-add MAIN-PC"
```

A key that was lost or shown to someone: `sudo pdmlite key-revoke MAIN-PC`, then make a new one.

## Check

From the main PC:

```powershell
Invoke-RestMethod http://100.109.203.88:7300/health     # ok
ssh -t krist@vault "sudo bash VaultServer/setup/pdmlite.sh"
```

Without `--apply` the script only checks. It passed on 2026-12-24, and `/health` answered `ok` from the main PC. The Pi can
now be given a monitor for `http://100.109.203.88:7300/health`; VaultAssist has the list.

**After a restart of the Dell, run both again.** A restart **takes name lookups
away from the whole house** until the Dell and Pi-hole are back, so pick a moment, and have the way to set the modem back
ready: [services/pihole](../services/pihole/README.md).

k restarted it with PDMLite on it on 2026-12-24. The Dell started at 00:42:42 and `pdmlite.service` was active at 00:42:46,
with no automatic restarts. From the main PC within a minute, with nothing done by hand, the check passed and `/health`
answered. That was one restart: it doesn't show what happens after a power cut, or when Tailscale is slow to start.

```powershell
ssh -t krist@vault "sudo reboot"
```

`pdmlite.service` keeps trying until the Tailscale address is there. If the server still doesn't come back, fix it in PDMLite
if anyone using `--listen` would hit it, and otherwise with a systemd drop-in kept in `pdmlite/`.

`http://100.109.203.88:7300` in a browser is the view-only page. Give it its own read-only key:
`sudo pdmlite key-add BROWSER --read-only`.

## Settings

`deploy/install.sh --listen 100.109.203.88:7300` writes these to `/etc/pdmlite.conf`. The other three are its defaults.

| Setting | Value |
| --- | --- |
| `PDM_VAULT` | `/var/lib/pdmlite/vault` |
| `PDM_LISTEN` | `100.109.203.88:7300` |
| `PDM_BACKUPS` | empty: backups are off until k says |
| `PDM_KEEP` | `14` |

The connection is plain HTTP, which Tailscale encrypts. If the Dell is registered with Tailscale again, its address can
change. Then the script, this setting and the add-in's server address must change too.

## Remove the throwaway vault

**This deletes the vault, its files and its keys for good.** It is for a vault with only test files. **Never run it once
files that matter are in it.** Remove the test keys from Dashlane and the add-in as well. On the Dell (`ssh krist@vault`):

<!-- remove: test-pdmlite.sh runs this block -->
```bash
sudo systemctl disable --now pdmlite.service pdmlite-verify.timer pdmlite-backup.timer pdmlite-cloud.timer
sudo rm /etc/systemd/system/pdmlite.service /etc/systemd/system/pdmlite-{backup,verify,cloud}.{service,timer}
sudo rm -r /usr/local/bin/pdm /usr/local/bin/pdm-server /usr/local/bin/pdmlite /usr/local/lib/pdmlite
sudo rm -r /etc/pdmlite.conf /var/lib/pdmlite /var/lib/vaultserver/pdmlite
sudo systemctl daemon-reload
sudo userdel pdmlite
```

Docker stays. The install can then be run again from the start.

## Connect the add-in to the Dell

Step 4 of the build order. **Not confirmed as done.** k said on 2026-12-24 that nothing in the WSL vault is worth saving, so
nothing is moved: the add-in starts on the Dell's new vault, and the WSL server is stopped so that there is only one.

1. Build and install the add-in from the same commit as the Dell's server:
   [PDMLite's add-in guide](https://github.com/kkstr/PDMLite/blob/main/addin/README.md).
2. Make a key for the main PC (see [Keys](#keys)). The WSL vault's keys don't work on the Dell.
3. In SOLIDWORKS, **Tools > PDMLite > Settings**: server `http://100.109.203.88:7300`, the key, and a new, empty vault folder,
   so that old test files aren't mixed in. Press **Connect**.
4. Check a new test part in, out and in again.
5. Stop the WSL server, and keep it from starting again. This deletes nothing, and k runs it in PowerShell:
   `wsl sudo systemctl disable --now pdmlite`. Deleting the WSL vault isn't needed, and is k's own step.

**Backups are not connected, so only test files until they are.** Before real CAD files go in, see the list under that name
in [CLAUDE.md](../CLAUDE.md#before-real-cad-files-go-in).

To move a vault between machines later, follow "Restore, or move to another machine" in
[PDMLite's install guide](https://github.com/kkstr/PDMLite/blob/main/deploy/README.md), and run `sudo pdmlite verify`
afterwards. Keys move with the vault.

## Upgrades

**There is no tested way to upgrade the Dell yet.** This script only installs and checks, and refuses another pinned commit.
PDMLite's own way is a newer source, built, then its `deploy/install.sh`, and the Dell has no compiler. The same goes for
connecting backups, which is also done with `install.sh`.

Without connected backups, the installer copies the database and
the old programs to `/var/lib/pdmlite/before-upgrade/`. **These are not a backup.** They are on the same drive and hold no
CAD files.

## What has been tried

**On the Dell, 2026-12-24:** the script's first run with the real PDMLite ended with `state=installed`. Its check then passed
as `krist`: the server running and set to start with the machine, `/health` on the Tailscale address only, no key and a wrong
key refused, Pi-hole answering and blocking. `/health` also answered from the main PC.

GitHub runs `setup/pdmlite.sh` for real on a throwaway Ubuntu 26.04 machine, with a **stand-in** for PDMLite, because this
repository's CI can't fetch PDMLite without a secret. That covers the script: its refusals, the container build, running
twice, restarts, a start before the Tailscale address is there, the checks and the removal. PDMLite's own CI covers its
installer, but on another Ubuntu.

k also restarted the Dell, and the server came back by itself (see [Check](#check)).

**Never tried:** a power cut, a start where Tailscale is late on the Dell, a check-in or check-out against the Dell, removing it from the
Dell, and an upgrade.
