#!/usr/bin/env bash
# Rebuilds from scratch (fresh DBs, DAR, synchronizer). Output: out/t10/ (results.txt, console.out, canton.log).
set -uo pipefail
cd "$(dirname "$0")/.."
lib/run.sh t10 tests/t10_time.canton
grep -ohE "(LOCAL_VERDICT_LEDGER_TIME_OUT_OF_BOUND|LEDGER_TIME|ledger time)[^\"]{0,250}" out/t10/console.out out/t10/canton.log | sort -u | head -5
