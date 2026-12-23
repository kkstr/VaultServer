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
