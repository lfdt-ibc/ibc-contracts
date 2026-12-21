#!/usr/bin/env bash
# Rebuilds from scratch (fresh DBs, DAR, synchronizer). Output: out/t09/ (results.txt, console.out, canton.log).
set -uo pipefail
cd "$(dirname "$0")/.."
export PATH=$HOME/.dpm/bin:$PATH
(cd daml/keys && dpm build >/dev/null)
export KEYS_DAR=$PWD/daml/keys/.daml/dist/ibc-keys-0.0.1.dar
lib/run.sh t09 tests/t09_keys.canton
grep -ohE "(UNSUPPORTED|not supported|LF version|DAML_INTERPRETATION_ERROR|ContractKeyNotFound|NOT_FOUND)[^\"]{0,250}" out/t09/console.out | sort -u | head -5
