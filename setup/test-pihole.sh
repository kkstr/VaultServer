#!/bin/bash
# Tests docker.sh and pihole.sh by running them. Only for GitHub Actions, on a machine that is thrown away afterwards.
# The machine gets the Dell's two addresses, and a second network namespace plays a computer at home.
# shellcheck disable=SC2024 # The output files are meant to belong to the user who runs the test.
set -Eeuo pipefail
[ "${GITHUB_ACTIONS-}" = true ] || { echo "this changes the machine; it is only for GitHub Actions" >&2; exit 1; }
trap 'echo "failed at line $LINENO: $BASH_COMMAND" >&2' ERR
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
script=$here/pihole.sh
secret=/etc/vaultserver/pihole-password
home=192.168.0.110
tail=100.109.203.88
work=$(mktemp -d)
fails() { if "$@"; then echo "should have failed: $*" >&2; return 1; fi; }
step() { echo; echo "== $*"; }
nothing_made() {
    if command -v docker >/dev/null; then
        fails sudo docker container inspect pihole
        fails sudo docker volume inspect pihole_etc
    fi
    fails sudo test -e "$secret"
    fails test -e /etc/sysctl.d/60-pihole.conf
}
# Runs the script in a terminal and types the given password at its prompts. Everything on screen goes to a file.
in_terminal() { # OUTPUT-FILE PASSWORD SCRIPT ARGUMENTS
    local out=$1
    PASSWORD=$2 expect "$here/test-pihole.exp" "${@:3}" > "$out" 2>&1 || { cat "$out" >&2; return 1; }
}
# The password goes to curl on standard input, so it is not on a command line.
login() { # PASSWORD
    printf '{"password":"%s"}' "$1" | curl -s -X POST --data-binary @- "http://$home:8080/api/auth" | grep '"valid":true' >/dev/null
}
absent() { # TEXT FILE...
    if grep -qF -f <(printf '%s\n' "$1") "${@:2}"; then echo "the password is in: ${*:2}" >&2; return 1; fi
}
client() { sudo ip netns exec client "$@"; }
addresses_up() {
    sudo ip address replace "$home/24" dev home0
    sudo ip address replace "$tail/32" dev tailscale0
    sudo ip link set tailscale0 up
    client ip route replace default via "$home"
}
addresses_down() {
    sudo ip address del "$home/24" dev home0
    sudo ip address del "$tail/32" dev tailscale0
}
own_dns() {
    cat /etc/resolv.conf
    resolvectl dns | grep -v -e docker -e '(br-' -e veth -e home0
    sudo ss -Hlntu 'sport = :53' | awk '$5 ~ /^127/ { print $1, $5 }' | sort
}

step "A home network with one computer on it, and a Tailscale address"
sudo ip netns add client
sudo ip link add home0 type veth peer name eth0 netns client
sudo ip link set home0 up
client ip address add 192.168.0.50/24 dev eth0
client ip link set eth0 up
client ip link set lo up
ip link show tailscale0 >/dev/null 2>&1 || sudo ip link add tailscale0 type dummy
addresses_up
# A second range on the Tailscale interface, for the checks of the user agent.
sudo ip address add 100.99.99.1/24 dev tailscale0

step "The user agent, as on the Dell"
ssh-keygen -q -t ed25519 -N '' -C test -f "$work/key"
sudo bash "$here/agent-user.sh" --apply --key "$work/key.pub" --from 127.0.0.1
as_agent() { ssh -i "$work/key" -o BatchMode=yes -o IdentitiesOnly=yes -o StrictHostKeyChecking=accept-new agent@127.0.0.1 "$@"; }
blocked() { sudo nft list table inet agent_guard | sed -n 's/.*counter packets \([0-9]*\).*/\1/p'; }
agent_is_kept_out() {
    [ "$(as_agent id -un)" = agent ]
    fails as_agent sudo -n true
    fails as_agent tailscale status
    local before
    before=$(blocked)
    fails as_agent "timeout 3 bash -c 'echo > /dev/tcp/100.99.99.2/22'"
    [ "$(blocked)" -gt "$before" ]
}
agent_is_kept_out
own_dns_before=$(own_dns)
echo "$own_dns_before"

step "Checking changes nothing"
status=0
bash "$here/docker.sh" > "$work/check" || status=$?
[ "$status" = 3 ]
status=0
sudo bash "$script" > "$work/check" || status=$?
cat "$work/check"
[ "$status" = 3 ]
# systemd-resolved holds 127.0.0.53 here as on the Dell, and that is not in the way.
grep -q "ok:      port 53/udp on $home is free" "$work/check"
fails command -v docker
nothing_made

