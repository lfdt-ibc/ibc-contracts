#!/usr/bin/env bash
# Cluster benchmark runs for ML-DSA-65 vs Ed25519 (bench/mldsa-steps1-2).
#
#   ./run-cluster.sh --smoke     ONE groth16 request per scheme, update-client, 15 signatures
#                                (checks the cluster path; ~3 min of submissions + proof time)
#   ./run-cluster.sh             the 4 runs, one after another, into results/:
#                                  cluster-uc-15     update-client,                15 sigs
#                                  cluster-uc-174    update-client,               174 sigs
#                                  cluster-ucm1-15   uc-and-membership 1 packet,   15 sigs
#                                  cluster-ucm1-174  uc-and-membership 1 packet,  174 sigs
#                                each: Ed25519, ML-DSA-65 + Keccak, ML-DSA-65 raw; same
#                                validator set; 10 requests per scheme, one request every 90 s
#                                (round-robin over the schemes), groth16, --private-cluster.
#
# Test modes (send nothing to the network, need no key):
#   --execute-only   run every command with --execute-only instead of --private-cluster
#   --mock           run every command with SP1_PROVER=mock (no --private-cluster);
#                    REQUESTS and INTERVAL default to 1 and 2 in this mode
# Other options: --force overwrites existing results; OUT_DIR, REQUESTS, INTERVAL, OPERATOR
# override the output directory, requests per scheme, seconds between requests and the
# operator binary.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
SMOKE=0 MODE=cluster FORCE=0
for a in "$@"; do
  case "$a" in
    --smoke) SMOKE=1 ;;
    --execute-only) MODE=execute ;;
    --mock) MODE=mock ;;
    --force) FORCE=1 ;;
    -h|--help) sed -n '2,24p' "$0"; exit 0 ;;
    *) echo "unknown argument: $a" >&2; exit 2 ;;
  esac
done

OP="${OPERATOR:-$HERE/../../../../target/release/operator}"
E="$HERE/elfs"
F="$HERE/fixtures"
OUT="${OUT_DIR:-$HERE/results}"
if [[ $MODE == mock ]]; then REQUESTS="${REQUESTS:-1}"; INTERVAL="${INTERVAL:-2}"
else REQUESTS="${REQUESTS:-10}"; INTERVAL="${INTERVAL:-90}"; fi
[[ $SMOKE == 1 ]] && REQUESTS=1

# name | operator subcommand | extra flags | ELF base name | signatures
RUNS=(
  "cluster-uc-15|update-client||sp1-ics07-tendermint-update-client|15"
  "cluster-uc-174|update-client||sp1-ics07-tendermint-update-client|174"
  "cluster-ucm1-15|uc-and-membership|--packets 1|sp1-ics07-tendermint-uc-and-membership|15"
  "cluster-ucm1-174|uc-and-membership|--packets 1|sp1-ics07-tendermint-uc-and-membership|174"
)
[[ $SMOKE == 1 ]] && RUNS=("cluster-smoke-uc-15|update-client||sp1-ics07-tendermint-update-client|15")

# scheme: ELF suffix and fixture prefix
SCHEMES=("|ed25519" "-mldsa65-keccak|mldsa65" "-mldsa65-raw|mldsa65")

# ---- checks before anything is sent -------------------------------------------------------
fail() { echo "error: $*" >&2; exit 1; }
[[ -x $OP ]] || fail "operator binary not found at $OP (cargo build --release -p sp1-ics07-tendermint-operator)"
if [[ $MODE == cluster ]]; then
  [[ -n ${NETWORK_PRIVATE_KEY:-} ]] || fail "NETWORK_PRIVATE_KEY is not set (export it; a .env file is not checked here)"
fi
for run in "${RUNS[@]}"; do
  IFS='|' read -r name _ _ elf sigs <<<"$run"
  for s in "${SCHEMES[@]}"; do
    IFS='|' read -r suffix fx <<<"$s"
    [[ -f $E/$elf$suffix ]] || fail "missing ELF $E/$elf$suffix (run ./build-programs.sh)"
    [[ -f $F/$fx-$sigs-same.json ]] || fail "missing fixture $F/$fx-$sigs-same.json"
  done
  if [[ $MODE != execute && $FORCE == 0 && -e $OUT/$name.prove.csv ]]; then
    fail "$OUT/$name.prove.csv exists; use --force to overwrite or set OUT_DIR"
  fi
done

# ---- expected duration -------------------------------------------------------------------
per_run=$(( (${#SCHEMES[@]} * REQUESTS - 1) * INTERVAL ))
echo "mode: $MODE$([[ $SMOKE == 1 ]] && echo ' (smoke)'), ${#RUNS[@]} run(s), ${#SCHEMES[@]} schemes x $REQUESTS request(s), one every ${INTERVAL}s, groth16"
if [[ $MODE != execute ]]; then
  echo "expected: ~$(( (per_run + 59) / 60 )) min of submissions per run, then waiting for the last proofs;"
  echo "          total ~$(( (${#RUNS[@]} * per_run + 59) / 60 )) min + proof time of the last requests of each run"
  echo "          (each run starts with a local execute of its 3 configurations, ~10-60 s)"
fi
echo "results: $OUT"

# ---- runs --------------------------------------------------------------------------------
mkdir -p "$OUT"
for run in "${RUNS[@]}"; do
  IFS='|' read -r name cmd extra elf sigs <<<"$run"
  args=(bench "$cmd" -p groth16 --requests "$REQUESTS" --interval "$INTERVAL" --out-dir "$OUT" --name "$name")
  # shellcheck disable=SC2206
  [[ -n $extra ]] && args+=($extra)
  for s in "${SCHEMES[@]}"; do
    IFS='|' read -r suffix fx <<<"$s"
    args+=(--run "$E/$elf$suffix=$F/$fx-$sigs-same.json")
  done
  case $MODE in
    cluster) args+=(--private-cluster) ;;
    execute) args+=(--execute-only) ;;
  esac
  echo
  echo "=== $name ($(date -u +%H:%M:%SZ))"
  echo "$OP ${args[*]}"
  if [[ $MODE == mock ]]; then SP1_PROVER=mock "$OP" "${args[@]}"; else "$OP" "${args[@]}"; fi
done
echo
echo "done ($(date -u +%H:%M:%SZ)). Per-request results: $OUT/<name>.prove.csv; local execute: $OUT/<name>.execute.csv"
