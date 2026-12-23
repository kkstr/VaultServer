#!/bin/bash
# Prints the facts about a machine that this repository records. It only reads. It needs no sudo, and what
# it can't see without it is marked "needs sudo".
#
#   From the main PC:  ssh krist@vault bash -s < setup/record-machine.sh
#   On the machine:    bash record-machine.sh
#
# It prints no passwords, keys, serial numbers, MAC addresses, Tailscale sign-in links or other devices.
# Everything is inside functions and main reads nothing from its input, so that piping it to "bash -s" works.
set -u
export LC_ALL=C
export PATH="$PATH:/usr/local/sbin:/usr/sbin:/sbin"

have() { command -v "$1" >/dev/null 2>&1; }
section() { printf '\n== %s ==\n' "$1"; }
say() { printf '%-28s %s\n' "$1:" "$2"; }
first_line() { [ -r "$1" ] && tr -d '\0' < "$1" | head -n 1; }
lines() { sed 's/^/  /'; }
gb() { awk -v s="$1" 'BEGIN { printf "%.1f GB", s * 512 / 1e9 }'; }   # sectors to decimal GB

machine() {
    section "Machine"
    local model=''
    if [ -r /proc/device-tree/model ]; then
        model=$(first_line /proc/device-tree/model)
    elif [ -r /sys/class/dmi/id/product_name ]; then
        model="$(first_line /sys/class/dmi/id/sys_vendor) $(first_line /sys/class/dmi/id/product_name)"
    fi
    say "Model" "${model:-not found}"
    if [ -r /sys/class/dmi/id/bios_version ]; then
        say "BIOS" "$(first_line /sys/class/dmi/id/bios_version), dated $(first_line /sys/class/dmi/id/bios_date)"
    fi
    if have lscpu; then
        say "CPU" "$(lscpu | sed -n 's/^Model name:[[:space:]]*//p' | head -n 1)"
    else
        say "CPU" "$(sed -n 's/^model name[[:space:]]*: //p' /proc/cpuinfo | head -n 1)"
    fi
    say "CPU threads" "$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo unknown)"
    local installed=''
    have lsmem && installed=$(lsmem --summary=only 2>/dev/null | sed -n 's/^Total online memory:[[:space:]]*//p')
    [ -n "$installed" ] && say "Memory installed" "$installed"
    say "Memory usable" "$(awk '/^MemTotal:/ { printf "%.1f GiB", $2 / 1048576 }' /proc/meminfo)"
    say "Swap" "$(awk '/^SwapTotal:/ { printf "%.1f GiB", $2 / 1048576 }' /proc/meminfo)"
    if have mokutil; then
        say "Secure Boot" "$(mokutil --sb-state 2>/dev/null | head -n 1)"
    fi
}

system() {
    section "System"
    if [ -r /etc/os-release ]; then
        say "OS" "$(sed -n 's/^PRETTY_NAME=//p' /etc/os-release | tr -d '"')"
    fi
    say "Kernel" "$(uname -r) ($(uname -m))"
    say "Host name" "$(uname -n)"
    local zone=''
    have timedatectl && zone=$(timedatectl show -p Timezone --value 2>/dev/null)
    [ -n "$zone" ] || zone=$(first_line /etc/timezone)
    say "Time zone" "${zone:-unknown}"
    if have timedatectl; then
        say "Clock synchronised" "$(timedatectl show -p NTPSynchronized --value 2>/dev/null)"
    fi
    say "Running since" "$(uptime -s 2>/dev/null || echo unknown)"
}

