#!/usr/bin/env bash
# ML-DSA-65 vs Ed25519 benchmark of the SP1 update-client program. See README.md.
#
#   bench.sh setup            fetch and patch the dependencies into deps/ (gitignored)
#   bench.sh build            setup, the three update-client ELFs (elfs/) and the operator
#   bench.sh execute          local execute at 15 and 63 signatures -> out/uc-{15,63}.*
#   bench.sh cluster <run>    3 schemes x 10 groth16 requests on the private cluster, one at a
#                             time, no gap -> out/cluster-<run>.* (needs NETWORK_PRIVATE_KEY)
#     runs: uc-15 uc-63 (180 validators, height 34285856), and from height 34323399:
#           uc-n180-15 uc-n180-63 (180), uc-n100-14 uc-n100-57 (top 100), uc-n50-11 uc-n50-38 (top 50)
#     <run>-x50 (uc-n180-15-x50, uc-n180-63-x50, uc-n50-11-x50, uc-n50-38-x50): the same with 50 requests per scheme
#   bench.sh cluster real-hub-baseline   10 real Hub updates only -> out/real-hub-baseline/
#   bench.sh cluster real-hub-baseline-x50   the same with 50 -> out/real-hub-baseline-x50/
#   bench.sh cluster concurrency-test    16 ML-DSA-65 + Keccak n180-15 requests in 4 phases of 4:
#                             --concurrency 1, 2, 4, 1 -> out/concurrency-test/concurrency-test.csv
#   bench.sh cluster concurrency-test-ed25519   the same with the Ed25519 ELF on ed25519-n180-15
#                             -> out/concurrency-test-ed25519/concurrency-test-ed25519.csv
#   bench.sh real-hub         10 real Hub updates (H -> H+100, operator fixtures update-client) interleaved
#                             with 10 synthetic ed25519-n180-15 requests -> out/real-hub/real-hub.csv
#
# Env: OUT_DIR (default out/), OPERATOR (default <repo>/target/release/operator), FORCE=1 to
# overwrite earlier cluster results. With GITHUB_STEP_SUMMARY set, the summary tables are
# appended to it.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"

# cometbft/tendermint-rs PR #1533 ("verify ML-DSA-65 validator signatures", zmanian; includes
# #1532) at its head commit, plus patches/tendermint-rs-pr1533-compat.patch (crate versions
# 0.41.0 -> 0.40.4 and prost 0.14 -> 0.13, so it fits ibc-contracts' dependency graph).
TM_REPO="https://github.com/cometbft/tendermint-rs.git"
TM_REV="a488fa5c075563af0d679825b099d9b2d5cb7c6f"
# keccak 0.2.3 (RustCrypto ml-dsa -> shake 0.1 -> keccak 0.2) plus patches/keccak-0.2.3-sp1-keccak.patch:
# an sp1-precompile feature that routes keccak-f[1600] through SP1's KECCAK_PERMUTE syscall.
KC_URL="https://static.crates.io/crates/keccak/keccak-0.2.3.crate"
KC_SHA256="6e02f1e37c90b7e3bbc99980de74d43c7e4c926069ab6265c66237d9b1e90fa8"

DEPS="$HERE/deps"
PATCHES="$HERE/patches"

hash() { sha256sum "$1" | cut -d' ' -f1; }

