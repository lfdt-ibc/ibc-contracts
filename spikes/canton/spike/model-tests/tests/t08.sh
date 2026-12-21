#!/usr/bin/env bash
# Rebuilds from scratch (fresh DBs, DAR, synchronizer). Output: out/t08/ (results.txt, console.out, canton.log).
set -uo pipefail
cd "$(dirname "$0")/.."
lib/run.sh t08 tests/t08_tracker_race.canton
