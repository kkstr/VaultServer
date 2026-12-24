# Rebuild the Dell from a blank drive

**`vault` is a virtual machine since 2026-12-24.** Restoring a backup of the whole machine is quicker than these steps, once there
is one: see [docs/proxmox.md](docs/proxmox.md). For a rebuild, make a new virtual machine instead of steps 1 and 5's hardware.

**None of these steps has been tried.** k set the Dell up by hand, and this was written afterwards from what is on it. Each
step is marked. When you try one, change its mark and fix what was wrong.

The Dell's vault is empty and throwaway, so there is nothing to restore after the rebuild. See step 10.

If the main PC is lost as well, see [The main PC](#the-main-pc) and
[Getting in without its keys](#getting-in-without-its-keys) at the end.

**You need:** this repository on the main PC, Dashlane, a USB stick with Ubuntu Server 26.04, and a screen and keyboard for
the Dell. The names of the secrets are in [.env.example](.env.example).

Commands for the Dell are in `bash` blocks: log in to it first (`ssh krist@vault`, or `ssh krist@192.168.0.110` until step 7
is done), and run them there. Commands for the main PC are in `powershell` blocks, run from this folder. Use your own address
where it says `192.168.0.110`.

**Pi-hole is moving to a container of its own** on `pve2`: see [services/pihole/README.md](services/pihole/README.md#the-switch).
After that switch, use `192.168.0.12` below where it says `192.168.0.110`, skip steps 0, 10b and 10c, and leave the reservation in step 8
alone: the house then has its names without `vault`. If the container is lost, follow
[Build it again](services/pihole/README.md#build-it-again).

## 0. Give the house its names back (not tried)

The modem hands out the Dell's Pi-hole as the DNS server, so without the Dell, nothing that relies on it can look up a name.
**Before anything else,** open `http://192.168.0.1` and go to **Settings > DNS IPv4 > DHCP > Apply**, then reconnect the main
PC. Step 10c points it back.

## 1. BIOS (not tried)

Start from the USB stick. Secure Boot was on, under BIOS 1.44.0. Also find the setting for what the Dell does when power
comes back, and set it to turn on. It has not been checked on this unit.

## 2. Install Ubuntu Server (not tried)

- Host name `vault`, user `krist`, with the password from Dashlane.
- Use the whole drive, with LVM. Encryption was not used.
- Tick "Install OpenSSH server".
- Use the wired network port (`enp0s31f6`).

Then set the time zone:

```bash
sudo timedatectl set-timezone Australia/Sydney
```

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

The rebuilt Dell has a new host key, so first forget the old one on the main PC:

```powershell
ssh-keygen -R vault
ssh-keygen -R 192.168.0.110
```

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
- the address pinned in `setup/pdmlite.sh`, `setup/pihole.sh` and `services/pihole/compose.yaml`;
- `PDM_LISTEN` in `/etc/pdmlite.conf`, and the server address in the add-in and browser.

## 7b. The user for agents (on the Dell since 2026-12-23; not tried as part of a rebuild)

After Tailscale, because it closes Tailscale to that user. The commands are in the [README](README.md#the-user-for-agents).

## 8. Modem: reserve the address (done by k; not tried as part of a rebuild)

Reserve `192.168.0.110` for the Dell's wired port. The modem has a reservation now. A replaced network port or modem needs
a new one.

## 8b. The Dell's own DNS (applied on the Dell 2026-12-23; not tried as part of a rebuild)

So that the Dell never depends on its own Pi-hole. After the files are on the Dell, as in
[services/pihole/README.md](services/pihole/README.md):

```bash
sudo install -m 600 ~/VaultServer/setup/dell-own-dns.yaml /etc/netplan/90-own-dns.yaml && sudo netplan try
```

Press Enter to keep it. It names the wired port `enp0s31f6`. `resolvectl status` should then show Quad9 for it.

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

## 10b. Docker and Pi-hole (on the Dell since 2026-12-23; not tried as part of a rebuild)

After the modem reservation and Tailscale, because Pi-hole listens on both addresses. Follow
[services/pihole/README.md](services/pihole/README.md), then import the last Teleporter export. If the address on Tailscale
changed, change it in `services/pihole/compose.yaml` and `setup/pihole.sh` first.

## 10c. Point the house at Pi-hole again (done 2026-12-24; not tried as part of a rebuild)

Only once Pi-hole answers. A new or reset modem has its IPv6 for the home network on, so switch that off too. Follow "The whole house, through the modem" in
[services/pihole/README.md](services/pihole/README.md#the-whole-house-through-the-modem). The modem's page can't set it by
itself.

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

- Git and the GitHub sign-in, then clones of PDMLite, VaultServer and VaultAssist in one folder, with `docs/ecosystem.md`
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

