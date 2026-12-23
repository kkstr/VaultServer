#!/bin/bash
# Installs PDMLite on the Dell with a new, empty vault, and checks that it works. It is safe to run twice.
# It builds one pinned PDMLite commit in a throwaway container, so no compiler is installed on the machine, and then
# runs PDMLite's own deploy/install.sh. It installs Docker first, with docker.sh, if that is missing.
#
#   bash pdmlite.sh                                  check only, changes nothing (the default)
#   sudo bash pdmlite.sh --apply [--source FILE]     install
#
# FILE is the pinned commit as made by "git archive". It is VaultServer/pdmlite-source.tar unless given.
# pdmlite/README.md says how to make it. PDMLite is private, and this way the Dell needs no GitHub login.
#
# It never runs the installer over a vault that it did not start itself, and never removes a vault. Once installed,
# running it again only checks. Upgrading is PDMLite's install.sh, not this.
# It makes no access keys, and backups stay off. It restarts neither the machine nor a running Docker.
# Exit status: 0 all is as it should be, 3 something is missing (check only), 1 refused or failed.
set -euo pipefail
export LC_ALL=C
export PATH="$PATH:/usr/local/sbin:/usr/sbin:/sbin"
umask 022

# What gets installed. The tree is Git's checksum of every file in the commit. pdmlite/README.md records the same.
commit=ad82777b85e7f48765e19a16e6c5db845a467abd
tree=a81c981150f488a5a3ff934ce282ee64f44d2aba
# Debian 13 is older than the Dell's Ubuntu, so what is built here runs there.
image=rust:1.100.1-slim-trixie@sha256:bdf548b9314415469f081d13981d641e7720fb716ca288af2006993cdf8fd819

export PDMLITE_HOME_ADDRESS=${PDMLITE_HOME_ADDRESS:-192.168.0.110}
export PDMLITE_TAILSCALE_ADDRESS=${PDMLITE_TAILSCALE_ADDRESS:-100.109.203.88}
home=$PDMLITE_HOME_ADDRESS
tail=$PDMLITE_TAILSCALE_ADDRESS
port=7300

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
source_file=$here/../pdmlite-source.tar
# Says that this script started the vault, and from which commit. It holds no secrets.
marker=/var/lib/vaultserver/pdmlite
traces=(/var/lib/pdmlite /etc/pdmlite.conf /usr/local/bin/pdm-server /etc/systemd/system/pdmlite.service)
normal_name=example.com
blocked_name=ad.doubleclick.net

fail() { echo "refused: $*" >&2; exit 1; }
usage() { echo "usage: pdmlite.sh [--apply [--source FILE]]" >&2; exit 2; }

apply=no
while [ $# -gt 0 ]; do
    case $1 in
        --apply) apply=yes; shift ;;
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
has_address() { ip -4 -o address show | grep -qF " inet $1/"; }
enough_disk() { [ "$(df -Pk /var/lib | awk 'NR==2 {print $4}')" -ge 10485760 ]; }

# What this script has done before: none, installing (it stopped on the way) or installed.
marked() { [ -r "$marker" ] && sed -n "s/^$1=//p" "$marker"; }
anything_there() { local t; for t in "${traces[@]}"; do [ ! -e "$t" ] || return 0; done; return 1; }
state=none
if anything_there; then
    if [ ! -r "$marker" ]; then state=foreign
    elif [ "$(marked commit)" != "$commit" ]; then state=other
    else state=$(marked state)
    fi
fi

port_free() { [ -z "$(ss -Hltn "sport = :$port")" ]; }
ours_running() { { [ "$state" = installing ] || [ "$state" = installed ]; } && systemctl is-active --quiet pdmlite.service; }
free_or_ours() { port_free || ours_running; }
right_source() { [ "$(git get-tar-commit-id < "$source_file")" = "$commit" ]; }

