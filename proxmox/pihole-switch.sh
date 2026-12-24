#!/bin/bash
# Gives Pi-hole's container the address that the whole house asks for names, or gives it up again. Run it as root
# on the node that has the container, pve2.
# It is one half: the other is setup/pihole-moves-out.sh on vault, which leaves that address. This half starts FIRST.
#
#   bash pihole-switch.sh            check only, changes nothing (the default)
#   bash pihole-switch.sh --take     wait until vault has left the address, then take it. Carries on by itself in the
#                                    background, so it doesn't matter if the connection is lost
#   bash pihole-switch.sh --back     go back to the spare address, so that vault can have the other one again
#   bash pihole-switch.sh --cancel   stop waiting
#   bash pihole-switch.sh --log      what the last --take did
#
# It never takes an address that something answers on. It also wants to see vault on its new address first: a vault that
# is only restarting would come back on the old one. If Pi-hole then doesn't answer, it gives the address back, and
# vault takes it again by itself.
# Exit status: 0 all is as it should be, 3 something is missing (check only), 1 refused or failed.
set -euo pipefail
export LC_ALL=C

id=110
# The variables are only for rehearsing with other addresses.
house=${SWITCH_HOUSE:-192.168.0.110}
spare=${SWITCH_SPARE:-192.168.0.13}
vault=${SWITCH_VAULT:-192.168.0.12} # Where vault goes. The same address is in setup/pihole-moves-out.sh.
patience=${SWITCH_PATIENCE:-1800}   # Seconds to wait for vault to leave.
gateway=192.168.0.1
settings=/etc/pve/lxc/$id.conf # Only what is on this node.
unit=pihole-switch
log=/var/log/pihole-switch.log
normal_name=example.com
blocked_name=ad.doubleclick.net

fail() { echo "refused: $*" >&2; exit 1; }
say() { echo "$(date +%T) $*"; }
problems=0
result() { if [ "$1" = yes ]; then echo "ok:      $2"; else echo "MISSING: $2"; problems=$((problems + 1)); fi; }
yes_if() { if "$@" >/dev/null 2>&1; then echo yes; else echo no; fi; }
# The same as "pct exec" and "pct config", which need over a second each, and names in the house are gone meanwhile.
inside() { lxc-attach -n "$id" -- "$@"; }
address_now() { sed -n 's/^net0:.*[:,]ip=\([0-9.]*\)\/.*/\1/p' "$settings"; }
ours() { grep -sx 'hostname: pihole' "$settings" >/dev/null; }
running() { [ "$(pct status "$id")" = "status: running" ]; }
# Asks everyone at home "who has this address", from the container itself. No answer to any of these: free.
is_free() { inside arping -D -q -c "${2-3}" -w "${2-3}" -I eth0 "$1"; }
is_there() { ping -c 1 -W 1 "$1" >/dev/null 2>&1; }
ask() { dig +short +time=1 +tries=1 "@$1" "$2" A; }
answers() {
    ask "$1" "$normal_name" | grep -E '^[1-9][0-9]*(\.[0-9]+){3}$' >/dev/null && [ "$(ask "$1" "$blocked_name")" = 0.0.0.0 ]
}
wait_until() { # SECONDS COMMAND...
    local end=$((SECONDS + $1))
    until "${@:2}"; do [ $SECONDS -lt $end ] || return 1; sleep 0.5; done
}
# In a cluster without enough machines on, Proxmox refuses every change of settings.
can_save() { ! grep -E '"quorate": *0' /etc/pve/.members >/dev/null; }
waiting() { systemctl is-active --quiet "$unit"; }

# Changes the container's address while it runs, and tells everyone at home which network card has it now.
move_to() {
    local net
    net=$(sed -n 's/^net0: //p' "$settings" | sed "s/\(^\|,\)ip=[^,]*/\1ip=$1\/24/; s/\(^\|,\)gw=[^,]*/\1gw=$gateway/")
    pct set "$id" --net0 "$net" >/dev/null || return 1
    inside arping -U -q -c 2 -I eth0 "$1" || true
}
# For when that fails: at least this container must not keep an address that vault will take.
drop() { # FROM TO
    inside ip address replace "$2/24" dev eth0 || true
    inside ip address del "$1/24" dev eth0 || true
    say "PROXMOX COULD NOT SAVE THIS. The container left $1, but has it again after a restart. Run: pihole-switch.sh --back"
}
has_only() { [ "$(inside ip -4 -o address show dev eth0 | awk '{print $4}')" = "$1/24" ]; }

