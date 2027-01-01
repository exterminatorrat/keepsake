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
online() {
    local at; at=$([ "$1" = ana ] && echo 5481 || echo 5482)
    python3 "$root/Sync/Tests/local-server.py" "$database" "$at" >> "$work/server-$1.log" 2>&1 & eval "server_$1=$!"
    # The clock of a check starts once there is a connection.
    for _ in $(seq 100); do nc -z 127.0.0.1 "$at" 2> /dev/null && return; sleep 0.1; done; fail "the server for $1 did not start"
}
offline() { eval "kill \$server_$1; wait \$server_$1" 2> /dev/null; }
trap 'offline ana; offline ben; pg_ctl -D "$work/db" -m immediate stop > /dev/null' EXIT
online ana; online ben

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
    allow_links "$device"
    eval "data_$name=\"$(sim get_app_container "$device" $app data)\""
    eval "mkdir -p \"\$data_$name/Documents\"; touch \"\$data_$name/Documents/route-test\" \"\$data_$name/Documents/family-commands\""
}
device() { eval "echo \$$1"; }
documents() { eval "echo \"\$data_$1/Documents\""; }
open() { sim launch "$(device "$1")" $app > /dev/null; }
close() { sim terminate "$(device "$1")" $app; }
# The newest link in someone's email, and where a browser ends up with a link.
mail() { curl -fs "http://127.0.0.1:$([ "$1" = ana ] && echo 5481 || echo 5482)/mail/$1@example.com" | jq -r .; }
opened() { curl -s -o /dev/null -w '%{redirect_url}' "$1"; }
# Without this, iOS asks "Open in Keepsake?" and nobody is there to answer.
allow_links() {
    sim spawn "$1" defaults write com.apple.launchservices.schemeapproval "com.apple.CoreSimulator.CoreSimulatorBridge-->keepsake" -string $app
}
tap() { sim openurl "$(device "$1")" "$(opened "$2")"; }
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

say "### Two people on two phones"
install ana "$ana" 5481 && install ben "$ben" 5482 || { fail "the app could not be installed"; exit 1; }
open ana; open ben
# Ana drives across the middle of the Atlantic, Ben stands beside the road.
sim location "$ana" start --speed=14 --interval=1 10.0,-30.0 10.6,-30.0
sim location "$ben" set 10.02,-30.001
until_seen ana 40 '.phase == "signedOut"' "the app opens with the sign-in page"
picture ana 01-sign-in

[ "$(tell ana 'email ana@example.com')" = code ] || fail "a code could not be asked for"
picture ana 02-code
answer=$(tell ana 'code 000000'); [[ $answer == *"code is invalid"* ]] && pass "a wrong code is refused: $answer" || fail "a wrong code answered: $answer"
link=$(mail ana)
close ana; sleep 2; tap ana "$link"
until_seen ana 60 '.phase == "signedIn"' "tapping the link in the email opens the closed app and signs in"
sleep 3; picture ana 03-name
does ana 'name Ana'
tell ben 'email ben@example.com' > /dev/null; link=$(mail ben); opened "$link" > /dev/null
answer=$(tell ben "code $link"); [[ $answer == *"already used"* ]] && pass "a link that was already opened elsewhere is refused: $answer" || fail "a used link answered: $answer"
tell ben 'email ben@example.com' > /dev/null
answer=$(tell ben "code $(mail ben)"); [ "$answer" = ok ] && pass "a link copied from the email on a computer signs in" || fail "a copied link answered: $answer"
does ben 'name Ben'
until_seen ana 20 '.phase == "signedIn" and .name == "Ana" and .group == null' "Ana is signed in and has no group yet"
until_seen ana 120 '.tracker == "recording" and .recorded > 5' "Ana’s phone records on its own"
until_seen ben 60 '.tracker == "recording" and .recorded > 0' "and so does Ben’s"
picture ana 04-no-group

