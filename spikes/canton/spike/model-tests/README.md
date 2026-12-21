# Canton model tests for the IBC design

Canton 3.8.1 open-source release (`$CANTON_HOME`, see ../README.md), protocol version 38, Daml SDK 3.7.7 (damlc 3.7.4).
Every test rebuilds from scratch: fresh Postgres DBs, freshly built DAR, fresh synchronizer.

```
tests/tNN.sh          # one test (out/tNN/: results.txt, console.out, canton.log, extracted artifacts)
./run_all.sh [tNN..]  # several in sequence (logs in out/tNN.log)
```
One test takes 1-3 min (T1/T13 wait for the 30 s confirmation timeout; T10 waits 90 s; T12 waits for ACS commitments).

## Layout
| path | what |
|---|---|
| `lib/model.conf` | 1 sequencer (BFT, memory), 2 mediators (secp256k1, Postgres `mt_m1/2`), participants `p_issuer p_alice p_sally p_outsider p_extra` (Postgres `mt_*`), testing commands on |
| `lib/bootstrap.canton` | synchronizer with mediator threshold 2, parties issuer/alice/sally/outsider, DAR, Ledger API + raw-event + decryption helpers (route A from the spike) |
| `lib/scenario_transfer.canton` | issuer gives Alice 100; Sally+issuer co-sign a Preapproval; Alice transfers 30 to Sally (70 change back) |
| `lib/run.sh` | wipes DBs, builds DAR, runs bootstrap + test scripts in one Canton process |
| `lib/tree_dump.py` | dumps raw sequenced events / decrypted view trees (BLINDED vs unblinded nodes, informees, quorums) without Canton code |
| `lib/db_event.sh` | raw event from any node's Postgres (`common_sequenced_events`) |
| `lib/lf_matrix.sh` | compiles crypto/contract-key probes for LF 2.1/2.2/2.3/2.4/2.dev |
| `lib/t11_reference.py` | Python reference for the IBC v2 packet commitment, keccak, secp256k1 test vectors |
| `t11/` | Foundry test computing the commitment with the real `ICS24Host.sol` from lfdt-ibc/ibc-contracts |
| `daml/model` | Holding (signatory issuer, owner), HoldingOffer, PreapprovalProposal/Preapproval, Transfer, Attestation, ReceiptTracker/PacketOutcome, ConsortiumRecord (LF 2.1 default) |
| `daml/keys` | Keyed + KeyProbe (`--target=2.3`) |
| `daml/crypto21`, `daml/crypto23` | same crypto module built for LF 2.1 and 2.3 |

## Notes / gotchas
- A party with PartyToParticipant threshold > 1 and Submission permission cannot submit (`DECENTRALIZED_PARTY_CANNOT_SUBMIT`);
  T13 therefore makes the consortium the signatory of a contract created while the threshold was 1, and has Alice consume it.
- Raising a party's hosting threshold is authorized by the party namespace alone; the second host only signs when it is added.
- Pruning is blocked by the participant's max deduplication duration (default 168h, `UNSAFE_TO_PRUNE`). `model.conf` sets
  `init.ledger-api.max-deduplication-duration = 15s` on p_sally so T12 can prune within minutes.
- `secp256k1WithEcdsaOnly sig msg pk` takes the 32-byte **digest** as msg; `secp256k1` sha256-hashes msg first (SBuiltinFun.scala:723-733).

Per-claim verdicts: ../README.md. Key output lines of the recorded run: `results/tNN/results.txt` (tree dumps for T2, T5, T13 in `results/tNN/tree_dumps.txt`); a new run writes `out/tNN/`.
