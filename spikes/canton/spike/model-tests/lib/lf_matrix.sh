#!/usr/bin/env bash
# Compile tiny probe packages for each Daml-LF target and report which features compile.
# Usage: lf_matrix.sh <out_dir>     (prints a table; leaves DARs in <out_dir>/<probe>-<target>/.daml/dist)
set -uo pipefail
export PATH=$HOME/.dpm/bin:$PATH
out=${1:?out dir}
mkdir -p "$out"
declare -A PROBE
PROBE[sha256]='import DA.Crypto.Text
f : Text -> Text
f = sha256'
PROBE[keccak256]='import DA.Crypto.Text
f : Text -> Text
f = keccak256'
PROBE[secp256k1]='import DA.Crypto.Text
f : Text -> Text -> Text -> Bool
f = secp256k1'
PROBE[secp256k1WithEcdsaOnly]='import DA.Crypto.Text
f : Text -> Text -> Text -> Bool
f = secp256k1WithEcdsaOnly'
PROBE[toHexText]='import DA.Crypto.Text
f : Text -> Text
f = toHex'
PROBE[contractKey]='template K
  with
    owner : Party
    k : Text
  where
    signatory owner
    key (owner, k) : (Party, Text)
    maintainer key._1'
for target in 2.1 2.2 2.3 2.4 2.dev; do
  for probe in sha256 keccak256 secp256k1 secp256k1WithEcdsaOnly toHexText contractKey; do
    d="$out/$probe-$target"; rm -rf "$d"; mkdir -p "$d/daml"
    printf 'sdk-version: 3.7.7\nname: probe-%s\nversion: 0.0.1\nsource: daml\ndependencies: [daml-prim, daml-stdlib]\nbuild-options: ["--target=%s"]\n' "$(echo $probe | tr A-Z a-z)" "$target" > "$d/daml.yaml"
    printf 'module Probe where\n%s\n' "${PROBE[$probe]}" > "$d/daml/Probe.daml"
    if (cd "$d" && dpm build > build.log 2>&1); then res=OK; else res="FAIL: $(grep -iE 'error|not supported|requires|feature' "$d/build.log" | grep -v '^\s*$' | head -2 | tr '\n' ' ' | cut -c1-200)"; fi
    printf '%-6s %-24s %s\n' "$target" "$probe" "$res"
  done
done
