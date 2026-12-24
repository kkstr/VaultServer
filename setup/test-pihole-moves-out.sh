#!/bin/bash
# Tests pihole-moves-out.sh by running it, with a real Pi-hole in Docker and a made-up home. Only for GitHub Actions, on a
# machine that is thrown away afterwards. The network namespace "box" plays Pi-hole's own container and its script
# proxmox/pihole-switch.sh, and "client" plays a computer at home.
# shellcheck disable=SC2024 # The output files are meant to belong to the user who runs the test.
set -Eeuo pipefail
[ "${GITHUB_ACTIONS-}" = true ] || { echo "this changes the machine; it is only for GitHub Actions" >&2; exit 1; }
trap 'echo "failed at line $LINENO: $BASH_COMMAND" >&2; sudo cat /var/log/pihole-moves-out.log; ip -br address; sudo cat /etc/netplan/50-home.yaml' ERR
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
script=$here/pihole-moves-out.sh
house=192.168.0.110 new=192.168.0.12 spare=192.168.0.13 tail=100.109.203.88
export MOVE_PORT=home0 MOVE_PATIENCE=25
work=$(mktemp -d)
step() { echo; echo "== $*"; }
fails() { if "$@"; then echo "should have failed: $*" >&2; return 1; fi; }
move() { sudo --preserve-env=MOVE_PORT,MOVE_PATIENCE bash "$script" "$@"; }
box() { sudo ip netns exec box "$@"; }
client() { sudo ip netns exec client "$@"; }
mine() { ip -4 -o address show dev home0 | awk '{print $4}' | paste -sd' '; }
box_has() { box ip -4 -o address show dev eth0 | awk '{print $4}' | paste -sd' '; }
runs() { [ "$(sudo docker inspect -f '{{.State.Running}}' pihole)" = true ]; }
# What a computer at home gets, and from which network card.
blocked_by() { # BOX-OR-HERE
    client ip neigh flush all
    [ "$(client dig +short +time=2 +tries=2 "@$house" ad.doubleclick.net)" = 0.0.0.0 ]
    local card
    if [ "$1" = box ]; then card=$(box cat /sys/class/net/eth0/address); else card=$(cat /sys/class/net/home0/address); fi
    client ip neigh show "$house" | grep "$card" >/dev/null
}
# Waits for the address to be free as the real one does, then takes it.
box_takes() {
    box bash -c "until ping -c1 -W1 $new >/dev/null && arping -D -q -c 2 -w 2 -I eth0 $house; do sleep 0.3; done
        ip address replace $house/24 dev eth0; ip address del $spare/24 dev eth0; arping -U -q -c 1 -I eth0 $house" &
    taker=$!
}
box_leaves() { box bash -c "ip address replace $spare/24 dev eth0; ip address del $house/24 dev eth0"; }
as_before() { [ "$(mine)" = "$house/24" ] && runs && blocked_by here && sudo cmp "$work/netplan" /etc/netplan/50-home.yaml; }

step "The made-up home, with a Tailscale address and a fixed home address from netplan"
sudo ip link add lan type bridge forward_delay 0
sudo ip link set lan up
sudo ip link add home0 type veth peer name lan0
sudo ip link set lan0 master lan up
for name in box client; do
    sudo ip netns add $name
    sudo ip link add "to-$name" type veth peer name eth0 netns $name
    sudo ip link set "to-$name" master lan up
    sudo ip netns exec $name ip link set lo up
    sudo ip netns exec $name ip link set eth0 up
done
# Docker filters what goes over bridges. At home that is done by nothing.
sudo sysctl -qw net.bridge.bridge-nf-call-iptables=0 || true
# As systemd sets it: without this, removing the first address takes the second one with it.
box sysctl -qw net.ipv4.conf.all.promote_secondaries=1
box ip address add "$spare/24" dev eth0
client ip address add 192.168.0.50/24 dev eth0
sudo ip link add tailscale0 type dummy
sudo ip address add "$tail/32" dev tailscale0
sudo ip link set tailscale0 up
printf 'network:\n  version: 2\n  ethernets:\n    home0:\n      dhcp4: false\n      addresses:\n        - %s/24\n' "$house" |
    sudo tee /etc/netplan/50-home.yaml >/dev/null
