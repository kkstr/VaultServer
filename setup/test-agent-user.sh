#!/bin/bash
# Tests agent-user.sh by running it. Only for GitHub Actions, on a machine that is thrown away afterwards.
set -Eeuo pipefail
[ "${GITHUB_ACTIONS-}" = true ] || { echo "this changes the machine; it is only for GitHub Actions" >&2; exit 1; }
trap 'echo "failed at line $LINENO: $BASH_COMMAND" >&2' ERR
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
work=$(mktemp -d)
fails() { if "$@"; then echo "should have failed: $*" >&2; return 1; fi; }
step() { echo; echo "== $*"; }
as_agent() { ssh -i "$work/key" -o BatchMode=yes -o IdentitiesOnly=yes -o StrictHostKeyChecking=accept-new agent@127.0.0.1 "$@"; }
blocked() { sudo nft list table inet agent_guard | sed -n 's/.*counter packets \([0-9]*\).*/\1/p'; }
reach() { timeout 3 bash -c 'echo > /dev/tcp/100.99.99.2/22'; }
ssh-keygen -q -t ed25519 -N '' -C test -f "$work/key"
ip link show tailscale0 >/dev/null 2>&1 || sudo ip link add tailscale0 type dummy
sudo ip address add 100.99.99.1/24 dev tailscale0
sudo ip link set tailscale0 up

step "Checking changes nothing"
fails bash "$here/agent-user.sh"
fails id agent
fails sudo bash "$here/agent-user.sh" --apply
echo "not a key" > "$work/bad.pub"
fails sudo bash "$here/agent-user.sh" --apply --key "$work/bad.pub"
fails id agent

step "Make the user, twice"
for _ in 1 2; do sudo bash "$here/agent-user.sh" --apply --key "$work/key.pub" --from 127.0.0.1; done
bash "$here/agent-user.sh"

limits() {
    [ "$(as_agent id -un)" = agent ]
    fails as_agent sudo -n true
    fails as_agent tailscale status
    fails as_agent timeout 5 tailscale nc 100.99.99.2 22
    # Refused by the socket itself, and not only because this machine isn't signed in.
    local answer
    answer=$(as_agent tailscale status 2>&1 || true)
    grep -qi 'permission denied' <<<"$answer"
    # Other users keep their access. Not signed in is an answer from Tailscale, unlike being refused.
    test -r /run/tailscale/tailscaled.sock
    local before after
    before=$(blocked)
    fails reach
    [ "$(blocked)" = "$before" ]
    fails as_agent "timeout 3 bash -c 'echo > /dev/tcp/100.99.99.2/22'"
    after=$(blocked)
    [ "$after" -gt "$before" ]
}
step "It is kept out"
limits
# Its own machine's Tailscale address still works, which is where the vault will listen.
as_agent "timeout 3 bash -c 'echo > /dev/tcp/100.99.99.1/22'"
# Ordinary network use is untouched.
as_agent curl -fsS -o /dev/null https://github.com

step "And stays out when Tailscale restarts"
sudo systemctl restart tailscaled
stat -c '%a %U:%G %n' /run/tailscale
[ "$(stat -c '%a %G' /run/tailscale)" = "705 agent" ]
ip link show tailscale0 >/dev/null 2>&1 || sudo ip link add tailscale0 type dummy
sudo ip address replace 100.99.99.1/24 dev tailscale0
sudo ip link set tailscale0 up
limits

step "The key works from nowhere else"
sudo bash "$here/agent-user.sh" --apply --key "$work/key.pub"
fails as_agent true

step "A user with more rights is refused"
sudo usermod -aG sudo agent
fails bash "$here/agent-user.sh"
fails sudo bash "$here/agent-user.sh" --apply --key "$work/key.pub"

echo; echo "ALL PASSED"
