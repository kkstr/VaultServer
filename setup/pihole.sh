#!/bin/bash
# Installs or updates Pi-hole from services/pihole/compose.yaml, and checks that it works. It is safe to run twice.
# It installs Docker first, with docker.sh, if that is missing. If a new image doesn't answer, it goes back by itself to
# the image that was working before.
#
#   bash pihole.sh                              check only, changes nothing (the default)
#   sudo bash pihole.sh --apply                 install, or bring up to date
#   sudo bash pihole.sh --apply --new-password  the same, with a new admin password
#
# The admin password is typed at the keyboard or made here. It is kept only in a file that root can read.
# This never changes the machine's own DNS, so the Dell doesn't depend on its own Pi-hole.
# Exit status: 0 all is as it should be, 3 something is missing (check only), 1 refused or failed.
set -euo pipefail
export LC_ALL=C
export PATH="$PATH:/usr/local/sbin:/usr/sbin:/sbin"
unset COMPOSE_FILE COMPOSE_PROJECT_NAME COMPOSE_PROFILES PIHOLE_IMAGE

# The same two addresses are in compose.yaml.
export PIHOLE_HOME_ADDRESS=${PIHOLE_HOME_ADDRESS:-192.168.0.110}
export PIHOLE_TAILSCALE_ADDRESS=${PIHOLE_TAILSCALE_ADDRESS:-100.109.203.88}
addresses=("$PIHOLE_HOME_ADDRESS" "$PIHOLE_TAILSCALE_ADDRESS")

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
compose_file=$here/../services/pihole/compose.yaml
secret=/etc/vaultserver/pihole-password
# Lets Docker open the ports at boot before the addresses exist. Without this, the container stays down for good.
sysctl_file=/etc/sysctl.d/60-pihole.conf
volume=pihole_etc
# Names the image that was working before the last change of image.
previous=vaultserver/pihole:previous
web_port=8080
normal_name=example.com
blocked_name=ad.doubleclick.net

fail() { echo "refused: $*" >&2; exit 1; }
usage() { echo "usage: pihole.sh [--apply [--new-password]]" >&2; exit 2; }

apply=no new_password=no
while [ $# -gt 0 ]; do
    case $1 in
        --apply) apply=yes ;;
        --new-password) new_password=yes ;;
        *) usage ;;
    esac
    shift
done
[ "$apply" = yes ] || [ "$new_password" = no ] || usage

problems=0
result() { # OK? TEXT
    if [ "$1" = yes ]; then echo "ok:      $2"; else echo "MISSING: $2"; problems=$((problems + 1)); fi
}
yes_if() { if "$@" >/dev/null 2>&1; then echo yes; else echo no; fi; }
compose() { docker compose -f "$compose_file" "$@"; }
has_docker() { command -v docker >/dev/null && docker compose version >/dev/null 2>&1; }
exists() { docker container inspect "$1" >/dev/null 2>&1; }
ours() { [ "$(docker container inspect -f '{{index .Config.Labels "com.docker.compose.project"}}' pihole 2>/dev/null)" = pihole ]; }
running() { [ "$(docker container inspect -f '{{.State.Running}}' pihole 2>/dev/null)" = true ]; }
healthy() { [ "$(docker container inspect -f '{{.State.Health.Status}}' pihole 2>/dev/null)" = healthy ]; }
# Never "grep -q" at the end of a pipe: it stops reading early, which can fail the pipe under pipefail.
has_address() { ip -4 -o address show | grep -F " inet $1/" >/dev/null; }
# Something listens on this address and port, or on all addresses.
listening() { # -t|-u ADDRESS PORT
    ss -Hln "$1" "sport = :$3" |
        awk -v a="$2" -v p="$3" '{ l = $4; sub(/%[^:]*:/, ":", l) } l == a":"p || l == "0.0.0.0:"p || l == "*:"p || l == "[::]:"p { f = 1 } END { exit !f }'
}
holds() { ours && running && docker port pihole "$1" 2>/dev/null | grep -xF "$2" >/dev/null; } # CONTAINER-PORT/PROTOCOL ADDRESS:PORT
free_or_ours() { ! listening "$1" "$2" "$3" || holds "$4" "$2:$3"; }
enough_disk() { [ "$(df -Pk /var/lib | awk 'NR==2 {print $4}')" -ge 2097152 ]; }
ask() { dig +short +time=3 +tries=3 "$@"; }
resolves() { ask "@$1" "$normal_name" A "${@:2}" | grep -E '^[1-9][0-9]*(\.[0-9]+){3}$' >/dev/null; }
blocks() { [ "$(ask "@$1" "$blocked_name" A)" = 0.0.0.0 ]; }
page_answers() { curl -fsSL --max-time 10 -o /dev/null "http://$1:$web_port/admin/"; }
answers() {
    local address
    healthy || return 1
    for address in "${addresses[@]}"; do resolves "$address" && blocks "$address" || return 1; done
}
image_of() { docker image inspect -f '{{.Id}}' "$1" 2>/dev/null; }
# Waits for it to be healthy, for at most this many times two seconds.
wait_for_pihole() {
    local _
    for _ in $(seq "$1"); do
        if healthy; then return; fi
        # A container that keeps restarting, or says that it is unwell, won't get better by waiting.
        [ "$(docker container inspect -f '{{.RestartCount}}' pihole 2>/dev/null)" -lt 3 ] || return 0
        [ "$(docker container inspect -f '{{.State.Health.Status}}' pihole 2>/dev/null)" != unhealthy ] || return 0
        sleep 2
    done
}
kept_at_boot() { [ "$(cat /proc/sys/net/ipv4/ip_nonlocal_bind)" = 1 ] && [ -s "$sysctl_file" ]; }
guard_loaded() { nft list table inet agent_guard >/dev/null 2>&1; }

