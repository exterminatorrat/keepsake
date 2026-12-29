#!/bin/bash
# Plays every scenario, a few at a time. Usage: sweep.sh <simulate binary> <runs> <first seed> <folder for results>
# Fails when a scenario misses a mark. The known ones below, explained in the README, may miss a mark but not fall
# below 95 % on average or 90 % on the worst phone. Points lost, repeated, out of order, invented or saved after Stop
# fail everywhere.
binary=$1 runs=$2 seed=$3 out=$4
known="lowPower stoppedByPerson lowPowerStopsWakes streamFails clockMoves everything"
mkdir -p "$out"
scenarios=$("$binary" list)
echo "$scenarios" | xargs -P "$(nproc)" -I{} sh -c "'$binary' $runs $seed {} notes > '$out/{}.txt' 2>&1"
failed=0
for name in $scenarios; do
    file="$out/$name.txt"
    head -1 "$file"
    grep -E "covered|precise points|MISSED|\*\*\*" "$file"
    grep -q "^PASS" "$file" && continue
    covered=$(sed -n 's/.*covered \([0-9.]*\)% of owed moving time, worst run \([0-9.]*\)%.*/\1 \2/p' "$file")
    if [ "$name" != lowPowerStopsWakes ] && ! awk '{ ok = $1 >= 95 && $2 >= 90 } END { exit !ok }' <<<"$covered"; then failed=1; fi
    if ! grep -q "^FAIL" "$file" || grep -qE "MISSED .*(saved|points saved|out of order|after Stop|invented|never recovered)" "$file" || [[ " $known " != *" $name "* ]]; then failed=1; fi
done
exit $failed
