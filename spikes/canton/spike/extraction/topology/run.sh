#!/usr/bin/env bash
# Usage: run.sh script1.canton [script2.canton ...]   (fresh Postgres DBs for both participants each run)
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
CANTON_HOME=${CANTON_HOME:?set CANTON_HOME to an unpacked canton-open-source-3.8.1 release, see spikes/canton/spike/README.md}
export JAVA_HOME=${JAVA_HOME:-/usr/lib/jvm/java-21-openjdk-amd64}
export PATH=$JAVA_HOME/bin:$PATH
for db in p1 p2; do
  PGPASSWORD=canton psql -h localhost -U canton -d postgres -q -c "drop database if exists $db with (force);" -c "create database $db;"
done
cat "$@" > "$here/.combined.canton"
cd "$here"
"$CANTON_HOME/bin/canton" run "$here/.combined.canton" -c "$here/spike.conf" --log-file-name "$here/log/canton.log" --log-level-canton=INFO
