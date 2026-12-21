#!/usr/bin/env bash
# Creates one Iou (signatory alice on participant1, observer relayer on participant2) over the
# JSON Ledger API and prints "<updateId> <contractId> <recordTime>". No auth: the local config
# has no auth-services, so the participant accepts unauthenticated calls.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
topo="${TOPOLOGY:-$here/out/topology.json}"
alice="$(jq -r .alice "$topo")"
relayer="$(jq -r .relayer "$topo")"
body="$(jq -n --arg a "$alice" --arg r "$relayer" --arg id "u3-$(date +%s%N)" '{commands: {
  commandId: $id, userId: "u3", actAs: [$a],
  commands: [{CreateCommand: {templateId: "#CantonExamples:Iou:Iou", createArguments: {
    payer: $a, owner: $r, amount: {value: "100.0", currency: "USD"}, viewers: []}}}]}}')"
curl -sf -X POST "${P1_JSON:-http://localhost:15013}/v2/commands/submit-and-wait-for-transaction" \
  -H 'content-type: application/json' -d "$body" |
  jq -r '.transaction | "\(.updateId) \(.events[0].CreatedEvent.contractId) \(.recordTime)"'
