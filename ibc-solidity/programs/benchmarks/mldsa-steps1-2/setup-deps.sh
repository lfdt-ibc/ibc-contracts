#!/usr/bin/env bash
# Fetches the patched dependencies of the ML-DSA-65 benchmark into ./deps (gitignored) and applies
# the committed patches. [patch.crates-io] in the repo root Cargo.toml and in
# ibc-solidity/programs/sp1-programs/Cargo.toml points at these directories, so run this before
# any cargo command in those workspaces (build-programs.sh, run-cluster.sh and the workflow do).
#
#   deps/tendermint-rs   cometbft/tendermint-rs PR #1533 (zmanian, "verify ML-DSA-65 validator
#                        signatures", includes #1532) at its head commit, plus
#                        patches/tendermint-rs-pr1533-compat.patch: crate versions 0.41.0 -> 0.40.4
#                        and prost 0.14 -> 0.13, so it slots into ibc-contracts' 0.40 / prost 0.13
#                        dependency graph (ibc-rs 0.57, ibc-proto 0.51).
#   deps/keccak-0.2.3    keccak 0.2.3 from crates.io (sha256-checked) plus
#                        patches/keccak-0.2.3-sp1-keccak.patch: an sp1-precompile feature that routes
#                        keccak-f[1600] through SP1's KECCAK_PERMUTE syscall. RustCrypto ml-dsa's
#                        SHAKE (shake 0.1 -> keccak 0.2) uses it in the mldsa65-keccak-precompile build.
#
# Idempotent: a dependency is re-created only if its stamp (revision + patch hash) changed or its
# tree no longer matches the patch.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
DEPS="$HERE/deps"
PATCHES="$HERE/patches"
mkdir -p "$DEPS"

TM_REPO="https://github.com/cometbft/tendermint-rs.git"
TM_REV="a488fa5c075563af0d679825b099d9b2d5cb7c6f"   # PR #1533 head (zmanian:zaki/mldsa65-verify)
TM_PATCH="$PATCHES/tendermint-rs-pr1533-compat.patch"

KC_VERSION="0.2.3"
KC_URL="https://static.crates.io/crates/keccak/keccak-$KC_VERSION.crate"
KC_SHA256="6e02f1e37c90b7e3bbc99980de74d43c7e4c926069ab6265c66237d9b1e90fa8"
KC_PATCH="$PATCHES/keccak-$KC_VERSION-sp1-keccak.patch"

hash() { sha256sum "$1" | cut -d' ' -f1; }

# ---- tendermint-rs ------------------------------------------------------------------------
tm="$DEPS/tendermint-rs"
tm_stamp="$TM_REV $(hash "$TM_PATCH")"
if [[ -f $tm/.bench-stamp && $(cat "$tm/.bench-stamp") == "$tm_stamp" ]] \
  && [[ $(git -C "$tm" rev-parse HEAD 2>/dev/null) == "$TM_REV" ]] \
  && git -C "$tm" apply --reverse --check "$TM_PATCH" 2>/dev/null; then
  echo "deps/tendermint-rs: up to date"
else
  echo "deps/tendermint-rs: fetching $TM_REV and applying $(basename "$TM_PATCH")"
  rm -rf "$tm"
  git init -q "$tm"
  git -C "$tm" fetch -q --depth 1 "$TM_REPO" "$TM_REV"
  git -C "$tm" -c advice.detachedHead=false checkout -q FETCH_HEAD
  [[ $(git -C "$tm" rev-parse HEAD) == "$TM_REV" ]] || { echo "error: fetched the wrong revision" >&2; exit 1; }
  git -C "$tm" apply "$TM_PATCH"
  echo "$tm_stamp" > "$tm/.bench-stamp"
fi

# ---- keccak -------------------------------------------------------------------------------
kc="$DEPS/keccak-$KC_VERSION"
kc_stamp="$KC_SHA256 $(hash "$KC_PATCH")"
if [[ -f $kc/.bench-stamp && $(cat "$kc/.bench-stamp") == "$kc_stamp" ]] \
  && (cd "$kc" && patch -p1 -R --dry-run -s -f < "$KC_PATCH" >/dev/null 2>&1); then
  echo "deps/keccak-$KC_VERSION: up to date"
else
  echo "deps/keccak-$KC_VERSION: downloading from crates.io and applying $(basename "$KC_PATCH")"
  tmp="$(mktemp -d)"
  trap 'rm -rf "$tmp"' EXIT
  curl -fsSL --retry 3 -o "$tmp/crate.tar.gz" "$KC_URL"
  got="$(hash "$tmp/crate.tar.gz")"
  [[ $got == "$KC_SHA256" ]] || { echo "error: keccak checksum mismatch: $got" >&2; exit 1; }
  mkdir "$tmp/x"
  tar -xzf "$tmp/crate.tar.gz" -C "$tmp/x"
  rm -rf "$kc"
  mv "$tmp/x/keccak-$KC_VERSION" "$kc"
  rm -f "$kc/.cargo_vcs_info.json" "$kc/Cargo.toml.orig"
  (cd "$kc" && patch -p1 -s < "$KC_PATCH")
  echo "$kc_stamp" > "$kc/.bench-stamp"
fi

# Remove dependencies of earlier versions of this script.
rm -rf "$DEPS/libcrux-sha3-0.0.13"
