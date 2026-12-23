# Pi-hole on the Dell

Pi-hole answers name lookups and refuses the ones for ads and trackers. **Installed on 2026-12-23.** k decided
that it runs on the Dell and that the Pi only monitors it. The settings here are Claude's proposal.

| | |
| --- | --- |
| Image | `pihole/pihole:2026.12.0`, in [compose.yaml](compose.yaml) |
| DNS | Port 53, on `192.168.0.110` and `100.109.203.88` only |
| Admin page | `http://192.168.0.110:8080/admin/` at home, `http://100.109.203.88:8080/admin/` over Tailscale. Plain HTTP |
| Password | Dashlane. On the Dell in `/etc/vaultserver/pihole-password`, readable by root only |
| Asks | Quad9. To change it, edit `FTLCONF_dns_upstreams` in `compose.yaml` |
| History | Who looked up what, for 30 days |
| Limits | One processor thread and 512 MB, so that it can't starve the vault |

## Install

In PowerShell on the main PC:

```powershell
cd C:\Users\krist\Documents\VSC\VaultServer
git pull
ssh krist@vault "mkdir -p VaultServer"
scp -r setup services krist@vault:VaultServer/
ssh -t krist@vault "sudo bash VaultServer/setup/pihole.sh --apply"
```

It asks for the `sudo` password, then for a new admin password. Type one and save it in Dashlane, or press Enter to have one
made, which is shown once. **Keep a second session to the Dell open**, because installing Docker adds firewall rules.

