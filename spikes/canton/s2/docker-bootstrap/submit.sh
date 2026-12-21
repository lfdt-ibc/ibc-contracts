#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# After ./run.sh: create an Iou on P1 as ibc-core through the JSON Ledger API, then read it back on
# P2 as the relayer party.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
TOPO="$HERE/out/topology.json"
party() { python3 -I -c "import json,sys; print(json.load(open(sys.argv[1]))['parties'][sys.argv[2]])" "$TOPO" "$1"; }
P1=$(docker port canton-smoke 5013/tcp | cut -d: -f2); P2=$(docker port canton-smoke 5023/tcp | cut -d: -f2)
CORE=$(party ibcCore); ISS=$(party iftIssuer); REL=$(party relayer)
echo "-- submit on P1"
curl -s -m 20 -w ' [%{http_code}] %{time_total}s\n' -H 'Content-Type: application/json' "http://127.0.0.1:$P1/v2/commands/submit-and-wait" --data-raw '{"commands":[{"CreateCommand":{"templateId":"#CantonExamples:Iou:Iou","createArguments":{"payer":"'"$CORE"'","owner":"'"$ISS"'","amount":{"value":"1.0","currency":"USD"},"viewers":["'"$REL"'"]}}}],"userId":"e2e","commandId":"smoke-'"$RANDOM"'","actAs":["'"$CORE"'"]}'
sleep 1
END=$(curl -s "http://127.0.0.1:$P2/v2/state/ledger-end" | python3 -I -c "import json,sys; print(json.load(sys.stdin)['offset'])")
echo "-- active contracts on P2 as relayer at offset $END"
curl -s -m 20 -w ' [%{http_code}]\n' -H 'Content-Type: application/json' "http://127.0.0.1:$P2/v2/state/active-contracts" --data-raw '{"activeAtOffset":'"$END"',"eventFormat":{"filtersByParty":{"'"$REL"'":{"cumulative":[{"identifierFilter":{"WildcardFilter":{"value":{"includeCreatedEventBlob":false}}}}]}},"verbose":false}}' | cut -c1-900