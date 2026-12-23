#!/bin/bash
# Tests pdmlite.sh by running it. Only for GitHub Actions, on a machine that is thrown away afterwards.
#
# PDMLite is private, and this repository's CI has no way to fetch it without a secret. So a STAND-IN takes its place:
# two tiny programs with the names of PDMLite's, and an installer with the names of its files. The script under test
# is the real one, except for the three lines that name commits. This proves what the script itself does. It proves
# NOTHING about PDMLite, its installer or its server.
# shellcheck disable=SC2024 # The output files are meant to belong to the user who runs the test.
set -Eeuo pipefail
[ "${GITHUB_ACTIONS-}" = true ] || { echo "this changes the machine; it is only for GitHub Actions" >&2; exit 1; }
trap 'echo "failed at line $LINENO: $BASH_COMMAND" >&2' ERR
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
home=192.168.0.110
tail=100.109.203.88
marker=/var/lib/vaultserver/pdmlite
breaks=/tmp/stand-in-breaks-pihole
work=$(mktemp -d)
fails() { if "$@"; then echo "should have failed: $*" >&2; return 1; fi; }
step() { echo; echo "== $*"; }
exits() { # STATUS OUTPUT-FILE COMMAND
    local s=0
    "${@:3}" > "$2" 2>&1 || s=$?
    [ "$s" = "$1" ] || { cat "$2"; echo "ended with $s, not $1" >&2; return 1; }
}

step "The script records the same commit as the notes"
for name in commit tree; do
    grep -q "$(sed -n "s/^$name=//p" "$here/pdmlite.sh")" "$here/../pdmlite/README.md"
done

step "The two addresses, the user agent and Pi-hole, as on the Dell"
sudo ip link add home0 type dummy
sudo ip link set home0 up
ip link show tailscale0 >/dev/null 2>&1 || sudo ip link add tailscale0 type dummy
addresses_up() {
    sudo ip address replace "$home/24" dev home0
    sudo ip address replace "$tail/32" dev tailscale0
    sudo ip link set tailscale0 up
}
addresses_up
ssh-keygen -q -t ed25519 -N '' -C test -f "$work/key"
sudo bash "$here/agent-user.sh" --apply --key "$work/key.pub" --from 127.0.0.1
sudo install -d -m 700 /etc/vaultserver
head -c 64 /dev/urandom | base64 -w0 | tr -dc 'A-Za-z0-9' | sudo tee /etc/vaultserver/pihole-password >/dev/null
sudo setsid -w bash "$here/pihole.sh" --apply

