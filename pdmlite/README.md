# PDMLite on the Dell

**Running commit: `9db09de`. Upgraded by k on 2026-12-24 at 09:13, from `5d9a615`, which brought username and password sign-in at 01:30** with
`setup/pdmlite.sh --upgrade`. First installed the same day at `ad82777`, with a new, empty, throwaway vault.
The script, the choice of commit and the settings are Claude's proposal.

| | |
| --- | --- |
| Pinned commit | `9db09de603da25001606efd0a485e8c6b7c2ac94`, PDMLite's `main` on 2026-12-24, after its pull requests #29 and #30. On the Dell since then. Build the add-in from the same commit |
| Its tree (checksum of all its files) | `0bcb558376a45542a6fa521a501bcf057c3ef120` |
| Built with | `rust:1.100.1-slim-trixie`, pinned by checksum, in a container that is removed afterwards |

### Pinning another commit

`git rev-parse COMMIT "COMMIT^{tree}"` prints the two checksums. Then change:

1. `commit` and `tree` in `setup/pdmlite.sh`.
2. `upgrades_from` in the same script: add the commit that the Dell runs now.
3. The two rows of the table above. The tests fail if they don't match the script.

The copy commands under [Install](#install) read the commit from the script. The container image in the script has its own
checksum, and only changes for another Rust. "Running commit" above, the README's table and the CHANGELOG say what is
on the Dell, so they change after an upgrade, not with the pin.

> **Backups are not connected. Put only throwaway files in this vault:** new test parts, or copies that you also keep
> elsewhere. A dead drive loses all of it.

## How the programs get onto the Dell

The Dell has no Rust, and PDMLite is private. So the main PC fetches the source of the pinned commit, as one file, and
the Dell builds it in a container and then runs PDMLite's own `deploy/install.sh`. The Dell needs no GitHub login and no
token, and no compiler is installed on it.

The other ways: GitHub could build it, but neither repository publishes programs, and fetching them would need a token on
the Dell. WSL on the main PC could build it (the same Ubuntu), but the programs would then depend on what is
installed there.

## Install

First copy the files, in your own PowerShell window on the main PC, which changes nothing but two folders in your home
folders. It uses a new, temporary clone of PDMLite, and needs the Git login you already have:

```powershell
cd C:\Users\krist\Documents\VSC\VaultServer
git pull
$clone = "$env:TEMP\pdmlite-$(Get-Random)"
git clone -q https://github.com/kkstr/PDMLite.git $clone
$commit = (Select-String '^commit=' setup\pdmlite.sh).Line.Substring(7)
git -C $clone -c core.autocrlf=false -c core.eol=lf archive -o "$clone\pdmlite-source.tar" $commit
ssh krist@vault "mkdir -p VaultServer"
scp -r setup services krist@vault:VaultServer/
scp "$clone\pdmlite-source.tar" krist@vault:VaultServer/
Remove-Item -Recurse -Force $clone
```

Then the one command that installs. Log in to the Dell (`ssh krist@vault`), with a second session open. It restarts neither the Dell nor a running
Docker, which matters because the house's name lookups go through Pi-hole on it:

```bash
sudo bash ~/VaultServer/setup/pdmlite.sh --apply
```

It asks for the `sudo` password. It takes a few minutes, mostly building. It ends with `Done`, or says what is `MISSING`.
If it stops half way, run it again. It refuses if there is a vault that it did not make, and never removes one.

Before changing anything it checks port 7300, the two addresses, 10 GB of free disk and the source file. The script
installs Docker only if it is missing or stopped. Afterwards it checks that:

- `/health` answers on `100.109.203.88:7300` and nothing answers on `192.168.0.110:7300`;
- a request without a key, or with a wrong one, is refused;
- Pi-hole still answers and blocks, and Docker's containers, Tailscale, the `agent_guard` rule and the Dell's DNS are as
  before.

## Password and keys

Set the username and password once, **in your own window, not through Claude**, logged in to the Dell. It asks twice and shows nothing.
Save it in Dashlane. Then type them into the add-in or the web page. Each computer gets a key of its own by signing in, so
the main PC needs no `key-add`. The script never asks for or sees a password or a key.

```bash
sudo pdmlite password-set NAME
```

Setting it again ends every sign-in. `sudo pdmlite key-list` shows who is signed in, and `sudo pdmlite key-revoke COMPUTER`
ends one.

Scripts and agents don't use the password. Each gets a key, printed once: `sudo pdmlite key-add NAME`, with `--read-only` if
it only looks.

## Check

From the main PC:

```powershell
Invoke-RestMethod http://100.109.203.88:7300/health     # ok
```

Then, logged in to the Dell:

```bash
sudo bash ~/VaultServer/setup/pdmlite.sh
```

From `9db09de` on, `/health` answers 503 when the server can't write a file of 1 MiB, as with a full or read-only disk, so
the Pi's monitor reports that too.

Without `--apply` the script only checks. It passed on 2026-12-24, and `/health` answered `ok` from the main PC. The Pi can
now be given a monitor for `http://100.109.203.88:7300/health`; VaultAssist has the list.

**After a restart of the Dell, run both again.** A restart **takes name lookups
away from the whole house** until the Dell and Pi-hole are back, so pick a moment, and have the way to set the modem back
ready: [services/pihole](../services/pihole/README.md).

k restarted it with PDMLite on it on 2026-12-24. The Dell started at 00:42:42 and `pdmlite.service` was active at 00:42:46,
with no automatic restarts. From the main PC within a minute, with nothing done by hand, the check passed and `/health`
answered. That was one restart: it doesn't show what happens after a power cut, or when Tailscale is slow to start.

To restart it, on the Dell:

```bash
sudo reboot
```

`pdmlite.service` keeps trying until the Tailscale address is there. If the server still doesn't come back, fix it in PDMLite
if anyone using `--listen` would hit it, and otherwise with a systemd drop-in kept in `pdmlite/`.

`http://100.109.203.88:7300` in a browser is the view-only page. Sign in there with the same username and password.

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
sudo rm -rf /var/lib/vaultserver/pdmlite-before
sudo systemctl daemon-reload
sudo userdel pdmlite
```

Docker stays. The install can then be run again from the start.

## Connect the add-in to the Dell

Step 4 of the build order. **Done on 2026-12-24:** k checked a new test part in, out and in again from SOLIDWORKS, and the copy on
the main PC was the same as version 3 in the vault. The Dell's vault is the only one: k had the vault in WSL on the main PC
deleted on 2026-12-24.

1. Done: the Dell has sign-in. [Set the password](#password-and-keys) if it isn't set.
2. Done: the add-in on the main PC is installed from PDMLite `9db09de`, the same as the server, and opens the vault under This PC.
   [PDMLite's add-in guide](https://github.com/kkstr/PDMLite/blob/main/addin/README.md) has the steps.
3. In SOLIDWORKS, **Tools > PDMLite > Settings**: server `http://100.109.203.88:7300`, the username and password, and a
   **new, empty vault folder**. Press **Connect**.
4. Check a new test part in, out and in again. The first check-in makes two versions, the second with the part number in the file.

**Backups are not connected, so only test files until they are.** Before real CAD files go in, see the list under that name
in [CLAUDE.md](../CLAUDE.md#before-real-cad-files-go-in).

To move a vault between machines later, follow "Restore, or move to another machine" in
[PDMLite's install guide](https://github.com/kkstr/PDMLite/blob/main/deploy/README.md), and run `sudo pdmlite verify`
afterwards. The password and keys move with the vault.

## Upgrades

Copy the files as under [Install](#install), then, logged in to the Dell:

```bash
sudo bash ~/VaultServer/setup/pdmlite.sh --upgrade
```

It goes only from a commit listed in `upgrades_from`, installed by this script, to the pinned one. It checks the source and
builds it while the old server keeps running. Then it stops the server, copies the database and the old programs to
`/var/lib/vaultserver/pdmlite-before/`, checks the copy, and runs PDMLite's `install.sh`, which makes a copy of its own too.
It ends with the same checks as an install. If it stops half way, run it again.

PDMLite's installer now needs `curl` (the script checks for it) and fails by itself unless `/health` answers within about
half a minute. What the script does then:

| What happened | What is left | What to do |
| --- | --- | --- |
| It failed before replacing the programs | The old server is started again, and the script's record is as before | Put right what it says, and upgrade again. There is nothing to undo |
| The new server doesn't answer | The new programs, and a database they may have changed | Upgrade again once the cause is gone, or undo it |
| The new server answers 503: it can't store anything | The same | Free disk space first. Undoing it doesn't help |
| The new server answers, and a job after it failed | The vault can be used | Look in the journal, then upgrade again |

### Undo the last upgrade

**This is not part of upgrading.** Run it only to throw an upgrade away.

**The new database can't be opened by the old server.** If the new server doesn't answer, the script says so and leaves it.
To go back to the programs and database from before the last upgrade, on the Dell:

```bash
sudo bash ~/VaultServer/setup/pdmlite.sh --go-back
```

**Going back loses everything done in the vault since the upgrade** from view: check-ins, releases, check-outs, keys and the
password. The newer database is moved aside, not deleted. The copies are on the same drive and hold no CAD files. **They are
not a backup.**

Connecting backups is done with `install.sh` too, and the script can't do that yet.

## What has been tried

**On the Dell, 2026-12-24:** the script's first run with the real PDMLite ended with `state=installed`. Its check then passed
as `krist`: the server running and set to start with the machine, `/health` on the Tailscale address only, no key and a wrong
key refused, Pi-hole answering and blocking. `/health` also answered from the main PC.

GitHub runs `setup/pdmlite.sh` for real on a throwaway Ubuntu 26.04 machine, with a **stand-in** for PDMLite, because this
repository's CI can't fetch PDMLite without a secret. That covers the script: its refusals, the container build, running
twice, restarts, a start before the Tailscale address is there, the checks and the removal. PDMLite's own CI covers its
installer, but on another Ubuntu.

**The first real upgrade and go-back, also on 2026-12-24,** were run by k: `--upgrade` at 01:25, `--go-back` at 01:27:35,
and `--upgrade` again at 01:30:21. The Dell was healthy after each. Why the first upgrade was undone isn't recorded.

k also restarted the Dell, and the server came back by itself (see [Check](#check)).

**Never tried:** a power cut, a start where Tailscale is late on the Dell, a check-in or check-out against the Dell, and removing it from
the Dell.