# What has to be true before anything is changed.
preconditions() {
    local program address
    for program in dig curl ss ip; do
        result "$(yes_if command -v "$program")" "the command $program is here"
    done
    result "$(yes_if test -r "$compose_file")" "services/pihole/compose.yaml is here"
    result "$(yes_if enough_disk)" "at least 2 GB of disk is free"
    if has_docker && exists pihole; then
        result "$(yes_if ours)" "the container called pihole is this repository's"
    fi
    for address in "${addresses[@]}"; do
        result "$(yes_if has_address "$address")" "this machine has the address $address"
        result "$(yes_if free_or_ours -u "$address" 53 53/udp)" "port 53/udp on $address is free, or held by our Pi-hole"
        result "$(yes_if free_or_ours -t "$address" 53 53/tcp)" "port 53/tcp on $address is free, or held by our Pi-hole"
        result "$(yes_if free_or_ours -t "$address" "$web_port" 80/tcp)" "port $web_port on $address is free, or held by our Pi-hole"
    done
}

# What has to be true once it runs.
works() {
    local address
    result "$(yes_if healthy)" "the container is healthy"
    for address in "${addresses[@]}"; do
        result "$(yes_if resolves "$address")" "$normal_name resolves through $address (UDP)"
        result "$(yes_if resolves "$address" +tcp)" "$normal_name resolves through $address (TCP)"
        result "$(yes_if blocks "$address")" "$blocked_name is blocked on $address"
        result "$(yes_if page_answers "$address")" "the admin page answers on http://$address:$web_port/admin/"
    done
    result "$(yes_if kept_at_boot)" "it can start at boot before the addresses are there"
}

if [ "$apply" = no ]; then
    preconditions
    if ! has_docker; then
        result no "Docker and Compose (--apply installs them)"
    elif ! docker ps >/dev/null 2>&1; then
        echo "note:    without sudo, the container can't be seen. Run the check with sudo once Pi-hole is installed"
        result no "Pi-hole (not checked)"
    elif exists pihole && ours; then
        works
    else
        result no "Pi-hole is installed"
    fi
    echo "Nothing was changed."
    [ "$problems" -eq 0 ] || exit 3
    exit 0
fi

[ "$(id -u)" -eq 0 ] || fail "--apply needs sudo"
preconditions
[ "$problems" -eq 0 ] || fail "see MISSING above. Nothing was changed"

need_password=no
if [ "$new_password" = yes ] || [ ! -s "$secret" ]; then need_password=yes; fi
if [ "$need_password" = yes ] && ! { : </dev/tty; } 2>/dev/null; then
    fail "the password has to be typed: log in to this machine and run it there, in a terminal"
fi

# What must still be so afterwards.
resolv_before=$(cat /etc/resolv.conf)
tailscale_before=$(systemctl is-active tailscaled || true)
guard_before=$(yes_if guard_loaded)

if ! has_docker || ! systemctl is-active --quiet docker; then
    echo "Installing Docker first, with docker.sh."
    bash "$here/docker.sh" --apply
fi

had_container=no had_volume=no had_secret=no had_sysctl=no
if exists pihole; then had_container=yes; fi
if docker volume inspect "$volume" >/dev/null 2>&1; then had_volume=yes; fi
if [ -e "$secret" ]; then had_secret=yes; fi
if [ -e "$sysctl_file" ]; then had_sysctl=yes; fi

# Downloaded first: if this fails, Pi-hole is left as it was.
compose pull --quiet --policy missing || fail "the image could not be downloaded"

