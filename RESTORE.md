# Rebuild the Dell from a blank drive

**`vault` is a virtual machine since 2026-12-24.** Restoring a backup of the whole machine is quicker than these steps, once there
is one: see [docs/proxmox.md](docs/proxmox.md). For a rebuild, make a new virtual machine instead of steps 1 and 5's hardware.

**None of these steps has been tried.** k set the Dell up by hand, and this was written afterwards from what is on it. Each
step is marked. When you try one, change its mark and fix what was wrong.

**The vault holds k's files, templates and settings, and has no backup yet.** If its drive still works, save `/var/lib/pdmlite` before
anything else. Without it, the vault starts empty. See step 10.

If the main PC is lost as well, see [The main PC](#the-main-pc) and
[Getting in without its keys](#getting-in-without-its-keys) at the end.

**You need:** this repository on the main PC, Dashlane, a USB stick with Ubuntu Server 26.04, and a screen and keyboard for
the Dell. The names of the secrets are in [.env.example](.env.example).

Commands for the Dell are in `bash` blocks. In step 2, type them on its own screen. After that, log in to it first (`ssh krist@vault`, or `ssh krist@192.168.0.110` until step 7
is done), and run them there. Commands for the main PC are in `powershell` blocks, run from this folder. Use your own address
where it says `192.168.0.110`.

## 1. BIOS (not tried)

Start from the USB stick. Secure Boot was on, under BIOS 1.44.0. Also find the setting for what the Dell does when power
comes back, and set it to turn on. It has not been checked on this unit.

## 2. Install Ubuntu Server (not tried)

- Host name `vault`, user `krist`, with the password from Dashlane.
- Use the whole drive, with LVM. Encryption was not used.
- Tick "Install OpenSSH server".
- Use the wired network port. In a new virtual machine it has another name than `enp0s31f6`, which step 2b puts right.

Then set the time zone:

```bash
sudo timedatectl set-timezone Australia/Sydney
```

The rebuilt Dell has a new host key, and SSH refuses to connect while the main PC still has the old one. So before the first SSH connection, forget the old
one, on the main PC:

```powershell
ssh-keygen -R vault
ssh-keygen -R 192.168.0.110
```

## 2b. The network port's name and address (not tried)

Only in a virtual machine, whose network card is `BC:24:11:33:29:AB`. The files here call the port `enp0s31f6`, as on the OptiPlex. Without that name,
step 8b would do nothing, and not say so. Copy the scripts from the main PC:

```powershell
ssh krist@192.168.0.110 "mkdir -p VaultServer"
scp -r setup krist@192.168.0.110:VaultServer/
```

On the Dell, with its screen open in Proxmox (**vault > Console**), in case the network doesn't come back. The installer's own settings are put aside:

```bash
grep -i bc:24:11:33:29:ab /sys/class/net/*/address      # must show one port. If not, the card has another address: stop
sudo mkdir -p /root/netplan-before && sudo mv /etc/netplan/*.yaml /root/netplan-before/
sudo install -m 600 ~/VaultServer/setup/dell-network.yaml /etc/netplan/00-installer-config.yaml
sudo install -m 600 ~/VaultServer/setup/dell-own-dns.yaml /etc/netplan/90-own-dns.yaml
sudo netplan generate && sudo reboot
```

Afterwards `ip -br address show enp0s31f6` shows `192.168.0.110`, and `resolvectl status enp0s31f6` shows Quad9. Step 8b is then done too.

## 3. Updates (not tried)

```bash
sudo apt update && sudo apt full-upgrade
sudo reboot
```

Automatic security updates were on without any change. Check with `cat /etc/apt/apt.conf.d/20auto-upgrades`, where both lines
should say `"1"`. The Dell does not restart by itself for them: restart it when `/var/run/reboot-required` exists.

## 4. Use the whole drive (not tried)

The installer may give the root volume only part of the drive. k saw 98 GB.

```bash
sudo vgs                                              # VFree is what is still unused
sudo lvextend -r -l +100%FREE /dev/ubuntu-vg/ubuntu-lv
df -h /                                               # about 232G on the 256 GB drive
```

Running it again is harmless: `lvextend` says that the size already matches, and changes nothing.

## 5. SSH key (not tried)

Copy the main PC's public key over. This asks for the password.

```powershell
Get-Content "$env:USERPROFILE\.ssh\id_ed25519.pub" | ssh krist@192.168.0.110 "umask 077; mkdir -p ~/.ssh; tr -d '\r' >> ~/.ssh/authorized_keys"
```

Check that `ssh krist@192.168.0.110` now logs in without the password. Don't go on until it does.

## 6. Turn SSH passwords off (not tried: only the check has been run)

Keep a second session open. Don't do this together with step 7 or a firewall change.

Copy the scripts from the main PC:

```powershell
ssh krist@192.168.0.110 "mkdir -p VaultServer"
scp -r setup krist@192.168.0.110:VaultServer/
```

Then, logged in to the Dell:

```bash
bash ~/VaultServer/setup/ssh-keys-only.sh                # checks, changes nothing
sudo bash ~/VaultServer/setup/ssh-keys-only.sh --apply
```

Then open a new session before closing the old one.

## 7. Tailscale (not tried)

In [Tailscale's admin console](https://login.tailscale.com/admin/machines), remove the old `vault` first, so that the name is
free. Then, on the Dell, with [Tailscale's installer](https://tailscale.com/download/linux):

```bash
curl -fsSL https://tailscale.com/install.sh | sh
sudo tailscale up --ssh           # prints a sign-in link. Don't save or share it
sudo tailscale set --auto-update
```

In the admin console, turn key expiry off for `vault` ("Disable key expiry"), or it will one day drop off the network.

The old address was `100.109.203.88`. A new registration usually gets another one. The console can change it back, which is
the least work. A new address breaks all of these until each is changed:

- the Pi's monitors of the Dell (VaultAssist);
- the address pinned in `setup/pdmlite.sh`;
- `PDM_LISTEN` in `/etc/pdmlite.conf`, and the server address in the add-in and browser.

## 7b. The user for agents (on the Dell since 2026-12-23; not tried as part of a rebuild)

After Tailscale, because it closes Tailscale to that user. The commands are in the [README](README.md#the-user-for-agents).

## 7c. Let n8n ask Claude (on the Dell since 2026-12-26; not tried as part of a rebuild)

After step 7b, because it is set up for the user `agent`, and once the scripts are on the Dell, as in step 6. The first command installs Claude Code for `agent`:

```bash
sudo bash ~/VaultServer/setup/n8n-claude.sh --apply      # says MISSING for the token and the key, which come next
sudo -iu agent claude setup-token                        # shows a link to sign in with, and then a new token
sudo bash ~/VaultServer/setup/n8n-claude.sh --token      # paste that token
sudo bash ~/VaultServer/setup/n8n-claude.sh --new-key    # shows n8n's new private key, once
sudo bash ~/VaultServer/setup/n8n-claude.sh              # checks: every line says ok
```

Paste the key into n8n's **SSH** credential, in place of the old one: see
[Automation](https://github.com/kkstr/Automation#claude-with-ks-subscription). Neither the old token nor the old key can be copied from a lost Dell, and neither
has to be: both are made again here. Then run a workflow that asks Claude.

n8n's read-only key for the vault is in the vault's own data. If the vault starts empty, make it again after step 10: `sudo pdmlite key-add n8n --read-only`.

## 8. Modem: reserve the address (done by k; not tried as part of a rebuild)

Reserve `192.168.0.110` for the Dell's wired port. The modem has a reservation now. A replaced network port or modem needs
a new one.

## 8b. The Dell's own DNS (applied on the Dell 2026-12-23; not tried as part of a rebuild)

**When Pi-hole is down, do this before step 7**, because Tailscale can't be downloaded without names.

So that the Dell doesn't depend on what the modem hands out. After the files are on the Dell, as in step 6:

```bash
ip -br link show enp0s31f6 && sudo install -m 600 ~/VaultServer/setup/dell-own-dns.yaml /etc/netplan/90-own-dns.yaml && sudo netplan try
```

Press Enter to keep it. If it says that `enp0s31f6` does not exist, nothing was changed: do step 2b first. `resolvectl status enp0s31f6` should
then show Quad9.

## 9. Claude Code (not tried)

As `krist`, without `sudo`, following [its setup guide](https://code.claude.com/docs/en/setup):

```bash
curl -fsSL https://claude.ai/install.sh | bash
```

## 10. PDMLite and the data (not tried as part of a rebuild)

PDMLite has been on the Dell since 2026-12-24, installed with `setup/pdmlite.sh`, but not as part of a rebuild. Install it as
in [pdmlite/README.md](pdmlite/README.md), after step 7 because it listens on the Tailscale address. Set the password, in
k's own window, logged in to the Dell: `sudo pdmlite password-set NAME`. A restored vault brings its own. Then use
"Restore, or move to another machine" in
[PDMLite's install guide](https://github.com/kkstr/PDMLite/blob/main/deploy/README.md). **Backups are not connected, so there
is nothing to restore from, and a dead drive loses the vault.**

## 10d. The reports to the Pi (on the Dell since 2026-12-24; not tried as part of a rebuild)

Follow [monitor/README.md](monitor/README.md). The token comes from the Pi.

## 11. Check (not tried as part of a rebuild)

On the Dell, with the scripts copied there as in step 6:

```bash
bash ~/VaultServer/setup/record-machine.sh
```

Compare it with the table in [README.md](README.md#the-dell-as-last-seen). The script itself has been run on the Dell.

The firewall was off, so there is nothing to set up for it.

## The main PC

What it holds that the rebuild steps use, to set up again on a replacement (not tried). Secrets are in Dashlane, never here.

- Git and the GitHub sign-in, then clones of PDMLite, VaultServer, VaultAssist, StorageServer and ServerDocumentation in one folder, with `docs/ecosystem.md`
  copied there as `CLAUDE.md`.
- Tailscale, signed in to k's account.
- A new SSH key (`ssh-keygen -t ed25519`). The old private keys can't be recovered, and don't need to be.
- New keys for the agent logins, `agent_vault` and `agent_raspi`, and the `vault-agent` and `raspi-agent` entries in
  `.ssh\config`. Put their public halves in `setup/`.
- Claude Code and its sign-in.
- For building the add-in: SOLIDWORKS and Rust, as in [PDMLite's add-in guide](https://github.com/kkstr/PDMLite/blob/main/addin/README.md).

## Getting in without its keys

Not tried. Either way, add the new public key afterwards, as in step 5.

- **Tailscale SSH**, which is on for the Dell and the Pi, logs in with the Tailscale account and no SSH key: `ssh krist@vault`
  from a computer signed in to Tailscale. Whether a new computer is let in depends on Tailscale's access rules, which have
  not been checked.
- **A screen and keyboard** on the machine, with the `krist` password from Dashlane. SSH passwords being off doesn't stop
  this. Then add the new public key to `~/.ssh/authorized_keys`.
- **For `agent`,** run `setup/agent-user.sh` again with the new public key. It replaces the old one.