# Fetch and patch both dependencies; idempotent (a dependency is recreated only if its revision,
# its patch or its tree changed).
setup() {
  mkdir -p "$DEPS"
  local tm="$DEPS/tendermint-rs" tm_patch="$PATCHES/tendermint-rs-pr1533-compat.patch"
  local tm_stamp
  tm_stamp="$TM_REV $(hash "$tm_patch")"
  if [[ -f $tm/.bench-stamp && $(cat "$tm/.bench-stamp") == "$tm_stamp" ]] \
    && [[ $(git -C "$tm" rev-parse HEAD 2>/dev/null) == "$TM_REV" ]] \
    && git -C "$tm" apply --reverse --check "$tm_patch" 2>/dev/null; then
    echo "deps/tendermint-rs: up to date"
  else
    echo "deps/tendermint-rs: fetching $TM_REV and applying $(basename "$tm_patch")"
    rm -rf "$tm"
    git init -q "$tm"
    git -C "$tm" fetch -q --depth 1 "$TM_REPO" "$TM_REV"
    git -C "$tm" -c advice.detachedHead=false checkout -q FETCH_HEAD
    [[ $(git -C "$tm" rev-parse HEAD) == "$TM_REV" ]] || { echo "error: fetched the wrong revision" >&2; exit 1; }
    git -C "$tm" apply "$tm_patch"
    echo "$tm_stamp" > "$tm/.bench-stamp"
  fi

  local kc="$DEPS/keccak-0.2.3" kc_patch="$PATCHES/keccak-0.2.3-sp1-keccak.patch"
  local kc_stamp
  kc_stamp="$KC_SHA256 $(hash "$kc_patch")"
  if [[ -f $kc/.bench-stamp && $(cat "$kc/.bench-stamp") == "$kc_stamp" ]] \
    && (cd "$kc" && patch -p1 -R --dry-run -s -f < "$kc_patch" >/dev/null 2>&1); then
    echo "deps/keccak-0.2.3: up to date"
  else
    echo "deps/keccak-0.2.3: downloading from crates.io and applying $(basename "$kc_patch")"
    local tmp
    tmp="$(mktemp -d)"
    curl -fsSL --retry 3 -o "$tmp/crate.tar.gz" "$KC_URL"
    [[ $(hash "$tmp/crate.tar.gz") == "$KC_SHA256" ]] || { echo "error: keccak checksum mismatch" >&2; exit 1; }
    mkdir "$tmp/x"
    tar -xzf "$tmp/crate.tar.gz" -C "$tmp/x"
    rm -rf "$kc"
    mv "$tmp/x/keccak-0.2.3" "$kc"
    rm -rf "$tmp" "$kc/.cargo_vcs_info.json" "$kc/Cargo.toml.orig"
    (cd "$kc" && patch -p1 -s < "$kc_patch")
    echo "$kc_stamp" > "$kc/.bench-stamp"
  fi
}

ROOT="$(cd "$HERE/../../../.." && pwd)"
ELFS="$HERE/elfs"
FIXTURES="$HERE/fixtures"
OUT="${OUT_DIR:-$HERE/out}"
OPERATOR="${OPERATOR:-$ROOT/target/release/operator}"
PKG=sp1-ics07-tendermint-update-client

# The three update-client ELFs (Ed25519 = the default build) and the operator.
build() {
  setup
  local prove
  prove="$(command -v cargo-prove >/dev/null 2>&1 && echo cargo-prove || echo "$HOME/.sp1/bin/cargo-prove")"
  mkdir -p "$ELFS"
  (
    cd "$ROOT/ibc-solidity/programs/sp1-programs"
    "$prove" prove build -p $PKG --elf-name $PKG --output-directory "$ELFS" --locked
    "$prove" prove build -p $PKG --features mldsa65 --elf-name $PKG-mldsa65-raw --output-directory "$ELFS" --locked
    "$prove" prove build -p $PKG --features mldsa65-keccak-precompile --elf-name $PKG-mldsa65-keccak --output-directory "$ELFS" --locked
  )
  (cd "$ROOT" && cargo build --release --locked -p sp1-ics07-tendermint-operator)
}

# operator bench update-client for one signature count; extra arguments are passed through.
bench() {
  local n=$1 name=$2
  shift 2
  for f in "$OPERATOR" "$ELFS/$PKG" "$ELFS/$PKG-mldsa65-keccak" "$ELFS/$PKG-mldsa65-raw" \
    "$FIXTURES/ed25519-$n.json" "$FIXTURES/mldsa65-$n.json"; do
    [[ -f $f ]] || { echo "error: missing $f (run: bench.sh build)" >&2; exit 1; }
  done
  "$OPERATOR" bench update-client --out-dir "$OUT" --name "$name" \
    --run "$ELFS/$PKG=$FIXTURES/ed25519-$n.json" \
    --run "$ELFS/$PKG-mldsa65-keccak=$FIXTURES/mldsa65-$n.json" \
    --run "$ELFS/$PKG-mldsa65-raw=$FIXTURES/mldsa65-$n.json" "$@"
  if [[ -n ${GITHUB_STEP_SUMMARY:-} ]]; then cat "$OUT/$name.summary.md" >> "$GITHUB_STEP_SUMMARY"; fi
}

