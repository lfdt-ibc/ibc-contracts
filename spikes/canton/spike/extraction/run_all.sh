#!/usr/bin/env bash
# End-to-end reproduction: fresh local synchronizer -> create contract -> extract on P2 -> standalone verification.
# Prereqs: see README (JDK 21, Postgres with user canton/canton, Canton 3.8.1 tarball unpacked, dpm, zstd, python3 +
# cryptography, foundry).
set -euo pipefail
S="$(cd "$(dirname "$0")" && pwd)"
OUT=${SPIKE_OUT:-$S/out}
export PATH=$HOME/.dpm/bin:$HOME/.foundry/bin:$PATH

(cd $S/daml && dpm build >/dev/null)
rm -rf "$OUT"
SPIKE_OUT="$OUT" $S/topology/run.sh $S/topology/common.canton $S/topology/extract.canton > $S/topology/log/run_all.out 2>&1 \
  || { tail -50 $S/topology/log/run_all.out; exit 1; }
grep -E "^(PSID|UPDATE_ID|CONTRACT_ID|RESULT|DECRYPTED|exported)" $S/topology/log/run_all.out

# DB-only route: raw events + P2's encryption key straight from Postgres, decrypted without Canton code
$S/topology/export_db.sh "$OUT"
PGPASSWORD=canton psql -h localhost -U canton -d p2 -Atc \
  "select encode(data,'hex') from common_crypto_private_keys where purpose=1" | xxd -r -p > "$OUT/db/p2_encryption_key_row.bin"
python3 -I $S/verifier/decrypt_from_db.py "$OUT/db/request_event.bin" "$OUT/db/p2_encryption_key_row.bin" "$OUT/db/decrypted"
cmp "$OUT/db/decrypted/light_view_tree_0_0.bin" "$OUT/light_view_tree_0_0.bin" && echo "DB-route view tree == Canton-decrypted view tree"

python3 -I $S/verifier/build_proof.py "$OUT" "$OUT/proof.json"
python3 -I $S/verifier/verify.py "$OUT/proof.json"
python3 -I $S/verifier/ecrecover_repro.py "$OUT/proof.json" $S/foundry/test/fixture.json
[ -d $S/foundry/lib/forge-std ] || git clone -q --depth 1 https://github.com/foundry-rs/forge-std $S/foundry/lib/forge-std   # not committed
(cd $S/foundry && forge test -vv)
