#!/bin/bash
# Runs the simulation in the official Swift image for Linux.
cd "$(dirname "$0")" || exit 1
# The build looks at the links, not at the files behind them, so mark a link as changed when its file changed.
mkdir -p .build
for link in Tracker/* Runs/*; do
    if [ -L "$link" ] && [ ! "$(readlink -f "$link")" -ot .build/last ]; then touch -h "$link"; fi
done
touch .build/last
exec docker run --rm --network none -v "$(cd ../.. && pwd)":/repo -w /repo/Tracking/Simulation swift:6.2-noble swift "$@"
