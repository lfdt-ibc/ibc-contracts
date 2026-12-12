#!/usr/bin/env bash
# Builds the real update-client and uc-and-membership SP1 programs in three variants each:
#   <name>                       default features: Ed25519 only (tendermint-rs without mldsa65)
#   <name>-mldsa65-raw           --features mldsa65: ML-DSA-65 verification without precompiles
#   <name>-mldsa65-keccak        --features mldsa65-keccak-precompile: SHAKE via KECCAK_PERMUTE
# ELFs go to ./elfs. Needs the SP1 toolchain (sp1up).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
"$HERE/setup-deps.sh"
PROVE="$(command -v cargo-prove >/dev/null 2>&1 && echo cargo-prove || echo "$HOME/.sp1/bin/cargo-prove")"
mkdir -p "$HERE/elfs"
cd "$HERE/../../sp1-programs"
for p in update-client uc-and-membership; do
  pkg="sp1-ics07-tendermint-$p"
  "$PROVE" prove build -p "$pkg" --elf-name "$pkg" --output-directory "$HERE/elfs"
  "$PROVE" prove build -p "$pkg" --features mldsa65 --elf-name "$pkg-mldsa65-raw" --output-directory "$HERE/elfs"
  "$PROVE" prove build -p "$pkg" --features mldsa65-keccak-precompile --elf-name "$pkg-mldsa65-keccak" --output-directory "$HERE/elfs"
done
ls -l "$HERE/elfs"