tell ana 'family Test Family' > /dev/null
code=$(tell ana invite)
[ ${#code} = 8 ] && pass "Ana gets an invite code" || fail "no invite code: $code"
answer=$(tell ben 'join AAAA2222'); [[ $answer == error* ]] && pass "a made-up code is refused" || fail "a made-up code answered $answer"
tell ben "join $code" > /dev/null
until_seen ben 20 '.group == "Test Family" and '$other'.name == "Ana"' "Ben joined and sees Ana’s name"
until_seen ana 20 $other'.name == "Ben"' "Ana sees Ben’s name"
sleep 10
seen ben | jq -e $other'.latitude == null and .isSharing == false' > /dev/null && pass "nobody’s place is shown before they share it" || fail "a place showed before sharing: $(seen ben)"
[ "$(sql -c 'select count(*) from public.location_points')" = 0 ] && pass "and none was sent" || fail "places were sent before sharing"

say "### Live"
does ana 'share on'; does ben 'share on'
until_seen ben 40 $other'.isLive and '$other'.latitude != null' "Ben sees Ana live"
until_seen ana 40 $other'.isLive and '$other'.latitude != null' "Ana sees Ben live"
from=$(seen ben | jq $other.latitude); ages=()
for _ in $(seq 20); do sleep 2; ages+=("$(seen ben | jq "(.at - $other.seenAt) | round" 2> /dev/null)"); done
to=$(seen ben | jq $other.latitude)
[ "$(jq -n "($to - $from) * 111320 > 300" 2> /dev/null)" = true ] && pass "Ana’s pin moved $(jq -n "($to - $from) * 111320 | round") m on Ben’s phone in 40 s of driving" || fail "Ana’s pin did not follow: $from to $to"
say "- seen: how old Ana’s place was on Ben’s phone, every 2 s: ${ages[*]} s"
picture ana 05-live-ana; picture ben 06-live-ben

say "### Offline and back"
lost=$(now); offline ana
until_seen ana 90 '.sync == "offline" and .waiting > 0' "Ana’s phone says it is offline and keeps her places"
picture ana 07-offline-ana
sleep $((120 - ($(now) - lost) > 0 ? 120 - ($(now) - lost) : 0))
waiting=$(seen ana | jq .waiting)
until_seen ben 5 "(.at - $other.seenAt) > 60" "Ben sees that Ana’s place is getting old"
picture ben 08-ana-lost
back=$(now); online ana
until_seen ana 30 '.sync == "current" or (.sync == "sending" and .waiting < 5)' "the $waiting places that waited are sent"
until_seen ben 30 $other'.isLive and (.at - '$other'.seenAt) < 30' "Ben sees Ana live again"
sleep 5
gap=$(sql -c "with p as (select observed_at from public.location_points p join auth.users u on u.id = p.user_id where u.email = 'ana@example.com' and observed_at between to_timestamp($lost) - interval '20 seconds' and to_timestamp($back) + interval '20 seconds') select coalesce(ceil(max(extract(epoch from n - observed_at))), 999) from (select observed_at, lead(observed_at) over (order by observed_at) n from p) x where n is not null")
[ "$gap" -le 30 ] && pass "nothing is missing from the time without a connection, longest gap $gap s" || fail "the offline time has a hole of $gap s"
twice=$(sql -c "select count(*) - count(distinct (user_id, observed_at)) from public.location_points")
[ "$twice" = 0 ] && pass "nothing was saved twice" || fail "$twice places were saved twice"
answer=$(tell ben day); [ "${answer%% *}" -ge 1 ] 2> /dev/null && pass "Ben can read Ana’s drive in her day (journeys, gaps: $answer)" || fail "Ana’s day on Ben’s phone: $answer"

say "### Pausing"
does ana 'share off'; paused=$(now)
until_seen ben 30 $other'.sharing == "paused" and '$other'.latitude == null' "Ana pauses, and her place goes from Ben’s map"
picture ben 09-ana-paused
sleep 30; resumed=$(now); does ana 'share on'
until_seen ben 40 $other'.isLive' "Ana shares again, and Ben sees her live"
sleep 5
hidden=$(sql -v group="$(sql -c "select id from public.groups where name = 'Test Family'")" \
    -v ana="$(sql -c "select id from auth.users where email = 'ana@example.com'")" \
    -v ben="$(sql -c "select id from auth.users where email = 'ben@example.com'")" -v from=$((paused + 3)) -v to=$((resumed - 1)) << 'SQL'
begin;
select set_config('request.jwt.claims', json_build_object('sub', :'ben', 'role', 'authenticated')::text, true) \g /dev/null
set local role authenticated;
select count(*) filter (where at between to_timestamp(:from) and to_timestamp(:to)) || ' of ' || count(*)
from (select (p->>'observed_at')::timestamptz at
      from jsonb_array_elements(public.member_day(:'group', :'ana', now() - interval '1 hour', now() + interval '1 minute')->'points') p) x;
commit;
SQL
)
[[ $hidden == "0 of "[1-9]* ]] && pass "Ben can never look up where Ana went while paused ($hidden places)" || fail "places from the pause can be read: $hidden"

say "### Closed and opened again without a connection"
close ben; offline ben; sleep 2; open ben
until_seen ben 40 '.phase == "signedIn" and .group == "Test Family" and '$other'.name == "Ana"' "Ben’s phone opens with the group it knew"
until_seen ben 40 '.sync == "offline"' "and says that it is offline"
picture ben 10-opened-offline
online ben
until_seen ben 30 '.sync != "offline" and '$other'.isLive' "Ben is back and sees Ana live"

say "### A trip that ends"
tell ana 'trip Test Trip' > /dev/null; tell ana 'use Test Trip' > /dev/null; code=$(tell ana invite)
tell ben "join $code" > /dev/null; tell ben 'use Test Trip' > /dev/null
does ana 'share on'; does ben 'share on'
until_seen ben 40 '.group == "Test Trip" and '$other'.isLive' "Ben sees Ana live in the trip"
does ana end
until_seen ana 20 '.group != "Test Trip"' "Ana ends the trip, and it goes from her phone"
until_seen ben 20 '.group != "Test Trip"' "and from Ben’s"
until_seen ben 20 '.group == "Test Family" and '$other'.isLive' "the family goes on"

say "### Signing out"
does ben signout
until_seen ben 10 '.phase == "signedOut" and .group == null' "Ben signs out, and nobody is left on his map"

[ "$(tell ben 'email ben@example.com')" = code ] || fail "no new email after signing out"
link=$(mail ben); tap ben "$link"
until_seen ben 30 '.phase == "signedIn"' "tapping a new link signs Ben in again while the app is open"
does ben signout; tap ben "$link"; sleep 5
seen ben | jq -e '.phase == "signedOut"' > /dev/null && pass "the same link doesn’t work twice" || fail "a used link signed in"
tell ben 'email ben@example.com' > /dev/null; does ben 'code 123456'
until_seen ben 10 '.phase == "signedIn"' "a typed code still works, for emails that hold one"

[ $failed = 0 ] || { tail -20 "$work"/server-*.log; tail -5 "$work/db.log"; }
exit $failed
