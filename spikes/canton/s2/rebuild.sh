#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# Rebuild everything for S2 from scratch: DAR, Canton network, all measurements, summary table.
# Needs: docker, python3 with requests, dpm (https://get.digitalasset.com/install/install.sh) with SDK 3.8.1.
# Takes about 20 minutes. Canton is restarted before each test family so the active contract set
# starts empty and one family cannot slow down the next.
set -euo pipefail
cd "$(dirname "$0")"
export PATH="$HOME/.dpm/bin:$PATH"

(cd model && dpm build)
rm -rf results && mkdir -p results

run() {  # run <log name> <bench args...>
  local log="results/$1.log"; shift
  ./scripts/canton-up.sh
  for t in "$@"; do python3 bench/bench.py $t 2>&1 | tee -a "$log"; done
}

run correctness correctness views batch
run send send
run recv recv
run mixed mixed
run growth "growth A C D-slots"

python3 bench/report.py > results/SUMMARY.md
docker rm -f s2-canton >/dev/null
echo "done: results/SUMMARY.md"