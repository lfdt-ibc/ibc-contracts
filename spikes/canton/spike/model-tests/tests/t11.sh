#!/usr/bin/env bash
# Rebuilds from scratch (fresh DBs, DAR, synchronizer). Output: out/t11/ (results.txt, console.out, canton.log).
set -uo pipefail
cd "$(dirname "$0")/.."
export PATH=$HOME/.dpm/bin:$HOME/.foundry/bin:$PATH
(cd daml/crypto21 && dpm build >/dev/null); (cd daml/crypto23 && dpm build >/dev/null)
export CRYPTO21_DAR=$PWD/daml/crypto21/.daml/dist/ibc-crypto-lf21-0.0.1.dar CRYPTO23_DAR=$PWD/daml/crypto23/.daml/dist/ibc-crypto-lf23-0.0.1.dar
echo "== compile matrix (LF target x primitive)"; lib/lf_matrix.sh /tmp/lf_matrix
mkdir -p out/t11-pre && python3 -I lib/t11_reference.py out/t11-pre
# run.sh wipes out/t11, so the inputs are copied in by a pre-script
cp out/t11-pre/* /tmp/ ; lib/run.sh t11 tests/t11_pre.canton tests/t11_crypto.canton
[ -d t11/lib/forge-std ] || git clone -q --depth 1 https://github.com/foundry-rs/forge-std t11/lib/forge-std   # not committed
echo "== Solidity (real ICS24Host.sol from lfdt-ibc/ibc-contracts)"; (cd t11 && forge test -vv 2>&1 | grep -E "PASS|FAIL|0x|ICS24Host" )
