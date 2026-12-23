# PDMLite on the Dell

**Running commit: none. PDMLite is not installed yet** (checked 2026-12-23).

To install it, follow [PDMLite's install guide](https://github.com/kkstr/PDMLite/blob/main/deploy/README.md), then step 2 in
[CLAUDE.md](../CLAUDE.md). Afterwards, record the commit here (`git -C ~/PDMLite rev-parse HEAD`) with its date.

## Settings to be used

`deploy/install.sh --listen 100.109.203.88:7300` writes these to `/etc/pdmlite.conf`. The other three are its defaults.

| Setting | Value |
| --- | --- |
| `PDM_VAULT` | `/var/lib/pdmlite/vault` |
| `PDM_LISTEN` | `100.109.203.88:7300` |
| `PDM_BACKUPS` | empty: backups are off until k says |
| `PDM_KEEP` | `14` |

If the Dell is registered with Tailscale again, its address can change. Then this setting and the add-in's server address must
change too.

## Still needed on the Dell

On 2026-12-23 it had `git` and `curl`, but not `gh`, a C compiler (`build-essential`), Rust or `restic`. The install guide
installs all of them.