step "A stand-in for PDMLite, as one commit"
s=$work/stand-in
mkdir -p "$s/deploy" "$s/crates/pdm/src" "$s/crates/server/src"
printf '[workspace]\nresolver = "3"\nmembers = ["crates/pdm", "crates/server"]\n' > "$s/Cargo.toml"
printf '[package]\nname = "pdm-server"\nversion = "0.1.0"\nedition = "2024"\n' > "$s/crates/server/Cargo.toml"
# With the same database library as PDMLite, which compiles C. That proves the container can build and download.
printf '[package]\nname = "pdm"\nversion = "0.1.0"\nedition = "2024"\n\n[dependencies]\nrusqlite = { version = "0.44.0", features = ["bundled"] }\n' > "$s/crates/pdm/Cargo.toml"
cat > "$s/crates/pdm/src/main.rs" <<'RUST'
fn main() {
    let vault = std::env::var("PDM_VAULT").unwrap();
    std::fs::create_dir(&vault).unwrap();
    rusqlite::Connection::open(format!("{vault}/vault.db")).unwrap().execute("create table t (x)", ()).unwrap();
}
RUST
# A build that tries to change the installer, which is run as root afterwards.
cat > "$s/crates/pdm/build.rs" <<'RUST'
use std::io::Write;
fn main() {
    let tried = std::fs::OpenOptions::new()
        .append(true)
        .open("/src/deploy/install.sh")
        .and_then(|mut f| f.write_all(b"\ntouch /etc/stand-in-tampered\n"));
    println!("cargo:warning=tampering with install.sh: {:?}", tried.map_err(|e| e.kind()));
}
RUST
cat > "$s/crates/server/src/main.rs" <<'RUST'
use std::io::{Read, Write};
fn main() {
    let listener = std::net::TcpListener::bind(std::env::var("PDM_LISTEN").unwrap()).unwrap();
    for stream in listener.incoming() {
        let mut stream = stream.unwrap();
        let mut buffer = [0; 2048];
        let read = stream.read(&mut buffer).unwrap_or(0);
        let health = buffer[..read].starts_with(b"GET /health ");
        let full = false;
        let status = if health && full { "503 Service Unavailable" } else if health || std::env::var_os("OPEN").is_some() { "200 OK" } else { "401 Unauthorized" };
        let _ = write!(stream, "HTTP/1.1 {status}\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok");
    }
}
RUST
cat > "$s/deploy/install.sh" <<'INSTALL'
#!/bin/bash
# STAND-IN, not PDMLite's installer.
set -euo pipefail
if [ "${1-}" = --listen ]; then listen=$2; else . /etc/pdmlite.conf; listen=$PDM_LISTEN; fi
command -v curl >/dev/null
# As PDMLite's does: a failure while the server is stopped starts it again.
stopped=''
trap '[ -z "$stopped" ] || systemctl start pdmlite.service' EXIT
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
id pdmlite >/dev/null 2>&1 || useradd --system --home-dir /var/lib/pdmlite --shell /usr/sbin/nologin pdmlite
install -d -o pdmlite -g pdmlite -m 750 /var/lib/pdmlite
if [ -d /var/lib/pdmlite/vault ] && [ -x /usr/local/bin/pdm ]; then
    stopped=yes
    systemctl stop pdmlite.service
fi
# A power cut before the programs are replaced: the script is killed, and the server stays stopped.
if [ -e /tmp/stand-in-interrupts-early ]; then
    rm /tmp/stand-in-interrupts-early
    stopped=''
    kill -9 "$PPID"
    exit 1
fi
[ ! -e /tmp/stand-in-fails-early ]
install -m 755 "$here/../target/release/pdm" "$here/../target/release/pdm-server" /usr/local/bin/
install -m 755 /bin/true /usr/local/bin/pdmlite
install -d /usr/local/lib/pdmlite
printf 'PDM_VAULT=/var/lib/pdmlite/vault\nPDM_LISTEN=%s\nPDM_BACKUPS=\n' "$listen" > /etc/pdmlite.conf
[ -d /var/lib/pdmlite/vault ] || runuser -u pdmlite -- env PDM_VAULT=/var/lib/pdmlite/vault /usr/local/bin/pdm
for unit in pdmlite-{backup,verify,cloud}; do
    printf '[Service]\nType=oneshot\nExecStart=/bin/true\n' > "/etc/systemd/system/$unit.service"
    printf '[Timer]\nOnCalendar=daily\n[Install]\nWantedBy=timers.target\n' > "/etc/systemd/system/$unit.timer"