# How much of an LVM volume group is used, worked out from /sys, because vgs needs sudo.
volume_group() {
    local device=$1 name uuid group slave size pvs=0 used=0 other
    name=$(basename "$(readlink -f "$device")")
    uuid=$(first_line "/sys/class/block/$name/dm/uuid")
    case $uuid in
        LVM-*) ;;
        *) say "Volume group" "the root volume is not on LVM"; return ;;
    esac
    group=${uuid:0:36}   # "LVM-" and the 32 characters that name the volume group
    say "Root logical volume" "$(gb "$(cat "/sys/class/block/$name/size")")"
    for slave in /sys/class/block/"$name"/slaves/*; do
        [ -r "$slave/size" ] || continue
        size=$(cat "$slave/size")
        pvs=$((pvs + size))
    done
    for other in /sys/class/block/dm-*; do
        case $(first_line "$other/dm/uuid") in
            "$group"*) used=$((used + $(cat "$other/size"))) ;;
        esac
    done
    say "Volume group size" "about $(gb "$pvs")"
    say "Free in volume group" "about $(gb $((pvs - used))) (estimate; the exact figure needs sudo)"
}

disks() {
    section "Disks"
    if have lsblk; then
        # No serial numbers: only these columns. RAM and loop devices are left out.
        lsblk -e 1,7 -o NAME,TYPE,SIZE,FSTYPE,MOUNTPOINT,MODEL,TRAN 2>/dev/null | lines
    else
        say "Drives" "lsblk is missing"
    fi
    if have df; then
        echo
        df -h -x tmpfs -x devtmpfs -x efivarfs -x squashfs -x overlay 2>/dev/null | lines
    fi
    local root=''
    have findmnt && root=$(findmnt -n -o SOURCE / 2>/dev/null)
    case $root in
        /dev/mapper/* | /dev/dm-*) volume_group "$root" ;;
        '') say "Volume group" "not checked" ;;
        *) say "Volume group" "the root file system is not on LVM" ;;
    esac
    if have lsblk; then
        if lsblk -n -o TYPE 2>/dev/null | grep -q '^crypt'; then
            say "Disk encryption" "an encrypted volume is open"
        else
            say "Disk encryption" "no encrypted volume is open"
        fi
    fi
    say "Drive health (SMART)" "needs sudo"
}

# Names that start with enx or wlx are built from the MAC address.
interface_name() {
    case $1 in
        enx*) echo "enx(hidden)" ;;
        wlx*) echo "wlx(hidden)" ;;
        *) echo "$1" ;;
    esac
}

# Says where an address can be reached from without printing a public or link-local one.
address_scope() {
    case $1 in
        0.0.0.0 | '[::]' | '*' | ::) echo "all interfaces" ;;
        127.* | '[::1]' | ::1) echo "this machine only" ;;
        100.6[4-9].* | 100.[7-9][0-9].* | 100.1[01][0-9].* | 100.12[0-7].* | '[fd7a:115c:a1e0:'* | fd7a:115c:a1e0:*)
            echo "Tailscale" ;;
        10.* | 192.168.* | 172.1[6-9].* | 172.2[0-9].* | 172.3[01].*) echo "$1" ;;
        fe80:* | '[fe80:'*) echo "link-local" ;;
        *) echo "one other address" ;;
    esac
}

network() {
    section "Network"
    local path name kind
    for path in /sys/class/net/*; do
        [ -e "$path" ] || continue
        name=${path##*/}
        case $name in lo | veth*) continue ;; esac
        if [ -d "$path/wireless" ]; then kind="wireless"
        elif [ -e "$path/device" ]; then kind="wired"
        else kind="virtual"
        fi
        say "Interface $(interface_name "$name")" "$kind, $(first_line "$path/operstate")"
    done
    if have ip; then
        local device address how
        ip -4 -o addr show scope global 2>/dev/null | while read -r _ device _ address how; do
            case $how in *dynamic*) how="from DHCP" ;; *) how="fixed here" ;; esac
            [ "$device" = tailscale0 ] && how="from Tailscale"
            say "Address on $(interface_name "$device")" "$(address_scope "${address%/*}"), $how"
        done
    else
        say "Addresses" "ip is missing"
    fi
    say "Router reservation" "can't be seen from here"
}

ports() {
    section "Listening ports"
    if ! have ss; then
        say "Ports" "ss is missing"
        return
    fi
    local protocol address port host
    ss -H -tuln 2>/dev/null | while read -r protocol _ _ _ address _; do
        port=${address##*:}
        host=${address%:*}
        host=${host%%\%*}
        printf '%s %s %s\n' "$protocol" "$port" "$(address_scope "$host")"
    done | sort -k1,1 -k2,2n -u | while read -r protocol port host; do
        printf '  %-4s %-6s %s\n' "$protocol" "$port" "$host"
    done
    say "Programs behind the ports" "needs sudo"
}

users() {
    section "Users with a login shell"
    local name uid shell groups
    if have getent; then getent passwd; else cat /etc/passwd; fi | while IFS=: read -r name _ uid _ _ _ shell; do
        case $shell in '' | */nologin | */false | */sync | */halt | */shutdown) continue ;; esac
        groups=''
        case " $(id -nG "$name" 2>/dev/null) " in *" sudo "*) groups=", in the sudo group" ;; esac
        printf '  %s (uid %s, %s%s)\n' "$name" "$uid" "$shell" "$groups"
    done
}

