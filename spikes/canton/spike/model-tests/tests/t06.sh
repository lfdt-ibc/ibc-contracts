#!/usr/bin/env bash
# Rebuilds from scratch (fresh DBs, DAR, synchronizer). Output: out/t06/ (results.txt, console.out, canton.log).
set -uo pipefail
cd "$(dirname "$0")/.."
lib/run.sh t06 tests/t06_double_spend.canton
grep -ohE "(LOCAL_VERDICT_LOCKED_CONTRACTS|LOCAL_VERDICT_INACTIVE_CONTRACTS|CONTRACT_NOT_FOUND|SUBMISSION_ALREADY_IN_FLIGHT)[^\"]{0,160}" out/t06/console.out | sort | uniq -c | head
