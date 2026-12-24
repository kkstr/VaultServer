# The Proxmox server under `vault`

Since 2026-12-24 the system called `vault` is virtual machine 100 on `pve`, k's Proxmox server. Changes to `pve` are k's to
approve.

| | |
| --- | --- |
| Machine | Dell PowerEdge T630, two Xeon E5-2640 v3 (32 threads), 54 GB memory seen, always on |
| Drives | Eight SAS drives behind a PERC H730, seen by Proxmox as one 1.1 TB drive. All reported healthy on 2026-12-24. Seven had run about 60,000 hours. The RAID level is not recorded |
| System | Proxmox VE 9.3.1 |
| Addresses | `192.168.0.10` at home, `pve` on Tailscale. Page: `https://pve:8006` |
| Log in | `ssh root@pve`, keys only |

## The virtual machine

8 threads of type `x86-64-v3`, 14 GB memory, UEFI with Secure Boot, a 245 GB disk on `local-lvm` that only takes the space it
uses. It starts with the T630.

Different from the OptiPlex:

- **Its network card has an address of its own**, so the OptiPlex can come back later without a clash. `192.168.0.110` is set in
  `/etc/netplan/00-installer-config.yaml`, not by the modem. The port is still called `enp0s31f6`, so the other files fit.
- **Its health report leaves out the CPU's temperature and the drive's health.** Nothing watches the T630's own drives yet.

## Pi-hole's container

Container 110, `pihole`, is on `pve2`, the OptiPlex, because k wants it there (2026-12-24). It is made and tested, on `192.168.0.13`, and nobody uses it yet. It takes over `192.168.0.110` at
[the switch](../services/pihole/README.md#the-switch), and `vault` then has `192.168.0.12`.

- `pct` commands for it only work on `pve2`. Its start order only counts among guests on the same node.
- **The two nodes have no third vote.** While one is off, the other starts no guests and saves no settings, also after a power cut.
  Guests that already run, keep running. So neither Pi-hole nor `vault` comes back by itself until both nodes are on.
- `pve` itself asked `192.168.0.110` for names on 2026-12-24, so it can't look up any while Pi-hole is off. Better is Quad9 (in the
  page: **pve > System > DNS**), as on `pve2`.

## How it was moved

Without a screen or USB stick. `setup/pack-for-move.sh` stopped the vault and Docker and packed all the files. They were unpacked on
a new disk with the same layout and the same disk identifiers, so nothing that starts the system had to change. The copy was
started on a network with no way out first, and then for real once the OptiPlex was off.

## Never run both

The OptiPlex's old system has the same home address, Tailscale identity and vault. **To go back:** shut virtual machine 100 down,
then turn the OptiPlex on. After Pi-hole's switch, also move the container off `192.168.0.110` first. Vault work done since 2026-12-24 17:45 is lost that way, and its server is the older `9db09de`.

## Still to do

1. The switch of Pi-hole to its container. Later, remove the old Pi-hole from `vault`.
1. **A backup of the virtual machine on another machine, and a restore that has been tried.** A Proxmox snapshot is on the same drives,
   so it isn't a backup.
2. Then, with k's OK, wipe the OptiPlex, install the same Proxmox version and join it to `pve`. Before it starts again, move the
   modem's reservation of `192.168.0.110` off its network card.
3. A third vote for the two nodes (proposed: QDevice on the Pi). Without it, neither node can start virtual machines while the other
   is off. k hasn't decided.
4. Delete the pack in `/root/move` on `pve` and in `/home/krist/move` on the OptiPlex. Both hold secrets.
