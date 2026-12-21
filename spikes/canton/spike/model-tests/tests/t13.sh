#!/usr/bin/env bash
# Rebuilds from scratch (fresh DBs, DAR, synchronizer). Output: out/t13/ (results.txt, console.out, canton.log).
set -uo pipefail
cd "$(dirname "$0")/.."
lib/run.sh t13 tests/t13_multi_host.canton
grep -ohE "DECENTRALIZED_PARTY_CANNOT_SUBMIT[^\"]{0,200}" out/t13/console.out | sort -u | head -2
for f in out/t13/*_view_*.bin; do echo "== $f"; python3 -I lib/tree_dump.py light "$f"; done
grep -ohE "(MEDIATOR_SAYS_TX_TIMED_OUT|LOCAL_VERDICT_TIMEOUT)[^\"]{0,200}" out/t13/canton.log | sort | uniq -c | head -3
