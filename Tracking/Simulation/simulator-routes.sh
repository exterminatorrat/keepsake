#!/bin/bash
# Drives the real app along a made-up road in Apple's simulator: on screen, behind another app, ended and started
# again, and with location access taken away and given back. Usage: simulator-routes.sh <device> <app bundle>
#
# The simulator has no Low Power Mode, battery, Motion data, swipe or restart, and it treats background work
# differently from an iPhone. So only what must hold everywhere can fail here. The rest is printed as seen.
set -u
device=$1 bundle=$2 app=org.keepsake.local-tracking failed=0
sim() { xcrun simctl "$@"; }
say() { echo "$*" | tee -a "${GITHUB_STEP_SUMMARY:-/dev/null}"; }

sim terminate "$device" $app 2>/dev/null
sim uninstall "$device" $app 2>/dev/null
sim install "$device" "$bundle" || exit 1
data=$(sim get_app_container "$device" $app data) || exit 1
mkdir -p "$data/Documents" && touch "$data/Documents/route-test"
log="$data/Library/Application Support/phone-test.jsonl"
sim privacy "$device" grant location-always $app

# Seconds since 2001, as the app writes them.
now() { echo $(($(date +%s) - 978307200)); }
# count <kind> <from> <to>
count() { [ -f "$log" ] && jq -s --arg k "$1" --argjson a "$2" --argjson b "$3" '[.[] | select(.kind == $k and .at >= $a and .at < $b)] | length' "$log" || echo 0; }
# first <kind> <from>: seconds until the first one, or nothing
first() { [ -f "$log" ] && jq -rs --arg k "$1" --argjson a "$2" '[.[] | select(.kind == $k and .at >= $a)][0].at // empty | . - $a | round' "$log"; }
# How long the newest part of the drive went without a saved point.
gap() { jq -s --argjson a "$1" --argjson b "$2" '[$a] + [.[] | select(.kind == "point" and .at >= $a and .at < $b) | .at] + [$b] | [.[1:], .[:-1]] | transpose | map(.[0] - .[1]) | max | round' "$log"; }
must() { if [ "$1" "$2" "$3" ]; then say "- passed: $4"; else say "- **failed**: $4"; failed=1; fi; }
seen() { say "- seen: $*"; }

say "### A drive in Apple's simulator"
# 50 km/h across the middle of the Atlantic.
sim location "$device" start --speed=14 --interval=1 10.0,-30.0 10.4,-30.0 || exit 1

a=$(now); sim launch "$device" $app; sleep 45; b=$(now)
must "$(count point "$a" "$b")" -ge 8 "on screen: $(count point "$a" "$b") points in $((b - a)) s, first after $(first point "$a") s, longest gap $(gap "$a" "$b") s"

a=$(now); sim launch "$device" com.apple.Preferences; sleep 90; b=$(now)
seen "behind another app: $(count point "$a" "$b") points in $((b - a)) s, longest gap $(gap "$a" "$b") s"

a=$(now); sim terminate "$device" $app; sleep 150; b=$(now)
if [ -n "$(first launch "$a")" ]; then
    seen "ended while driving: started again by itself after $(first launch "$a") s, next point after $(first point "$a") s"
else
    seen "ended while driving: not started again within $((b - a)) s"
fi

sim terminate "$device" $app 2>/dev/null
a=$(now); sim launch "$device" $app; sleep 30; b=$(now)
must "$(count point "$a" "$b")" -ge 5 "opened again: the recording went on by itself, $(count point "$a" "$b") points in $((b - a)) s, first after $(first point "$a") s"

sim privacy "$device" revoke location-always $app; sim privacy "$device" revoke location $app; sleep 5
a=$(now); sim launch "$device" $app; sleep 20; b=$(now)
must "$(count point "$a" "$b")" -eq 0 "access taken away: $(count point "$a" "$b") points saved without it"

sim privacy "$device" grant location-always $app; sleep 5
a=$(now); sim launch "$device" $app; sleep 40; b=$(now)
must "$(count point "$a" "$b")" -ge 5 "access given back: $(count point "$a" "$b") points in $((b - a)) s, first after $(first point "$a") s"

must "$(jq -s '[.[] | select(.kind == "point") | .at] | . == sort and (length == (unique | length))' "$log" | sed 's/true/1/;s/false/0/')" -eq 1 "saved in order, nothing twice"
jq -rs '.[] | select(.kind != "point") | "\(.at | floor) \(.kind) \(.text) \(if .background then "background" else "on screen" end)"' "$log" | tail -60
sim location "$device" clear
exit $failed
