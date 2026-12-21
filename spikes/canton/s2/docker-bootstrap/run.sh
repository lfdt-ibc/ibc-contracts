#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# U4 smoke test: start Canton 3.8.1 (one JVM: 1 sequencer, 2 mediators at threshold 2 with secp256k1
# keys, 2 participants, in-memory storage), upload CantonExamples.dar, allocate three parties and
# write out/topology.json. Prints the time from `docker run` to a finished bootstrap.
#
# usage: ./run.sh <dars dir>   # the dars/ folder of the extracted canton-open-source-3.8.1 release
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
DARS="$(cd "${1:?usage: ./run.sh <dars dir of the extracted Canton release>}" && pwd)"
[ -f "$DARS/CantonExamples.dar" ] || { echo "no CantonExamples.dar in $DARS"; exit 1; }
IMAGE="${CANTON_IMAGE:-europe-docker.pkg.dev/da-images/public/docker/canton-base:3.8.1}"
NAME=canton-smoke
docker rm -f "$NAME" >/dev/null 2>&1 || true
rm -rf "$HERE/out" && mkdir -p "$HERE/out" && chmod 777 "$HERE/out"
start=$(date +%s.%N)
docker run -d --name "$NAME" \
  -p 127.0.0.1::5011 -p 127.0.0.1::5013 -p 127.0.0.1::5021 -p 127.0.0.1::5023 \
  -v "$HERE:/cfg:ro" -v "$DARS:/dars:ro" -v "$HERE/out:/out" \
  --entrypoint /app/bin/canton "$IMAGE" \
  daemon --no-tty -c /cfg/topology.conf --bootstrap /cfg/bootstrap.canton \
  --log-level-stdout=INFO --log-file-appender=off >/dev/null
for _ in $(seq 1 360); do
  if [ -f "$HERE/out/topology.json" ]; then
    echo "bootstrap done after $(echo "$(date +%s.%N) - $start" | bc) s"
    cat "$HERE/out/topology.json"; echo; docker port "$NAME"
    exit 0
  fi
  [ "$(docker inspect -f '{{.State.Running}}' "$NAME")" = "true" ] || { docker logs "$NAME" 2>&1 | tail -40; exit 1; }
  sleep 0.5
done
echo "timed out waiting for bootstrap"; docker logs "$NAME" 2>&1 | tail -40; exit 1