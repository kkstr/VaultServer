# The whole ecosystem

<!-- Master copy: VaultServer/docs/ecosystem.md. The CLAUDE.md in the folder above the repositories is a copy of it. -->

k is an automotive mechanical design engineer building a personal, SOLIDWORKS PDM-style vault and the home systems around
it. PDM and CAD terms need no explaining, but software choices do.

Read this file again from disk if your session is older than its last change.

**Everything runs inside a Proxmox cluster,** apart from the Pi and the main PC (k, 2026-12-24). "The Dell" in this file means `vault`, a virtual
machine in it. ServerDocumentation has the cluster, its addresses, and how to rebuild it. Keep it up to date with every change to a system.

Three machines and a cluster, seven repositories, one system. This file says how they fit together. Each repository's own `CLAUDE.md` says
what to build in it.

**To change this file,** edit the master, `docs/ecosystem.md` in VaultServer. Then copy it over the `CLAUDE.md` in the
folder that holds the repositories. That folder isn't a repository, so a change made only there gets lost.

Last brought up to date 2026-12-27. **(proposed)** marks Claude's suggestions that k hasn't confirmed. Never present those as
k's decisions.

## Folders

```text
parent folder on the main PC
├─ CLAUDE.md        this file
├─ PDMLite/         the product: Rust server, command line, Windows helper, SOLIDWORKS add-in, installer, spec
├─ VaultServer/     the Dell: how it is set up, what runs on it, backups, how to rebuild it
├─ VaultAssist/     the Pi: monitoring, alerts, how to rebuild it
├─ StorageServer/   the shared drive for photos and files, container 112
├─ Automation/      n8n, container 113
├─ GameServers/     Minecraft, container 114
└─ ServerDocumentation/  the Proxmox cluster, the small guests in it, and rebuilding everything in order
```

- **What goes where:** if someone else installing PDMLite would need it, it belongs in PDMLite. If it is only about k's Dell or
  Pi, it belongs in VaultServer or VaultAssist. The Rust server code stays in PDMLite, because the server and add-in change
  together (proposed).
- **One program per guest in Proxmox** (k, 2026-12-24). A simple one, such as Pi-hole, gets a folder in ServerDocumentation and no repository.
  The shared drive has one, because k made it (2026-12-25). So has n8n (k, 2026-12-26), and so have the game servers, which share
  one container (k, 2026-12-27).
- `FastLib`, in the same parent folder, is k's generator of standard parts, a project of its own. Since 2026-12-24 it saves its parts into
  PDMLite (k), through the programs that PDMLite's installer puts on the PC. PDMLite must keep `PdmLite.Menu.exe --quiet check-in` and
  the answers of `pdm-helper` working for it.
- The CAD worker and local AI on the main PC have no repository yet. Ask k before choosing one.

## Machines

| | Main PC | Dell | Pi |
| --- | --- | --- | --- |
| Name | not recorded | `vault` | `raspi` |
| Role | Workshop: CAD, building the add-in, heavy local AI | Brain: vault and agents | Watchdog and backup way in |
| Hardware | Ryzen 7 7800X3D, RTX 5080 | Virtual machine 100 on k's Proxmox server `pve`, a Dell PowerEdge T630, since 2026-12-24. The OptiPlex 5000 it was before is the second node, `pve2` | Raspberry Pi 4 Model B Rev 1.4, 4 GB |
| System | Windows, WSL2, SOLIDWORKS 2026 student version | Ubuntu Server 26.04.1 | Debian 13 (trixie) |
| Power | Sleeps when not needed | Always on | Always on |
| Reach it | k sits at it | `ssh krist@vault`. Proxmox itself: `ssh root@pve` and `https://pve:8006`, and the same for `pve2`, only with k's OK for changes | `ssh krist@raspi` |
| Works today | Claude Code. The add-in is installed, from PDMLite commit `cd09c76`. The server runs `2277002`. Nothing in the server changed between the two. WSL has Rust and PDMLite's source, for building and testing | SSH, Tailscale, Docker, PDMLite, used from SOLIDWORKS and File Explorer, Claude Code installed | SSH, Tailscale, Gatus with email alerts, home-watch for new devices, a dashboard at `http://raspi`, Uptime Kuma, Claude Code installed |
| Not there yet | CAD worker, local AI jobs | Backups; agents | A real alarm tried on purpose, passing Tailscale traffic on to the home network |

