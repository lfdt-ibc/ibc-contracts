#!/usr/bin/env bash
# Deeper case: alice creates an Iou the relayer cannot see, then exercises Transfer to the relayer.
# The relayer party only observes the contract created inside the exercise, so its participant
# receives just that subview. Prints "<updateId> <contractId> <recordTime>" of the transfer.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
topo="${TOPOLOGY:-$here/out/topology.json}"
alice="$(jq -r .alice "$topo")"
relayer="$(jq -r .relayer "$topo")"
api="${P1_JSON:-http://localhost:15013}/v2/commands/submit-and-wait-for-transaction"
submit() { curl -sf -X POST "$api" -H 'content-type: application/json' -d "$1"; }

cid="$(submit "$(jq -n --arg a "$alice" --arg id "u3-c-$(date +%s%N)" '{commands: {
  commandId: $id, userId: "u3", actAs: [$a],
  commands: [{CreateCommand: {templateId: "#CantonExamples:Iou:Iou", createArguments: {
    payer: $a, owner: $a, amount: {value: "7.0", currency: "USD"}, viewers: []}}}]}}')" |
  jq -r '.transaction.events[0].CreatedEvent.contractId')"

submit "$(jq -n --arg a "$alice" --arg r "$relayer" --arg cid "$cid" --arg id "u3-x-$(date +%s%N)" '{commands: {
  commandId: $id, userId: "u3", actAs: [$a],
  commands: [{ExerciseCommand: {templateId: "#CantonExamples:Iou:Iou", contractId: $cid,
    choice: "Transfer", choiceArgument: {newOwner: $r}}}]}}')" |
  jq -r '.transaction | "\(.updateId) \([.events[] | .CreatedEvent? | select(.) | .contractId][0]) \(.recordTime)"'
