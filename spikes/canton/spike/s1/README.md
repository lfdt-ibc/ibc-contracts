# S1: binding the GMP sender to the Canton co-signer

`./run_all.sh` rebuilds everything from scratch in about 2 minutes:
1. Foundry deploys the Besu side deterministically (prints the IFT token address).
2. Canton 3.8.1 runs on fresh DBs (1 sequencer, 2 secp256k1 mediators at threshold 2; participants p_core, p_ift, p_x, p_relayer).
3. Honest sends and core+X collusion forgeries run, and proofs are extracted on p_relayer (route A).
4. Foundry runs the real `ICS26Router` -> Canton light client -> `ICS27GMP` -> `IFTOwnable` path, once per approach.

Upstream contracts come from this repository's `ibc-solidity/contracts` (the spike ran against commit 4aef90e2). OpenZeppelin 5.7.0 is installed into `deps/`.

## Parties
- `core`: shared IBC core.
- `ift`: honest app Y. Its party id is registered as `counterpartyIFTAddress` of the IFT bridge on Besu.
- `x`: colluding app X.
- `relayer`: observer.

## Approaches (`foundry/src/CantonLightClients.sol`; the shared U2 proof checks are in `CantonProofLib.sol`)
| | client check on top of U2 | Daml |
|---|---|---|
| C | none: any single co-signer besides core | `Commitment` (as in U2) |
| A | co-signer == the party this client is bound to (one client per Canton app) | unchanged; one `ClientState` per app |
| B | proof carries `(destClient, timeout, payload)`; the client recomputes the commitment, ABI-decodes `GMPPacketData` and requires `sender == co-signer` | unchanged |
| D | client pinned to template `BoundCommitment`, whose `ensure` recomputes the commitment from GMP fields with `sender = partyToText sender` | `BoundCommitment` + ABI encoder in Daml |

## Cases (`lib/scenario.canton`)
| case | what | Canton result |
|---|---|---|
| honest | ift sends 1000 to 0x…a11ce (`Commitment`) | Approve |
| honest_bound | the same as `BoundCommitment` | Approve |
| bound_x_self | X sends a `BoundCommitment` as itself, payload calls IFT | Approve |
| forgery_c0 | core proposes, X co-signs a `Commitment` on canton-0/client-0 whose GMP payload says sender = ift and mints 1,000,000 to 0x…bad00 | Approve |
| forgery_c1 | the same on X's own client canton-1/client-1 (A only) | Approve |
| D forgery | X co-signs a `BoundCommitment` whose value names ift | refused: `PreconditionFailed` (template ensure) |

## Files
- `daml/s1/daml/S1.daml`: templates, IBC hashing, Solidity ABI encoding of `GMPPacketData`, collusion helpers.
- `lib/`: Canton config, bootstrap, scenario, `build_fixture.py` (rebuilds the GMP packet independently in Python).
- `foundry/test/S1.t.sol`: end-to-end tests, one per approach.