# On the way out after a failure, only what this run made of Pi-hole is removed. One that was already there stays.
done_well=no started=no
cleanup() {
    { stty echo </dev/tty; } 2>/dev/null || true
    [ "$done_well" = yes ] && return
    if [ "$had_container" = yes ]; then
        [ "$started" = no ] || echo "Pi-hole was here before and is left as it is. See: sudo docker logs pihole" >&2
        return
    fi
    if [ "$started" = yes ]; then
        echo "Taking down what this run made of Pi-hole." >&2
        compose down >&2 || true
        [ "$had_volume" = yes ] || docker volume rm "$volume" >/dev/null 2>&1 || true
    fi
    [ "$had_secret" = yes ] || rm -f "$secret"
    if [ "$had_sysctl" = no ] && [ -e "$sysctl_file" ]; then
        rm -f "$sysctl_file"
        sysctl -qw net.ipv4.ip_nonlocal_bind=0 || true
    fi
}
trap cleanup EXIT

# The password never goes on a command line or into the output. It is read and shown on the terminal itself.
if [ "$need_password" = yes ]; then
    first='' second=''
    # Off before a prompt is shown, so that nothing typed or sent straight after it can appear.
    stty -echo </dev/tty
    while true; do
        printf 'New admin password for Pi-hole (10 characters or more, or just Enter to have one made): ' >/dev/tty
        IFS= read -rs first </dev/tty
        echo >/dev/tty
        if [ -z "$first" ]; then
            first=$(head -c 512 /dev/urandom | tr -dc 'A-HJ-NP-Za-km-z2-9' | cut -c 1-20)
            [ "${#first}" -eq 20 ] || fail "could not make a password"
            printf '\n    %s\n\nSave it in Dashlane now. It is not shown again. Then press Enter. ' "$first" >/dev/tty
            IFS= read -r second </dev/tty
            break
        fi
        if [ "${#first}" -lt 10 ]; then echo "Too short." >/dev/tty; continue; fi
        printf 'Again: ' >/dev/tty
        IFS= read -rs second </dev/tty
        echo >/dev/tty
        [ "$first" != "$second" ] || { echo "Save it in Dashlane." >/dev/tty; break; }
        echo "They differ." >/dev/tty
    done
    stty echo </dev/tty
    install -d -m 700 "${secret%/*}"
    (umask 077; printf '%s\n' "$first" > "$secret.new")
    mv "$secret.new" "$secret"
    unset first second
fi
chown root:root "$secret"
chmod 600 "$secret"

printf '# Written by VaultServer/setup/pihole.sh, so that Pi-hole can start before the addresses are there.\nnet.ipv4.ip_nonlocal_bind = 1\n' > "$sysctl_file"
sysctl -qp "$sysctl_file"

# The house depends on this one, so the image that works now is kept by name before another one takes its place.
changes_image=no
if [ "$had_container" = yes ]; then
    old_image=$(docker container inspect -f '{{.Image}}' pihole)
    new_image=$(image_of "$(compose config --images)")
    if [ "$old_image" != "$new_image" ]; then
        changes_image=yes
        if answers; then docker tag "$old_image" "$previous"; fi
    fi
fi

started=yes
recreate=()
[ "$new_password" = no ] || recreate=(--force-recreate)
# A failure here is seen by the checks below.
compose up -d "${recreate[@]}" || echo "warning: Docker could not start it" >&2

echo "Waiting for Pi-hole. The first start downloads the block list."
if [ "$had_container" = yes ]; then wait_for_pihole 60; else wait_for_pihole 150; fi

if [ "$changes_image" = yes ] && ! answers; then
    echo "The new Pi-hole doesn't answer. The last lines of its log:" >&2
    docker logs --tail 30 pihole >&2 || true
    if before_image=$(image_of "$previous") && [ "$before_image" != "$new_image" ]; then
        echo "Going back to the image from before." >&2
        PIHOLE_IMAGE=$previous compose up -d --force-recreate --pull never || true
        wait_for_pihole 60
        started=no
        ! answers || fail "the new Pi-hole did not answer, so the one from before is running again, and names work.
Look at the log above, or set the version in compose.yaml back"
    fi
    started=no
    fail "the new Pi-hole does not answer, and there is no working one to go back to. To give the house its names back,
set the modem to DHCP: services/pihole/README.md"
fi

works
result "$(yes_if test "$(cat /etc/resolv.conf)" = "$resolv_before")" "the Dell's own DNS settings are unchanged"
result "$(yes_if getent ahostsv4 "$normal_name")" "and the Dell still resolves names"
result "$(yes_if test "$(systemctl is-active tailscaled || true)" = "$tailscale_before")" "Tailscale is as before"
if [ "$guard_before" = yes ]; then result "$(yes_if guard_loaded)" "the user agent is still kept off Tailscale"; fi
[ "$problems" -eq 0 ] || fail "not everything is as it should be. Last lines of Pi-hole's log:
$(docker logs --tail 30 pihole 2>&1)"
done_well=yes

echo
echo "Done. Admin page: http://$PIHOLE_HOME_ADDRESS:$web_port/admin/"
echo "Which devices use it is set on the modem and the devices: see services/pihole/README.md."