ssh_settings() {
    section "SSH"
    if have ssh; then
        say "OpenSSH" "$(ssh -V 2>&1 | head -n 1)"
    fi
    local file
    for file in /etc/ssh/sshd_config /etc/ssh/sshd_config.d/*.conf; do
        [ -e "$file" ] || continue
        if [ -r "$file" ]; then
            printf '  %s\n' "$file"
            grep -iE '^[[:space:]]*(PasswordAuthentication|KbdInteractiveAuthentication|PubkeyAuthentication|PermitRootLogin)[[:space:]]' "$file" | sed 's/^[[:space:]]*/    /'
        else
            printf '  %s: needs sudo\n' "$file"
        fi
    done
    say "Settings in effect" "needs sudo (sshd -T)"
    local keys="${HOME:-}/.ssh/authorized_keys"
    if [ -r "$keys" ]; then
        say "Authorized keys, $(id -un)" "$(grep -cvE '^[[:space:]]*(#|$)' "$keys")"
    else
        say "Authorized keys, $(id -un)" "none readable"
    fi
}

tailscale_state() {
    section "Tailscale"
    if ! have tailscale; then
        say "Installed" "no"
        return
    fi
    say "Version" "$(tailscale version 2>/dev/null | head -n 1)"
    # This output also holds the account and a sign-in link, so only single fields are taken from it.
    local status state expiry
    status=$(tailscale status --self --peers=false --json 2>/dev/null)
    state=$(printf '%s\n' "$status" | sed -n 's/.*"BackendState": *"\([A-Za-z]*\)".*/\1/p' | head -n 1)
    say "State" "${state:-could not be read}"
    say "Own address" "$(tailscale ip -4 2>/dev/null | head -n 1)"
    expiry=$(printf '%s\n' "$status" | sed -n 's/.*"KeyExpiry": *"\([0-9TZ:.+-]*\)".*/\1/p' | head -n 1)
    if [ -n "$expiry" ]; then
        say "Key expiry" "on, expires ${expiry%T*}"
    elif [ "$state" = Running ] && printf '%s\n' "$status" | grep -q '"InNetworkMap": *true'; then
        say "Key expiry" "off (no expiry date reported)"
    else
        say "Key expiry" "not known while Tailscale isn't connected"
    fi
    local prefs
    prefs=$(tailscale debug prefs 2>/dev/null)
    case $(printf '%s\n' "$prefs" | grep -oE '"RunSSH": *(true|false)') in
        *true) say "Tailscale SSH" "on" ;;
        *false) say "Tailscale SSH" "off" ;;
        *) say "Tailscale SSH" "needs sudo" ;;
    esac
    case $(printf '%s\n' "$prefs" | grep -A 3 '"AutoUpdate"' | grep -oE '"Apply": *(true|false)') in
        *true) say "Tailscale auto-update" "on" ;;
        *false) say "Tailscale auto-update" "off" ;;
        *) say "Tailscale auto-update" "not known" ;;
    esac
}

services() {
    section "Services and timers"
    if ! have systemctl; then
        say "systemd" "not found"
        return
    fi
    local kind
    for kind in service socket timer; do
        printf '  Enabled %ss:\n' "$kind"
        systemctl list-unit-files --type="$kind" --state=enabled --no-legend --no-pager 2>/dev/null |
            awk '{ print "    " $1 }'
    done
    printf '  Failed units:\n'
    local failed
    failed=$(systemctl list-units --state=failed --no-legend --no-pager --plain 2>/dev/null | awk '{ print "    " $1 }')
    printf '%s\n' "${failed:-    none}"
}

