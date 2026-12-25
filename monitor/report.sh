# How the Dell tells the Pi that something is well or not. This is the only place that knows about Gatus: to report
# somewhere else, change send_report. It is read by the other scripts here, not run.
# shellcheck shell=bash
config=${VAULTSERVER_CONFIG:-/etc/vaultserver/report.conf}

setting() { sed -n "s/^$1=//p" "$config"; }

# send_report NAME true|false [REASON]. Prints the answer's HTTP status, 000 if there was none. The reason must hold
# nothing private. The token goes to curl on its standard input, never as an argument.
send_report() {
    local url token data=(--data-urlencode "success=$2") reason=${3-}
    url=$(setting REPORT_URL) token=$(setting REPORT_TOKEN)
    [ -n "$url" ] && [ -n "$token" ] || { echo "the address and token are not set in $config" >&2; return 1; }
    [ -z "$reason" ] || data+=(--data-urlencode "error=${reason:0:100}")
    printf 'Authorization: Bearer %s\n' "$token" |
        curl -q -s -o /dev/null -w '%{http_code}' --max-time 20 --retry 2 --noproxy '*' -H @- -X POST -G "${data[@]}" \
            "$url/$1/external" || true
}

# Reports, and says in the journal what came of it. Fails unless the answer was 200.
report() {
    local status
    status=$(send_report "$@") || return 1
    case $status in
        200) echo "reported $1: success=$2${3:+ ($3)}" ;;
        401) echo "the Pi refused the token (401) for $1" >&2; return 1 ;;
        *) echo "could not report $1: answer $status" >&2; return 1 ;;
    esac
}

# What the health checks share. The limits are explained in monitor/README.md, and the variables are there for the tests.
disk_limit=${HEALTH_DISK_LIMIT:-85}
# Something must be wrong this many checks in a row before it is reported as a fault.
times=${HEALTH_TIMES:-3}
read -r -a mounts <<<"${HEALTH_MOUNTS:-/ /boot}"
state=${HEALTH_STATE:-/run/vaultserver-health/counts}

found=() # "kind: reason", one for each thing that is wrong now
wrong() { found+=("$1: $2"); }

# Runs a command, prints what it says, and fails if it does or if it takes too long. Whatever asks a drive, Proxmox or a sensor goes
# through this, so that one that never answers is reported, with every other fault. "timeout" alone isn't enough: a program that the
# kernel holds while it waits for a dead drive can't be killed, and timeout would wait for it too. So this stops listening by itself.
# After time_total seconds everything gets only a moment, so that the report goes out before systemd stops the check.
time_limit=${HEALTH_TIME_LIMIT:-30}
time_total=${HEALTH_TIME_TOTAL:-90}
limited() { # COMMAND [ARGUMENTS]
    local listen said limit=$time_limit late=0
    [ "$SECONDS" -lt "$time_total" ] || limit=2
    exec {listen}< <(timeout -k 1 "$limit" "$@" 2>/dev/null </dev/null; printf '\n%s' "$?")
    IFS= read -r -d '' -t $((limit + 2)) said <&"$listen" || late=$? # 1 is the end, more than 128 is too late.
    exec {listen}<&-
    [ "$late" -le 128 ] || return 124
    printf %s "${said%$'\n'*}"
    return "${said##*$'\n'}"
}

check_disks() {
    local m used
    for m in "${mounts[@]}"; do
        used=$(limited df -P "$m" | awk 'NR==2 {sub("%", "", $5); print $5}') || used=
        if [ -z "$used" ]; then wrong "disk$m" "can't read space on $m"
        elif [ "$used" -ge "$disk_limit" ]; then wrong "disk$m" "$m ${used}% full"; fi
    done
}

check_units() {
    local units
    if ! units=$(limited systemctl list-units --state=failed --plain --no-legend); then
        wrong units "can't list failed units"
        return
    fi
    # Not the reports themselves: they fail when the Pi can't be reached, which is no fault of this machine.
    units=$(awk '$1 !~ /^vaultserver-(health|pve-health|backup-report)\.service$/ {print $1}' <<<"$units" | paste -s -d ' ' -)
    [ -z "$units" ] || wrong units "failed: $units"
}

# finish NAME [--print]. Reports what was found, or only prints it.
finish() {
    if [ "${2-}" = --print ]; then
        [ "${#found[@]}" -gt 0 ] || { echo "all well"; exit 0; }
        printf '%s\n' "${found[@]}"
        exit 3
    fi
    # How many checks in a row each kind of fault has been there. A damaged or missing file counts from nothing.
    local kind count f n reason reasons='' counts=''
    declare -A before=()
    if [ -r "$state" ]; then
        while read -r kind count; do
            [[ $kind =~ ^[a-z/]+$ && $count =~ ^[0-9]{1,6}$ ]] || continue
            before[$kind]=$((10#$count))
        done < <(tr -d '\0' < "$state")
    fi
    for f in "${found[@]+"${found[@]}"}"; do
        kind=${f%%:*} reason=${f#*: }
        n=$((${before[$kind]-0} + 1))
        counts+="$kind $n"$'\n'
        echo "found: $reason ($n in a row)"
        [ "$n" -lt "$times" ] || reasons+="${reasons:+; }$reason"
    done
    printf '%s' "$counts" > "$state.new"
    mv "$state.new" "$state"
    if [ -z "$reasons" ]; then report "$1" true; else report "$1" false "$reasons"; fi
}
