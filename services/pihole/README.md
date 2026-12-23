# Pi-hole on the Dell

Pi-hole answers name lookups and refuses the ones for ads and trackers. **Installed on 2026-12-23.** k decided
that it runs on the Dell and that the Pi only monitors it. The settings here are Claude's proposal.

| | |
| --- | --- |
| Image | `pihole/pihole:2026.12.0`, pinned by checksum in [compose.yaml](compose.yaml) |
| DNS | Port 53, on `192.168.0.110` and `100.109.203.88` only |
| Admin page | `http://192.168.0.110:8080/admin/` at home, `http://100.109.203.88:8080/admin/` over Tailscale. Plain HTTP |
| Password | Dashlane. On the Dell in `/etc/vaultserver/pihole-password`, readable by root only |
| Asks | Quad9. To change it, edit `FTLCONF_dns_upstreams` in `compose.yaml` |
| History | Who looked up what, for 30 days |
| Limits | One processor thread and 512 MB, so that it can't starve the vault |
| Who uses it | The whole house, since 2026-12-24. The modem's IPv6 for the home network is off: see below |

> **The names in the house depend on the Dell.** While it restarts, is off or has failed, devices that only know Pi-hole
> can't look up any name, so to the people in the house the internet is down. To get names back without the Dell, open
> `http://192.168.0.1`, which works without DNS, and go to **Settings > DNS IPv4 > DHCP > Apply**.

## Install

Copy the files, in PowerShell on the main PC:

```powershell
cd C:\Users\krist\Documents\VSC\VaultServer
git pull
ssh krist@vault "mkdir -p VaultServer"
scp -r setup services krist@vault:VaultServer/
```

Then log in to the Dell (`ssh krist@vault`) and run:

```bash
sudo bash ~/VaultServer/setup/pihole.sh --apply
```

**Running it on a working Dell can stop names in the house for a moment:** it recreates Pi-hole if `compose.yaml` changed,
and installs Docker's packages, which restarts Docker, if Docker is missing or stopped.

It asks for the `sudo` password, then for a new admin password. Type one and save it in Dashlane, or press Enter to have one
made, which is shown once. **Keep a second session to the Dell open**, because installing Docker adds firewall rules.

