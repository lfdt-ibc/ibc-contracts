#!/usr/bin/env bash
# Rebuilds from scratch (fresh DBs, DAR, synchronizer). Output: out/t07/ (results.txt, console.out, canton.log).
set -uo pipefail
cd "$(dirname "$0")/.."
lib/run.sh t07 tests/t07_authorization.canton
grep -ohE "DAML_AUTHORIZATION_ERROR[^\"]{0,400}" out/t07/console.out | sort -u | head -3
