#!/bin/bash
# Lets n8n ask Claude Code on this machine a question, with k's Claude subscription. n8n gets an SSH key that can do that one
# thing: whatever it sends is the question, never a command. Claude answers as the user "agent" and has no tools, so it can't
# read files, run anything or reach the vault. It is safe to run twice.
#
#   bash n8n-claude.sh                    check only, changes nothing (the default)
#   sudo bash n8n-claude.sh --apply       install Claude Code for "agent", and the program that n8n starts
#   sudo bash n8n-claude.sh --token       asks for the token of "claude setup-token", without showing it
#   sudo bash n8n-claude.sh --new-key     make n8n's key and show it once. An older one stops working
#
# Needs the user "agent": see agent-user.sh. Exit status: 0 all is as it should be, 3 something is missing (check only),
# 1 refused or failed.
set -euo pipefail
export LC_ALL=C
export PATH="$PATH:/usr/local/sbin:/usr/sbin:/sbin"

user=agent
home=/home/$user
claude=$home/.local/bin/claude
program=/usr/local/bin/n8n-claude
token=$home/.claude-token
keys=$home/.ssh/authorized_keys2 # Its own file, because agent-user.sh replaces the other one.
from=192.168.0.0/24

fail() { echo "refused: $*" >&2; exit 1; }
usage() { echo "usage: n8n-claude.sh [--apply | --token | --new-key]" >&2; exit 2; }
case "$#:${1-}" in
    0:) mode=check ;;
    1:--apply) mode=apply ;;
    1:--token) mode=token ;;
    1:--new-key) mode=key ;;
    *) usage ;;
esac

problems=0
result() { if [ "$1" = yes ]; then echo "ok:      $2"; else echo "MISSING: $2"; problems=$((problems + 1)); fi; }
yes_if() { if "$@" >/dev/null 2>&1; then echo yes; else echo no; fi; }
as_agent() { runuser -u "$user" -- env -i HOME="$home" PATH="$home/.local/bin:/usr/bin:/bin" LC_ALL=C.UTF-8 "$@"; }

program_text() {
    cat <<'END'
#!/bin/bash
# Written by VaultServer/setup/n8n-claude.sh. SSH starts it for n8n's key. What n8n sent is only ever text for Claude.
set -euo pipefail
export PATH="$HOME/.local/bin:/usr/bin:/bin"
question=${SSH_ORIGINAL_COMMAND-}
# n8n puts "cd FOLDER;" or "cd FOLDER &&" before what it sends.
if [[ $question =~ ^cd\ [^\;\&$'\n']*(\;|\&\&)[[:space:]]* ]]; then question=${question#"${BASH_REMATCH[0]}"}; fi
[ -n "$question" ] || { echo "no question" >&2; exit 2; }
# An API key would be used, and billed, instead of the subscription.
unset ANTHROPIC_API_KEY ANTHROPIC_AUTH_TOKEN
if [ -r "$HOME/.claude-token" ]; then CLAUDE_CODE_OAUTH_TOKEN=$(<"$HOME/.claude-token"); export CLAUDE_CODE_OAUTH_TOKEN; fi
# One at a time. The others wait.
exec 9>"$HOME/.n8n-claude.lock"
flock -w 900 9 || { echo "Claude is still busy with an earlier question" >&2; exit 75; }
empty=$(mktemp -d)
trap 'rm -rf "$empty"' EXIT
cd "$empty"
timeout 600 claude -p --output-format json --tools "" --strict-mcp-config --setting-sources "" \
    --disable-slash-commands --no-session-persistence <<<"$question" 9>&-
END
}
program_right() { [ "$(cat "$program")" = "$(program_text)" ] && [ "$(stat -c '%U %a' "$program")" = "root 755" ]; }
key_right() { [ "$(wc -l <"$keys")" = 1 ] && grep -qE "^restrict,from=\"$from\",command=\"$program\" ssh-ed25519 " "$keys"; }
token_there() { [ -s "$token" ] && [ "$(stat -c '%U %a' "$token")" = "$user 600" ]; }
reads_keys() { sshd -T | grep -E '^authorizedkeysfile .*\.ssh/authorized_keys2'; }

check() {
    result "$(yes_if id "$user")" "the user $user exists"
    result "$(yes_if systemctl is-active --quiet agent-guard.service)" "Tailscale's network is closed to $user"
    result "$(yes_if program_right)" "the program that n8n starts is the one here"
    if [ "$(id -u)" -ne 0 ]; then
        echo "note:    the rest can only be checked with sudo"
        return
    fi
    result "$(yes_if test -x "$claude")" "Claude Code is installed for $user"
    result "$(yes_if reads_keys)" "SSH reads the file with n8n's key"
    result "$(yes_if token_there)" "$user has a token for the Claude subscription (--token)"
    result "$(yes_if key_right)" "n8n has a key, only for this and only from home (--new-key)"
}

if [ "$mode" = check ]; then
    check
    echo "Nothing was changed."
    [ "$problems" -eq 0 ] || exit 3
    exit 0
fi

[ "$(id -u)" -eq 0 ] || fail "this needs sudo"
id "$user" >/dev/null 2>&1 || fail "the user $user is missing: see agent-user.sh"
systemctl is-active --quiet agent-guard.service || fail "$user isn't kept off Tailscale: see agent-user.sh"

case $mode in
    apply)
        reads_keys >/dev/null || fail "SSH on this machine doesn't read $keys"
        if [ ! -x "$claude" ]; then
            echo "Installing Claude Code for $user, with Anthropic's own installer."
            as_agent bash -c 'cd && curl -fsSL https://claude.ai/install.sh -o .claude-install.sh && bash .claude-install.sh && rm .claude-install.sh'
        fi
        program_text >"$program.new"
        chmod 755 "$program.new"
        mv "$program.new" "$program"
        check
        echo "Done. What is still MISSING above comes from --token and --new-key."
        ;;
    token)
        # Not as an argument, because others could see it in the list of processes.
        read -rsp "Token (it isn't shown): " secret
        echo
        [[ $secret =~ ^sk-ant-oat[A-Za-z0-9_-]+$ ]] || fail "this isn't a token of \"claude setup-token\""
        # Closed to others before the token goes in. A umask isn't enough where the folder has access rules of its own.
        install -o "$user" -g "$user" -m 600 /dev/null "$token.new"
        printf '%s\n' "$secret" >"$token.new"
        mv "$token.new" "$token"
        unset secret
        echo "Saved. Asking Claude something small, to try it."
        as_agent SSH_ORIGINAL_COMMAND='Answer with the word ready.' "$program" | grep -o '"result":"[^"]*"' || fail "Claude didn't answer"
        ;;
    key)
        [ -x "$program" ] || fail "run --apply first"
        work=$(mktemp -d)
        trap 'rm -rf "$work"' EXIT
        ssh-keygen -q -t ed25519 -N '' -C n8n -f "$work/key"
        printf 'restrict,from="%s",command="%s" %s\n' "$from" "$program" "$(cat "$work/key.pub")" >"$work/line"
        install -o "$user" -g "$user" -m 600 "$work/line" "$keys"
        echo "Paste this in n8n, and nowhere else. It isn't kept here and can't be shown again:"
        cat "$work/key"
        ;;
esac
