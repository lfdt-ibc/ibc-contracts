#!/usr/bin/env bash
# Starts the local Canton network with the extractor, natively (default) or in DA's container.
#   ./run.sh            daemon, foreground
#   ./run.sh console    interactive console instead of daemon
#   ./run.sh docker     same daemon inside europe-docker.pkg.dev/da-images/public/docker/canton-base:3.8.1
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
u3="$(dirname "$here")"
release="${CANTON_HOME:-$u3/canton-release/canton-open-source-3.8.1}"
mode="${1:-daemon}"

if [ "$mode" = docker ]; then
  mkdir -p "$here/out" && chmod 777 "$here/out"
  exec docker run --rm --name u3-canton \
    -p 15011:15011 -p 15013:15013 -p 15021:15021 -p 15023:15023 -p 15080:15080 \
    -v "$here:/u3/local:ro" -v "$u3/extractor:/u3/extractor:ro" -v "$here/out:/u3/out" \
    -v "$release/dars:/u3/dars:ro" \
    --entrypoint /app/bin/canton \
    europe-docker.pkg.dev/da-images/public/docker/canton-base:3.8.1 \
    daemon --no-tty -c /u3/local/canton.conf --bootstrap /u3/local/bootstrap.canton \
    --log-file-name /tmp/canton.log \
    -Du3.dar=/u3/dars/CantonExamples.dar -Du3.out=/u3/out \
    -Du3.extractor=/u3/extractor/extractor.canton -Du3.extractor.host=0.0.0.0
fi

# Canton 3.8.1 needs Java 17+. Uses JAVA_HOME if set, else the Debian/Ubuntu OpenJDK 21 location
# if it exists, else whatever `java` is on the path.
if [ -z "${JAVA_HOME:-}" ] && [ -d /usr/lib/jvm/java-21-openjdk-amd64 ]; then
  JAVA_HOME=/usr/lib/jvm/java-21-openjdk-amd64
fi
if [ -n "${JAVA_HOME:-}" ]; then
  export JAVA_HOME PATH="$JAVA_HOME/bin:$PATH"
fi
cd "$here"
args=(-c canton.conf --bootstrap bootstrap.canton
  "-Du3.dar=$release/dars/CantonExamples.dar" "-Du3.out=$here/out"
  "-Du3.extractor=$u3/extractor/extractor.canton")
if [ "$mode" = console ]; then
  exec "$release/bin/canton" "${args[@]}"
else
  exec "$release/bin/canton" daemon --no-tty "${args[@]}"
fi
