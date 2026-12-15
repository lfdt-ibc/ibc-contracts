#!/usr/bin/env bash
# ML-DSA-65 vs Ed25519 benchmark of the SP1 update-client program. See README.md.
#
#   bench.sh setup     fetch and patch the dependencies into deps/ (gitignored)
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

case "${1:-}" in
  setup) setup ;;
  *) sed -n '2,5p' "$0"; exit 2 ;;
esac
