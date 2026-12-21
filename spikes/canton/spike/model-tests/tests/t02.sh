#!/usr/bin/env bash
# Rebuilds from scratch (fresh DBs, DAR, synchronizer). Output: out/t02/ (results.txt, console.out, canton.log).
set -uo pipefail
cd "$(dirname "$0")/.."
lib/run.sh t02 lib/scenario_transfer.canton tests/t02_recipient_privacy.canton
for f in out/t02/p_sally_view_*.bin out/t02/p_alice_view_*.bin; do echo "== $f"; python3 -I lib/tree_dump.py light "$f"; done
for p in p_alice p_sally; do echo "== $p raw request event"; python3 -I lib/tree_dump.py event out/t02/${p}_request_event.bin; done
