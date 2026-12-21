#!/usr/bin/env bash
# Rebuilds from scratch (fresh DBs, DAR, synchronizer). Output: out/t01/ (results.txt, console.out, canton.log).
set -uo pipefail
cd "$(dirname "$0")/.."
lib/run.sh t01 tests/t01_confirmation.canton
grep -ohE "(MEDIATOR_SAYS_TX_TIMED_OUT|LOCAL_VERDICT_TIMEOUT|Rejected transaction due to a participant determined timeout)[^\"]{0,200}" out/t01/canton.log | sort | uniq -c | head -5