check() {
    local now
    now=$(address_now)
    result "$(yes_if running)" "the container is running"
    result "$(yes_if can_save)" "Proxmox can save settings"
    result "$(yes_if has_only "$now")" "it has the address $now, and no other"
    result "$(yes_if answers "$now")" "it answers and blocks there"
    if [ "$now" = "$house" ]; then
        result "$(yes_if is_free "$house")" "nothing else has the address $house"
    else
        echo "note:    the house asks $house, so nobody uses this one yet"
        if waiting; then echo "note:    it is waiting to take $house"; fi
    fi
}

take() {
    trap 'say "It stopped before the end."' ERR
    say "Waiting for $house to be free and vault to be on $vault, for at most $((patience / 60)) minutes."
    # shellcheck disable=SC2317,SC2329 # wait_until calls it.
    left() { can_save && is_free "$house" 1 && is_there "$vault" && is_free "$house" 2; }
    if ! wait_until "$patience" left; then
        say "Vault did not leave $house. Nothing was changed."
        exit 1
    fi
    say "It is free. Taking it."
    if move_to "$house" && has_only "$house" && wait_until 12 answers "$house" && is_free "$house" 1; then
        say "Done: Pi-hole answers and blocks on $house."
        exit 0
    fi
    say "Pi-hole does not answer there, or something else has the address too. Giving it back."
    move_to "$spare" || drop "$house" "$spare"
    say "The container is on $spare again. Vault takes $house back by itself."
    exit 1
}

command -v pct >/dev/null || fail "this runs on a Proxmox node"
[ "$(id -u)" -eq 0 ] || fail "this needs root"
ours || fail "container $id is not on this node, or is not Pi-hole"
mode=${1-}
[ $# -le 1 ] || mode=wrong
case $mode in
    '')
        check
        echo "Nothing was changed."
        [ "$problems" -eq 0 ] || exit 3 ;;
    --take)
        ! waiting || fail "it is waiting already. See --log"
        [ "$(address_now)" != "$house" ] || { check; [ "$problems" -eq 0 ]; exit; }
        check
        [ "$problems" -eq 0 ] || fail "see MISSING above. Nothing was changed"
        : >"$log"
        # A copy, so that it doesn't matter what happens to this file or this connection.
        install -m 700 "$0" /run/pihole-switch.sh
        systemd-run -q --collect --unit="$unit" -p "StandardOutput=append:$log" -p "StandardError=append:$log" \
            -E "SWITCH_HOUSE=$house" -E "SWITCH_SPARE=$spare" -E "SWITCH_VAULT=$vault" -E "SWITCH_PATIENCE=$patience" \
            /bin/bash /run/pihole-switch.sh --wait-and-take
        echo "It waits in the background, for at most $((patience / 60)) minutes. Now run setup/pihole-moves-out.sh --apply on vault."
        echo "What it does: bash $0 --log" ;;
    --wait-and-take) take ;;
    --back)
        ! waiting || systemctl stop "$unit"
        if [ "$(address_now)" != "$spare" ]; then
            [ "$(yes_if has_only "$spare")" = yes ] || is_free "$spare" || fail "something at home already uses $spare"
            move_to "$spare" || { drop "$house" "$spare"; exit 1; }
        fi
        wait_until 12 answers "$spare" || true
        check
        [ "$problems" -eq 0 ] || fail "not everything is as it should be"
        echo "Now nobody answers on $house until vault takes it." ;;
    --cancel)
        ! waiting || systemctl stop "$unit"
        echo "It is not waiting. The container is on $(address_now)." ;;
    --log) cat "$log" ;;
    *) sed -n '6,11s/^# *//p' "$0" >&2; exit 2 ;;
esac
