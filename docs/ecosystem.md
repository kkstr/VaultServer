# The whole ecosystem

<!-- Master copy: VaultServer/docs/ecosystem.md. The CLAUDE.md in the folder above the repositories is a copy of it. -->

k is an automotive mechanical design engineer building a personal, SOLIDWORKS PDM-style vault and the home systems around
it. PDM and CAD terms need no explaining, but software choices do.

Three machines, three repositories, one system. This file says how they fit together. Each repository's own `CLAUDE.md` says
what to build in it.

**To change this file,** edit the master, `docs/ecosystem.md` in VaultServer. Then copy it over the `CLAUDE.md` in the
folder that holds the repositories. That folder isn't a repository, so a change made only there gets lost.

Written 2026-12-23 from the project's notes and chat. The same day, the Dell was recorded read-only from the machine, and SSH
from the main PC to the Dell and the Pi was confirmed working. **(proposed)** marks Claude's suggestions that k hasn't
confirmed. Never present those as k's decisions.

## Folders

```text
parent folder on the main PC
├─ CLAUDE.md        this file
├─ PDMLite/         the product: Rust server, command line, Windows helper, SOLIDWORKS add-in, installer, spec
├─ VaultServer/     the Dell: how it is set up, what runs on it, backups, how to rebuild it
└─ VaultAssist/     the Pi: monitoring, alerts, how to rebuild it
```

- **What goes where:** if someone else installing PDMLite would need it, it belongs in PDMLite. If it is only about k's Dell or
  Pi, it belongs in VaultServer or VaultAssist. The Rust server code stays in PDMLite, because the server and add-in change
  together (proposed).
- `FastLib`, in the same parent folder, is not known to be part of this. Leave it alone.
- The CAD worker and local AI on the main PC have no repository yet. Ask k before choosing one.

## Machines

| | Main PC | Dell | Pi |
| --- | --- | --- | --- |
| Name | not recorded | `vault` | `raspi` |
| Role | Workshop: CAD, building the add-in, heavy local AI | Brain: vault, automation and agents, and Pi-hole | Watchdog and backup way in |
| Hardware | Ryzen 7 7800X3D, RTX 5080 | OptiPlex 5000 SFF, 16 GB, 256 GB drive | Raspberry Pi 4 Model B Rev 1.4, 4 GB |
| System | Windows, WSL2, SOLIDWORKS 2026 student version | Ubuntu Server 26.04.1 | Debian 13 (trixie) |
| Power | Sleeps when not needed | Always on | Always on |
| Reach it | k sits at it | `ssh krist@vault` | `ssh krist@raspi` |
| Works today | PDMLite server in WSL, add-in installed, Claude Code | SSH, Tailscale, Docker, Pi-hole for the whole house (IPv4 only), Claude Code installed | SSH, Tailscale, Uptime Kuma, email alerts, Claude Code installed |
| Not there yet | CAD worker, local AI jobs | PDMLite (an install script is written, not run); backups; n8n; agents | A check on the vault itself |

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
        HOLE["Pi-hole, ad blocking for name lookups"]
        AUTO["Later: n8n, Claude Code, job queue"] --> MCP["Later: MCP servers in Docker"]
        MCP -->|"read-only key"| API
    end
    subgraph PI["Pi 'raspi': watchdog"]
        KUMA["Uptime Kuma, port 3001"]
    end
    BAK[("Later: 2 TB USB, plus an encrypted cloud copy")]
    HELP <-->|"check-in, check-out, download"| API
    AUTO -.->|"wakes the PC, queues jobs"| WORK
    DATA -->|"nightly"| BAK
    KUMA -->|"is it up?"| API
    KUMA -->|"email alerts"| K
    K --> SW
    K --> AUTO