The script installs Docker first if it is missing ([docker.sh](../../setup/docker.sh), from Docker's own repository), then
starts Pi-hole and checks it. It can be run again at any time. Without `--apply` it only checks:

```bash
sudo bash ~/VaultServer/setup/pihole.sh
```

Installing changes no device's DNS, not even the Dell's. That is set on the modem and the devices.

What it changes on the Dell besides the container:

- Docker Engine and Compose. Nobody joins the `docker` group, because that equals root. Docker turns on packet forwarding
  and adds its own firewall rules.
- `/etc/sysctl.d/60-pihole.conf` sets `net.ipv4.ip_nonlocal_bind=1`. At boot, Docker may start before the Dell has its
  addresses. Without this, Pi-hole would then fail to start and **stay down**. It lets any program on the Dell open a port on
  an address that isn't there yet.

## Check it

Ask it directly. This changes nothing:

```powershell
Resolve-DnsName example.com -Server 192.168.0.110             # an ordinary address
Resolve-DnsName ad.doubleclick.net -Server 192.168.0.110      # 0.0.0.0, so it is blocked
```

The admin page's query log shows which devices' lookups arrive.

## The whole house, through the modem

k approved it, and it was set on 2026-12-24. The modem hands out `192.168.0.110` as the DNS server over IPv4. Devices
switch when they renew their lease, up to a day, or when they reconnect. Checked: a renewed lease on the main PC got it.

The modem is a Telstra Smart Modem 4 (Sagemcom, profile `telstra_f5988`). The Dell (`192.168.0.110`) and the Pi
(`192.168.0.221`) have reserved addresses on it.

**Its page can't do this by itself.** **Settings > DNS IPv4** ("LAN DNS IPv4") only offers a list of public providers, and
its two address boxes are read-only. It was set by choosing STATIC and Quad9, then changing `servers` in the page's own
request to `/api/v1/dns/ipv4` from Quad9's addresses to `192.168.0.110`. The modem accepted it (204), still shows it after
a reload, and labels it Quad9. **A modem update or reset may undo it**, and the label does not show whether it has. A
device that got a new lease should name `192.168.0.110` as its DNS server (`ipconfig /all` on Windows).

**To undo:** at `http://192.168.0.1`, **Settings > DNS IPv4 > DHCP > Apply**. That is how it was before, handing out
`192.168.0.1`.

**IPv6 is off on the modem's home network**, as k asked (2026-12-24). With it on, the modem also handed out itself as an
IPv6 DNS server ("LAN DNS IPv6", also only a list), and lookups sent there skipped Pi-hole. It was changed in the modem's
own page: **Settings > LAN > LAN / DHCP IPv6 > LAN IPv6 Address Settings > Enable: Off > Apply**, and was still off after a
reload. To undo, set it to **On** and press **Apply**, which opens that gap again.

Checked on the main PC afterwards: three ad names were blocked in three rounds through the normal lookup, the modem's old
IPv6 DNS server no longer answered, and ordinary sites loaded. The Dell, the Pi, Tailscale, Uptime Kuma and Pi-hole over
Tailscale still worked. Devices lose their old IPv6 addresses and DNS server when they reconnect or as those expire, and so
does the Dell: it then has no public IPv6 address from the modem.

**What Pi-hole can't do:** it can't block YouTube's ads, and a device with its own encrypted DNS, a VPN or iCloud Private
Relay skips it.

The Dell and the Pi don't use Pi-hole. Both ask Quad9 themselves, checked, the Pi also after a restart. So the Pi can still
send its email when the Dell is dead. The Dell's setting is [dell-own-dns.yaml](../../setup/dell-own-dns.yaml). It has to be
in place before the modem points at Pi-hole. After a rebuild, on the Dell:

```bash
sudo install -m 600 ~/VaultServer/setup/dell-own-dns.yaml /etc/netplan/90-own-dns.yaml && sudo netplan try
```

Press Enter to keep it. Without that, it goes back by itself. `resolvectl status` should then show Quad9 for `enp0s31f6`.

## Through Tailscale

Not done. This gives blocking to your own devices, also away from home.

1. The Dell and the Pi must not take their DNS from Tailscale, or they depend on Pi-hole again. On each:
   `sudo tailscale set --accept-dns=false`. They then no longer know Tailscale's names, such as `raspi`, only addresses.
2. In [Tailscale's DNS settings](https://login.tailscale.com/admin/dns), add `100.109.203.88` as a custom nameserver and turn
   on **Override DNS servers**.

While the Dell is down, devices with Tailscale on can't look up names: turn Tailscale off on them, or undo the setting. In
Pi-hole, Tailscale devices will probably all appear as one address. Home devices appear as themselves.

## Watching it

The Pi only watches. The monitors, for Pi-hole too, are listed in
[VaultAssist's CLAUDE.md](https://github.com/kkstr/VaultAssist/blob/main/CLAUDE.md).

## Updating

1. In the admin page, **Settings > Teleporter > Export**.
2. In `compose.yaml`, change both the version and the checksum to a newer
   [release](https://github.com/pi-hole/docker-pi-hole/releases), after reading its notes, and merge it. The checksum is the
   "Index digest" on [Docker Hub](https://hub.docker.com/r/pihole/pihole/tags) for that version.
3. Run the commands under Install again. It asks no new password.

**If the new one doesn't answer, the script puts the image that was working back by itself**, and says so. Then set
`compose.yaml` back before the next run. It waits up to two minutes first, and names are down meanwhile. It only brings back
the image: a fault in `compose.yaml` itself, or settings that a newer version has changed, stay. The export is for those.

To put the previous image back by hand, on the Dell (`ssh krist@vault`):

<!-- previous image: test-pihole.sh runs this block -->
```bash
sudo env PIHOLE_IMAGE=vaultserver/pihole:previous docker compose -f ~/VaultServer/services/pihole/compose.yaml up -d --force-recreate --pull never
```

Docker itself is not updated automatically: `sudo apt update && sudo apt upgrade` does it, and restarts Pi-hole.

Updating, a new password and restarting the Dell all stop names in the house while Pi-hole is down.

A new admin password, on the Dell: `sudo bash ~/VaultServer/setup/pihole.sh --apply --new-password`.

## Settings, lists and restoring them

Block lists, allowed names and what is set in the admin page are in the Docker volume `pihole_etc`. What `compose.yaml` sets
can't be changed in the page. **Teleporter's export is the copy to keep.** It holds the password's hash and local names, so
never commit it. To restore: install, then **Settings > Teleporter > Import**.

## Removing it

**First set the modem back to DHCP** (above) and undo any Tailscale and device settings, or the house is left without
names. Then, on the Dell:

```bash
sudo docker compose -f ~/VaultServer/services/pihole/compose.yaml down --volumes     # --volumes deletes its settings
sudo rm -r /etc/vaultserver /etc/sysctl.d/60-pihole.conf
sudo sysctl -w net.ipv4.ip_nonlocal_bind=0
```

Docker stays, because other services will use it.

## What has been tried

GitHub runs both scripts for real on a throwaway Ubuntu 26.04 machine with made-up copies of the Dell's two addresses. On the
Dell, after k installed it, names resolved, a blocked name was blocked and the admin page answered on both addresses, asked from the
main PC. k applied the netplan file the same day, and the Dell still resolved names. The modem setting was checked as
described above. k restarted the Dell on 2026-12-24: within a minute, with nothing done by hand, Pi-hole answered and
blocked on both addresses and the admin page was up, seen from the main PC.