firewall() {
    section "Firewall"
    if [ -r /etc/ufw/ufw.conf ]; then
        case $(sed -n 's/^ENABLED=//p' /etc/ufw/ufw.conf) in
            yes) say "ufw" "turned on in ufw.conf" ;;
            no) say "ufw" "turned off in ufw.conf" ;;
            *) say "ufw" "not known" ;;
        esac
    else
        say "ufw" "no readable ufw.conf"
    fi
    say "Rules loaded in the kernel" "needs sudo"
}

# Says whether a program is there without running it, because some write files when they start.
find_program() {
    local name=$1 path
    path=$(command -v "$name" 2>/dev/null) && { echo "$path"; return 0; }
    for path in "${HOME:-/nonexistent}/.local/bin/$name" "${HOME:-/nonexistent}/.cargo/bin/$name"; do
        [ -x "$path" ] && { echo "$path"; return 0; }
    done
    return 1
}

software() {
    section "Software"
    local path target
    if have docker; then say "Docker" "installed"; else say "Docker" "not found"; fi

    if have pdm-server || [ -e /etc/pdmlite.conf ] || [ -e /etc/systemd/system/pdmlite.service ]; then
        say "PDMLite" "installed, service $(systemctl is-active pdmlite 2>/dev/null)"
    else
        say "PDMLite" "server not found"
    fi
    if [ -d "${HOME:-/nonexistent}/PDMLite" ]; then say "PDMLite source" "in ~/PDMLite"; fi

    if have n8n; then
        say "n8n" "installed"
    elif have docker; then
        if path=$(docker ps -a --format '{{.Image}}' 2>/dev/null); then
            case $path in *n8n*) say "n8n" "a container exists" ;; *) say "n8n" "no container found" ;; esac
        else
            say "n8n" "not on the PATH; containers need sudo to see"
        fi
    else
        say "n8n" "not found"
    fi

    if path=$(find_program claude); then
        target=$(readlink -f "$path" 2>/dev/null)
        case $target in
            */versions/*) say "Claude Code" "installed for $(id -un), ${target##*/}" ;;
            *) say "Claude Code" "installed" ;;
        esac
    else
        say "Claude Code" "not found for $(id -un)"
    fi
    if find_program cargo >/dev/null; then say "Rust (cargo)" "installed"; else say "Rust (cargo)" "not found for $(id -un)"; fi

    local name missing=''
    for name in git gh cc restic; do
        have "$name" || missing="$missing $name"
    done
    say "Missing build and tool programs" "${missing:- none of git, gh, cc, restic}"
}

updates() {
    section "Updates"
    if have apt; then
        local waiting
        waiting=$(apt list --upgradable 2>/dev/null | grep -c '\[upgradable')
        say "Packages waiting" "$waiting, as of the last package list download"
        if [ -e /var/lib/apt/periodic/update-success-stamp ]; then
            say "Lists last downloaded" "$(date -r /var/lib/apt/periodic/update-success-stamp '+%F %H:%M')"
        else
            say "Lists last downloaded" "$(date -r /var/lib/apt/lists '+%F %H:%M' 2>/dev/null || echo unknown)"
        fi
    else
        say "Packages waiting" "apt is missing"
    fi
    if have apt-config; then
        local setting
        setting=$(apt-config dump APT::Periodic::Unattended-Upgrade 2>/dev/null | sed -n 's/.*"\(.*\)";$/\1/p')
        case $setting in
            '' | 0) say "Automatic security updates" "off" ;;
            *) say "Automatic security updates" "on" ;;
        esac
        setting=$(apt-config dump Unattended-Upgrade::Automatic-Reboot 2>/dev/null | sed -n 's/.*"\(.*\)";$/\1/p')
        say "Automatic restart" "${setting:-not set, so off}"
    fi
    if [ -e /var/run/reboot-required ]; then say "Restart needed" "yes"; else say "Restart needed" "no"; fi
}

main() {
    echo "Recorded $(date '+%F %H:%M %Z') as user $(id -un), without sudo unless that user is root"
    machine
    system
    disks
    network
    ports
    users
    ssh_settings
    tailscale_state
    services
    firewall
    software
    updates
}

main </dev/null; exit   # exit, so that a stray line ending added by a Windows pipe is never read