# Cluster runs: name -> fixture suffix (fixtures/{ed25519,mldsa65}-<suffix>.json).
CLUSTER_RUNS="real-hub-baseline real-hub-baseline-x50 concurrency-test concurrency-test-ed25519 uc-15 uc-63 uc-n180-15 uc-n180-63 uc-n100-14 uc-n100-57 uc-n50-11 uc-n50-38 uc-n180-15-x50 uc-n180-63-x50 uc-n50-11-x50 uc-n50-38-x50"

cluster() {
  local run=${1:-} n reqs=10
  [[ " $CLUSTER_RUNS " == *" $run "* ]]     || { echo "usage: bench.sh cluster <run>, run one of: $CLUSTER_RUNS" >&2; exit 2; }
  # real-hub-baseline: 10 real Hub updates only (see real_hub below).
  if [[ $run == real-hub-baseline ]]; then real_hub baseline; return; fi
  if [[ $run == real-hub-baseline-x50 ]]; then real_hub baseline 50; return; fi
  if [[ $run == concurrency-test ]]; then concurrency_test keccak; return; fi
  if [[ $run == concurrency-test-ed25519 ]]; then concurrency_test ed25519; return; fi
  n=${run#uc-}
  if [[ $n == *-x50 ]]; then n=${n%-x50} reqs=50; fi
  [[ -n ${NETWORK_PRIVATE_KEY:-} ]] || { echo "error: NETWORK_PRIVATE_KEY is not set" >&2; exit 1; }
  [[ ${FORCE:-} == 1 || ! -e $OUT/cluster-$run.prove.csv ]] \
    || { echo "error: $OUT/cluster-$run.prove.csv exists (FORCE=1 to overwrite)" >&2; exit 1; }
  echo "cluster-$run: 3 schemes x $reqs groth16 requests on the private cluster, one at a time, no gap"
  bench "$n" "cluster-$run" --private-cluster -p groth16 --requests "$reqs"
}

# Concurrency test: ML-DSA-65 + Keccak on mldsa65-n180-15, groth16, private cluster, 4 phases of
# 4 requests with --concurrency 1 (A), 2 (B), 4 (C) and 1 again (D, drift check); 16 requests.
# Each phase starts after the previous one has finished. Combined CSV with a phase column.
# "concurrency_test ed25519": the same with the Ed25519 ELF on ed25519-n180-15.
concurrency_test() {
  local name=concurrency-test label="ML-DSA-65 + Keccak" elf="$ELFS/$PKG-mldsa65-keccak" fx="$FIXTURES/mldsa65-n180-15.json" o p k
  if [[ ${1:-} == ed25519 ]]; then
    name=concurrency-test-ed25519 label=Ed25519 elf="$ELFS/$PKG" fx="$FIXTURES/ed25519-n180-15.json"
  fi
  o="$OUT/$name"
  [[ -n ${NETWORK_PRIVATE_KEY:-} ]] || { echo "error: NETWORK_PRIVATE_KEY is not set" >&2; exit 1; }
  for f in "$OPERATOR" "$elf" "$fx"; do [[ -f $f ]] || { echo "error: missing $f (run: bench.sh build)" >&2; exit 1; }; done
  [[ ${FORCE:-} == 1 || ! -e $o/$name.csv ]]     || { echo "error: $o/$name.csv exists (FORCE=1 to overwrite)" >&2; exit 1; }
  mkdir -p "$o"
  for p in A:1 B:2 C:4 D:1; do
    k=${p#*:} p=${p%%:*}
    echo "$name phase $p: 4 $label n180-15 groth16 requests, --concurrency $k"
    "$OPERATOR" bench update-client --out-dir "$o" --name "phase-$p" --private-cluster -p groth16       --requests 4 --concurrency "$k" --run "$elf=$fx"
    if [[ -n ${GITHUB_STEP_SUMMARY:-} ]]; then cat "$o/phase-$p.summary.md" >> "$GITHUB_STEP_SUMMARY"; fi
  done
  python3 -I - "$o" "$name" <<'EOF'
import csv, sys
o, name = sys.argv[1], sys.argv[2]
rows = []
for p in "ABCD":
    for r in csv.DictReader(open(f"{o}/phase-{p}.prove.csv")):
        rows.append({"phase": p, **r})
with open(f"{o}/{name}.csv", "w", newline="") as f:
    w = csv.DictWriter(f, fieldnames=list(rows[0]))
    w.writeheader()
    w.writerows(rows)
print(f"{name}: {len(rows)} requests -> {o}/{name}.csv")
EOF
}

# Real Hub headers through the existing `operator fixtures update-client` vs the synthetic fixture
# ed25519-n180-15, interleaved one request at a time, no gap (10 real + 10 synthetic).
# "real_hub baseline" (bench.sh cluster real-hub-baseline) sends the 10 real updates only.
# Real blocks come from REAL_HUB_RPC (default polkachu: publicnode's /status reports an all-zero
# secp256k1 node key that tendermint-rs can't parse, so the operator fails there before proving).
real_hub() {
  local name=real-hub kinds="real synthetic" count=10
  if [[ ${1:-} == baseline ]]; then name=real-hub-baseline kinds=real; fi
  if [[ ${2:-} == 50 ]]; then name=real-hub-baseline-x50 count=50; fi
  [[ -n ${NETWORK_PRIVATE_KEY:-} ]] || { echo "error: NETWORK_PRIVATE_KEY is not set" >&2; exit 1; }
  export TENDERMINT_RPC_URL=${REAL_HUB_RPC:-https://cosmos-rpc.polkachu.com}
  local o="$OUT/$name" py="python3 -I $HERE/real_hub.py" rel=ibc-solidity/programs/sp1-programs
  local sp1="$ROOT/$rel/target/elf-compilation/riscv64im-succinct-zkvm-elf/release/sp1-ics07-tendermint"
  mkdir -p "$o"
  (cd "$ROOT/$rel" && for p in membership uc-and-membership misbehaviour; do
    "${PROVE:-$HOME/.sp1/bin/cargo-prove}" prove build -p "sp1-ics07-tendermint-$p" --locked; done)
  echo "kind,height_pair,request_id,explorer_url,wall_seconds,network_seconds,gas,cycles,signatures_verified,block_source" > "$o/$name.csv"
  local h t0 id sigs
  for h in $($py heights "$count"); do
    for kind in $kinds; do
      t0=$(date +%s.%N)
      if [[ $kind == real ]]; then
        sigs=$($py replay "$h")
        (cd "$ROOT" && RUST_LOG=info "$OPERATOR" fixtures update-client \
          --trusted-block "$h" --target-block $((h + 100)) --private-cluster -p groth16 -o "$o/real-$h.json" \
          --update-client-path "$ELFS/$PKG" --membership-path "$sp1-membership" \
          --uc-and-membership-path "$sp1-uc-and-membership" --misbehaviour-path "$sp1-misbehaviour") > "$o/real-$h.log" 2>&1 || true
        id=$(grep -oE 'Created request 0x[0-9a-f]{64}' "$o/real-$h.log" | head -1 | cut -d' ' -f3 || true)
      else
        hh=$h h=34323399 sigs=15
        RUST_LOG=info "$OPERATOR" bench update-client --private-cluster -p groth16 --requests 1 --out-dir "$o" --name "synthetic-$t0" \
          --run "$ELFS/$PKG=$FIXTURES/ed25519-n180-15.json" > "$o/synthetic-$t0.log" 2>&1 || true
        id=$(grep -oE 'Created request 0x[0-9a-f]{64}' "$o/synthetic-$t0.log" | head -1 | cut -d' ' -f3 || true)
      fi
      local wall; wall=$(printf %.1f "$(echo "$(date +%s.%N) - $t0" | bc)")
      [[ -n $id ]] && "$OPERATOR" bench lookup "$id" --private-cluster > "$o/lookup-$id.json" 2>&1 || true
      $py row "$kind" "$h" "$o/lookup-$id.json" "$wall" "$sigs" "$id" | tee -a "$o/$name.csv"
      if [[ $kind == synthetic ]]; then h=$hh; fi
    done
  done
}

case "${1:-}" in
  setup) setup ;;
  build) build ;;
  execute) bench 15 uc-15 --execute-only && bench 63 uc-63 --execute-only ;;
  cluster) cluster "${2:-}" ;;
  real-hub) real_hub ;;
  *) sed -n '2,18p' "$0"; exit 2 ;;
esac
