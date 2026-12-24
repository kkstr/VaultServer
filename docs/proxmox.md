# The Proxmox server under `vault`

Since 2026-12-24 the system called `vault` is virtual machine 100 on `pve`, k's Proxmox server. Changes to `pve` are k's to
approve.

| | |
| --- | --- |
| Machine | Dell PowerEdge T630, two Xeon E5-2640 v3 (32 threads), 54 GB memory seen, always on |
| Drives | Nine SAS drives behind a PERC H730, seen by Proxmox as one 1.1 TB drive. All reported healthy on 2026-12-24. Most had run about 60,000 hours. RAID 10 (k, 2026-12-24). Eight are 300 GB and one is 600 GB, which may be a spare |
| System | Proxmox VE 9.3.1 |
| Addresses | `192.168.0.10` at home, `pve` on Tailscale. Page: `https://pve:8006` |
| Log in | `ssh root@pve`, keys only |

## The virtual machine

8 threads of type `x86-64-v3`, 14 GB memory, UEFI with Secure Boot, a 245 GB disk on `local-lvm` that only takes the space it
uses. It starts with the T630.

Different from the OptiPlex:

- **Its network card has an address of its own**, `BC:24:11:33:29:AB`. A rebuilt one needs the same, or the modem's reservation no longer fits. `192.168.0.110` is set in
  `/etc/netplan/00-installer-config.yaml`, not by the modem. The port is still called `enp0s31f6`, so the other files fit.
- **Its health report leaves out the CPU's temperature and the drive's health.** `pve` reports its own drives.

## Pi-hole

Not in this virtual machine since 2026-12-24, but in container 110 on the second node: see [its notes](https://github.com/kkstr/ServerDocumentation/blob/main/guests/pihole/README.md).

## How it was moved

Without a screen or USB stick. [A script](https://github.com/kkstr/ServerDocumentation/blob/main/scripts/README.md#machine-to-vm) stopped the vault and Docker and packed all the files. They were unpacked on
a new disk with the same layout and the same disk identifiers, so nothing that starts the system had to change. The copy was
started on a network with no way out first, and then for real once the OptiPlex was off.

## There is no way back to the OptiPlex

It was wiped on 2026-12-24 and is now `pve2`. The snapshot `before-vault-upgrade` of virtual machine 100 is from before PDMLite was
upgraded that day. Going back to it loses all vault work since, and it is on the same drives, so it isn't a backup.

**Never run two copies of `vault`:** they share a home address and a Tailscale identity.

## Still to do

1. **A backup of the virtual machine on another machine, and a restore that has been tried.** Not yet: k decided on 2026-12-24 that it isn't critical, because of the RAID.
2. A third vote for the two nodes (proposed: QDevice on the Pi). k hasn't decided.
3. Once a backup works, and with k's OK, delete the pack in `/root/move` on `pve`. It holds every secret of `vault`.
