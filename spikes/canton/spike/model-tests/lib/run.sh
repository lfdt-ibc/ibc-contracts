#!/usr/bin/env bash
# Usage: lib/run.sh <test-name> <test.canton> [extra .canton ...]
# Rebuilds from scratch: fresh Postgres DBs, fresh DAR, fresh synchronizer; output in out/<test-name>/.
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
name=$1; shift
CANTON_HOME=${CANTON_HOME:?set CANTON_HOME to an unpacked canton-open-source-3.8.1 release, see spikes/canton/spike/README.md}
export JAVA_HOME=${JAVA_HOME:-/usr/lib/jvm/java-21-openjdk-amd64}
export PATH=$JAVA_HOME/bin:$HOME/.dpm/bin:$PATH
export JAVA_OPTS="${JAVA_OPTS:--Xmx6g}"
for db in mt_m1 mt_m2 mt_issuer mt_alice mt_sally mt_outsider mt_extra; do
  PGPASSWORD=canton psql -h localhost -U canton -d postgres -q -c "drop database if exists $db with (force);" -c "create database $db;"
done
(cd "$here/daml/model" && dpm build > /dev/null)
export MODEL_DAR="$here/daml/model/.daml/dist/ibc-model-0.0.1.dar"
export TEST_OUT="$here/out/$name"
rm -rf "$TEST_OUT"; mkdir -p "$TEST_OUT"
cat "$here/lib/bootstrap.canton" "$@" > "$TEST_OUT/combined.canton"
cd "$TEST_OUT"
status=0
"$CANTON_HOME/bin/canton" run "$TEST_OUT/combined.canton" -c "$here/lib/model.conf" --log-file-name "$TEST_OUT/canton.log" --log-level-canton=${LOG_LEVEL:-INFO} > "$TEST_OUT/console.out" 2>&1 || status=$?
grep -E "^(RESULT|INFO|VERDICT|ERR|  )" "$TEST_OUT/console.out" || true
exit $status