step "Something else on one of the ports, or an address missing: refused, and nothing changes"
for listener in "udp $home 53" "tcp $tail 53" "tcp 0.0.0.0 8080"; do
    read -r protocol address port <<<"$listener"
    sudo python3 -c "
import socket, time
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM if '$protocol' == 'udp' else socket.SOCK_STREAM)
s.bind(('$address', $port))
if '$protocol' == 'tcp': s.listen()
time.sleep(30)" &
    sleep 1
    fails sudo bash "$script" --apply > "$work/busy"
    grep -q "MISSING: port $port" "$work/busy"
    nothing_made
    sudo pkill -f 'time.sleep\(30\)'
    wait || true
done
sudo ip address del "$tail/32" dev tailscale0
fails sudo bash "$script" --apply > "$work/busy"
grep -q "MISSING: this machine has the address $tail" "$work/busy"
addresses_up
fails sudo setsid -w bash "$script" --apply
fails command -v docker
nothing_made

step "One command installs Docker and Pi-hole, with a typed password"
typed="ci-typed-$RANDOM-$RANDOM"
in_terminal "$work/first" "$typed" "$script" --apply
cat "$work/first"
grep -q 'ok:      the user agent is still kept off Tailscale' "$work/first"
login "$typed"
fails login "wrong-$typed"
[ "$(sudo stat -c '%a %U' "$secret")" = "600 root" ]
[ "$(curl -s -o /dev/null -w '%{http_code}' "http://$home:8080/api/stats/summary")" = 401 ]
[ "$(own_dns)" = "$own_dns_before" ]
agent_is_kept_out
fails as_agent docker ps

step "Run again, with no terminal, and check"
started=$(sudo docker inspect -f '{{.State.StartedAt}}' pihole)
sudo setsid -w bash "$script" --apply > "$work/second"
sudo bash "$here/docker.sh" --apply
bash "$here/docker.sh"
[ "$(sudo docker inspect -f '{{.State.StartedAt}}' pihole)" = "$started" ]
sudo bash "$script" > "$work/third"
login "$typed"

step "A computer at home is answered, and seen by its own address"
[ "$(client dig +short +time=5 "@$home" ad.doubleclick.net)" = 0.0.0.0 ]
client dig +short +time=5 "@$home" example.org | grep . >/dev/null
client dig +short +time=5 +tcp "@$tail" example.net | grep . >/dev/null
sudo docker exec pihole grep -F 'example.org from 192.168.0.50' /var/log/pihole/pihole.log

step "Not open on any other address"
published=$(sudo docker port pihole | awk '{print $3}' | sort -u)
[ "$published" = "$(printf '%s\n' "$tail:53" "$tail:8080" "$home:53" "$home:8080" | sort)" ]
[ -z "$(sudo ss -Hln6tu '( sport = :53 or sport = :8080 )' | grep -v -F '[::1]' || true)" ]
# Another address of this machine, such as a public one would be.
sudo ip address add 10.53.0.1/32 dev home0
fails client dig +short +time=2 +tries=1 @10.53.0.1 example.com
sudo ip address del 10.53.0.1/32 dev home0

step "The limits are in place, and the capabilities are enough for what it does later"
[ "$(sudo docker inspect -f '{{.HostConfig.Memory}} {{.HostConfig.NanoCpus}} {{.HostConfig.PidsLimit}}' pihole)" = "536870912 1000000000 300" ]
sudo docker exec pihole pihole -g
sudo docker exec pihole logrotate -f /etc/logrotate.d/pihole
sudo docker logs pihole > "$work/log" 2>&1
fails grep -Ei 'operation not permitted|permission denied|unable to set capabilities' "$work/log"

# Stopping and starting Docker is what a restart of the machine does to the container.
restart_without_addresses() {
    sudo systemctl stop docker.socket docker
    addresses_down
    sudo systemctl start docker
    sleep 20
}
is_running() { [ "$(sudo docker inspect -f '{{.State.Running}}' pihole)" = true ]; }

step "Without the setting, a start before the addresses are there leaves it down for good"
sudo sysctl -qw net.ipv4.ip_nonlocal_bind=0
restart_without_addresses
addresses_up
sleep 20
fails is_running

step "With it, as read at boot, it starts and answers once the addresses are there"
sudo sysctl --system >/dev/null
[ "$(cat /proc/sys/net/ipv4/ip_nonlocal_bind)" = 1 ]
sudo bash "$script" --apply > "$work/again"
restart_without_addresses
is_running
addresses_up
for _ in $(seq 30); do
    if sudo bash "$script" > "$work/restarted"; then break; fi
    sleep 3
done
sudo bash "$script"
[ "$(client dig +short +time=5 "@$home" ad.doubleclick.net)" = 0.0.0.0 ]
login "$typed"
agent_is_kept_out

step "A new password, made by the script"
in_terminal "$work/new" "" "$script" --apply --new-password
made=$(tr -d '\r' < "$work/new" | sed -n 's/^    \([A-Za-z2-9]\{20\}\)$/\1/p')
[ "${#made}" -eq 20 ]
[ "$(grep -cF "$made" "$work/new")" = 1 ]
login "$made"
fails login "$typed"

step "No password in the output, the logs or the container's settings"
sudo docker logs pihole > "$work/log" 2>&1
sudo docker inspect pihole > "$work/inspect"
absent "$typed" "$work/first" "$work/second" "$work/third" "$work/again" "$work/new" "$work/log" "$work/inspect"
absent "$made" "$work/log" "$work/inspect"
fails grep -i 'random password' "$work/log"

step "A new image that doesn't answer: the one from before comes back by itself"
good=$(sudo docker inspect -f '{{.Image}}' pihole)
# shellcheck disable=SC2016 # It is the text in compose.yaml that is looked for.
image=$(sed -n 's/^    image: ${PIHOLE_IMAGE:-\(.*\)}$/\1/p' "$here/../services/pihole/compose.yaml")
[ -n "$image" ]
mkdir "$work/upgrade"
cp -r "$here" "$here/../services" "$work/upgrade/"
sed -i 's|:-pihole/pihole[^}]*}|:-stand-in/pihole:broken}|' "$work/upgrade/services/pihole/compose.yaml"
# One that stops at once, and one that runs without ever answering.
for entrypoint in '["false"]' '["sleep", "infinity"]'; do
    printf 'FROM %s\nENTRYPOINT %s\n' "$image" "$entrypoint" | sudo docker build -q -t stand-in/pihole:broken -
    fails sudo setsid -w bash "$work/upgrade/setup/pihole.sh" --apply > "$work/out" 2>&1
    cat "$work/out"
    grep -q 'the one from before is running again' "$work/out"
    [ "$(sudo docker inspect -f '{{.Image}}' pihole)" = "$good" ]
    sudo bash "$script" > "$work/out"
    [ "$(client dig +short +time=5 "@$home" ad.doubleclick.net)" = 0.0.0.0 ]
    login "$made"
done

step "The previous image by hand, as README says"
sudo env PIHOLE_IMAGE=stand-in/pihole:broken docker compose -f "$here/../services/pihole/compose.yaml" up -d --force-recreate
fails sudo bash "$script" > "$work/out"
# shellcheck disable=SC2016 # The backticks are Markdown's, not a command.
sed -n '/<!-- previous image: test-pihole.sh runs this block -->/,/^```$/p' "$here/../services/pihole/README.md" |
    sed '1,/^```bash$/d; /^```$/d' | sed "s|~/VaultServer|$here/..|" > "$work/previous.sh"
bash -e "$work/previous.sh"
for _ in $(seq 60); do
    if sudo bash "$script" > "$work/out"; then break; fi
    sleep 2
done
sudo bash "$script"
[ "$(sudo docker inspect -f '{{.Image}}' pihole)" = "$good" ]

step "Removing it, as README says"
sudo docker compose -f "$here/../services/pihole/compose.yaml" down --volumes
sudo rm -r /etc/vaultserver /etc/sysctl.d/60-pihole.conf
sudo sysctl -qw net.ipv4.ip_nonlocal_bind=0
nothing_made

step "A start that fails leaves nothing of Pi-hole behind"
cp -r "$here" "$here/../services" "$work/"
sed -i 's/^    restart: unless-stopped$/&\n    entrypoint: ["false"]/' "$work/services/pihole/compose.yaml"
fails in_terminal "$work/broken" "$typed" "$work/setup/pihole.sh" --apply
grep -q 'Taking down what this run made' "$work/broken"
absent "$typed" "$work/broken"
nothing_made

echo; echo "ALL PASSED"