```

| From | To | How | Access |
| --- | --- | --- | --- |
| Every device at home | Dell, port 53 | DNS, handed out by the modem over IPv4 (since 2026-12-24). IPv6 lookups still go to the modem | None needed |
| Add-in, helper, Explorer folder | Dell, port 7300 | HTTP over Tailscale, which encrypts it | One read-write key per computer |
| Browser | Dell, port 7300 | Same | Read-only key. The page only views |
| Agents on the Dell | Vault API | Through MCP servers | Own read-only key (proposed). Never the files or database directly |
| Pi | Dell, ports 22 and 7300 | Uptime Kuma checks | None needed. `/health` works without a key |
| Pi | Dell, ports 53 and 8080 | Uptime Kuma checks of Pi-hole (proposed) | None needed |
| Main PC | Dell and Pi | SSH | SSH passwords are off. Tailscale SSH is on for both: by name, the login goes through it without k's key. At home addresses, k's key is used |
| Dell | Main PC | Wake-on-LAN, then the PC's worker collects its jobs from the queue (proposed) | No SSH login from the Dell to the main PC (proposed) |

**If one stops**

- **Pi:** the vault keeps working, but nobody is told when something breaks.
- **Dell:** files that are checked out stay editable and are checked in later. The Pi sends an email. **Names in the
  house stop working** for devices that only know Pi-hole, until the modem is set back to DHCP (see
  `services/pihole/README.md` in VaultServer). The Dell and the Pi ask Quad9 themselves, so the email still goes.
- **Main PC:** the vault and agents carry on. CAD jobs wait.
- **Home internet or power:** the Pi can't send its email either, so silence doesn't prove that all is well.

## The whiteboard

[The whiteboard](https://claude.ai/artifact/LzjaE1Y1kanDd2Ms8CayGj) is k's single version of the architecture. If a design
change affects it, update it, `PDMLite/docs/architecture.md` and this file together. If you can't open it, say so and tell k
what to change on it. Keep the five-stage workflow as it is, because k turned down extra stages. This is what it shows:

**1. PDMLite's five build stages.** All have a first version.

```mermaid
flowchart LR
    S1["1. SOLIDWORKS trial"] --> S2["2. Vault core"] --> S3["3. Workflow, revisions, cards"] --> S4["4. Web page"] --> S5["5. SOLIDWORKS add-in"]
```

**2. File workflow.** Only a full release moves the revision on. The first is revision 0. Released files can't be checked out.

```mermaid
stateDiagram-v2
    state "In Work" as InWork
    state "Minor Edit" as MinorEdit
    InWork --> Released: release, revision set
    Released --> InWork: start a new revision
    Released --> MinorEdit: small fix needed
    MinorEdit --> Released: done, same revision
    Released --> Obsolete: retire
    Obsolete --> Released: reinstate
```

**3. Check-in.** Read properties and references, warn about missing ones, upload, compare the checksum, and only then record the
version and let go of the lock. A power cut or bad upload never damages a saved version.

**4. Whole home setup.** The Dell runs things and the RTX 5080 PC does the heavy work:

1. k or a schedule starts a job in n8n, and Claude Code on the Dell plans it.
2. If it needs SOLIDWORKS or local AI, the Dell wakes the main PC. The PC must be asleep or hibernating, not shut down.
3. CAD jobs run one at a time on copies, with k signed in to Windows. Ollama does simple bulk work. GPU jobs pause for gaming.
4. Scripts check the result, such as mass, holes, bends and properties. k approves any release, delete or send.

**5. Hardware.** The Dell and a 16-port switch are bought. A 12U open rack, a second SSD to mirror the first and the USB drive are
planned. There is no NAS. The house UPS stands in for a rack UPS while testing.

## Build order across the machines (proposed)

PDMLite's own stages come first and are above. This is the order for joining the machines up.

| Step | Where | Done when |
| --- | --- | --- |
| 1. Check all three machines, read-only, and correct the notes | VaultServer, VaultAssist | Each repository describes what is really there |
| 2. Install PDMLite on the Dell with a throwaway vault | VaultServer | It answers from the main PC, also after the Dell restarts |
| 3. Have the Pi watch the vault, not just the Dell | VaultAssist | Stopping the server on purpose sends an email |
| 4. Move the vault from WSL to the Dell by backup and restore | VaultServer, PDMLite | The add-in works against the Dell, and the WSL server is off |
| 5. Connect the USB backup and the cloud copy, when k says so | VaultServer | A restore from each has been tried |
| 6. Add n8n and agents with a read-only key | VaultServer | An agent can read the vault and is refused when it tries to change it |
| 7. Wake the main PC and run CAD and local AI jobs | Not decided | One queued job runs on a copy and waits for k's approval |

k decided that backups can wait. Until step 5 the vault is the only copy, so k keeps separate copies of CAD files that matter.

## Rules for every machine

- **Ask k first** before deleting, sending, ordering, pushing code, or changing a machine that holds real data.
- **Admin commands:** never ask for, store or type the `sudo` password, and don't set up passwordless `sudo`. Write a script, and k
  reads and runs it (proposed).
- **Unattended agents** on the Dell and the Pi run as the user `agent`, without `sudo` or Tailscale, and never as `krist`.
- **Secrets** never go into Git, prompts or logs: passwords, vault keys, private SSH keys, the Gmail app password, Kuma push
  addresses, the restic password and licence keys. k keeps them in Dashlane. A repository only lists their names.
- **CAD files and vault data** never go into Git. Test on new parts or throwaway copies, because the student version watermarks
  every file it saves, permanently.
- **No employer or customer files**, names or vault details anywhere here without written approval.
- **Student licence:** personal learning only. Paid work needs another SOLIDWORKS licence.
- **Network:** no ports opened on the router. Away from home, use Tailscale.
- **Testing on the Pi:** k has said that code may be run and tested on it.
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
