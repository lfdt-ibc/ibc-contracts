#!/usr/bin/env bash
# Dump a raw stored sequenced event from a node's Postgres DB.  Usage: db_event.sh <db> <ts-micros> <out.bin>
set -euo pipefail
PGPASSWORD=canton psql -h localhost -U canton -d "$1" -Atc "select encode(sequenced_event,'hex') from common_sequenced_events where ts=$2" | xxd -r -p > "$3"
[ -s "$3" ] || { echo "no event at ts=$2 in $1"; exit 3; }
