#!/usr/bin/env bash
# U1+U2 end to end, from scratch: Canton 3.8.1 (fresh DBs, DAR, synchronizer) -> realistic IBC sends + forgeries ->
# route-A extraction on the relayer's participant -> proofs -> Python verifier -> Foundry client.
set -uo pipefail
cd "$(dirname "$0")"
export PATH=$HOME/.foundry/bin:$HOME/.dpm/bin:$PATH
lib/run_canton.sh || { echo "canton run failed; see out/console.out"; exit 1; }
cases="A_change B_nochange C_relayer_observes_client F1_fake_template F2_sender_is_core"
echo "== proofs"
for c in $cases; do python3 -I lib/build_proof.py out/$c out/$c/proof.json; done
echo "== tree shapes (mediator: all views, ViewParticipantData blinded; relayer: what it can decrypt)"
for c in A_change C_relayer_observes_client; do
  echo "-- $c mediator"; python3 -I lib/tree_dump.py event out/$c/mediator_request_event.bin | grep -v SUMMARY
  echo "-- $c relayer";  python3 -I lib/tree_dump.py light out/$c/light_view_tree_0_0.bin | grep -v SUMMARY
done
echo "== Python verifier (expect ACCEPTED for A/B/C, REJECTED for F1/F2; all failing checks listed)"
for c in $cases; do echo "-- $c"; ALL_CHECKS=1 python3 -I lib/verify.py out/$c/proof.json | grep -E "OK|FAIL|ACCEPTED|REJECTED"; done
[ -d foundry/lib/forge-std ] || git clone -q --depth 1 https://github.com/foundry-rs/forge-std foundry/lib/forge-std   # not committed
echo "== Foundry"
for c in $cases; do python3 -I lib/gen_fixture.py out/$c/proof.json foundry/test/$c.json; done
(cd foundry && forge test -vv 2>&1 | grep -E "PASS|FAIL|gas, calldata|Suite")
