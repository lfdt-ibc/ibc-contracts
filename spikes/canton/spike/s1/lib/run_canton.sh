#!/usr/bin/env bash
# Fresh DBs + DAR + synchronizer; runs lib/scenario.canton. Output in out/.
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
CANTON_HOME=${CANTON_HOME:?set CANTON_HOME to an unpacked canton-open-source-3.8.1 release, see spikes/canton/spike/README.md}
export JAVA_HOME=${JAVA_HOME:-/usr/lib/jvm/java-21-openjdk-amd64}
export PATH=$JAVA_HOME/bin:$HOME/.dpm/bin:$HOME/.foundry/bin:$PATH
: "${IFT_ADDRESS:?IFT_ADDRESS (IFT token address of the Foundry deployment) must be set}"
# the forged GMP call: iftMint(attacker, 1_000_000)
export FORGED_MINT_CALL=$(cast calldata "iftMint(address,uint256)" 0x00000000000000000000000000000000000BAd00 1000000 | sed 's/^0x//')
for db in s1_m1 s1_m2 s1_core s1_ift s1_x s1_relayer; do
  PGPASSWORD=canton psql -h localhost -U canton -d postgres -q -c "drop database if exists $db with (force);" -c "create database $db;" 2>/dev/null
done
(cd "$here/daml/s1" && dpm build > /dev/null)
export S1_DAR="$here/daml/s1/.daml/dist/ibc-s1-0.0.1.dar"
export TEST_OUT="$here/out"
rm -rf "$TEST_OUT"; mkdir -p "$TEST_OUT"
cat "$here/lib/bootstrap.canton" "$here/lib/scenario.canton" > "$TEST_OUT/combined.canton"
cd "$TEST_OUT"
status=0
"$CANTON_HOME/bin/canton" run "$TEST_OUT/combined.canton" -c "$here/lib/s1.conf" --log-file-name "$TEST_OUT/canton.log" > "$TEST_OUT/console.out" 2>&1 || status=$?
grep -E "^(RESULT|INFO)" "$TEST_OUT/console.out" || true
grep -ohE "(TEMPLATE_PRECONDITION_VIOLATED|DAML_INTERPRETATION_ERROR|UNHANDLED_EXCEPTION)[^\"]{0,240}" "$TEST_OUT/console.out" | sort -u | head -3 || true
exit $status
