#!/bin/bash
# Plays every scenario, a few at a time. Usage: sweep.sh <simulate binary> <runs> <first seed> <folder for results>
# Fails when a scenario misses a mark, apart from the ones below, whose misses are known, explained in the README
# and still printed. Points lost, repeated, out of order, invented or saved after Stop fail everywhere.
binary=$1 runs=$2 seed=$3 out=$4
known="lowPowerStopsWakes approximateOnly streamFails clockMoves everything"
mkdir -p "$out"
scenarios=$("$binary" list)
echo "$scenarios" | xargs -P "$(nproc)" -I{} sh -c "'$binary' $runs $seed {} notes > '$out/{}.txt' 2>&1"
failed=0
for name in $scenarios; do
    file="$out/$name.txt"
    head -1 "$file"
    grep -E "covered|precise points|MISSED|\*\*\*" "$file"
    grep -q "^PASS" "$file" && continue
    if ! grep -q "^FAIL" "$file" || grep -qE "MISSED .*(saved|points saved|out of order|after Stop|invented|never recovered)" "$file" || [[ " $known " != *" $name "* ]]; then failed=1; fi
done
exit $failed
