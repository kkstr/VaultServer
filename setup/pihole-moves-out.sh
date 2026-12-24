#!/bin/bash
# Moves this machine, vault, off the home address that the whole house asks for names, so that Pi-hole's own container can
# take it over. Pi-hole here is stopped and kept, as the way back. SSH over Tailscale is not touched. In this order:
#
#   1. on pve2:   bash pihole-switch.sh --take            waits for this machine to leave the address
#   2. on vault:  sudo bash ~/VaultServer/setup/pihole-moves-out.sh --apply
#
#   bash pihole-moves-out.sh                         check only, changes nothing (the default)
#   sudo bash pihole-moves-out.sh --apply            leave the address, wait for the container to answer on it, then stop
#                                                    Pi-hole here. If the container doesn't answer, everything goes back
#   sudo bash pihole-moves-out.sh --back             start Pi-hole here, wait until the container has left the address
#                                                    (on pve2: bash pihole-switch.sh --back), then take it again
#   sudo bash pihole-moves-out.sh --back --container-off    the same, when the container is shut down for good
#
# It does its work in the background, so a lost connection does no harm. The log: /var/log/pihole-moves-out.log
# It never takes an address that something answers on.
# Exit status: 0 all is as it should be, 3 something is missing (check only), 1 refused or failed.
set -euo pipefail
export LC_ALL=C
export PATH="$PATH:/usr/local/sbin:/usr/sbin:/sbin"

# The variables are only for the test.
house=192.168.0.110
new=192.168.0.12 # The same address is in proxmox/pihole-switch.sh.
spare=192.168.0.13 # The container's, until it has the house's address.
tail=100.109.203.88
port=${MOVE_PORT:-enp0s31f6}
patience=${MOVE_PATIENCE:-1800} # Seconds that --back waits for the container to leave.
# Longer than the container needs to take the address, find that it can't answer there, and give it back.
give_up=45
unit=pihole-moves-out
log=/var/log/pihole-moves-out.log
normal_name=example.com
blocked_name=ad.doubleclick.net

