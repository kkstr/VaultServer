#!/bin/bash
# Installs PDMLite on the Dell with a new, empty vault, upgrades it, and checks that it works. It is safe to run twice.
# It builds one pinned PDMLite commit in a throwaway container, so no compiler is installed on the machine, and then
# runs PDMLite's own deploy/install.sh. It installs Docker first, with docker.sh, if that is missing.
#
#   bash pdmlite.sh                                  check only, changes nothing (the default)
#   sudo bash pdmlite.sh --apply [--source FILE]     install
#   sudo bash pdmlite.sh --upgrade [--source FILE]   from a commit this script installed to the pinned one
#   sudo bash pdmlite.sh --go-back                   undo the last upgrade: the programs and database from before it
#
# FILE is the pinned commit as made by "git archive". It is VaultServer/pdmlite-source.tar unless given.
# pdmlite/README.md says how to make it. PDMLite is private, and this way the Dell needs no GitHub login.
#
# It never runs the installer over a vault that it did not start itself, and never removes a vault. Once the pinned
# commit is installed, running it again only checks. --upgrade copies the database and the old programs aside first,
# and checks the copy, before PDMLite's installer touches anything. It never goes back by itself. If the installer fails
# before it has replaced the programs, the old server is started again, because there is nothing to go back from.
# It makes no access keys, and backups stay off. It restarts neither the machine nor a running Docker.
# Exit status: 0 all is as it should be, 3 something is missing (check only), 1 refused or failed.
set -euo pipefail
export LC_ALL=C
export PATH="$PATH:/usr/local/sbin:/usr/sbin:/sbin"
umask 022

# What gets installed. The tree is Git's checksum of every file in the commit. pdmlite/README.md records the same.
# pdmlite/README.md, "Pinning another commit", lists what else changes with these three.
commit=2dfe0df66f808dc4294f3516272a02b71ffc8ef7
tree=e8fadbc93b05953b7a211dcb89fcd2c015b68f70
# The commits that --upgrade may start from. Only older ones belong here, so that it never goes back.
upgrades_from=(ad82777b85e7f48765e19a16e6c5db845a467abd 5d9a61585a1b82ba48d2f368e9b5581e17d5787b 9db09de603da25001606efd0a485e8c6b7c2ac94)
# Debian 13 is older than the Dell's Ubuntu, so what is built here runs there.
image=rust:1.100.1-slim-trixie@sha256:bdf548b9314415469f081d13981d641e7720fb716ca288af2006993cdf8fd819

# The second one is this machine's address once Pi-hole has its own container: see setup/pihole-moves-out.sh.
if ip -4 -o address show | grep -F ' inet 192.168.0.12/' >/dev/null; then default_home=192.168.0.12; else default_home=192.168.0.110; fi
export PDMLITE_HOME_ADDRESS=${PDMLITE_HOME_ADDRESS:-$default_home}
export PDMLITE_TAILSCALE_ADDRESS=${PDMLITE_TAILSCALE_ADDRESS:-100.109.203.88}
home=$PDMLITE_HOME_ADDRESS
tail=$PDMLITE_TAILSCALE_ADDRESS
port=7300

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
source_file=$here/../pdmlite-source.tar
# Says that this script started the vault, and from which commit. It holds no secrets.
marker=/var/lib/vaultserver/pdmlite
# The database and programs from before each upgrade. Readable by root only.
copies=/var/lib/vaultserver/pdmlite-before
vault=/var/lib/pdmlite/vault
traces=(/var/lib/pdmlite /etc/pdmlite.conf /usr/local/bin/pdm-server /etc/systemd/system/pdmlite.service)
normal_name=example.com
blocked_name=ad.doubleclick.net

fail() { echo "refused: $*" >&2; exit 1; }
usage() { echo "usage: pdmlite.sh [--apply | --upgrade | --go-back] [--source FILE]" >&2; exit 2; }

mode=check
while [ $# -gt 0 ]; do
    case $1 in
        --apply | --upgrade | --go-back) [ "$mode" = check ] || usage; mode=${1#--}; shift ;;
        --source) [ $# -ge 2 ] || usage; source_file=$2; shift 2 ;;
        *) usage ;;
    esac
