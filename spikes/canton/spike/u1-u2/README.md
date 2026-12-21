# U1+U2: Canton light-client proof for a realistic IBC send

`./run_all.sh` rebuilds everything from scratch (about 2 min): fresh Postgres DBs, DAR and synchronizer on Canton 3.8.1
(1 sequencer, 2 secp256k1 mediators with threshold 2, participants p_core, p_ift, p_user, p_relayer). It then runs the sends
and forgeries, extracts route-A proofs on p_relayer, runs the Python verifier and runs the Foundry client tests.

## Model (`daml/ibc/daml/Ibc.daml`, LF 2.1)
- `Holding` (signatory ift, user). `Send` burns qty (change back if qty < amount) and exercises
  `IftApp.SendTransfer` (signatory ift). That exercises `ClientState.SendPacket` (signatory core, controller ift), which
  bumps the sequence and creates `Commitment{core, sender=ift, relayer, path, value}`: signatories **core, ift**, observer relayer.
- `path = hex(clientId || 0x01 || be64(seq))`, `value = sha256` packet commitment as in ICS24Host.sol. Both are hex Text
  computed with DA.Crypto.Text. `lib/ibc_ref.py` recomputes them in Python.
- `FakeCommitment` (core-only) is only for forgery tests.

## Cases
| case | what |
|---|---|
| A_change | send 30 of 100 (change holding created) |
| B_nochange | send the remaining 70 (no change) |
| C_relayer_observes_client | relayer is also an observer of ClientState, so the Commitment merges into the SendPacket view |
| F1_fake_template | core alone creates FakeCommitment with the same path/value |
| F2_sender_is_core | core alone creates the real Commitment template with sender = core |
| F3 (Canton only) | core alone tries Commitment with sender = ift: refused, DAML_AUTHORIZATION_ERROR |

## Files
| path | what |
|---|---|
| `lib/u.conf`, `lib/bootstrap.canton`, `lib/scenario.canton`, `lib/run_canton.sh` | topology, helpers, scenario, extraction (route A) |
| `lib/build_proof.py` | relayer: decrypted view trees to `proof.json` (VPD leaf, VCD leaf, path, created index, result, topology) |
| `lib/verify.py` | standalone verifier; `ALL_CHECKS=1` lists every failing check |
| `lib/gen_fixture.py` | `proof.json` to the exact Solidity calldata fields |
| `foundry/src/CantonCommitmentProof.sol` | Solidity client (`via_ir`); tests in `foundry/test/` |
| `lib/tree_dump.py` | tree shapes (mediator informee tree; relayer light tree) |
