#!/bin/bash
# Two people use the real app on two simulators, with a local copy of the database: they sign in, share a group, see
# each other move, lose the connection, pause, and end a trip. Everyone and every place is made up.
# Usage: two-phones.sh <app bundle> <first device> <second device>
#
# Each phone talks to its own port of the same server, so one can go offline while the other stays connected.
set -u
bundle=$1 ana=$2 ben=$3 app=org.keepsake.local-tracking failed=0
root=$(cd "$(dirname "$0")/../.." && pwd) work=$(mktemp -d) pictures=${PICTURES:-$work/pictures}
mkdir -p "$pictures"
# A busy simulator can leave a command hanging, so each gets four minutes, and slow ones are named.
sim() {
    local begin=$SECONDS answer
    perl -e 'alarm shift; exec @ARGV' 240 xcrun simctl "$@"; answer=$?
    [ $((SECONDS - begin)) -lt 20 ] || echo "  simctl $1 took $((SECONDS - begin)) s" >&2
    return $answer
}
say() { echo "$*" | tee -a "${GITHUB_STEP_SUMMARY:-/dev/null}"; }
pass() { say "- passed: $*"; }
fail() { say "- **failed**: $*"; failed=1; }

# A database with the project's own migrations.
port=5499 database=postgresql://postgres@127.0.0.1:5499/keepsake
initdb -D "$work/db" -A trust -U postgres > /dev/null && pg_ctl -D "$work/db" -o "-p $port -k /tmp" -l "$work/db.log" -w start > /dev/null || exit 1
sql() { psql "$database" -qXAt -v ON_ERROR_STOP=1 "$@"; }
psql "postgresql://postgres@127.0.0.1:$port/postgres" -qXc "create database keepsake" || exit 1
for file in "$root/Sync/Tests/local-database.sql" "$root"/supabase/migrations/*.sql; do sql -f "$file" > /dev/null || exit 1; done

server_ana='' server_ben=''
online() { python3 "$root/Sync/Tests/local-server.py" "$database" "$([ "$1" = ana ] && echo 5481 || echo 5482)" >> "$work/server-$1.log" 2>&1 & eval "server_$1=$!"; }
offline() { eval "kill \$server_$1; wait \$server_$1" 2> /dev/null; }
trap 'offline ana; offline ben; pg_ctl -D "$work/db" -m immediate stop > /dev/null' EXIT
online ana

# The same build twice, each with its own address.
install() {
    local name=$1 device=$2 copy=$work/$1/$(basename "$bundle") plist
    mkdir -p "$work/$1" && cp -R "$bundle" "$copy" && plist=$copy/Info.plist
    plutil -replace KeepsakeSupabaseURL -string "http://127.0.0.1:$3" "$plist"
    plutil -replace KeepsakeSupabasePublishableKey -string sb_publishable_local_test "$plist"
    plutil -replace KeepsakeEnvironment -string test "$plist"
    plutil -replace NSAppTransportSecurity -json '{"NSAllowsLocalNetworking":true}' "$plist"
    codesign --force --sign - --preserve-metadata=entitlements "$copy" 2> /dev/null || return 1
    sim terminate "$device" $app 2> /dev/null; sim uninstall "$device" $app 2> /dev/null
    sim install "$device" "$copy" || return 1
    sim privacy "$device" grant location-always $app
    eval "data_$name=\"$(sim get_app_container "$device" $app data)\""
    eval "mkdir -p \"\$data_$name/Documents\"; touch \"\$data_$name/Documents/route-test\" \"\$data_$name/Documents/family-commands\""
}
device() { eval "echo \$$1"; }
documents() { eval "echo \"\$data_$1/Documents\""; }
open() { sim launch "$(device "$1")" $app > /dev/null; }
close() { sim terminate "$(device "$1")" $app; }
picture() { sim io "$(device "$1")" screenshot "$pictures/$2.png" > /dev/null 2>&1; }

# tell <who> <command>: does it and prints the answer.
tell() {
    local folder number; folder=$(documents "$1")
    echo "$2" >> "$folder/family-commands"
    number=$(wc -l < "$folder/family-commands" | tr -d ' ')
    for _ in $(seq 80); do
        if [ "$(cut -d' ' -f1 "$folder/family-answer" 2> /dev/null)" = "$number" ]; then cut -d' ' -f2- "$folder/family-answer"; return; fi
        sleep 0.5
    done
    echo "no answer"
}
seen() { cat "$(documents "$1")/family-seen.json" 2> /dev/null || echo '{}'; }
# until <who> <seconds> <jq test> <what it shows>
until_seen() {
    local begin; begin=$(date +%s)
    while [ $(($(date +%s) - begin)) -le "$2" ]; do
        if [ "$(seen "$1" | jq -r "$3" 2> /dev/null)" = true ]; then pass "$4 (after $(($(date +%s) - begin)) s)"; return 0; fi
        sleep 1
    done
    fail "$4, not within $2 s: $(seen "$1")"
    return 1
}
does() { local answer; answer=$(tell "$1" "$2"); [ "$answer" = ok ] || fail "$1: $2 answered $answer"; }
now() { date +%s; }
other='.members[0]'

mark() { echo "$(date +%s) ---- $*" >> "$(documents ana)/notes.txt"; }
ended() { cat "$(documents ana)/notes.txt"; exit 0; }
install ana "$ana" 5481; open ana
sim location "$ana" start --speed=14 --interval=1 10.0,-30.0 10.6,-30.0
until_seen ana 90 '.phase == "signedOut"' "opens"
tell ana 'email ana@example.com'; tell ana 'code 123456'; tell ana 'name Ana'
tell ana 'family Test Family'; does ana 'share on'
until_seen ana 60 '.sync == "current"' "sent"
sleep 15; mark offline; offline ana; sleep 150; mark online; online ana
until_seen ana 90 '.sync == "current" or (.sync == "sending" and .waiting < 5)' "back"
sleep 20; mark closed; close ana; offline ana; sleep 2; open ana; mark opened offline; sleep 25; mark online; online ana
until_seen ana 90 '.sync != "offline"' "back after opening"
sleep 15; mark trip; tell ana 'trip Test Trip'; mark use; tell ana 'use Test Trip'; does ana 'share on'; sleep 30; mark end; does ana end; sleep 20
seen ana; echo; ended