The script installs Docker first if it is missing ([docker.sh](../../setup/docker.sh), from Docker's own repository), then
starts Pi-hole and checks it. It can be run again at any time. Without `--apply` it only checks:

```powershell
ssh -t krist@vault "sudo bash VaultServer/setup/pihole.sh"
```

Installing changes no device's DNS, not even the Dell's. Nothing uses Pi-hole until you make it.

What it changes on the Dell besides the container:

- Docker Engine and Compose. Nobody joins the `docker` group, because that equals root. Docker turns on packet forwarding
  and adds its own firewall rules.
- `/etc/sysctl.d/60-pihole.conf` sets `net.ipv4.ip_nonlocal_bind=1`. At boot, Docker may start before the Dell has its
  addresses. Without this, Pi-hole would then fail to start and **stay down**. It lets any program on the Dell open a port on
  an address that isn't there yet.

## 1. Try it on one device

First ask it directly. This changes nothing:

```powershell
Resolve-DnsName example.com -Server 192.168.0.110             # an ordinary address
Resolve-DnsName ad.doubleclick.net -Server 192.168.0.110      # 0.0.0.0, so it is blocked
```

Then point one device at it for a few days. On a phone, set the DNS server of the home Wi-Fi to `192.168.0.110`. On the main
PC, in PowerShell as administrator, where `Get-NetAdapter` shows the adapter's name:

```powershell
Set-DnsClientServerAddress -InterfaceAlias "Ethernet" -ServerAddresses 192.168.0.110
Set-DnsClientServerAddress -InterfaceAlias "Ethernet" -ResetServerAddresses      # to undo
```

Your router also hands out an IPv6 DNS server, which Pi-hole doesn't replace. A device may use it and skip the blocking. The
admin page's query log shows whether the device's lookups arrive.

## Before the whole house uses it

Read this first. **It is k's choice, and it is still open.** While the Dell restarts, is switched off or has failed, a device
that only knows Pi-hole can't look up any name. To the people in the house, the internet is down. A restart takes a minute or
two. A dead Dell takes until someone changes the router back.

| Choice | Blocking | When the Dell is down |
| --- | --- | --- |
| **A.** Only chosen devices use it, by hand or through Tailscale | Those devices | The rest of the house doesn't notice |
| **B.** The router hands out Pi-hole only | The whole house | No names anywhere in the house |
| **C.** The router hands out Pi-hole and a public server | Unreliable: devices use either at any time | Names still work |

**Claude recommends A** to start with, then B if the blocking is worth an outage now and then. Not C.

## 2. The whole house, through the router

Do all of this, in this order. k does it.

1. **Reserve `192.168.0.110`** for the Dell on the router. Pi-hole listens on that address and no other.
2. **Give the Dell its own DNS**, so that it never depends on its own Pi-hole. **Done on 2026-12-23.** After a rebuild:

   ```powershell
   ssh -t krist@vault "sudo install -m 600 VaultServer/setup/dell-own-dns.yaml /etc/netplan/90-own-dns.yaml && sudo netplan try"
   ```

   Press Enter to keep it. Without that, it goes back by itself. `resolvectl status` should then show Quad9 for `enp0s31f6`.
3. **Give the Pi its own DNS.** Otherwise, when the Dell dies, the Pi can't look up the mail server and **can't email you about
   it**. On the Pi, `nmcli connection show --active` gives the names of the wired and Wi-Fi connections. For each of the two:

   ```bash
   sudo nmcli connection modify "NAME" ipv4.ignore-auto-dns yes ipv4.dns "9.9.9.9 149.112.112.112" ipv6.ignore-auto-dns yes
   ```

   Then `sudo reboot`. Not tried.
4. In the router's DHCP settings, set the DNS server to `192.168.0.110`, with no second one. Devices pick it up when they
   reconnect. To undo, set the router back to automatic.

Some routers don't allow this. Yours appears to call itself `mymodem`, as Telstra's do, and some of those have the setting
locked. It has not been checked. The router may also go on handing out its IPv6 DNS server: turn that off if it can be.

## 3. Through Tailscale

This gives blocking to your own devices, also away from home.

1. The Dell and the Pi must not take their DNS from Tailscale, or they depend on Pi-hole again. On each:
   `sudo tailscale set --accept-dns=false`. They then no longer know Tailscale's names, such as `raspi`, only addresses.
2. In [Tailscale's DNS settings](https://login.tailscale.com/admin/dns), add `100.109.203.88` as a custom nameserver and turn
   on **Override DNS servers**.

While the Dell is down, devices with Tailscale on can't look up names: turn Tailscale off on them, or undo the setting. In
Pi-hole, Tailscale devices will probably all appear as one address. Home devices appear as themselves.

## Watching it

Add these in Uptime Kuma on the Pi. Not tried.

| Monitor | Type | Settings | Tells you |
| --- | --- | --- | --- |
| Pi-hole DNS | DNS | Host `example.com`, record A, resolver `192.168.0.110`, port 53 | Lookups through Pi-hole fail |
| Pi-hole page | HTTP | `http://100.109.203.88:8080/admin/` | Pi-hole or Tailscale on the Dell is down |

## Updating

1. In the admin page, **Settings > Teleporter > Export**.
2. Change the version in `compose.yaml` to a newer [release](https://github.com/pi-hole/docker-pi-hole/releases), after
   reading its notes, and merge it.
3. Run the commands under Install again. It asks no new password.

To go back, restore the old version number and run them again. Docker itself is not updated automatically:
`sudo apt update && sudo apt upgrade` does it, and restarts Pi-hole.

A new admin password: `ssh -t krist@vault "sudo bash VaultServer/setup/pihole.sh --apply --new-password"`.

## Settings, lists and restoring them

Block lists, allowed names and what is set in the admin page are in the Docker volume `pihole_etc`. What `compose.yaml` sets
can't be changed in the page. **Teleporter's export is the copy to keep.** It holds the password's hash and local names, so
never commit it. To restore: install, then **Settings > Teleporter > Import**.

## Removing it

First undo the router, Tailscale and device settings. Then, on the Dell:

```bash
sudo docker compose -f ~/VaultServer/services/pihole/compose.yaml down --volumes     # --volumes deletes its settings
sudo rm -r /etc/vaultserver /etc/sysctl.d/60-pihole.conf
sudo sysctl -w net.ipv4.ip_nonlocal_bind=0
```

Docker stays, because other services will use it.

## What has been tried

GitHub runs both scripts for real on a throwaway Ubuntu 26.04 machine with made-up copies of the Dell's two addresses. On the
Dell, after k installed it, names resolved, a blocked name was blocked and the admin page answered on both addresses, asked from the
main PC. k applied the netplan file the same day, and the Dell still resolved names. Not tried anywhere: a real reboot and
the router.
