#!/bin/bash
# Turns SSH password logins off. Safe to run twice.
#
#   bash ssh-keys-only.sh [--user NAME]                 check only, changes nothing (the default)
#   sudo bash ssh-keys-only.sh --apply [--user NAME]    make the change
#
# NAME is the user who must already have an SSH key here. It is the user who ran sudo, unless given.
# This touches OpenSSH only, never Tailscale or the firewall. It can't affect Tailscale SSH, which
# doesn't use these settings.
# Exit status: 0 nothing to change or done, 3 a change is needed (check only), 1 refused or failed.
set -euo pipefail
export LC_ALL=C
export PATH="$PATH:/usr/local/sbin:/usr/sbin:/sbin"

config=/etc/ssh/sshd_config
folder=/etc/ssh/sshd_config.d
file=$folder/00-keys-only.conf   # "00" because sshd keeps the first value it reads
wanted='PasswordAuthentication no
KbdInteractiveAuthentication no'

fail() { echo "refused: $*" >&2; exit 1; }
usage() { echo "usage: ssh-keys-only.sh [--apply] [--user NAME]" >&2; exit 2; }

apply=no
user=${SUDO_USER:-$(id -un)}
while [ $# -gt 0 ]; do
    case $1 in
        --apply) apply=yes; shift ;;
        --check) apply=no; shift ;;
        --user) [ $# -ge 2 ] || usage; user=$2; shift 2 ;;
        *) usage ;;
    esac
done

# Checks that must pass before anything is changed. They run in check mode too.
[ -e "$config" ] || fail "no $config. Is the OpenSSH server installed?"
grep -qE "^[[:space:]]*Include[[:space:]]+$folder/\*\.conf" "$config" ||
    fail "$config doesn't include $folder, so a file there would do nothing"
[ "$user" != root ] || fail "name the everyday user with --user, not root"
home=$(getent passwd "$user" | cut -d: -f6) || home=''
[ -n "$home" ] || fail "there is no user $user"
keys=$home/.ssh/authorized_keys
[ -r "$keys" ] || fail "$user has no authorized key that can be read at $keys. Add one first (or use sudo to check)"
count=$(ssh-keygen -l -f "$keys" 2>/dev/null | wc -l) || count=0
[ "$count" -gt 0 ] || fail "$user has no authorized key in $keys. Add one first"
# sshd ignores a key file that others could have written to.
for path in "$home" "$home/.ssh" "$keys"; do
    mode=$(stat -c %a "$path")
    [ $((8#$mode & 8#022)) -eq 0 ] || fail "$path can be written by others (mode $mode), so sshd may ignore the key"
done
echo "ok: $user has $count authorized key(s)"

missing=''
while IFS= read -r line; do
    grep -qxF "$line" "$file" 2>/dev/null || missing="$missing    $line
"
done <<<"$wanted"
# True if the settings sshd would really use for this user already match. Only root can ask.
in_effect() {
    local settings
    if ! settings=$(sshd -T -C "user=$user,host=localhost,addr=127.0.0.1"); then
        echo "note: sshd couldn't report its settings" >&2
        return 1
    fi
    grep -qx 'passwordauthentication no' <<<"$settings" &&
        grep -qx 'kbdinteractiveauthentication no' <<<"$settings" &&
        grep -qx 'pubkeyauthentication yes' <<<"$settings"
}

if [ "$(id -u)" -eq 0 ]; then
    [ -d /run/sshd ] || [ "$apply" = no ] || install -d -m 755 /run/sshd
    if [ -z "$missing" ] && in_effect; then
        echo "ok: keys only is already set, nothing to change"
        exit 0
    fi
else
    echo "note: without sudo this reads the file, not the settings sshd really uses"
    if [ -z "$missing" ]; then
        echo "ok: $file already has both settings"
        exit 0
    fi
fi

if [ "$apply" = no ]; then
    if [ -n "$missing" ]; then
        echo "would write $file, which lacks:"
        printf '%s' "$missing"
    else
        echo "would rewrite $file: it has both lines, but they are not what sshd uses"
    fi
    echo "Nothing was changed. To make the change: sudo bash ssh-keys-only.sh --apply"
    exit 3
fi

[ "$(id -u)" -eq 0 ] || fail "--apply needs sudo"
[ -d /run/sshd ] || install -d -m 755 /run/sshd   # sshd -t needs it, and it is absent until sshd has run
sshd -t || fail "the SSH settings are already broken. Nothing was changed"

old=$(mktemp)
new=$(mktemp "$folder/.keys-only.XXXXXX")
existed=no
if [ -e "$file" ]; then
    cp -p "$file" "$old"
    existed=yes
fi
changed=no
undo() {
    if [ "$changed" = yes ]; then
        if [ "$existed" = yes ]; then cp -p "$old" "$file"; else rm -f "$file"; fi
        echo "the old settings were put back" >&2
    fi
    rm -f "$old" "$new"
}
trap undo EXIT

printf '# Written by VaultServer/setup/ssh-keys-only.sh\n%s\n' "$wanted" > "$new"
chmod 644 "$new"
changed=yes
mv "$new" "$file"
sshd -t || fail "sshd -t rejected the new settings"
in_effect || fail "another setting overrides $file. Look with: sudo sshd -T"
# Does nothing if the service isn't running. Connections that are open stay open.
systemctl try-reload-or-restart ssh.service || fail "SSH could not be reloaded"
changed=no

echo "done: password logins are off"
echo "Keep this session open. From the main PC, test a new login over the home network before closing it."
