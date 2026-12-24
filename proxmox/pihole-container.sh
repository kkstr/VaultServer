#!/bin/bash
# Makes the Linux container that Pi-hole runs in, on k's Proxmox cluster, and checks it. It is safe to run twice: what is
# there stays, and only what is missing or different is done. Run it as root on the node that has the container, pve2:
#
#   bash pihole-container.sh                          check only, changes nothing (the default)
#   bash pihole-container.sh --apply                  make it, or bring its settings up to date
#   bash pihole-container.sh --apply --settings DIR   the same, and take over gravity.db and pihole.toml from DIR:
#                                                     the lists, allowed names and the password of another Pi-hole
#
# A new container starts on a spare address, never on the one that the house asks. pihole-switch.sh moves it there.
# Nothing here prints a password or its hash. Exit status: 0 all is as it should be, 3 something is missing (check only),
# 1 refused or failed.
set -euo pipefail
export LC_ALL=C

id=110
name=pihole
node=pve2 # Where a new one is made. pve has vault, so that one of the two can be off without losing both.
spare=192.168.0.13
house=192.168.0.110 # What the modem hands out. Only pihole-switch.sh gives it to the container.
gateway=192.168.0.1
card=BC:24:11:E1:AD:25 # Always the same made-up network card, so that the Pi doesn't report a new device after a rebuild.
template=debian-13-standard_13.6-1_amd64.tar.zst
# Quad9, which also refuses known malware names. The container asks it for itself too, never its own Pi-hole.
upstreams=(9.9.9.9 149.112.112.112)
# Pi-hole's own installer, from the release that these versions belong to. It fetches the newest Pi-hole there is.
installer=https://raw.githubusercontent.com/pi-hole/pi-hole/v6.7/automated%20install/basic-install.sh
installer_sum=755d4fe51cdfa29352df9e172f950acbe4da1d0a497ed9f3ba6e72c4c4bc29ba
versions="v6.7 v6.6.2 v6.9.1" # Core, web and FTL, the same as in the image pihole/pihole:2026.12.0
# The block lists for a new one that takes over nothing. The admin page can change them.
lists=(https://raw.githubusercontent.com/StevenBlack/hosts/master/hosts
    https://cdn.jsdelivr.net/gh/hagezi/dns-blocklists@latest/adblock/multi.txt)
normal_name=example.com
blocked_name=ad.doubleclick.net

fail() { echo "refused: $*" >&2; exit 1; }
usage() { echo "usage: pihole-container.sh [--apply [--settings DIR]]" >&2; exit 2; }
apply=no settings=''
while [ $# -gt 0 ]; do
    case $1 in
        --apply) apply=yes; shift ;;
        --settings) [ $# -ge 2 ] || usage; settings=$2; shift 2 ;;
        *) usage ;;
    esac
done
[ -z "$settings" ] || [ "$apply" = yes ] || usage

problems=0
result() { if [ "$1" = yes ]; then echo "ok:      $2"; else echo "MISSING: $2"; problems=$((problems + 1)); fi; }
yes_if() { if "$@" >/dev/null 2>&1; then echo yes; else echo no; fi; }
inside() { pct exec "$id" -- "$@"; }
exists() { pct config "$id" >/dev/null 2>&1; }
running() { [ "$(pct status "$id" 2>/dev/null)" = "status: running" ]; }
has() { pct config "$id" | grep -xE "$1" >/dev/null; } # LINE of its settings, as an expression
ours() { has "hostname: $name"; }
address_now() { pct config "$id" | sed -n 's/^net0:.*[:,]ip=\([0-9.]*\)\/.*/\1/p'; }
installed() { inside test -x /usr/bin/pihole-FTL -a -x /usr/local/bin/pihole; }
get() { inside pihole-FTL --config "$1"; }
put() { # NAME VALUE: only when it differs, because some changes restart Pi-hole.
    [ "$(get "$1")" = "${3-$2}" ] || inside pihole-FTL --config "$1" "$2" >/dev/null
}
ask() { dig +short +time=3 +tries=3 "@$address" "$@"; }
# shellcheck disable=SC2120 # works() passes +tcp.
resolves() { ask "$normal_name" A "$@" | grep -E '^[1-9][0-9]*(\.[0-9]+){3}$' >/dev/null; }
# shellcheck disable=SC2120
blocks() { [ "$(ask "$blocked_name" A "$@")" = 0.0.0.0 ]; }
# An answer to ping, or only to "who has this address": the neighbour table then has a network card's address.
in_use() {
    ip neigh flush to "$1" dev vmbr0 2>/dev/null || true
    ping -c 2 -W 1 "$1" >/dev/null 2>&1 || ip neigh show to "$1" dev vmbr0 | grep lladdr >/dev/null
}
versions_now() { inside grep -hE '^(CORE|WEB|FTL)_VERSION=' /etc/pihole/versions | sed 's/.*=//' | paste -sd' '; }
own_dns() { inside grep '^nameserver' /etc/resolv.conf | awk '{print $2}' | paste -sd' '; }
has_password() { [ -n "$(get webserver.api.pwhash)" ]; }
page_answers() { curl -fsSL --max-time 10 -o /dev/null "http://$address:8080/admin/"; }
certificate() { inside openssl x509 -in /etc/pihole/tls.pem; }
encrypted() {
    curl -fsS --max-time 10 -o /dev/null --cacert <(certificate) --connect-to "$house:443:$address:443" "https://$house/admin/login"
}
silent() { ! timeout 3 bash -c "</dev/tcp/$address/$1"; }

