#!/usr/bin/env bash
# Executes the update-client fixtures locally (no proving, no network) with operator bench
# --execute-only: 15 and 63 signatures, same validator set, Ed25519 / ML-DSA-65 + Keccak /
# ML-DSA-65 raw. Writes results/update-client-<n>.execute.{csv,json}; summarize.py turns them into
# results/results.md. Run ./setup-deps.sh and ./build-programs.sh first.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
OP="${OPERATOR:-$HERE/../../../../target/release/operator}"
E="${ELF_DIR:-$HERE/elfs}"; F="$HERE/fixtures"; OUT="${OUT_DIR:-$HERE/results}"
pkg=sp1-ics07-tendermint-update-client
for n in 15 63; do
  "$OP" bench update-client --execute-only --out-dir "$OUT" --name "update-client-$n" \
    --run "$E/$pkg=$F/ed25519-$n-same.json" \
    --run "$E/$pkg-mldsa65-keccak=$F/mldsa65-$n-same.json" \
    --run "$E/$pkg-mldsa65-raw=$F/mldsa65-$n-same.json"
done
