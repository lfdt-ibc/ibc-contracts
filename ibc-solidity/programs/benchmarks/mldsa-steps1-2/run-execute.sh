#!/usr/bin/env bash
# Executes every fixture locally (no proving, no network) with operator bench --execute-only and
# writes results/*.execute.{csv,json}. Run ./build-programs.sh and generate the fixtures first.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
OP="${OPERATOR:-$HERE/../../../../target/release/operator}"
E="$HERE/elfs"; F="$HERE/fixtures"; OUT="$HERE/results"
runs() { # <program> <elf-suffix> <scheme>
  local args=()
  for n in 15 60 174; do for o in same partial; do
    args+=(--run "$E/sp1-ics07-tendermint-$1$2=$F/$3-$n-$o.json")
  done; done
  echo "${args[@]}"
}
for variant in "ed25519::ed25519" "mldsa65-keccak:-mldsa65-keccak:mldsa65" "mldsa65-raw:-mldsa65-raw:mldsa65"; do
  IFS=: read -r name suffix scheme <<<"$variant"
  # shellcheck disable=SC2046
  "$OP" bench update-client --execute-only --out-dir "$OUT" --name "update-client-$name" $(runs update-client "$suffix" "$scheme")
  for p in 1 25; do
    # shellcheck disable=SC2046
    "$OP" bench uc-and-membership --execute-only --packets "$p" --out-dir "$OUT" --name "uc-and-membership-$p-$name" $(runs uc-and-membership "$suffix" "$scheme")
  done
done
