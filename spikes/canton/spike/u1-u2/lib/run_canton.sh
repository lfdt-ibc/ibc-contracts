#!/usr/bin/env bash
# Fresh DBs + DAR + synchronizer; runs lib/scenario.canton. Output in out/.
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
CANTON_HOME=${CANTON_HOME:?set CANTON_HOME to an unpacked canton-open-source-3.8.1 release, see spikes/canton/spike/README.md}
export JAVA_HOME=${JAVA_HOME:-/usr/lib/jvm/java-21-openjdk-amd64}
export PATH=$JAVA_HOME/bin:$HOME/.dpm/bin:$PATH
for db in u_m1 u_m2 u_core u_ift u_user u_relayer; do
  PGPASSWORD=canton psql -h localhost -U canton -d postgres -q -c "drop database if exists $db with (force);" -c "create database $db;" 2>/dev/null
done
(cd "$here/daml/ibc" && dpm build > /dev/null)
export U_DAR="$here/daml/ibc/.daml/dist/ibc-u1u2-0.0.1.dar"
export TEST_OUT="$here/out"
rm -rf "$TEST_OUT"; mkdir -p "$TEST_OUT"
cat "$here/lib/bootstrap.canton" "$here/lib/scenario.canton" > "$TEST_OUT/combined.canton"
cd "$TEST_OUT"
status=0
"$CANTON_HOME/bin/canton" run "$TEST_OUT/combined.canton" -c "$here/lib/u.conf" --log-file-name "$TEST_OUT/canton.log" > "$TEST_OUT/console.out" 2>&1 || status=$?
grep -E "^(RESULT|INFO)" "$TEST_OUT/console.out" || true
# full transaction shape as the mediators saw it (informee tree, all ViewParticipantData blinded)
for d in "$TEST_OUT"/*/; do
  [ -f "$d/meta.tsv" ] || continue
  ts=$(awk -F'\t' '$1=="request_ts"{print $2}' "$d/meta.tsv")
  PGPASSWORD=canton psql -h localhost -U canton -d u_m1 -Atc "select encode(sequenced_event,'hex') from common_sequenced_events where ts=$ts" | xxd -r -p > "$d/mediator_request_event.bin"
done
exit $status
