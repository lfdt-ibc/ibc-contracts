#!/usr/bin/env bash
# Rebuilds from scratch (fresh DBs, DAR, synchronizer). Output: out/t03/ (results.txt, console.out, canton.log).
set -uo pipefail
cd "$(dirname "$0")/.."
lib/run.sh t03 lib/scenario_transfer.canton tests/t03_outsider.canton
req=$(cat out/t03/reqts.txt); res=$(cat out/t03/rests.txt)
for db in mt_outsider mt_alice mt_sally mt_issuer; do
  echo "$db: rows at request ts=$(PGPASSWORD=canton psql -h localhost -U canton -d $db -Atc "select count(*) from common_sequenced_events where ts=$req"), at result ts=$(PGPASSWORD=canton psql -h localhost -U canton -d $db -Atc "select count(*) from common_sequenced_events where ts=$res"), total=$(PGPASSWORD=canton psql -h localhost -U canton -d $db -Atc "select count(*) from common_sequenced_events")"
done