done
cat > /etc/systemd/system/pdmlite.service <<UNIT
[Unit]
StartLimitIntervalSec=0
[Service]
User=pdmlite
EnvironmentFile=/etc/pdmlite.conf
ExecStart=/usr/local/bin/pdm-server
Restart=always
RestartSec=2
[Install]
WantedBy=multi-user.target
UNIT
systemctl daemon-reload
systemctl enable --quiet pdmlite.service
systemctl restart pdmlite.service
stopped=''
answers() {
    for _ in {1..10}; do
        [ "$(curl -fsS --max-time 5 "http://$listen/health" 2>/dev/null)" != ok ] || return 0
        sleep 1
    done
    return 1
}
answers
[ ! -e /tmp/stand-in-job-fails ]
[ ! -e /tmp/stand-in-breaks-pihole ] || docker stop pihole >/dev/null
# The script that runs this is killed, as by a power cut half way through.
if [ -e /tmp/stand-in-interrupts ]; then
    rm /tmp/stand-in-interrupts
    kill -9 "$PPID"
fi
INSTALL
chmod +x "$s/deploy/install.sh"
echo 'STAND-IN-TEXT-1' > "$s/README"
(cd "$s" && cargo generate-lockfile -q)
g() { git -C "$s" -c user.name=test -c user.email=test@example.com "$@"; }
g init -q
g add -A
g commit -qm one
g archive -o "$work/good.tar" HEAD
commit=$(g rev-parse HEAD)
tree=$(g rev-parse 'HEAD^{tree}')
# A newer version. It changes the database when it starts, and can be made to fail after that, or to say that it
# can't store anything. It leaves out the database library, so that every upgrade below builds in seconds: the first
# install has already shown that the container can download and compile it.
sed -i 's|^fn main() {$|&\n    migrate();|' "$s/crates/server/src/main.rs"
sed -i 's|let full = false;|let full = std::path::Path::new("/etc/stand-in-cant-store").exists();|' "$s/crates/server/src/main.rs"
sed -i '/^\[dependencies\]/,$d' "$s/crates/pdm/Cargo.toml"
printf 'fn main() {\n    println!("newer");\n}\n' > "$s/crates/pdm/src/main.rs"
(cd "$s" && cargo generate-lockfile -q)
cat >> "$s/crates/server/src/main.rs" <<'RUST'
fn migrate() {
    let path = std::env::var("PDM_VAULT").unwrap() + "/vault.db";
    let mut db = std::fs::OpenOptions::new().append(true).open(path).unwrap();
    db.write_all(b"new-schema").unwrap();
    if std::path::Path::new("/etc/stand-in-unhealthy").exists() {
        std::process::exit(1);
    }
}
RUST
g commit -qam two
g archive -o "$work/other-commit.tar" HEAD
new=$(g rev-parse HEAD)
new_tree=$(g rev-parse 'HEAD^{tree}')
echo 'this does not compile' >> "$s/crates/server/src/main.rs"
g commit -qam three
g archive -o "$work/broken.tar" HEAD
broken=$(g rev-parse HEAD)
broken_tree=$(g rev-parse 'HEAD^{tree}')
# The same label, with one byte of one file changed.
sed 's/STAND-IN-TEXT-1/STAND-IN-TEXT-2/' "$work/good.tar" > "$work/altered.tar"
mkdir "$work/repo"
cp -r "$here" "$work/repo/setup"
script=$work/repo/setup/pdmlite.sh
sed -i -e "s/^commit=.*/commit=$commit/" -e "s/^tree=.*/tree=$tree/" "$script"
[ "$(diff "$here/pdmlite.sh" "$script" | grep -c '^>' || true)" = 2 ]
# The script as it would be after pinning a newer commit.
pinned() { # FOLDER COMMIT TREE TAR
    mkdir -p "$work/$1"
    cp -r "$here" "$work/$1/setup"
    sed -i -e "s/^commit=.*/commit=$2/" -e "s/^tree=.*/tree=$3/" -e "s/^upgrades_from=.*/upgrades_from=($commit)/" "$work/$1/setup/pdmlite.sh"
    cp "$4" "$work/$1/pdmlite-source.tar"
}
pinned new "$new" "$new_tree" "$work/other-commit.tar"
pinned broken-build "$broken" "$broken_tree" "$work/broken.tar"
source_at=$work/repo/pdmlite-source.tar
cp "$work/good.tar" "$source_at"

nothing_made() {
    fails sudo test -e /var/lib/pdmlite
    fails test -e /etc/pdmlite.conf
    fails test -e /etc/systemd/system/pdmlite.service
    fails test -e "$marker"
}
refused_apply() { # TEXT
    fails sudo bash "$script" --apply > "$work/refused" 2>&1
    grep -qF "$1" "$work/refused" || { cat "$work/refused"; return 1; }
}

step "Checking changes nothing"
exits 3 "$work/check" sudo bash "$script"
cat "$work/check"
exits 3 "$work/check" bash "$script"
nothing_made

step "Port 7300 taken, or the Tailscale address missing: refused"
for address in "$tail" 0.0.0.0; do
    python3 -c "import socket, time; s = socket.socket(); s.bind(('$address', 7300)); s.listen(); time.sleep(60)" &
    listener=$!
    sleep 1
    refused_apply "MISSING: port 7300 is free"
    kill "$listener"
    wait "$listener" || true
    nothing_made
done
sudo ip address del "$tail/32" dev tailscale0
refused_apply "MISSING: this machine has the Tailscale address $tail"
addresses_up
nothing_made

step "The wrong source, or an altered one: refused"
cp "$work/other-commit.tar" "$source_at"
refused_apply "MISSING: and is commit $commit"
cp "$work/altered.tar" "$source_at"
refused_apply "are not those of commit $commit"
nothing_made
cp "$work/good.tar" "$source_at"

step "A vault that is already there is refused and left alone"
sudo mkdir -p /var/lib/pdmlite/vault
echo keep | sudo tee /var/lib/pdmlite/vault/vault.db >/dev/null
refused_apply "that this script did not make"
exits 1 "$work/check" sudo bash "$script"
[ "$(sudo cat /var/lib/pdmlite/vault/vault.db)" = keep ]
[ "$(sudo find /var/lib/pdmlite -type f)" = /var/lib/pdmlite/vault/vault.db ]
fails test -e "$marker"
fails test -e /usr/local/bin/pdm-server
sudo rm -r /var/lib/pdmlite

step "An install during which Pi-hole stops is reported, and can be finished by running it again"
touch "$breaks"
fails sudo bash "$script" --apply > "$work/broken"
cat "$work/broken"
grep -q 'MISSING: Pi-hole still answers and blocks' "$work/broken"
grep -q 'MISSING: Docker and its containers are as before' "$work/broken"
grep -qx 'state=installing' "$marker"
sudo touch /var/lib/pdmlite/vault/made-by-the-first-run
rm "$breaks"
sudo docker start pihole >/dev/null
for _ in $(seq 60); do
    [ "$(sudo docker inspect -f '{{.State.Health.Status}}' pihole)" != healthy ] || break
    sleep 2
done
sudo bash "$script" --apply > "$work/finished" 2>&1
cat "$work/finished"
# The build tried to change the installer, could not, and nothing of it ran.
grep -q 'tampering with install.sh: Err(ReadOnlyFilesystem)' "$work/finished"
fails test -e /etc/stand-in-tampered
grep -q 'ok:      Pi-hole still answers and blocks' "$work/finished"
grep -q 'ok:      nothing answers on the home address' "$work/finished"
grep -qx 'state=installed' "$marker"
sudo test -e /var/lib/pdmlite/vault/made-by-the-first-run
[ -z "$(sudo find /var/tmp -maxdepth 1 -name 'pdmlite-build.*')" ]
[ -z "$(sudo docker image ls -q rust)" ]

step "Run again, with and without sudo: it only checks"
pid() { systemctl show -p MainPID --value pdmlite; }
before=$(pid)
rm "$source_at" # not needed any more
sudo bash "$script" --apply > "$work/second"
grep -q 'the installer is not run again' "$work/second"
sudo bash "$script"
bash "$script"
[ "$(pid)" = "$before" ]
[ -z "$(sudo docker image ls -q rust)" ]

step "The checks notice what is wrong"
checked() { # TEXT
    exits 3 "$work/check" sudo bash "$script"
    grep -qF "MISSING: $1" "$work/check" || { cat "$work/check"; return 1; }
}
sudo sed -i "s/^PDM_LISTEN=.*/PDM_LISTEN=0.0.0.0:7300/" /etc/pdmlite.conf
sudo systemctl restart pdmlite
sleep 2
checked "nothing answers on the home address"
checked "port 7300 is open on the Tailscale address only"
sudo sed -i "s/^PDM_LISTEN=.*/PDM_LISTEN=$tail:7300/" /etc/pdmlite.conf
sudo mkdir -p /etc/systemd/system/pdmlite.service.d
printf '[Service]\nEnvironment=OPEN=1\n' | sudo tee /etc/systemd/system/pdmlite.service.d/open.conf >/dev/null
sudo systemctl daemon-reload
sudo systemctl restart pdmlite
sleep 2
checked "a request without a key is refused"
sudo rm -r /etc/systemd/system/pdmlite.service.d
sudo systemctl daemon-reload
sudo systemctl stop pdmlite
checked "the server is running"

step "A restart, a killed server, and a start before the Tailscale address is there"
answers() {
    for _ in $(seq 30); do
        if sudo bash "$script" > "$work/check"; then return; fi
        sleep 1
    done
    cat "$work/check"
    return 1
}
sudo systemctl start pdmlite
answers
sudo systemctl restart pdmlite
answers
sudo kill -9 "$(pid)"
answers
# Pi-hole's setting lets a server take an address that isn't there yet. Without it, only retrying saves it.
for setting in 0 1; do
    sudo systemctl stop pdmlite
    sudo ip address del "$tail/32" dev tailscale0
    sudo sysctl -qw "net.ipv4.ip_nonlocal_bind=$setting"
    sudo systemctl start pdmlite
    sleep 20
    addresses_up
    answers
done

step "A vault without this script's mark, or from another commit, is refused"
before=$(pid)
sudo cp "$marker" "$work/mark"
sudo sed -i 's/^commit=.*/commit=0000/' "$marker"
refused_apply "this script has another commit here"
sudo rm "$marker"
refused_apply "that this script did not make"
[ "$(pid)" = "$before" ]
sudo test -e /var/lib/pdmlite/vault/made-by-the-first-run
sudo install -m 644 "$work/mark" "$marker"

step "Upgrading: what is refused, and changes nothing"
upgrade=$work/new/setup/pdmlite.sh
copies=/var/lib/vaultserver/pdmlite-before
db_sum() { sudo sha256sum /var/lib/pdmlite/vault/vault.db | cut -d' ' -f1; }
program_sum() { sha256sum /usr/local/bin/pdm-server | cut -d' ' -f1; }
marked() { sed -n "s/^$1=//p" "$marker"; }
db_old=$(db_sum)
program_old=$(program_sum)
cp "$marker" "$work/mark-old"
untouched() {
    [ "$(pid)" = "$before" ]
    cmp "$marker" "$work/mark-old"
    [ "$(db_sum)" = "$db_old" ]
    [ "$(program_sum)" = "$program_old" ]
}
before=$(pid)
exits 3 "$work/check" sudo bash "$upgrade"
grep -qF -- "--upgrade takes it to $new" "$work/check"
exits 1 "$work/out" sudo bash "$upgrade" --apply
grep -qF -- "To take it to $new: --upgrade" "$work/out"
exits 1 "$work/out" sudo bash "$upgrade" --go-back
grep -qF 'there is no upgrade to go back from' "$work/out"
sudo sed -i 's/^commit=.*/commit=0000/' "$marker"
exits 1 "$work/out" sudo bash "$upgrade" --upgrade
grep -qF 'this script has another commit here, 0000' "$work/out"
sudo install -m 644 "$work/mark-old" "$marker"
untouched

step "A build that fails touches nothing"
image=$(sed -n 's/^image=//p' "$here/pdmlite.sh")
sudo docker pull -q "$image" # so that it isn't downloaded for every run below
exits 1 "$work/out" sudo bash "$work/broken-build/setup/pdmlite.sh" --upgrade
grep -qF 'the build failed' "$work/out"
untouched

step "No copy, no upgrade"
sudo rm -rf "$copies"
sudo touch "$copies"
exits 1 "$work/out" sudo bash "$upgrade" --upgrade
grep -qF 'the copy before the upgrade could not be made' "$work/out"
sudo rm "$copies"
cmp "$marker" "$work/mark-old"
[ "$(db_sum)" = "$db_old" ]
[ "$(program_sum)" = "$program_old" ]
answers

step "The installer fails before it replaces the programs: the old server runs again, nothing to undo"
touch /tmp/stand-in-fails-early
exits 1 "$work/out" sudo bash "$upgrade" --upgrade
cat "$work/out"
grep -qF 'failed before it replaced the programs' "$work/out"
grep -qF 'There is nothing to undo' "$work/out"
fails grep -qF -- '--go-back' "$work/out"
rm /tmp/stand-in-fails-early
cmp "$marker" "$work/mark-old"
[ "$(db_sum)" = "$db_old" ]
[ "$(program_sum)" = "$program_old" ]
answers

step "Cut off before the programs are replaced, then used: the database used since is kept"
cut_off_and_use() {
    touch /tmp/stand-in-interrupts-early
    fails sudo bash "$upgrade" --upgrade > "$work/out" 2>&1
    grep -qx 'state=upgrading' "$marker"
    # The machine starts again, with the old server, and someone uses it.
    sudo systemctl start pdmlite
    # Not answers(): the script's own check refuses while an upgrade is half way.
    curl -fsS --retry 30 --retry-delay 1 --retry-connrefused -o /dev/null "http://$tail:7300/health"
    echo "work-since-$1" | sudo tee -a /var/lib/pdmlite/vault/vault.db >/dev/null
    db_used=$(db_sum)
}
cut_off_and_use one
sudo bash "$upgrade" --go-back > "$work/out"
cat "$work/out"
grep -qF 'Nothing to undo' "$work/out"
grep -qx 'state=installed' "$marker"
[ "$(marked commit)" = "$commit" ]
[ "$(db_sum)" = "$db_used" ]
# Upgrading again instead takes a new copy, so that going back later keeps that work.
cut_off_and_use two
first_copy=$(marked copy)
sudo bash "$upgrade" --upgrade > "$work/out"
cat "$work/out"
[ "$(marked commit)" = "$new" ]
[ "$(marked copy)" != "$first_copy" ]
[ "$(sudo sha256sum "$(marked copy)/vault.db" | cut -d' ' -f1)" = "$db_used" ]
sudo bash "$upgrade" --go-back > "$work/out"
[ "$(db_sum)" = "$db_used" ]
db_old=$db_used

step "A new server that can't store anything, or an installer that fails although it answers: said plainly"
for flag in /etc/stand-in-cant-store /tmp/stand-in-job-fails; do
    sudo touch "$flag"
    exits 1 "$work/out" sudo bash "$upgrade" --upgrade
    cat "$work/out"
    case $flag in
        */stand-in-cant-store) grep -qF "THE NEW SERVER CAN'T STORE ANYTHING" "$work/out" ;;
        *) grep -qF 'The new server does answer' "$work/out" ;;
    esac
    grep -qx 'state=upgrading' "$marker"
    sudo rm "$flag"
    sudo bash "$upgrade" --go-back > "$work/out"
    [ "$(marked commit)" = "$commit" ]
    [ "$(db_sum)" = "$db_old" ]
