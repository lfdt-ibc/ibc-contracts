#!/usr/bin/env bash
# Builds every guest ELF into ./elfs. Needs the SP1 toolchain (sp1up) on PATH.
set -euo pipefail
cd "$(dirname "$0")"
PROVE="$(command -v cargo-prove >/dev/null 2>&1 && echo cargo-prove || echo "$HOME/.sp1/bin/cargo-prove")"
OUT="$PWD/elfs"
mkdir -p "$OUT"

build() { # <workspace> <package> <elf-name> [features]
  local ws=$1 pkg=$2 elf=$3 feat=${4:-}
  echo "== $ws/$pkg -> elfs/$elf ${feat:+(features: $feat)}"
  (cd "programs/$ws" && "$PROVE" prove build -p "$pkg" --elf-name "$elf" --output-directory "$OUT" ${feat:+--features "$feat"})
}

build patched ed25519-guest          ed25519
build patched valset-hash-guest      valset-hash
build patched mldsa-rustcrypto-guest mldsa-rustcrypto-precompile
build patched mldsa-rustcrypto-guest mldsa-rustcrypto-precompile-ct cycle-tracker
build patched mldsa-libcrux-guest    mldsa-libcrux-precompile
build patched mldsa-libcrux-guest    mldsa-libcrux-precompile-ct cycle-tracker
build raw     mldsa-rustcrypto-guest mldsa-rustcrypto-raw
build raw     mldsa-rustcrypto-guest mldsa-rustcrypto-raw-ct cycle-tracker
build raw     mldsa-libcrux-guest    mldsa-libcrux-raw
build raw     mldsa-libcrux-guest    mldsa-libcrux-raw-ct cycle-tracker
ls -l "$OUT"