done

problems=0
result() { # OK? TEXT
    if [ "$1" = yes ]; then echo "ok:      $2"; else echo "MISSING: $2"; problems=$((problems + 1)); fi
}
yes_if() { if "$@" >/dev/null 2>&1; then echo yes; else echo no; fi; }
has_docker() { command -v docker >/dev/null; }
# Never "grep -q" at the end of a pipe: it stops reading early, which can fail the pipe under pipefail.
has_address() { ip -4 -o address show | grep -F " inet $1/" >/dev/null; }
enough_disk() { [ "$(df -Pk /var/lib | awk 'NR==2 {print $4}')" -ge 10485760 ]; }

# What this script has done before. In the marker, "commit" is what is installed. While upgrading, "to" is where it
# is going. "from" and "copy" say what the last upgrade left to go back to.
marked() { [ -r "$marker" ] && sed -n "s/^$1=//p" "$marker"; }
anything_there() { local t; for t in "${traces[@]}"; do [ ! -e "$t" ] || return 0; done; return 1; }
may_upgrade_from() { local c; for c in "${upgrades_from[@]}"; do [ "$c" != "$1" ] || return 0; done; return 1; }
state=none was=''
if anything_there; then
    if [ ! -r "$marker" ]; then state=foreign
    else
        was=$(marked commit)
        case $(marked state) in
            installing) if [ "$was" = "$commit" ]; then state=installing; else state=other; fi ;;
            installed)
                if [ "$was" = "$commit" ]; then state=installed
                elif may_upgrade_from "$was"; then state=old
                else state=other
                fi ;;
            upgrading) if [ "$(marked to)" = "$commit" ]; then state=upgrading; else state=other; fi ;;
            going-back) state=going-back ;;
            *) state=unknown ;;
        esac
    fi
fi

