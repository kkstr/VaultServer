#!/bin/bash
# Installs Docker Engine and Compose from Docker's own apt repository. It is safe to run twice.
#
#   bash docker.sh                 check only, changes nothing (the default)
#   sudo bash docker.sh --apply    install what is missing
#
# Nobody is added to the group "docker", because that equals root. Use "sudo docker".
# Steps as in https://docs.docker.com/engine/install/ubuntu/
# Exit status: 0 all is as it should be, 3 something is missing (check only), 1 refused or failed.
set -euo pipefail
export LC_ALL=C
export PATH="$PATH:/usr/local/sbin:/usr/sbin:/sbin"

repository=https://download.docker.com/linux/ubuntu
key=/etc/apt/keyrings/docker.asc
sources=/etc/apt/sources.list.d/docker.sources
packages=(docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin)

fail() { echo "refused: $*" >&2; exit 1; }
usage() { echo "usage: docker.sh [--apply]" >&2; exit 2; }
apply=no
case "$#:${1-}" in
    0:) ;;
    1:--apply) apply=yes ;;
    *) usage ;;
esac

problems=0
result() { # OK? TEXT
    if [ "$1" = yes ]; then echo "ok:      $2"; else echo "MISSING: $2"; problems=$((problems + 1)); fi
}
yes_if() { if "$@" >/dev/null 2>&1; then echo yes; else echo no; fi; }
installed() { dpkg-query -W -f '${Status}' "$1" 2>/dev/null | grep 'ok installed' >/dev/null; }
all_installed() { local p; for p in "${packages[@]}"; do installed "$p" || return 1; done; }
not_in_docker_group() { ! id -nG "$1" 2>/dev/null | tr ' ' '\n' | grep -x docker >/dev/null; }
socket_state() { stat -c '%a %U:%G' /run/tailscale 2>/dev/null || echo none; }
guard_loaded() { nft list table inet agent_guard >/dev/null 2>&1; }

check() {
    result "$(yes_if all_installed)" "Docker Engine and Compose from Docker's repository"
    result "$(yes_if systemctl is-active --quiet docker)" "Docker is running"
    result "$(yes_if systemctl is-enabled --quiet docker)" "and starts with the machine"
    local user
    for user in krist agent; do
        result "$(yes_if not_in_docker_group "$user")" "$user is not in the group docker"
    done
}

if [ "$apply" = no ]; then
    check
    echo "Nothing was changed."
    [ "$problems" -eq 0 ] || exit 3
    exit 0
fi

# Everything that could stop the job is checked before anything is changed.
[ "$(id -u)" -eq 0 ] || fail "--apply needs sudo"
# shellcheck source=/dev/null
. /etc/os-release
[ "${ID-}" = ubuntu ] || fail "this is for Ubuntu"
for user in krist agent; do
    not_in_docker_group "$user" || fail "$user is in the group docker, which equals root. Remove it: sudo gpasswd -d $user docker"
done
for other in docker.io docker-compose docker-compose-v2 docker-doc docker-buildx podman-docker containerd runc; do
    ! installed "$other" || fail "$other is installed and gets in the way. Remove it first: sudo apt-get remove $other"
done
if all_installed && systemctl is-active --quiet docker && systemctl is-enabled --quiet docker; then
    check
    echo "Docker is already there. Nothing was changed."
    exit 0
fi
command -v curl >/dev/null || fail "curl is missing"
arch=$(dpkg --print-architecture)
curl -fsS "$repository/dists/$VERSION_CODENAME/stable/binary-$arch/Packages" | grep -x 'Package: docker-ce' >/dev/null ||
    fail "Docker's repository has nothing for Ubuntu $VERSION_CODENAME on $arch. Nothing was changed"

# What must still be so afterwards.
tailscale_before=$(systemctl is-active tailscaled || true)
socket_before=$(socket_state)
guard_before=$(yes_if guard_loaded)
resolv_before=$(cat /etc/resolv.conf)

# needrestart only lists, so that Tailscale and SSH are not restarted on the way.
export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=l
apt-get update -q
apt-get install -qy ca-certificates curl
install -m 0755 -d "${key%/*}"
curl -fsSL "$repository/gpg" -o "$key"
chmod a+r "$key"
cat > "$sources" <<SOURCES
Types: deb
URIs: $repository
Suites: $VERSION_CODENAME
Components: stable
Architectures: $arch
Signed-By: $key
SOURCES
apt-get update -q
apt-get install -qy "${packages[@]}"
systemctl enable --quiet --now docker

check
result "$(yes_if test "$(systemctl is-active tailscaled || true)" = "$tailscale_before")" "Tailscale is as before"
result "$(yes_if test "$(socket_state)" = "$socket_before")" "and so is its control socket"
if [ "$guard_before" = yes ]; then result "$(yes_if guard_loaded)" "the user agent is still kept off Tailscale"; fi
result "$(yes_if test "$(cat /etc/resolv.conf)" = "$resolv_before")" "the machine's own DNS settings are unchanged"
result "$(yes_if getent ahostsv4 download.docker.com)" "and names still resolve"
[ "$problems" -eq 0 ] || fail "not everything is as it should be. See MISSING above"
echo "Done. Docker is installed."