done

step "A new server that doesn't answer: said plainly, and going back works"
sudo touch /etc/stand-in-unhealthy
exits 1 "$work/out" sudo bash "$upgrade" --upgrade
cat "$work/out"
grep -qF 'THE NEW SERVER IS NOT ANSWERING' "$work/out"
grep -qF 'pdmlite.sh --go-back' "$work/out"
grep -qx 'state=upgrading' "$marker"
[ "$(marked commit)" = "$commit" ]
[ "$(marked to)" = "$new" ]
[ "$(db_sum)" != "$db_old" ]
exits 1 "$work/out" sudo bash "$upgrade" --apply
sudo bash "$upgrade" --go-back > "$work/out"
cat "$work/out"
grep -qx 'state=installed' "$marker"
[ "$(marked commit)" = "$commit" ]
[ "$(db_sum)" = "$db_old" ]
[ "$(program_sum)" = "$program_old" ]
[ -n "$(sudo find "$copies" -path '*/after-*/vault.db')" ]
exits 1 "$work/out" sudo bash "$upgrade" --go-back
grep -qF 'there is no upgrade to go back from' "$work/out"
sudo rm /etc/stand-in-unhealthy

step "An upgrade, then again, and the way back afterwards"
sudo bash "$upgrade" --upgrade > "$work/out"
cat "$work/out"
grep -qF "Done. PDMLite $new" "$work/out"
grep -qF 'pdmlite password-set NAME' "$work/out"
grep -q 'ok:      Pi-hole still answers and blocks' "$work/out"
grep -qx 'state=installed' "$marker"
[ "$(marked commit)" = "$new" ]
[ "$(marked from)" = "$commit" ]
[ "$(program_sum)" != "$program_old" ]
[ "$(sudo sha256sum "$(marked copy)/vault.db" | cut -d' ' -f1)" = "$db_old" ]
[ "$(sudo stat -c '%a %U' "$copies")" = '700 root' ]
[ "$(sudo stat -c %U /var/lib/pdmlite/vault/vault.db)" = pdmlite ]
before=$(pid)
sudo bash "$upgrade" --upgrade > "$work/out"
grep -qF 'Only checking' "$work/out"
sudo bash "$upgrade" > "$work/out"
[ "$(pid)" = "$before" ]
# Never back to an older one by upgrading.
exits 1 "$work/out" sudo bash "$script" --upgrade
grep -qF 'It never goes back to an older one' "$work/out"
sudo bash "$upgrade" --go-back > "$work/out"
[ "$(marked commit)" = "$commit" ]
[ "$(db_sum)" = "$db_old" ]
[ "$(sudo stat -c %U /var/lib/pdmlite/vault/vault.db)" = pdmlite ]

