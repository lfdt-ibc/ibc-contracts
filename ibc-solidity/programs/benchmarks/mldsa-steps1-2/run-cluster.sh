#!/usr/bin/env bash
# Cluster benchmark runs for ML-DSA-65 vs Ed25519 (bench/mldsa-steps1-2).
#
#   ./run-cluster.sh --smoke     ONE groth16 request per scheme, update-client, 15 signatures
#                                (checks the cluster path; 3 requests, ~4 min)
#   ./run-cluster.sh             the 4 runs, one after another, into results/:
#                                  cluster-uc-15     update-client,                15 sigs
#                                  cluster-uc-174    update-client,               174 sigs
#                                  cluster-ucm1-15   uc-and-membership 1 packet,   15 sigs
#                                  cluster-ucm1-174  uc-and-membership 1 packet,  174 sigs
#                                each: Ed25519, ML-DSA-65 + Keccak, ML-DSA-65 raw; same
#                                validator set; 10 requests per scheme, groth16, --private-cluster.
#                                Requests are strictly one at a time: send, wait for the proof,
#                                pause GAP seconds (default 10), send the next; round-robin
#                                Ed25519 -> ML-DSA-65 + Keccak -> ML-DSA-65 raw.
#
# Test modes (send nothing to the network, need no key):
#   --execute-only   run every command with --execute-only instead of --private-cluster
#   --mock           run every command with SP1_PROVER=mock (no --private-cluster);
#                    REQUESTS and GAP default to 1 and 1 in this mode
# --only <name>   run just one run (e.g. --only cluster-uc-15). cluster-uc-15-mldsa-quick is a
#                  quick check: ML-DSA-65 + Keccak and raw only (no Ed25519), 3 requests each. --only also accepts the extra
#                  run cluster-uc-63 (update-client, exactly the top 2 validators absent: the
#                  verifier checks 63 signatures), which the default four-run list does not include
# Other options: --force overwrites existing results; OUT_DIR, REQUESTS, GAP, OPERATOR
# override the output directory, requests per scheme, seconds between one proof and the next
# request, and the operator binary.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
SMOKE=0 MODE=cluster FORCE=0 ONLY=
while [[ $# -gt 0 ]]; do
  a=$1; shift
  case "$a" in
    --only) ONLY=${1:?--only needs a run name}; shift ;;
    --smoke) SMOKE=1 ;;
    --execute-only) MODE=execute ;;
    --mock) MODE=mock ;;
    --force) FORCE=1 ;;
    -h|--help) sed -n '2,28p' "$0"; exit 0 ;;
    *) echo "unknown argument: $a" >&2; exit 2 ;;
  esac
done

OP="${OPERATOR:-$HERE/../../../../target/release/operator}"
E="$HERE/elfs"
F="$HERE/fixtures"
OUT="${OUT_DIR:-$HERE/results}"
REQUESTS_SET=${REQUESTS:+1}
if [[ $MODE == mock ]]; then REQUESTS="${REQUESTS:-1}"; GAP="${GAP:-1}"
else REQUESTS="${REQUESTS:-10}"; GAP="${GAP:-10}"; fi
[[ $SMOKE == 1 ]] && REQUESTS=1

# name | operator subcommand | extra flags | ELF base name | signatures
RUNS=(
  "cluster-uc-15|update-client||sp1-ics07-tendermint-update-client|15"
  "cluster-uc-174|update-client||sp1-ics07-tendermint-update-client|174"
  "cluster-ucm1-15|uc-and-membership|--packets 1|sp1-ics07-tendermint-uc-and-membership|15"
  "cluster-ucm1-174|uc-and-membership|--packets 1|sp1-ics07-tendermint-uc-and-membership|174"
)
# Extra runs, selectable only with --only.
EXTRA_RUNS=(
  # Quick sense check: ML-DSA-65 + Keccak and ML-DSA-65 raw only (no Ed25519), 3 requests each.
  "cluster-uc-15-mldsa-quick|update-client||sp1-ics07-tendermint-update-client|15"
  "cluster-uc-63|update-client||sp1-ics07-tendermint-update-client|63"
)
[[ $SMOKE == 1 ]] && RUNS=("cluster-smoke-uc-15|update-client||sp1-ics07-tendermint-update-client|15")
if [[ -n $ONLY ]]; then
  sel=()
  for run in "${RUNS[@]}" "${EXTRA_RUNS[@]}"; do [[ ${run%%|*} == "$ONLY" ]] && sel+=("$run"); done
  [[ ${#sel[@]} == 1 ]] || { echo "error: --only: no run named $ONLY" >&2; exit 2; }
  RUNS=("${sel[@]}")
fi

# scheme: ELF suffix and fixture prefix
SCHEMES=("|ed25519" "-mldsa65-keccak|mldsa65" "-mldsa65-raw|mldsa65")
if [[ $ONLY == cluster-uc-15-mldsa-quick ]]; then
  SCHEMES=("-mldsa65-keccak|mldsa65" "-mldsa65-raw|mldsa65")
  [[ $MODE != mock && -z $REQUESTS_SET ]] && REQUESTS=3
fi

# The patched dependencies the ELFs and the operator are built from (idempotent, no-op if current).
"$HERE/setup-deps.sh"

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
# Requests are sequential, so a run takes (requests x (proof time + submit + GAP)). Proof time
# per request is estimated from the measured prover gas: the PoC (55.5M gas, ML-DSA-65 + Keccak,
# 15 sigs) took 68 s from submit to proof, so ~40 s + ~0.5 s per million gas is used here.
# This is a rough guess for planning, not a measurement of the other configurations.
# name -> estimated seconds per request for (Ed25519, ML-DSA+Keccak, ML-DSA raw)
est() {
  case "$1" in
    *uc-15|*smoke-uc-15)  echo "45 70 75" ;;
    *uc-63)               echo "47 95 120" ;;
    *mldsa-quick)         echo "75 90" ;;
    *uc-174)              echo "52 150 230" ;;
    *ucm1-15)             echo "45 70 75" ;;
    *ucm1-174)            echo "52 150 230" ;;
  esac
}
total=0
echo "mode: $MODE$([[ $SMOKE == 1 ]] && echo ' (smoke)'), ${#RUNS[@]} run(s), ${#SCHEMES[@]} schemes x $REQUESTS request(s), one at a time, ${GAP}s gap, groth16"
if [[ $MODE != execute ]]; then
  for run in "${RUNS[@]}"; do
    IFS='|' read -r name _ _ _ _ <<<"$run"
    secs=0
    for t in $(est "$name"); do secs=$(( secs + REQUESTS * (t + GAP) )); done
    [[ $MODE == mock ]] && secs=$(( ${#SCHEMES[@]} * REQUESTS * (5 + GAP) ))
    total=$(( total + secs ))
    echo "  $name: ~$(( (secs + 59) / 60 )) min"
  done
  echo "expected total: ~$(( (total + 59) / 60 )) min (estimate; proof times on the cluster vary)"
fi
echo "results: $OUT"

# ---- runs --------------------------------------------------------------------------------
mkdir -p "$OUT"
for run in "${RUNS[@]}"; do
  IFS='|' read -r name cmd extra elf sigs <<<"$run"
  args=(bench "$cmd" -p groth16 --requests "$REQUESTS" --gap "$GAP" --out-dir "$OUT" --name "$name")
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