**n8n** has a container of its own on `pve`, number 113, not the Dell (k, 2026-12-26). [Automation](https://github.com/kkstr/Automation) has how it is made. k connected
it to Tailscale the same day. There is no copy of its data.

**Game servers** have container 114, `games`, on `pve`, moved there from `pve2` for more room (k, 2026-12-27). Minecraft only runs while somebody plays. [GameServers](https://github.com/kkstr/GameServers) has how
it is made. k hasn't connected it to Tailscale yet. There is no copy of the world as it is on the server.

## How they work together

```mermaid
flowchart TB
    K["k: approves deletes, sends, orders and code pushes"]
    subgraph PC["Main PC: workshop"]
        SW["SOLIDWORKS + PDMLite add-in"] <--> HELP["pdm-helper and pdm-explorer"]
        WORK["Later: CAD worker, SOLIDWORKS MCP, Ollama"]
    end
    subgraph DELL["Dell 'vault': brain"]
        API["PDMLite server, port 7300"] --> DATA[("SQLite and file store")]
        AUTO["Later: Claude Code, job queue"] --> MCP["Later: MCP servers in Docker"]
        MCP -->|"read-only key"| API
    end
    HOLE["Pi-hole, container 110 on pve2"]
    N8N["n8n, container 113 on pve"]
    subgraph PI["Pi 'raspi': watchdog"]
        GATUS["Gatus, port 3002"]
        KUMA["Uptime Kuma, port 3001"]
        DASH["Dashboard, port 80"]
    end
    BAK[("Later: 2 TB USB, plus an encrypted cloud copy")]
    HELP <-->|"check-in, check-out, download"| API
    AUTO -.->|"wakes the PC, queues jobs"| WORK
    DATA -->|"nightly"| BAK
    GATUS -->|"is it up?"| API
    GATUS -->|"does it block?"| HOLE
    GATUS -->|"email alerts"| K
    KUMA -->|"email alerts"| K
    K --> SW
    K --> AUTO
    K -->|HTTPS| N8N
    N8N -->|"read-only key"| API
    N8N -->|"questions for Claude Code, over SSH"| AUTO
```

| From | To | How | Access |
| --- | --- | --- | --- |
| Every device at home | Pi-hole, `192.168.0.13`, port 53 | DNS over IPv4, handed out by the modem (since 2026-12-24). LAN IPv6 is off on the modem | None needed |
| Devices at home | `nas`, `192.168.0.15`, port 445 | Samba, for photos and files, never CAD (k, 2026-12-25). Container 112 on `pve` | A password per person |
| Players at home, and over Tailscale once k connects it | Minecraft, `192.168.0.17`, port 25565. Container 114 on `pve` | Minecraft's own connection, through lazymc, which wakes it | A Minecraft account. No whitelist yet |
| k's own machines | n8n, container 113 on `pve`, port 443 | HTTPS over Tailscale. Nothing answers at its home address | n8n's owner account |
| n8n | Internet and home network | The HTTP step in a workflow. Code steps reach neither | None needed |
| n8n | Vault API, port 7300 | A forwarder in its container that goes only there, over Tailscale (k, 2026-12-26). It has no other way out over Tailscale | A read-only key of its own, which k makes. Never the files or database |
| n8n | Claude Code on the Dell, port 22 at home | SSH as `agent`, for questions only, with k's Claude subscription (k, 2026-12-26) | A key that can only ask. Claude has no tools there |
| Add-in, helper, Explorer folder | Dell, port 7300 | HTTP over Tailscale, which encrypts it | k signs in with a username and password once, and each computer keeps a key of its own |
| Browser | Dell, port 7300 | Same | Same sign-in. The page only views |
| Agents on the Dell | Vault API | Through MCP servers | Own read-only key (proposed). Never the files or database directly |
| Pi | Dell, ports 22 and 7300 | Gatus checks | None needed. `/health` and `/health/jobs` work without a key |
| Pi | `pve` and `pve2`, ports 22 and 8006 | Gatus checks | None needed |
| `pve` and `pve2` | Pi, port 5403 at home | The Pi's third vote for the cluster (since 2026-12-24) | A certificate signed on the Pi. Only the two nodes get through |
| `pve` and `pve2` | Pi, port 3002 | Each reports its own health every 5 minutes | The same token as the Dell |
| Pi | Pi-hole, ports 53, 443 and 8080 | Gatus checks, and the dashboard's numbers | None for the checks. Pi-hole's app password for the numbers |
| Dell | Pi, port 3002 over Tailscale | Reports its own health every 5 minutes | A token that can only report |
| Main PC | Dell, Pi, `pve` and `pve2` | SSH, as `krist` on the first two and `root` on the others | SSH passwords are off. Tailscale SSH is on for all four: by name, the login goes through it without k's key. At home addresses, k's key is used |
| Dell | Main PC | Wake-on-LAN, then the PC's worker collects its jobs from the queue (proposed) | No SSH login from the Dell to the main PC (proposed) |

**If one stops**

- **Pi:** the vault keeps working, but nobody is told when something breaks. The cluster has 2 of 3 votes, which is enough.
- **Dell:** files that are checked out stay editable and are checked in later. The Pi sends emails about the Dell and the
  vault. Names in the house don't depend on it.
- **`pve`:** the Dell stops with it, and so do n8n, Minecraft and the photos and files on `nas`. **For now the Pi does too** (2026-12-25), because it is plugged
  into the T630. Then no email comes, and `pve2` has no majority. k will move it to a socket of its own later.
- **Either node:** the other keeps working, because the Pi gives the cluster a third vote (since 2026-12-24). If the Pi is off too, the node that is left can't start or change
  guests: see [its notes](https://github.com/kkstr/VaultAssist/blob/main/qdevice/README.md).
- **Pi-hole's container, or `pve2`:** names stop working for devices that only know Pi-hole, until the modem is set back to DHCP (see
  [its notes](https://github.com/kkstr/ServerDocumentation/blob/main/guests/pihole/README.md)). The Dell and the Pi ask Quad9 themselves, so the email still goes.
- **The game servers' container:** no Minecraft. Nothing else depends on it. `pve`'s health report says when the container isn't running.
- **n8n's container:** workflows don't run. Nothing else depends on it. `pve`'s health report says when it isn't running. The Pi doesn't check n8n
  itself yet.
- **Main PC:** the vault, n8n and agents carry on. CAD jobs wait.
- **Home internet or power:** the Pi can't send its email either, so silence doesn't prove that all is well.

## The whiteboard

[The whiteboard](https://claude.ai/artifact/LzjaE1Y1kanDd2Ms8CayGj) is k's single version of the architecture. If a design
change affects it, update it, `PDMLite/docs/architecture.md` and this file together. If you can't open it, say so and tell k
what to change on it. Keep the five-stage workflow as it is, because k turned down extra stages.

It also shows things that are charted in PDMLite and not repeated here. `PDMLite/docs/architecture.md` has the five build
stages (all have a first version), check-in, and the server hardware, bought and planned. `PDMLite/docs/spec.md` has the
file states.

**Whole home setup.** The Dell runs things and the RTX 5080 PC does the heavy work:

1. k or a schedule starts a job in n8n, in its container on `pve`, and Claude Code on the Dell plans it. n8n asks it over SSH (k, 2026-12-26).
2. If it needs SOLIDWORKS or local AI, the Dell wakes the main PC. The PC must be asleep or hibernating, not shut down.
3. CAD jobs run one at a time on copies, with k signed in to Windows. Ollama does simple bulk work. GPU jobs pause for gaming.
4. Scripts check the result, such as mass, holes, bends and properties. k approves any release, delete or send.

## Build order across the machines (proposed)

PDMLite's own stages come first. This is the order for joining the machines up.

| Step | Where | Done when |
| --- | --- | --- |
| 1. Check all three machines, read-only, and correct the notes | VaultServer, VaultAssist | Each repository describes what is really there |
| 2. Install PDMLite on the Dell with a throwaway vault | VaultServer | It answers from the main PC, also after the Dell restarts. Done 2026-12-24 |
| 3. Have the Pi watch the vault, not just the Dell | VaultAssist | Stopping the server on purpose sends an email. Watching since 2026-12-24, that test not done |
| 4. Connect the add-in to the Dell | VaultServer, PDMLite | A test part is checked out and in from SOLIDWORKS against the Dell. Done 2026-12-24 |
| 5. Connect the USB backup and the cloud copy, when k says so | VaultServer | A restore from each has been tried |
| 6. Add n8n and agents with a read-only key | Automation, VaultServer | An agent can read the vault and is refused when it tries to change it. n8n reads the vault with a key of its own since 2026-12-26, and Claude answers its questions. No agents with a key yet |
| 7. Wake the main PC and run CAD and local AI jobs | Not decided | One queued job runs on a copy and waits for k's approval |

k decided that backups can wait. Until step 5 the vault is the only copy, so k keeps separate copies of CAD files that matter.

## Rules for every machine

- **Ask k first** before deleting, sending, ordering, pushing code, or changing a machine that holds real data or that the
  house depends on (`vault`, and Pi-hole's container for name lookups).
- **Admin commands:** never ask for, store or type the `sudo` password, and don't set up passwordless `sudo`. Write a script, and k
  reads and runs it (proposed).
- **Merging:** on 2026-12-23 k let the Claude session then at work push, review and merge in the three repositories. That was for that
  session. A new one asks k first whether it may. Subagents open pull requests and never merge (proposed).
- **The modem and `sudo`:** changes to the modem, and anything that needs `sudo`, are k's to approve or run.
- **The Pi monitors, and is the backup way into the home network** (k, 2026-12-24). No Pi-hole, agents or tests on it. The one exception is the cluster's third vote (k, 2026-12-24).
- **Unattended agents** run on the Dell as the user `agent`, without `sudo` or Tailscale, and never as `krist`.
- **Secrets** never go into Git, prompts or logs: passwords, vault keys, private SSH keys, the Gmail app password, Kuma push
  addresses, the restic password and licence keys. k keeps them in Dashlane. A repository only lists their names.
- **CAD files and vault data** never go into Git. Test on new parts or throwaway copies, because the student version watermarks
  every file it saves, permanently.
- **Only k's own files.** Nobody else's files, names or vault details anywhere here without written approval.
- **Student licence:** personal learning only. Paid work needs another SOLIDWORKS licence.
- **Network:** no ports opened on the router. Away from home, use Tailscale.
- **Released files** are always read-only to agents.
- **Anything that opens or edits a SOLIDWORKS file** runs on the main PC. The Dell treats those files as opaque.
- **Don't run `PDMLite/deploy/test.sh` on any of these machines.** It wipes the vault.

## Working across the repositories

- One Claude Code on the main PC, reaching the Dell and Pi over SSH, builds all of this (proposed). Later the Dell gets its own.
- Start it in the repository you are changing. This file loads with it, because Claude Code reads the folders above too. A clone
  on another machine doesn't get this file, so read `docs/ecosystem.md` in VaultServer there.
- **Rebuilding a machine takes three things:** its repository for the setup, the backup for the data, and Dashlane for the secrets.
- **Upgrading PDMLite:** merge in PDMLite, upgrade the server on the Dell, then build and install the add-in from the same commit.
  Record the commit in VaultServer (proposed).
- After changing a machine, update its repository in the same sitting, or the rebuild guide is wrong.
- When k decides something about the product, record it in `PDMLite/docs/decisions.md`. For the Dell or Pi, record it in that
  repository's `CLAUDE.md`.