sudo chmod 600 /etc/netplan/50-home.yaml
sudo cp /etc/netplan/50-home.yaml "$work/netplan"
sudo netplan apply
for _ in $(seq 20); do if [ "$(mine)" = "$house/24" ]; then break; fi; sleep 1; done
[ "$(mine)" = "$house/24" ]
PASSWORD=ci-typed-$RANDOM-$RANDOM expect "$here/test-pihole.exp" "$here/pihole.sh" --apply >"$work/pihole" 2>&1 || { cat "$work/pihole"; false; }

step "Without the container: refused, and nothing changes"
fails move --apply
as_before
cat >"$work/dns.py" <<'PY'
import socket, struct
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
s.bind(("", 53))
while True:
    q, who = s.recvfrom(2000)
    end = q.index(b"\0", 12) + 5
    address = "0.0.0.0" if b"doubleclick" in q else "192.0.2.80"
    s.sendto(q[:2] + b"\x81\x80\0\1\0\1\0\0\0\0" + q[12:end] + b"\xc0\x0c\0\1\0\1\0\0\0\2\0\4" + socket.inet_aton(address), who)
PY
start_dns() { box python3 "$work/dns.py" & sleep 1; }
start_dns

step "Checking changes nothing"
move
as_before

step "$new is in use: refused"
client ip address add "$new/24" dev eth0
fails move --apply
client ip address del "$new/24" dev eth0
as_before

step "The container never takes the address: everything goes back by itself"
before=$SECONDS
fails move --apply
echo "It took $((SECONDS - before)) s."
as_before
sudo grep "Everything is as it was before" /var/log/pihole-moves-out.log

step "Something else takes it and doesn't answer: this machine doesn't take it back"
box bash -c "until arping -D -q -c 2 -w 2 -I eth0 $house; do sleep 0.3; done
    iptables -I INPUT -d $house -j DROP; ip address add $house/32 dev lo" &
taker=$!
fails move --apply
wait $taker
box ip address show dev lo | grep -F "$house/32"
[ "$(mine)" = "$new/24" ]
runs
sudo grep "SOMETHING ELSE HAS" /var/log/pihole-moves-out.log
box ip address del "$house/32" dev lo
box iptables -F
move --back
as_before

# Asks all the time, as a computer at home does, and says for how long nothing came.
watch_start() {
    client bash -c "while :; do date +%s; dig +short +time=1 +tries=1 @$house ad.doubleclick.net | grep -x 0.0.0.0 || echo none; done" >"$work/seen" &
    watcher=$!
}
watch_end() {
    sleep 3
    sudo pkill -f 'while :; do date' || true
    wait $watcher || true
    echo "Seconds without an answer: $(paste - - <"$work/seen" | awk '$2 == "none" { if (!a) a = $1; b = $1 } END { print a ? b - a + 1 : 0 }')"
    tail -4 "$work/seen" | grep -x 0.0.0.0 >/dev/null
}

step "The switch, seen from a computer at home"
watch_start
box_takes
move --apply
wait $taker
watch_end
[ "$(mine)" = "$new/24" ]
[ "$(box_has)" = "$house/24" ]
fails runs
blocked_by box
sudo docker volume inspect pihole_etc >/dev/null
move
move --apply # Again: it was done already.

step "It stays so when the network and Docker start again"
sudo systemctl restart docker
sudo netplan apply
sleep 5
[ "$(mine)" = "$new/24" ]
fails runs

step "Going back: not while the container has the address"
fails move --back
[ "$(mine)" = "$new/24" ]
fails runs
blocked_by box

step "Going back"
watch_start
(sleep 8; box_leaves) &
move --back
watch_end
as_before
move --back # Again: it is back already.

step "A lost connection halfway does no harm"
box_takes
sudo --preserve-env=MOVE_PORT,MOVE_PATIENCE setsid bash "$script" --apply >"$work/lost" 2>&1 &
for _ in $(seq 100); do if sudo grep -q 'gets no answer now' /var/log/pihole-moves-out.log && ! sudo grep -q finished /var/log/pihole-moves-out.log; then break; fi; sleep 0.2; done
sudo pkill -KILL -f "^bash $script --apply"
wait $taker
for _ in $(seq 60); do if sudo grep -q '^finished: well' /var/log/pihole-moves-out.log; then break; fi; sleep 1; done
move

step "The container is off for good: back without it"
box ip link set eth0 down
fails move --back
move --back --container-off
as_before

echo; echo "ALL PASSED"
