#!/bin/bash
# Makes the user "agent", for AI agents that run unattended: no sudo, no password, and no way onto Tailscale.
# It works on the Dell and the Pi, and is safe to run twice.
#
#   bash agent-user.sh                                  check only, changes nothing (the default)
#   sudo bash agent-user.sh --apply --key FILE.pub      make the user, or bring it up to date
#
# --from ADDRESSES limits where the key works from. It is the home network, unless given.
#
# Being on this machine is enough to use Tailscale, and other machines may let its "krist" in without a key.
# So two ways are closed for this user: sending to Tailscale's network, and Tailscale's control socket,
# through which "tailscale nc" connects on anyone's behalf. Its own machine's Tailscale address still works,
# because that traffic never leaves the machine. Nothing changes for other users, and Tailscale isn't restarted.
# Exit status: 0 all is as it should be, 3 something is missing (check only), 1 refused or failed.
set -euo pipefail
export LC_ALL=C
export PATH="$PATH:/usr/local/sbin:/usr/sbin:/sbin"

user=agent
rules=/etc/agent-guard.nft
unit=/etc/systemd/system/agent-guard.service
dropin=/etc/systemd/system/tailscaled.service.d/agent-guard.conf
socket_folder=/run/tailscale

fail() { echo "refused: $*" >&2; exit 1; }
usage() { echo "usage: agent-user.sh [--apply --key FILE.pub] [--from ADDRESSES]" >&2; exit 2; }

apply=no key_file='' from=192.168.0.0/24
while [ $# -gt 0 ]; do
    case $1 in
        --apply) apply=yes; shift ;;
        --key) [ $# -ge 2 ] || usage; key_file=$2; shift 2 ;;
        --from) [ $# -ge 2 ] || usage; from=$2; shift 2 ;;
        *) usage ;;
    esac
done
[[ $from =~ ^[0-9a-fA-F.:/,]+$ ]] || fail "--from takes addresses such as 192.168.0.0/24"

problems=0
result() { # OK? TEXT
    if [ "$1" = yes ]; then echo "ok:      $2"; else echo "MISSING: $2"; problems=$((problems + 1)); fi
}
yes_if() { if "$@" >/dev/null 2>&1; then echo yes; else echo no; fi; }
has_own_group_only() { [ "$(id -Gn "$user")" = "$user" ]; }
socket_closed() { [ "$(stat -c '%a %G' "$socket_folder")" = "705 $user" ]; }
no_sudo() { sudo -l -U "$user" | grep 'not allowed to run sudo' >/dev/null; }

check() {
    if ! id "$user" >/dev/null 2>&1; then
        result no "the user $user"
        return
    fi
    result yes "the user $user exists"
    result "$(yes_if has_own_group_only)" "$user is in no group but its own"
    result "$(yes_if systemctl is-active --quiet agent-guard.service)" "Tailscale's network is closed to $user"
    result "$(yes_if systemctl is-enabled --quiet agent-guard.service)" "and stays closed after a restart"
    result "$(yes_if socket_closed)" "Tailscale's control socket is closed to $user"
    result "$(yes_if test -e "$dropin")" "and stays closed when Tailscale restarts"
    if [ "$(id -u)" -eq 0 ]; then
        result "$(yes_if no_sudo)" "$user can't use sudo"
        result "$(yes_if test -s "/home/$user/.ssh/authorized_keys")" "$user has a key to log in with"
        result "$(yes_if nft list table inet agent_guard)" "the firewall rule is loaded"
    else
        echo "note:    its sudo rights, key and firewall rule can only be checked with sudo"
    fi
}

if [ "$apply" = no ]; then
    check
    echo "Nothing was changed."
    [ "$problems" -eq 0 ] || exit 3
    exit 0
fi

# Everything that could stop the job is checked before anything is changed.
[ "$(id -u)" -eq 0 ] || fail "--apply needs sudo"
[ -n "$key_file" ] || usage
[ -r "$key_file" ] || fail "can't read $key_file"
key=$(tr -d '\r' < "$key_file")
[[ $key =~ ^ssh-ed25519\ [A-Za-z0-9+/=]+(\ [A-Za-z0-9@._-]+)?$ ]] || fail "$key_file isn't one ssh-ed25519 public key"
ssh-keygen -l -f "$key_file" >/dev/null || fail "$key_file isn't a valid key"
for program in nft useradd systemctl; do command -v "$program" >/dev/null || fail "$program is missing"; done
[ -d "$socket_folder" ] || fail "Tailscale isn't running here, so there is nothing to close"
if id "$user" >/dev/null 2>&1; then
    has_own_group_only || fail "$user already exists and is in other groups: $(id -Gn "$user")"
    [ "$(getent passwd "$user" | cut -d: -f6)" = "/home/$user" ] || fail "$user already exists with another home folder"
else
    # The password stays locked, so the key is the only way in.
    useradd --create-home --user-group --shell /bin/bash --comment "AI agents" "$user"
fi
no_sudo || fail "$user may use sudo here. Look in /etc/sudoers and /etc/sudoers.d"
uid=$(id -u "$user")

# Closed off before the key goes in, so that the user can never log in without the limits.
cat > "$rules" <<END
# Written by VaultServer/setup/agent-user.sh. Keeps the user "$user" ($uid) off Tailscale's network.
table inet agent_guard
delete table inet agent_guard
table inet agent_guard {
    chain output {
        type filter hook output priority 0; policy accept;
        # Name lookups go through Tailscale on some machines.
        meta skuid $uid ip daddr 100.100.100.100 meta l4proto { tcp, udp } th dport 53 accept
        meta skuid $uid oifname "tailscale*" counter reject
    }
}
END
nft -c -f "$rules" || fail "the firewall rule was not accepted"
cat > "$unit" <<END
[Unit]
Description=Keeps the user $user off Tailscale's network
# Before the network is up, so that there is no moment without it.
DefaultDependencies=no
After=local-fs.target nftables.service ufw.service
Before=network-pre.target shutdown.target
Wants=network-pre.target
Conflicts=shutdown.target

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=$(command -v nft) -f $rules

[Install]
WantedBy=multi-user.target
END
# Tailscale makes this folder again each time it starts. Members of the folder's group get the group's
# rights, which are none, and everybody else keeps theirs. "-" because this must never stop Tailscale.
mkdir -p "${dropin%/*}"
cat > "$dropin" <<END
# Written by VaultServer/setup/agent-user.sh. Closes Tailscale's control socket to the user "$user".
[Service]
# One command, because systemd puts the folder's rights back before each command it runs.
ExecStartPost=-/bin/sh -c 'chgrp $user $socket_folder && chmod 0705 $socket_folder'
END
systemctl daemon-reload
systemctl enable --quiet agent-guard.service
systemctl restart agent-guard.service
chgrp "$user" "$socket_folder"
chmod 0705 "$socket_folder"

chmod 700 "/home/$user"
install -d -o "$user" -g "$user" -m 700 "/home/$user/.ssh"
# "restrict" turns off forwarding, so that the login can't be used as a tunnel. It replaces older keys.
printf 'restrict,pty,from="%s" %s\n' "$from" "$key" > "/home/$user/.ssh/authorized_keys"
chown "$user:$user" "/home/$user/.ssh/authorized_keys"
chmod 600 "/home/$user/.ssh/authorized_keys"

check
[ "$problems" -eq 0 ] || fail "not everything worked. Don't use $user until it does"
echo "Done. $user can log in from $from with this key only."
