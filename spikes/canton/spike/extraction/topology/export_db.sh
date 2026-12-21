#!/usr/bin/env bash
# DB route for the signed confirmation result: dump the raw sequenced events P2 stored in Postgres
# (table common_sequenced_events) at the request and result timestamps. Needs only DB read access.
# Usage: export_db.sh <out_dir>   (reads request/result timestamps from <out_dir>/result_meta.txt)
set -euo pipefail
out=${1:?usage: export_db.sh <out_dir>}
q() { PGPASSWORD=canton psql -h localhost -U canton -d p2 -Atc "$1"; }
mkdir -p "$out/db"
q "select ts || ' ' || type || ' ' || length(sequenced_event) from common_sequenced_events order by ts" > "$out/db/index.txt"
to_micros() { python3 -c "import sys,datetime as d; s=sys.argv[1].rstrip('Z'); t=d.datetime.fromisoformat(s).replace(tzinfo=d.timezone.utc); print(int(t.timestamp())*1000000+t.microsecond)" "$1"; }
req=$(sed -n 's/^request_id=RequestId(\(.*\))$/\1/p' "$out/result_meta.txt")
res=$(sed -n 's/^result_ts=\(.*\)$/\1/p' "$out/result_meta.txt")
for pair in "request:$req" "result:$res"; do
  name=${pair%%:*}; ts=$(to_micros "${pair#*:}")
  q "select encode(sequenced_event,'hex') from common_sequenced_events where ts=$ts" | xxd -r -p > "$out/db/${name}_event.bin"
  echo "$name ts=$ts bytes=$(wc -c < "$out/db/${name}_event.bin")"
done