fail() { echo "refused: $*" >&2; exit 1; }
say() { echo "$(date +%T) $*"; }
usage() { sed -n '8,14s/^# *//p' "$0" >&2; exit 2; }
problems=0
result() { if [ "$1" = yes ]; then echo "ok:      $2"; else echo "MISSING: $2"; problems=$((problems + 1)); fi; }
yes_if() { if "$@" >/dev/null 2>&1; then echo yes; else echo no; fi; }
has_address() { ip -4 -o address show | grep -F " inet $1/" >/dev/null; }
is_there() { ping -c 1 -W 1 "$1" >/dev/null 2>&1; }
# Nobody answers "who has this address". A ping makes the machine ask, and a refused ping still leaves a network card's
# address in the neighbour table.
is_free() {
    ! has_address "$1" || return 1
    ip neigh flush to "$1" dev "$port" 2>/dev/null || true
    ! ping -c 2 -i 0.5 -W 1 "$1" >/dev/null 2>&1 || return 1
    ! ip neigh show to "$1" dev "$port" | grep lladdr >/dev/null
}
ask() { dig +short +time=1 +tries=1 "@$1" "$2" A; }
answers() {
    ask "$1" "$normal_name" | grep -E '^[1-9][0-9]*(\.[0-9]+){3}$' >/dev/null && [ "$(ask "$1" "$blocked_name")" = 0.0.0.0 ]
}
wait_until() { # SECONDS COMMAND...
    local end=$((SECONDS + $1))
    until "${@:2}"; do [ $SECONDS -lt $end ] || return 1; sleep 0.5; done
}
stopped_here() { [ "$(docker container inspect -f '{{.State.Running}}' pihole 2>/dev/null)" = false ]; }
runs_here() { [ "$(docker container inspect -f '{{.State.Running}}' pihole 2>/dev/null)" = true ]; }
own_lookups() { getent ahostsv4 "$normal_name" >/dev/null; }
# The settings file with this machine's fixed home address. There has to be exactly one, with exactly one such line.
file_with() { # ADDRESS
    local files
    mapfile -t files < <(grep -lF "$1/24" /etc/netplan/*.yaml 2>/dev/null)
    [ "${#files[@]}" = 1 ] && [ "$(grep -cF "$1/24" "${files[0]}")" = 1 ] && echo "${files[0]}"
}
# Tells everyone at home which network card has the address now. Otherwise they go on asking the old one for a while.
announce() { # ADDRESS
    python3 - "$1" "$port" <<'PY' || true
import socket, sys, time
address = socket.inet_aton(sys.argv[1])
s = socket.socket(socket.AF_PACKET, socket.SOCK_RAW)
s.bind((sys.argv[2], 0))
card, everyone = s.getsockname()[4], b"\xff" * 6
for _ in range(3):
    s.send(everyone + card + b"\x08\x06\0\1\x08\0\6\4\0\1" + card + address + everyone + address)
    time.sleep(0.2)
PY
}
set_address() { # FROM TO
    local file
    file=$(file_with "$1") || return 1
    sed -i "s|${1//./\\.}/24|$2/24|" "$file" || return 1
    netplan apply || return 1
    # Removes the old one in case it stayed: two machines must never have it.
    ip address del "$1/24" dev "$port" 2>/dev/null || true
    wait_until 15 has_address "$2" && ! has_address "$1" || return 1
    announce "$2"
}

moved() {
    result "$(yes_if has_address "$new")" "this machine has the home address $new"
    result "$(yes_if test "$(yes_if has_address "$house")" = no)" "and no longer $house"
    result "$(yes_if answers "$house")" "the container answers and blocks on $house"
    result "$(yes_if own_lookups)" "this machine looks up names by itself"
    result "$(yes_if has_address "$tail")" "Tailscale is as it was"
}
not_moved() {
    result "$(yes_if has_address "$house")" "this machine has the home address $house"
    result "$(yes_if answers "$house")" "Pi-hole here answers and blocks on it"
    result "$(yes_if has_address "$tail")" "Tailscale has the address $tail"
}
ready_to_move() {
    not_moved
    result "$(yes_if is_free "$new")" "nothing at home uses $new"
    result "$(yes_if answers "$spare")" "the new container answers and blocks on $spare"
}

move_out() {
    say "Leaving $house for $new. Whoever asks $house for names gets no answer now."
    if set_address "$house" "$new"; then
        if wait_until "$give_up" answers "$house"; then
            say "The container answers on $house. Names work again."
            docker stop pihole >/dev/null
            moved
            [ "$problems" -eq 0 ] || { say "Not everything is as it should be: see MISSING."; exit 1; }
            say "Done. Pi-hole here is stopped, with its data kept."
            exit 0
        fi
        say "The container does not answer on $house. Going back."
    else
        say "The address could not be changed. Going back."
    fi
    if ! has_address "$house" && ! wait_until 20 is_free "$house"; then
        say "SOMETHING ELSE HAS $house NOW, so this machine stays on $new. On pve2: bash pihole-switch.sh --back"
        say "Then here: sudo bash pihole-moves-out.sh --back"
        exit 1
    fi
    set_address "$new" "$house" || true
    wait_until 20 answers "$house" || true
    not_moved
    if [ "$problems" -eq 0 ]; then say "Everything is as it was before."; else say "IT IS NOT WORKING: see MISSING."; fi
    exit 1
}

move_back() {
    if stopped_here; then docker start pihole >/dev/null; fi
    say "Waiting until nothing answers on $house, for at most $((patience / 60)) minutes."
    # shellcheck disable=SC2317,SC2329 # wait_until calls it.
    left() { is_free "$house" && { [ "$container_off" = yes ] || is_there "$spare"; } && is_free "$house"; }
    if ! wait_until "$patience" left; then
        docker stop pihole >/dev/null
        say "The container did not leave $house. Nothing was changed."
        exit 1
    fi
    say "It is free. Taking it."
    set_address "$new" "$house" || true
    wait_until 60 answers "$house" || true
    not_moved
    [ "$problems" -eq 0 ] || { say "IT IS NOT WORKING: see MISSING."; exit 1; }
    say "Done. Pi-hole here answers the house again."
}

container_off=no
case "$#:$*" in
    0:) mode=check ;;
    1:--apply) mode=apply ;;
    1:--back) mode=back ;;
    "2:--back --container-off") mode=back container_off=yes ;;
    "2:--in-background apply") move_out ;;
    "2:--in-background back") move_back; exit ;;
    "2:--in-background back-container-off") container_off=yes; move_back; exit ;;
    *) usage ;;
esac

if [ "$mode" = check ]; then
    if has_address "$new"; then moved; else ready_to_move; fi
    echo "Nothing was changed."
    [ "$problems" -eq 0 ] || exit 3
    exit 0
fi

[ "$(id -u)" -eq 0 ] || fail "this needs sudo"
! systemctl is-active --quiet "$unit" || fail "it is busy already. See $log"
if [ "$mode" = apply ]; then
    if has_address "$new"; then moved; [ "$problems" -eq 0 ] || exit 1; echo "It was done already."; exit 0; fi
    ready_to_move
    result "$(yes_if runs_here)" "Pi-hole runs here in Docker"
    result "$(yes_if file_with "$house")" "one file in /etc/netplan sets $house"
else
    if has_address "$house"; then not_moved; [ "$problems" -eq 0 ] || exit 1; echo "It is back already."; exit 0; fi
    result "$(yes_if docker container inspect pihole)" "Pi-hole is still here in Docker"
    result "$(yes_if file_with "$new")" "one file in /etc/netplan sets $new"
    [ "$container_off" = no ] || mode=back-container-off
fi
[ "$problems" -eq 0 ] || fail "see MISSING above. Nothing was changed"

# In the background, and from a copy, so that a lost connection or a changed file can't stop it halfway.
install -m 700 "$0" /run/pihole-moves-out.sh
: >"$log"
chmod 600 "$log"
# shellcheck disable=SC2016 # The variable is for the shell inside.
systemd-run -q --unit="$unit" --collect -p "StandardOutput=append:$log" -p "StandardError=append:$log" \
    -E "MOVE_PORT=$port" -E "MOVE_PATIENCE=$patience" \
    /bin/bash -c '/bin/bash /run/pihole-moves-out.sh --in-background "$1" && echo "finished: well" || echo "finished: NOT well"' sh "$mode"
if [ "$mode" != apply ]; then echo "Now, on pve2: bash pihole-switch.sh --back"; fi
# Shows the log until the last line is there.
tail -n +1 -f "$log" &
showing=$!
while ! grep '^finished: ' "$log" >/dev/null && systemctl is-active --quiet "$unit"; do sleep 0.5; done
sleep 1
kill "$showing"
grep -x 'finished: well' "$log" >/dev/null
