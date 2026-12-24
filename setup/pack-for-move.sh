#!/bin/bash
# Packs this Dell's files so that they can be rebuilt as a virtual machine. It changes no settings and deletes nothing else.
#   sudo bash pack-for-move.sh          stop the vault and Docker, pack, start Docker (Pi-hole) again. THE VAULT STAYS STOPPED,
#                                       so that nothing can be checked in here after the copy is made.
#   sudo bash pack-for-move.sh --undo   start the vault here again and delete the pack
# The pack holds everything on this machine, secrets included. Only root and krist can read it. Delete it after the move.
set -euo pipefail
export LC_ALL=C
out=/home/krist/move
[ "$(id -u)" = 0 ] || { echo "Run it with sudo."; exit 1; }
[ "$(hostname)" = vault ] || { echo "This is not the machine called vault. Nothing was done."; exit 1; }
[ "$(systemd-detect-virt || true)" = none ] || { echo "This is a virtual machine already. Nothing was done."; exit 1; }

if [ "${1-}" = --undo ]; then
    rm -rf "$out"
    systemctl start docker pdmlite
    echo "The vault runs here again: $(systemctl is-active pdmlite). Docker: $(systemctl is-active docker)."
    exit 0
fi
[ $# -eq 0 ] || { echo "usage: pack-for-move.sh [--undo]"; exit 2; }
[ ! -e "$out" ] || { echo "$out is there already. Run it with --undo first."; exit 1; }
free=$(df --output=avail -BG / | tail -1 | tr -dc 0-9)
[ "$free" -ge 20 ] || { echo "Less than 20 GB free. Nothing was done."; exit 1; }

done_ok=no
finish() {
    systemctl start docker || echo "DOCKER DID NOT START: run 'sudo systemctl start docker'"
    if [ "$done_ok" != yes ]; then
        systemctl start pdmlite || true
        echo "IT DID NOT FINISH. The vault was started here again. Send Claude what is above."
    fi
}
trap finish EXIT
umask 077
mkdir "$out"

echo "1/4 Writing down how the drive is divided"
sfdisk -d /dev/nvme0n1 > "$out/partitions.txt"
vgcfgbackup -f "$out/lvm.txt" ubuntu-vg > /dev/null

echo "2/4 Stopping the vault and Docker. Pi-hole is off for a minute or two"
systemctl stop pdmlite
systemctl stop docker.socket docker containerd
[ "$(systemctl is-active pdmlite || true)" != active ] || { echo "The vault did not stop."; exit 1; }
(cd /var/lib/pdmlite && find . -type f -print0 | sort -z | xargs -0 -r sha256sum) > "$out/vault.sha256"
sync

echo "3/4 Packing"
rc=0
tar -C / --create --one-file-system --numeric-owner --acls --selinux --xattrs --xattrs-include='*' --sparse \
    --warning=no-file-changed --warning=no-file-ignored \
    --exclude=./swap.img --exclude=./home/krist/move \
    . ./boot ./boot/efi | zstd -T0 -3 -q -o "$out/files.tar.zst" || rc=$?
# 1 only means that a file, such as a log, changed while it was read.
[ "$rc" -le 1 ] || { echo "Packing failed with $rc."; exit 1; }

echo "4/4 Checking the pack"
zstd -t -q "$out/files.tar.zst"
(cd "$out" && sha256sum files.tar.zst partitions.txt lvm.txt vault.sha256 > pack.sha256)
chown -R krist:krist "$out"
done_ok=yes
systemctl start docker
echo
echo "DONE: $(du -h "$out/files.tar.zst" | cut -f1) packed, $(wc -l < "$out/vault.sha256") vault files."
echo "Docker: $(systemctl is-active docker). The vault here stays stopped. Tell Claude that it is done."
