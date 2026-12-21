#!/usr/bin/env bash
# Rebuilds from scratch. Output: out/t12/. DEBUG log level so PruningProcessor's safe-to-prune reasoning is visible.
set -uo pipefail
cd "$(dirname "$0")/.."
LOG_LEVEL=DEBUG lib/run.sh t12 tests/t12_setup.canton lib/scenario_transfer.canton tests/t12_pruning.canton
req=$(cat out/t12/reqts.txt)
echo "mt_sally rows in common_sequenced_events at/below request ts: $(PGPASSWORD=canton psql -h localhost -U canton -d mt_sally -Atc "select count(*) from common_sequenced_events where ts<=$req"); total: $(PGPASSWORD=canton psql -h localhost -U canton -d mt_sally -Atc "select count(*) from common_sequenced_events")"
echo "== last safe-to-prune computations (p_sally)"; grep "p_sally" out/t12/canton.log | grep -E "Getting safe to prune|commitment" | tail -4 | cut -c1-400
