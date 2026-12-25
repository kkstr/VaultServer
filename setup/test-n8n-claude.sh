#!/bin/bash
# Tests n8n-claude.sh by running it, with a stand-in for Claude. Only for GitHub Actions or a container, on a machine that is
# thrown away afterwards.
set -Eeuo pipefail
[ "${GITHUB_ACTIONS-}" = true ] || { echo "this changes the machine; it is only for GitHub Actions" >&2; exit 1; }
trap 'echo "failed at line $LINENO: $BASH_COMMAND" >&2' ERR
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
work=$(mktemp -d)
fails() { if "$@"; then echo "should have failed: $*" >&2; return 1; fi; }
step() { echo; echo "== $*"; }
script() { sudo bash "$work/script.sh" "$@"; }
ask() { ssh -n -i "$work/key" -o BatchMode=yes -o IdentitiesOnly=yes -o StrictHostKeyChecking=accept-new agent@127.0.0.1 "$@"; }

# From this machine instead of from home. The rest is the real script.
sed 's#^from=.*#from=127.0.0.1#; s#systemctl is-active --quiet agent-guard.service#true#' "$here/n8n-claude.sh" >"$work/script.sh"
id agent >/dev/null 2>&1 || sudo useradd --create-home --user-group --shell /bin/bash agent
sudo install -d -o agent -g agent -m 700 /home/agent/.ssh /home/agent/.local /home/agent/.local/bin
sudo tee /home/agent/.local/bin/claude >/dev/null <<'CLAUDE'
#!/bin/bash
[ -z "${ANTHROPIC_API_KEY-}" ] || { echo "an API key got through" >&2; exit 1; }
printf '{"result":"ready","tools":"%s","token":"%s","folder":"%s","question":"%s"}\n' \
    "$(for ((i = 1; i < $#; i++)); do if [ "${!i}" = --tools ]; then j=$((i + 1)); echo "[${!j}]"; fi; done)" \
    "${CLAUDE_CODE_OAUTH_TOKEN-}" "$(ls -A)" "$(cat)"
CLAUDE
sudo chmod 755 /home/agent/.local/bin/claude

step "Checking changes nothing"
fails bash "$work/script.sh"
fails test -e /usr/local/bin/n8n-claude

step "Set it up, twice"
for _ in 1 2; do script --apply; done
fails script
echo 'not a token' | fails script --token
echo 'sk-ant-oat01-test_TOKEN-1' | script --token
script --new-key >"$work/said"
(umask 077; sed -n '/^-----BEGIN/,/^-----END/p' "$work/said" >"$work/key")
script

step "What n8n sends is a question, never a command"
ask "cd / ; What is 6 * 7?" | tee "$work/answer"
grep -F '"question":"What is 6 * 7?"' "$work/answer"
grep -F '"tools":"[]"' "$work/answer"
grep -F '"token":"sk-ant-oat01-test_TOKEN-1"' "$work/answer"
grep -F '"folder":""' "$work/answer"
ask "cd / ; hello; touch $work/x \$(touch $work/y) && id" >"$work/answer"
grep -F 'touch' "$work/answer"
fails grep 'uid=' "$work/answer"
fails ls "$work/x"; fails ls "$work/y"
fails ask

step "No tunnel, and an old key stops working"
fails ssh -i "$work/key" -o BatchMode=yes -o ExitOnForwardFailure=yes -o IdentitiesOnly=yes -W 127.0.0.1:22 agent@127.0.0.1 </dev/null
script --new-key >/dev/null
fails ask "hello"
echo; echo "all passed"
