#!/usr/bin/env bash
# Fetches the two patched dependencies of the ML-DSA-65 benchmark into ./deps (gitignored) and
# applies the committed patches. [patch.crates-io] in the repo root Cargo.toml and in
# ibc-solidity/programs/sp1-programs/Cargo.toml points at these directories, so run this before
# any cargo command in those workspaces (build-programs.sh and run-cluster.sh call it).
#
#   deps/tendermint-rs          cometbft/tendermint-rs at a2aa5bff (the revision ibc-contracts
#                               used before) + patches/tendermint-rs-mldsa65.patch
#   deps/libcrux-sha3-0.0.13    libcrux-sha3 0.0.13 from crates.io (sha256-checked)
#                               + patches/libcrux-sha3-0.0.13-sp1-keccak.patch
#
# Idempotent: a dependency is re-created only if its stamp (revision + patch hash) changed or
# its tree no longer matches the patch.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
DEPS="$HERE/deps"
PATCHES="$HERE/patches"
mkdir -p "$DEPS"

TM_REPO="https://github.com/cometbft/tendermint-rs.git"
TM_REV="a2aa5bffcb2a2b62f775ba0c150819ff3341f881"
TM_PATCH="$PATCHES/tendermint-rs-mldsa65.patch"

LC_VERSION="0.0.13"
LC_URL="https://static.crates.io/crates/libcrux-sha3/libcrux-sha3-$LC_VERSION.crate"
LC_SHA256="820f37a6e9c7ced5eeb3e8b48217ec0a23a950ca0ffadecfa0e55c837af36734"
LC_PATCH="$PATCHES/libcrux-sha3-$LC_VERSION-sp1-keccak.patch"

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

# ---- libcrux-sha3 -------------------------------------------------------------------------
lc="$DEPS/libcrux-sha3-$LC_VERSION"
lc_stamp="$LC_SHA256 $(hash "$LC_PATCH")"
if [[ -f $lc/.bench-stamp && $(cat "$lc/.bench-stamp") == "$lc_stamp" ]] \
  && (cd "$lc" && patch -p1 -R --dry-run -s -f < "$LC_PATCH" >/dev/null 2>&1); then
  echo "deps/libcrux-sha3-$LC_VERSION: up to date"
else
  echo "deps/libcrux-sha3-$LC_VERSION: downloading from crates.io and applying $(basename "$LC_PATCH")"
  tmp="$(mktemp -d)"
  trap 'rm -rf "$tmp"' EXIT
  curl -fsSL --retry 3 -o "$tmp/crate.tar.gz" "$LC_URL"
  got="$(hash "$tmp/crate.tar.gz")"
  [[ $got == "$LC_SHA256" ]] || { echo "error: libcrux-sha3 checksum mismatch: $got" >&2; exit 1; }
  mkdir "$tmp/x"
  tar -xzf "$tmp/crate.tar.gz" -C "$tmp/x"
  rm -rf "$lc"
  mv "$tmp/x/libcrux-sha3-$LC_VERSION" "$lc"
  rm -f "$lc/.cargo_vcs_info.json" "$lc/Cargo.toml.orig"
  (cd "$lc" && patch -p1 -s < "$LC_PATCH")
  echo "$lc_stamp" > "$lc/.bench-stamp"
fi