health() { [ "$(curl -fsS --max-time 5 "http://$tail:$port/health")" = ok ]; }
# Any answer at all counts, so only a refused or lost connection passes.
silent_at_home() { ! curl -s --max-time 5 -o /dev/null "http://$home:$port/health"; }
only_on_tailscale() { [ "$(ss -Hltn "sport = :$port" | awk '{print $4}')" = "$tail:$port" ]; }
refused() { [ "$(curl -s --max-time 5 -o /dev/null -w '%{http_code}' "$@" "http://$tail:$port/api/v1/files")" = 401 ]; }
keeps_trying() { [ "$(systemctl show -p StartLimitIntervalUSec --value pdmlite.service)" = 0 ]; }

ask() { dig +short +time=3 +tries=3 "$@"; }
resolves() { ask "@$1" "$normal_name" A | grep -Eq '^[1-9][0-9]*(\.[0-9]+){3}$'; }
blocks() { [ "$(ask "@$1" "$blocked_name" A)" = 0.0.0.0 ]; }
pihole_listens() { ss -Hlun "sport = :53" | awk '{print $4}' | grep -qxF "$home:53"; }
pihole_works() { resolves "$home" && resolves "$tail" && blocks "$home" && blocks "$tail"; }

# What has to be true once it runs.
works() {
    result "$(yes_if systemctl is-active --quiet pdmlite.service)" "the server is running"
    result "$(yes_if systemctl is-enabled --quiet pdmlite.service)" "and starts with the machine"
    result "$(yes_if keeps_trying)" "and keeps trying if its address isn't there yet"
    result "$(yes_if health)" "/health answers on http://$tail:$port"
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
    esac
    result "$(yes_if test -r "$source_file")" "the PDMLite source, $source_file, is here"
    [ ! -r "$source_file" ] || result "$(yes_if right_source)" "and is commit $commit"
}

case $state in
    foreign) fail "something of PDMLite is here that this script did not make, such as a vault. Nothing was changed.
Look in: ${traces[*]}" ;;
    other) fail "this script installed another commit, $(marked commit). Nothing was changed.
To upgrade, use PDMLite's own install.sh: see pdmlite/README.md" ;;
    none | installing | installed) ;;
    *) fail "$marker can't be understood. Nothing was changed" ;;
esac

if [ "$state" = installed ]; then
    echo "PDMLite $commit is installed. Only checking: the installer is not run again."
    works
    if pihole_listens; then
        result "$(yes_if pihole_works)" "Pi-hole answers and blocks"
    else
        echo "note:    Pi-hole isn't listening on $home, so it was not checked"
    fi
    echo "Nothing was changed."
    [ "$problems" -eq 0 ] || { [ "$apply" = yes ] && exit 1; exit 3; }
    exit 0
fi

if [ "$apply" = no ]; then
    preconditions
    has_docker || result no "Docker (--apply installs it)"
    result no "PDMLite is installed"
    echo "Nothing was changed."
    exit 3
fi

[ "$(id -u)" -eq 0 ] || fail "--apply needs sudo"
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
docker run --rm --dns 9.9.9.9 --dns 149.112.112.112 --cpus "$cpus" --memory 8g --memory-swap 8g \
    --cap-drop ALL --security-opt no-new-privileges -v "$work/src:/src" -w /src "$image" \
    cargo build --release --locked -p pdm -p pdm-server ||
    fail "the build failed. PDMLite was not touched"

mark() { # STATE
    install -d -m 755 "${marker%/*}"
    printf '# Written by VaultServer/setup/pdmlite.sh.\ncommit=%s\nstate=%s\ndate=%s\n' "$commit" "$1" "$(date -Is)" > "$marker.new"
    mv "$marker.new" "$marker"
}
# Before the installer, so that a run that stops on the way can be finished by running this again.
mark installing
echo "Running PDMLite's deploy/install.sh."
bash "$work/src/deploy/install.sh" --listen "$tail:$port" ||
    fail "PDMLite's installer failed. See above. Running this again tries once more"
state=installed

for _ in $(seq 30); do
    if health; then break; fi
    sleep 1
done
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
[ "$problems" -eq 0 ] || fail "not everything is as it should be. See MISSING above and: journalctl -u pdmlite"
mark installed

echo
echo "Done. A new, empty vault is on http://$tail:$port. Backups are not connected: put only throwaway files in it."
echo "Make a key for each computer, and save it in Dashlane. It is shown once:  sudo pdmlite key-add MAIN-PC"
