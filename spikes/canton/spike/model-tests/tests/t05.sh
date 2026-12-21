#!/usr/bin/env bash
# Rebuilds from scratch (fresh DBs, DAR, synchronizer). Output: out/t05/ (results.txt, console.out, canton.log).
set -uo pipefail
cd "$(dirname "$0")/.."
lib/run.sh t05 lib/scenario_transfer.canton tests/t05_mediator.canton
req=$(cat out/t05/reqts.txt)
for db in mt_m1 mt_m2; do
  lib/db_event.sh $db "$req" out/t05/${db}_request_event.bin && { echo "== $db stored event at request ts"; python3 -I lib/tree_dump.py event out/t05/${db}_request_event.bin; }
done