works() {
    address=$(address_now)
    result "$(yes_if has 'unprivileged: 1')" "it has no rights on the node"
    result "$(yes_if has 'onboot: 1')" "it starts with the node"
    result "$(yes_if has 'startup: order=1(,.*)?')" "and before anything else on that node"
    result "$(yes_if running)" "it is running"
    running || return 0
    result "$(yes_if installed)" "Pi-hole is installed"
    installed || return 0
    result "$(yes_if test "$(own_dns)" = "${upstreams[*]}")" "its own lookups go to Quad9"
    result "$(yes_if test "$(get dns.upstreams | tr -d '[], ')" = "$(printf %s "${upstreams[@]}")")" "Pi-hole asks Quad9"
    result "$(yes_if test "$(get dns.listeningMode)" = LOCAL)" "it only answers the home network"
    result "$(yes_if has_password)" "the admin page has a password"
    result "$(yes_if resolves)" "$normal_name resolves through $address (UDP)"
    result "$(yes_if resolves +tcp)" "$normal_name resolves through $address (TCP)"
    result "$(yes_if blocks)" "$blocked_name is blocked (UDP)"
    result "$(yes_if blocks +tcp)" "$blocked_name is blocked (TCP)"
    result "$(yes_if page_answers)" "the admin page answers on http://$address:8080/admin/"
    result "$(yes_if encrypted)" "and encrypted, with a certificate for $house"
    result "$(yes_if silent 22)" "it has no SSH"
    [ "$(versions_now)" = "$versions" ] || echo "note:    versions are $(versions_now), and this script was tried with $versions"
    [ "$address" = "$house" ] || echo "note:    it is on $address. The house asks $house, so nobody uses this one yet"
}

command -v pct >/dev/null || fail "this runs on a Proxmox node"
[ "$(id -u)" -eq 0 ] || fail "this needs root"
elsewhere=$(find /etc/pve/nodes -name "$id.conf" ! -path "/etc/pve/nodes/$(hostname)/*" | cut -d/ -f5)
[ -z "$elsewhere" ] || fail "number $id is on $elsewhere. Run this there"
if exists; then ours || fail "number $id is something else"; fi

if [ "$apply" = no ]; then
    if exists; then works; else result no "container $id, $name"; fi
    echo "Nothing was changed."
    [ "$problems" -eq 0 ] || exit 3
    exit 0
fi

if [ -n "$settings" ]; then
    for file in gravity.db pihole.toml; do [ -r "$settings/$file" ] || fail "$settings/$file is not there"; done
    [ "$(sqlite3 "file:$settings/gravity.db?mode=ro" 'pragma quick_check')" = ok ] || fail "gravity.db is damaged"
fi

if ! exists; then
    [ "$(hostname)" = "$node" ] || fail "a new one is made on $node. Run this there"
    ! in_use "$spare" || fail "something at home already uses $spare"
    if [ ! -e "/var/lib/vz/template/cache/$template" ]; then
        pveam update >/dev/null
        pveam download local "$template"
    fi
    pct create "$id" "local:vztmpl/$template" --hostname "$name" --unprivileged 1 --features nesting=1 \
        --cores 2 --memory 1024 --swap 256 --rootfs local-lvm:8 --timezone Australia/Sydney \
        --net0 "name=eth0,bridge=vmbr0,hwaddr=$card,ip=$spare/24,gw=$gateway,ip6=manual" \
        --description "Pi-hole for the whole house. Made by VaultServer/proxmox/pihole-container.sh"
fi
# One at a time, because setting everything again would do nothing useful.
has 'onboot: 1' || pct set "$id" --onboot 1
# Lower starts first, and guests without an order start last. It only counts within one node.
has 'startup: order=1,up=10' || pct set "$id" --startup order=1,up=10
has "nameserver: ${upstreams[*]}" || pct set "$id" --nameserver "${upstreams[*]}" --searchdomain home.arpa
running || pct start "$id"
for _ in $(seq 60); do if inside getent ahostsv4 deb.debian.org >/dev/null 2>&1; then break; fi; sleep 1; done
inside getent ahostsv4 deb.debian.org >/dev/null || fail "the container can't look up names"

