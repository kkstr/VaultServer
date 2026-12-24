# Pi-hole

Pi-hole answers name lookups and refuses the ones for ads and trackers. It runs in Docker on `vault` since 2026-12-23. **k asked
for it to move to a Linux container of its own on Proxmox, and for that container to be on the OptiPlex, `pve2` (2026-12-24).** The
container is ready and tested, and [the switch](#the-switch) has not been done. **Since that evening the modem hands out its own DNS
again**, so the house doesn't use Pi-hole for now, and nothing is blocked. The Pi only monitors Pi-hole. The settings here are Claude's proposal.

## Its own container

| | |
| --- | --- |
| What | Container 110, `pihole`, on `pve2`. `vault` is on the other node, `pve`. Debian 13, without rights on the node, 2 threads, 1 GB memory, 8 GB disk |
| Starts | With `pve2`. **After a power cut or restart, only once `pve` is on too:** the two nodes have no third vote, so neither starts anything while the other is off. A container that already runs, keeps running |
| Pi-hole | Core v6.7, web v6.6.2, FTL v6.9.1, the same as in the Docker image. Installed by Pi-hole's own installer, without Docker |
| Address | `192.168.0.13` until the switch, `192.168.0.110` after it, the address that the modem handed out before. The modem reserves it for the OptiPlex's network card. Leave that, because it keeps the address from being given to another device |
| Admin page | `http://192.168.0.110:8080/admin/`, the same as today, and `https://192.168.0.110/admin/`. The browser warns about the second one, because the certificate is Pi-hole's own |
| Password | The same one as today, in Dashlane |
| Carried over | The two block lists and their names, allowed and refused names, and the settings, as they were on 2026-12-24 at 17:45. Not the history of lookups |
| Asks | Quad9, for itself too, never its own Pi-hole |
| Answers | Only addresses on the home network (`LOCAL`) |
| Updates | Debian's security updates by themselves. Pi-hole: on `pve2`, `pct exec 110 -- /usr/local/bin/pihole -up`. Names stop for a moment |
| Way in | On `pve2`: `pct enter 110`. It has no SSH |

[proxmox/pihole-container.sh](../../proxmox/pihole-container.sh) makes it and checks it.

**What is lost:** Pi-hole is no longer on Tailscale. The Pi's dashboard fetched its numbers over Tailscale so that the password
was encrypted. It now uses `https` at the home address instead, and trusts only this certificate. Away from home, the admin
page needs a way through `vault`: `ssh -L 8080:192.168.0.110:8080 krist@vault`, then `http://localhost:8080/admin/`. Blocking
away from home, [through Tailscale](#through-tailscale), was never set up, and would need Tailscale in the container.

## The switch

`vault` leaves `192.168.0.110` for `192.168.0.12`, and the container takes it over. Each half works by itself in the background,
and only takes an address after asking the network whether anything has it, so that two machines never have it. In rehearsals on a
spare address, the container answered 5 to 6 seconds after the address was free. GitHub tries `vault`'s half on a made-up home.

| | Who, where | Command | Names in the house | Check | Way back |
| --- | --- | --- | --- | --- | --- |
| 1 | Claude or k, on `pve2` | `bash ~/VaultServer/proxmox/pihole-switch.sh --take` | Work | It says that it waits, for at most 30 minutes | `... pihole-switch.sh --cancel` |
| 2 | k, on `vault`, logged in with `ssh krist@vault` | `sudo bash ~/VaultServer/setup/pihole-moves-out.sh --apply` | Work, as long as the modem is on DHCP. Pi-hole itself is gone for some seconds | The last line is `finished: well` | By itself if the container doesn't answer within 45 seconds. Later: [below](#back-to-the-dell) |
| 3 | k, on the Pi, soon after | `sudo bash ~/VaultAssist/setup/gatus.sh --apply && sudo bash ~/VaultAssist/setup/dashboard.sh --apply` | Work | The dashboard is green | Copy VaultAssist's older version there and run the same |
| 4 | k, on the main PC | [Point the modem at Pi-hole again](#the-whole-house-through-the-modem) | Work | An ad name gives `0.0.0.0` | The modem back to **DHCP** |

Both nodes have to be on. Before step 1, the new files have to be on all three machines, in the `VaultServer` and `VaultAssist` folders.

- **Until step 3** the Pi looks for the Dell at its old address, and sends an email that it is down after about 3 minutes.
- If the dashboard then says that Pi-hole refuses its password, make a new app password in the admin page and run
  `sudo bash ~/VaultAssist/setup/dashboard.sh --apply --new-keys` on the Pi.
- What k changed in the admin page after 2026-12-24 17:45 has to be done again in the new one.
- On the main PC, the `vault-agent` entry in `.ssh\config` needs `192.168.0.12`. `ssh krist@vault` stays the same.
- The Pi reports the container as a new device. On the Pi, `sudo home-watch` shows and accepts it.
- `192.168.0.12` and `192.168.0.13` answered nobody on 2026-12-24, but the modem's range for other devices is not known. A
  reservation of `192.168.0.12` on the modem would make sure of it.

### Back to the Dell

Pi-hole on `vault` is stopped, not removed, so this works as long as it is there:

1. On `vault`: `sudo bash ~/VaultServer/setup/pihole-moves-out.sh --back`. It starts Pi-hole and waits.
2. On `pve2`: `bash ~/VaultServer/proxmox/pihole-switch.sh --back`. If the modem hands out Pi-hole, names are gone for some seconds.

If the container is broken, shut it down for good first, on `pve2`: `pct set 110 --onboot 0; pct shutdown 110`. Then, on `vault`:
`sudo bash ~/VaultServer/setup/pihole-moves-out.sh --back --container-off`.

> **Going back to a snapshot or backup of `vault` from before the switch brings `192.168.0.110` back with it,** and then two
> machines have it. Move the container away first, with step 2.

### Build it again

On `pve2`, with nothing else on `192.168.0.13`:

```bash
bash ~/VaultServer/proxmox/pihole-container.sh --apply
pct exec 110 -- /usr/local/bin/pihole setpassword
bash ~/VaultServer/proxmox/pihole-switch.sh --take
```

It starts with the same two block lists. A Teleporter export (**Settings > Teleporter > Import**) brings the rest back. The last
command only takes the address if `vault` answers on `192.168.0.12`. Then print the new certificate, put it in VaultAssist as
`dashboard/pihole.crt`, and run `dashboard.sh --apply` on the Pi, with `--new-keys` if the app password is new:

```bash
pct exec 110 -- openssl x509 -in /etc/pihole/tls.pem
```

## Today, in Docker on the Dell

Everything from here on is about the Pi-hole on the Dell, which is there until the switch. After it, only the parts about the modem
still count.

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

> **While the modem hands out Pi-hole, and until the switch, the names in the house depend on the Dell.** While it restarts, is off or has failed, devices that only know Pi-hole
> can't look up any name, so to the people in the house the internet is down. To get names back without the Dell, open
> `http://192.168.0.1`, which works without DNS, and go to **Settings > DNS IPv4 > DHCP > Apply**.

### Install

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

**Off since the evening of 2026-12-24:** k set the modem back to DHCP while the OptiPlex was rebuilt. This is how it was on, and how
to set it again after the switch.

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