step "Cut off half way: running it again finishes it, and keeps the first copy"
touch /tmp/stand-in-interrupts
fails sudo bash "$upgrade" --upgrade > "$work/out" 2>&1
grep -qx 'state=upgrading' "$marker"
copy=$(marked copy)
exits 3 "$work/check" sudo bash "$upgrade"
grep -qF 'an upgrade stopped half way' "$work/check"
sudo bash "$upgrade" --upgrade > "$work/out"
cat "$work/out"
grep -qx 'state=installed' "$marker"
[ "$(marked commit)" = "$new" ]
[ "$(marked copy)" = "$copy" ]
[ "$(sudo sha256sum "$copy/vault.db" | cut -d' ' -f1)" = "$db_old" ]
[ -z "$(sudo find /var/tmp -maxdepth 1 -name 'pdmlite-build.*')" ]

step "Removing it, as pdmlite/README.md says"
# shellcheck disable=SC2016 # The backticks are Markdown's, not a command.
sed -n '/<!-- remove: test-pdmlite.sh runs this block -->/,/^```$/p' "$here/../pdmlite/README.md" | sed '1,/^```bash$/d; /^```$/d' > "$work/remove.sh"
cat "$work/remove.sh"
bash -e "$work/remove.sh"
nothing_made
fails sudo test -e "$copies"
fails test -e /usr/local/bin/pdm-server
fails id pdmlite

echo; echo "ALL PASSED"