if ! installed; then
    echo "Updating Debian in the container and installing Pi-hole. This takes a few minutes."
    inside env DEBIAN_FRONTEND=noninteractive sh -ec '
        # Nothing logs in to it and it sends no mail: "pct enter 110" on the node is the way in.
        systemctl disable -q --now ssh.service ssh.socket postfix.service 2>/dev/null || true
        apt-get -qq update
        apt-get -qq -y full-upgrade >/dev/null
        apt-get -qq -y install curl ca-certificates openssl iputils-arping unattended-upgrades >/dev/null
        printf "%s\n" "APT::Periodic::Update-Package-Lists \"1\";" "APT::Periodic::Unattended-Upgrade \"1\";" >/etc/apt/apt.conf.d/20auto-upgrades'
    # Settings that are already there tell the installer to ask nothing. It makes the rest of the file itself.
    # shellcheck disable=SC2016 # The variables are for the shell inside.
    inside env DEBIAN_FRONTEND=noninteractive sh -ec '
        install -d -m 755 /etc/pihole
        printf "[dns]\n  upstreams = [\"%s\", \"%s\"]\n  listeningMode = \"LOCAL\"\n[webserver]\n  port = \"8080o,443os\"\n" "$3" "$4" >/etc/pihole/pihole.toml
        curl -fsSL "$1" -o /root/pihole-installer.sh
        echo "$2  /root/pihole-installer.sh" | sha256sum -c --quiet
        bash /root/pihole-installer.sh --unattended >/root/pihole-install.log 2>&1 || { tail -30 /root/pihole-install.log; exit 1; }
        rm /root/pihole-installer.sh' sh "$installer" "$installer_sum" "${upstreams[@]}"
    if [ -z "$settings" ]; then
        inside /opt/pihole/gravity.sh --addadlist "${lists[@]}" >/dev/null
        inside /opt/pihole/gravity.sh --force >/dev/null
    fi
fi

if [ -n "$settings" ]; then
    echo "Taking over the lists and settings."
    inside systemctl stop pihole-FTL
    inside sh -c 'rm -f /etc/pihole/gravity.db-wal /etc/pihole/gravity.db-shm'
    for file in gravity.db pihole.toml; do
        pct push "$id" "$settings/$file" "/etc/pihole/$file" --perms 0640
        inside chown pihole:pihole "/etc/pihole/$file"
    done
    # The image for Docker keeps this list of network card makers elsewhere.
    inside sed -i '/^ *macvendor = /d' /etc/pihole/pihole.toml
    inside systemctl start pihole-FTL
fi

# The encrypted page's certificate. Its public half goes in VaultAssist as dashboard/pihole.crt, so that the Pi knows it.
if ! certificate 2>/dev/null | openssl x509 -noout -ext subjectAltName 2>/dev/null | grep -F "DNS:pi.hole, IP Address:$house" >/dev/null; then
    # shellcheck disable=SC2016
    inside sh -ec '
        umask 077
        cd "$(mktemp -d)"
        openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 3650 -subj "/CN=pi.hole" \
            -addext "subjectAltName=DNS:pi.hole,IP:$1" -keyout key -out crt 2>/dev/null
        cat key crt >/etc/pihole/tls.pem
        chown pihole:pihole /etc/pihole/tls.pem
        rm -r "$PWD"
        systemctl restart pihole-FTL' sh "$house"
fi

for _ in $(seq 30); do if get dns.upstreams >/dev/null 2>&1; then break; fi; sleep 1; done
put dns.upstreams "$(printf '["%s","%s"]' "${upstreams[@]}")" "$(printf '[ %s, %s ]' "${upstreams[@]}")"
put dns.listeningMode LOCAL
put webserver.port 8080o,443os
put webserver.tls.validity 0 # Never replace the certificate.
put database.maxDBdays 30
for part in ipv4.active ipv6.active sync.active; do put "ntp.$part" false; done
# Without a password, everybody at home could change it. Nobody knows this one: set your own as written below.
if ! has_password; then
    # shellcheck disable=SC2016
    inside sh -c '/usr/local/bin/pihole setpassword "$(head -c 32 /dev/urandom | base64)"' >/dev/null
    echo "Now set the admin password from Dashlane, on this node:  pct exec $id -- /usr/local/bin/pihole setpassword"
fi

address=$(address_now)
# shellcheck disable=SC2119
for _ in $(seq 60); do if resolves && blocks; then break; fi; sleep 1; done
works
[ "$problems" -eq 0 ] || fail "not everything is as it should be. Look with: pct exec $id -- journalctl -u pihole-FTL -n 30"
echo "Done."
