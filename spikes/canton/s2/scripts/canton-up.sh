#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# Start (or restart) the S2 Canton network and wait until the bootstrap has written out/topology.json.
set -euo pipefail
HERE="$(cd "$(dirname "$0")/.." && pwd)"
IMAGE="${CANTON_IMAGE:-europe-docker.pkg.dev/da-images/public/docker/canton-base:3.8.1}"
NAME=s2-canton
docker rm -f "$NAME" >/dev/null 2>&1 || true
rm -rf "$HERE/out" && mkdir -p "$HERE/out" && chmod 777 "$HERE/out"
docker run -d --name "$NAME" \
  -p 127.0.0.1:17513:5013 -p 127.0.0.1:17523:5023 \
  -v "$HERE/canton:/cfg:ro" -v "$HERE/model/.daml/dist:/dars:ro" -v "$HERE/out:/out" \
  --entrypoint /app/bin/canton "$IMAGE" \
  daemon --no-tty -c /cfg/topology.conf --bootstrap /cfg/bootstrap.canton \
  --log-level-stdout=WARN --log-file-appender=off >/dev/null
for _ in $(seq 1 360); do
  [ -f "$HERE/out/topology.json" ] && { echo "canton up"; exit 0; }
  [ "$(docker inspect -f '{{.State.Running}}' "$NAME")" = "true" ] || { docker logs "$NAME" 2>&1 | tail -40; exit 1; }
  sleep 0.5
done
echo "timed out waiting for bootstrap"; docker logs "$NAME" 2>&1 | tail -40; exit 1