mark() { # STATE COMMIT [MORE LINES]
    install -d -m 755 "${marker%/*}"
    { printf '# Written by VaultServer/setup/pdmlite.sh.\ncommit=%s\nstate=%s\ndate=%s\n' "$2" "$1" "$(date -Is)"
        [ $# -le 2 ] || printf '%s\n' "${@:3}"; } > "$marker.new"
    mv "$marker.new" "$marker"
    sync "$marker"
}
port_free() { [ -z "$(ss -Hltn "sport = :$port")" ]; }
ours_running() { [ "$state" != none ] && [ "$state" != foreign ] && systemctl is-active --quiet pdmlite.service; }
free_or_ours() { port_free || ours_running; }
right_source() { [ "$(git get-tar-commit-id < "$source_file")" = "$commit" ]; }

health() { [ "$(curl -fsS --max-time 5 "http://$tail:$port/health" 2>/dev/null)" = ok ]; }
# Newer servers answer 503 when they can't write a file of 1 MiB, and remember that answer for a minute.
cant_store() { [ "$(curl -s --max-time 5 -o /dev/null -w '%{http_code}' "http://$tail:$port/health")" = 503 ]; }
store_note() {
    ! cant_store || echo "note:    the server answers, but can't store anything (503). Look for a full or read-only disk:
         df -h /var/lib/pdmlite    and    journalctl -u pdmlite"
}
# A service that is "active" may still be unable to listen, so only an answer counts.
wait_for_health() { local _; for _ in $(seq 30); do ! health || return 0; sleep 1; done; return 1; }
# Any answer at all counts, so only a refused or lost connection passes.
silent_at_home() { ! curl -s --max-time 5 -o /dev/null "http://$home:$port/health"; }
only_on_tailscale() { [ "$(ss -Hltn "sport = :$port" | awk '{print $4}')" = "$tail:$port" ]; }
refused() { [ "$(curl -s --max-time 5 -o /dev/null -w '%{http_code}' "$@" "http://$tail:$port/api/v1/files")" = 401 ]; }
keeps_trying() { [ "$(systemctl show -p StartLimitIntervalUSec --value pdmlite.service)" = 0 ]; }

ask() { dig +short +time=3 +tries=3 "$@"; }
resolves() { ask "@$1" "$normal_name" A | grep -E '^[1-9][0-9]*(\.[0-9]+){3}$' >/dev/null; }
blocks() { [ "$(ask "@$1" "$blocked_name" A)" = 0.0.0.0 ]; }
pihole_listens() { ss -Hlun "sport = :53" | awk '{print $4}' | grep -xF "$home:53" >/dev/null; }
pihole_works() { resolves "$home" && resolves "$tail" && blocks "$home" && blocks "$tail"; }

# What has to be true once it runs.
works() {
    result "$(yes_if systemctl is-active --quiet pdmlite.service)" "the server is running"
    result "$(yes_if systemctl is-enabled --quiet pdmlite.service)" "and starts with the machine"
    result "$(yes_if keeps_trying)" "and keeps trying if its address isn't there yet"
    result "$(yes_if health)" "/health answers ok on http://$tail:$port"
    store_note
    result "$(yes_if silent_at_home)" "nothing answers on the home address, http://$home:$port"
    result "$(yes_if only_on_tailscale)" "port $port is open on the Tailscale address only"
    result "$(yes_if refused)" "a request without a key is refused"
    result "$(yes_if refused -H 'Authorization: Bearer not-a-key')" "and so is one with a wrong key"
    if systemctl is-enabled --quiet pdmlite-backup.timer 2>/dev/null; then
        echo "note:    nightly backups are on"
    else
        echo "note:    backups are NOT connected. Only throwaway files belong in this vault"
    fi
}

# What has to be true before anything is changed.
preconditions() {
    local program
    for program in curl ss ip dig git tar systemctl; do
        result "$(yes_if command -v "$program")" "the command $program is here"
    done
    result "$(yes_if has_address "$tail")" "this machine has the Tailscale address $tail"
    result "$(yes_if has_address "$home")" "and the home address $home"
    result "$(yes_if free_or_ours)" "port $port is free, or held by our PDMLite"
    result "$(yes_if enough_disk)" "at least 10 GB of disk is free"
    case $state in
        none) result yes "there is no vault here" ;;
        installing) echo "note:    an earlier run stopped half way. --apply finishes it, and keeps what it made" ;;
        upgrading) echo "note:    an upgrade stopped half way. --upgrade finishes it" ;;
    esac
    if [ "$state" = old ] || [ "$state" = upgrading ]; then
        result "$(yes_if grep -qx "PDM_VAULT=$vault" /etc/pdmlite.conf)" "the settings name the vault in $vault"
    fi
    result "$(yes_if test -r "$source_file")" "the PDMLite source, $source_file, is here"
    [ ! -r "$source_file" ] || result "$(yes_if right_source)" "and is commit $commit"
}

pihole_checked() {
    if pihole_listens; then
        result "$(yes_if pihole_works)" "Pi-hole answers and blocks"
    else
        echo "note:    Pi-hole isn't listening on $home, so it was not checked"
    fi
}

sign_in_hint() {
    echo "To sign in from a computer, set the username and password once:  sudo pdmlite password-set NAME"
    echo "Scripts and agents get a key instead, shown once:                sudo pdmlite key-add NAME"
}

copy_complete() { [ -n "$1" ] && [ -s "$1/vault.db" ] && [ -x "$1/pdm" ] && [ -x "$1/pdm-server" ]; }

# The database and the programs, with the server stopped, each compared with what it was copied from.
copy_old() { # FOLDER
    local new=$1.partial file
    install -d -m 700 "$copies" && rm -rf "$new" && mkdir "$new" &&
        cp -p "$vault"/vault.db* /usr/local/bin/pdm /usr/local/bin/pdm-server "$new/" || return
    for file in "$vault"/vault.db* /usr/local/bin/pdm /usr/local/bin/pdm-server; do
        cmp -s "$file" "$new/${file##*/}" || return
    done
    sync "$new"/* "$new" && mv "$new" "$1" && sync "$copies" && copy_complete "$1"
}

# Whether two programs are, byte for byte, the ones in a folder.
installed_are() { cmp -s "$1/pdm" /usr/local/bin/pdm && cmp -s "$1/pdm-server" /usr/local/bin/pdm-server; }

go_back() {
    local back current copy aside
    [ "$(id -u)" -eq 0 ] || fail "--go-back needs sudo"
    case $state in
        upgrading) back=$was current=$(marked to) ;;
        *) back=$(marked from) current=$was ;;
    esac
    copy=$(marked copy)
    [ "$state" != none ] && [ "$state" != foreign ] && [ -n "$back" ] && [ -n "$copy" ] ||
        fail "there is no upgrade to go back from. Nothing was changed"
    copy_complete "$copy" || fail "the copy from before the upgrade, $copy, isn't complete. Nothing was changed"

    # An upgrade that stopped before the new programs were in place. The database is the old server's own, perhaps
    # with work done since the copy, so it stays.
    if [ "$state" = upgrading ] && installed_are "$copy"; then
        systemctl reset-failed pdmlite.service 2>/dev/null || true
        systemctl start pdmlite.service
        wait_for_health || true
        works
        pihole_checked
        [ "$problems" -eq 0 ] || fail "not everything is as it should be. See MISSING above and: journalctl -u pdmlite
The database was not touched"
        mark installed "$back"
        echo
        echo "Nothing to undo: the programs were never replaced. PDMLite $back is running, with its database as it is."
        return
    fi

    mark going-back "$current" "from=$back" "copy=$copy"
    systemctl stop pdmlite.service
    # Moved aside, never deleted: what was done since the upgrade is only in there.
    aside=$(mktemp -d "$copies/after-XXXXXX")
    if compgen -G "$vault/vault.db*" >/dev/null; then mv "$vault"/vault.db* "$aside/"; fi
    cp -p "$copy"/vault.db* "$vault/"
    install -m 755 "$copy/pdm" "$copy/pdm-server" /usr/local/bin/
    sync "$vault"/vault.db* /usr/local/bin/pdm /usr/local/bin/pdm-server
    systemctl reset-failed pdmlite.service 2>/dev/null || true
    systemctl start pdmlite.service
    wait_for_health || true
    works
    pihole_checked
    [ "$problems" -eq 0 ] || fail "not everything is as it should be. See MISSING above and: journalctl -u pdmlite
Running --go-back again tries once more"
    mark installed "$back"
    echo
    echo "Done. PDMLite $back is back, with the database from before the upgrade."
    echo "The database as it was after the upgrade is kept in $aside."
}

if [ "$mode" = go-back ]; then
    go_back
    exit 0
fi

case $state in
    foreign) fail "something of PDMLite is here that this script did not make, such as a vault. Nothing was changed.
Look in: ${traces[*]}" ;;
    other) fail "this script has another commit here, $was, that it can't take to $commit.
It never goes back to an older one. Nothing was changed" ;;
    going-back) fail "going back stopped half way. Finish it first: --go-back. Nothing was changed" ;;
    none | installing | installed | old | upgrading) ;;
    *) fail "$marker can't be understood. Nothing was changed" ;;
esac
case $mode:$state in
    upgrade:none | upgrade:installing) fail "there is nothing to upgrade. Install with --apply. Nothing was changed" ;;
    apply:old | apply:upgrading) fail "commit $was is installed. To take it to $commit: --upgrade. Nothing was changed" ;;
esac

if [ "$state" = installed ]; then
    echo "PDMLite $commit is installed. Only checking: the installer is not run again."
    works
    pihole_checked
    echo "Nothing was changed."
    [ "$problems" -eq 0 ] || { [ "$mode" != check ] && exit 1; exit 3; }
    exit 0
fi

if [ "$mode" = check ]; then
    if [ "$state" = old ]; then
        echo "PDMLite $was is installed. --upgrade takes it to $commit."
        works
        pihole_checked
    else
        preconditions
        has_docker || result no "Docker (--apply installs it)"
        result no "PDMLite $commit is installed"
    fi
    echo "Nothing was changed."
    exit 3
fi

[ "$(id -u)" -eq 0 ] || fail "--$mode needs sudo"
preconditions
[ "$problems" -eq 0 ] || fail "see MISSING above. Nothing was changed"

# Only when there is no working Docker, so that a running one is never upgraded or restarted: the house's name
# lookups go through a container on it.
if ! has_docker || ! systemctl is-active --quiet docker; then
    echo "Installing Docker first, with docker.sh."
    bash "$here/docker.sh" --apply
fi

# What must still be so afterwards.
dns_state() {
    cat /etc/resolv.conf
    cat /etc/netplan/*.yaml 2>/dev/null | sha256sum
    resolvectl dns | grep -v -e docker -e '(br-' -e veth
}
docker_state() {
    systemctl is-active docker
    docker ps -aq --no-trunc | sort | xargs -r docker inspect -f '{{.Name}} {{.Id}} {{.State.Running}} {{.State.StartedAt}}'
}
tailscale_state() {
    systemctl is-active tailscaled || true
    stat -c '%a %U:%G' /run/tailscale 2>/dev/null || true
}
# Without the counter, which counts what was turned away.
guard_state() { nft list table inet agent_guard 2>/dev/null | sed 's/counter packets [0-9]* bytes [0-9]*/counter/'; }

dns_before=$(dns_state)
docker_before=$(docker_state)
tailscale_before=$(tailscale_state)
guard_before=$(guard_state || true)
pihole_before=no
if pihole_listens && pihole_works; then pihole_before=yes; fi

# A run that was killed leaves its folder.
rm -rf /var/tmp/pdmlite-build.*
work=$(mktemp -d /var/tmp/pdmlite-build.XXXXXX)
had_image=no
if docker image inspect "$image" >/dev/null 2>&1; then had_image=yes; fi
cleanup() {
    rm -rf "$work"
    [ "$had_image" = yes ] || docker image rm "$image" >/dev/null 2>&1 || true
}
trap cleanup EXIT

mkdir "$work/src"
tar -x --no-same-owner --no-same-permissions -C "$work/src" -f "$source_file"
# The label on the file only says which commit it claims to be. This checks every file in it.
git init -q --bare "$work/git"
unpacked() { git --git-dir="$work/git" --work-tree="$work/src" -c core.autocrlf=false -c core.filemode=true "$@"; }
unpacked add -A -f .
[ "$(unpacked write-tree)" = "$tree" ] || fail "the files in $source_file are not those of commit $commit. \
Make it again as pdmlite/README.md says. PDMLite was not touched"

echo "Building PDMLite $commit in a container. The first time downloads about 1 GB and takes a few minutes."
# A container that goes away afterwards, limited so that Pi-hole keeps running. Cargo.lock fixes what it downloads.
# Docker refuses more processors than there are.
cpus=$(nproc)
[ "$cpus" -le 8 ] || cpus=8
# The source is read-only to it, because PDMLite's installer in there is run as root afterwards. The build can write
# to a folder of its own, and only the two programs are taken from that.
mkdir "$work/target"
docker run --rm --dns 9.9.9.9 --dns 149.112.112.112 --cpus "$cpus" --memory 8g --memory-swap 8g \
    --cap-drop ALL --security-opt no-new-privileges -v "$work/src:/src:ro" -v "$work/target:/target" \
    -e CARGO_TARGET_DIR=/target -w /src "$image" \
    cargo build --release --locked -p pdm -p pdm-server ||
    fail "the build failed. PDMLite was not touched"
[ ! -e "$work/src/target" ] && [ ! -L "$work/target/release" ] || fail "the build left something odd. PDMLite was not touched"
mkdir -p "$work/src/target/release"
for program in pdm pdm-server; do
    built=$work/target/release/$program
    # A link could point at any file on this machine.
    [ -f "$built" ] && [ ! -L "$built" ] || fail "the build left no $program. PDMLite was not touched"
    cp --no-dereference "$built" "$work/src/target/release/$program"
    chmod 755 "$work/src/target/release/$program"
done

if [ "$mode" = apply ]; then
    # Before the installer, so that a run that stops on the way can be finished by running this again.
    mark installing "$commit"
    echo "Running PDMLite's deploy/install.sh."
    bash "$work/src/deploy/install.sh" --listen "$tail:$port" ||
        fail "PDMLite's installer failed. See above. Running this again tries once more"
    state=installed
    wait_for_health || true
else
    marker_before=''
    if [ "$state" = upgrading ]; then
        copy=$(marked copy)
        copy_complete "$copy" || fail "the copy from before the upgrade, $copy, isn't complete. Nothing was changed"
        # Still the old programs, so the old server may have run, and been used, since that copy. Make a new one.
        ! installed_are "$copy" || state=old
    else
        marker_before=$(cat "$marker")
    fi
    if [ "$state" = old ]; then
        copy=$copies/${was:0:7}-$(date -u +%Y-%m-%dT%H%M%SZ)
        echo "Copying the database and the old programs to $copy"
        systemctl stop pdmlite.service
        if ! copy_old "$copy"; then
            systemctl start pdmlite.service
            fail "the copy before the upgrade could not be made. Nothing was changed"
        fi
        mark upgrading "$was" "to=$commit" "copy=$copy"
    fi
    again="To try again:  sudo bash $here/pdmlite.sh --upgrade"
    way_back="$again
See also: journalctl -u pdmlite

ONLY TO UNDO THE UPGRADE, not as a next step. This goes back to $was, with the database as it was before:
    sudo bash $here/pdmlite.sh --go-back
The copy it uses is in $copy."
    echo "Running PDMLite's deploy/install.sh."
    # Without settings, so that it keeps the ones it has.
    if ! bash "$work/src/deploy/install.sh"; then
        # The old programs still there, and not because the new ones are the same: the database hasn't been
        # opened by anything new.
        if installed_are "$copy" && ! installed_are "$work/src/target/release"; then
            systemctl reset-failed pdmlite.service 2>/dev/null || true
            systemctl start pdmlite.service || true
            wait_for_health || fail "PDMLite's installer failed before it replaced the programs, and the old server
$was is not answering. See above and: journalctl -u pdmlite
$again"
            # As it was, including what an earlier upgrade left to go back to.
            if [ -n "$marker_before" ]; then
                printf '%s\n' "$marker_before" > "$marker.new"
                mv "$marker.new" "$marker"
                sync "$marker"
            else
                mark installed "$was"
            fi
            fail "PDMLite's installer failed before it replaced the programs. See above.
$was is running again, with its database. There is nothing to undo.
$again"
        fi
        # The installer itself waits for /health, so it can fail with the new server in either condition.
        if health; then
            fail "PDMLite's installer failed. See above. The new server does answer, so the vault can be used.
$way_back"
        fi
        if cant_store; then
            fail "THE NEW SERVER CAN'T STORE ANYTHING. Look for a full or read-only disk (df -h /var/lib/pdmlite)
before anything else: going back doesn't mend that. Then try again.
$way_back"
        fi
        fail "PDMLite's installer failed. See above.
THE NEW SERVER IS NOT ANSWERING. The vault can't be used until this is put right.
$way_back"
    fi
    state=installed
    wait_for_health || fail "THE NEW SERVER IS NOT ANSWERING. The vault can't be used until this is put right.
$way_back"
fi

works
if [ "$pihole_before" = yes ]; then
    result "$(yes_if pihole_works)" "Pi-hole still answers and blocks"
else
    echo "note:    Pi-hole wasn't answering before this, so it was not checked"
fi
result "$(yes_if test "$(docker_state)" = "$docker_before")" "Docker and its containers are as before"
result "$(yes_if test "$(tailscale_state)" = "$tailscale_before")" "Tailscale is as before"
result "$(yes_if test "$(guard_state || true)" = "$guard_before")" "the user agent's firewall table is as before"
result "$(yes_if test "$(dns_state)" = "$dns_before")" "the Dell's own DNS settings are unchanged"
result "$(yes_if getent ahostsv4 "$normal_name")" "and the Dell still resolves names"
if [ "$mode" = upgrade ]; then
    [ "$problems" -eq 0 ] || fail "not everything is as it should be. See MISSING above.
$way_back"
    mark installed "$commit" "from=$was" "copy=$copy"
    echo
    echo "Done. PDMLite $commit is on http://$tail:$port."
else
    [ "$problems" -eq 0 ] || fail "not everything is as it should be. See MISSING above and: journalctl -u pdmlite"
    mark installed "$commit"
    echo
    echo "Done. A new, empty vault is on http://$tail:$port. Backups are not connected: put only throwaway files in it."
fi
sign_in_hint
