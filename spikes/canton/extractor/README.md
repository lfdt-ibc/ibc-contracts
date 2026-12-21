# U3: how the Rust relayer gets Canton data and proofs

Spike for the Besu <-> Canton IBC proof of concept: an unreviewed prototype kept on the
`spikes/canton-poc` branch so it survives the machine it was written on. It is not part of the
Cargo workspace or any CI job, and nothing outside this folder depends on it.

## Versions and downloads

- **Canton 3.8.1**, open-source release, protocol version 38. Tarball:
  <https://github.com/digital-asset/canton/releases/download/v3.8.1/canton-open-source-3.8.1.tar.gz>
  (320 MB, sha256 `11a50e38e322a9a8302ff489716e0a96dc9308a07e9584e69217cd92a8e1ca89` as downloaded on
  2026-12-18). The scripts expect it unpacked at `canton-release/` next to this README, or at
  `$CANTON_HOME`. It is not committed.
- Docker image for `./run.sh docker`:
  `europe-docker.pkg.dev/da-images/public/docker/canton-base:3.8.1`. The tarball is still needed
  for the DAR and, for the Rust client, the protos.
- **No Daml SDK needed**: the test contract is `Iou` from `dars/CantonExamples.dar`, prebuilt in
  the tarball. (The earlier proof spike used Daml SDK 3.7.7.)
- Java 17+ for a native run (tested with OpenJDK 21), Rust stable with `protoc` on the path
  (tested with 1.100.1 and libprotoc 3.21.12), `jq`, `curl`, and `python3-cryptography` for the
  verifier.

There are no credentials, tokens or keys in this folder. The local Canton generates throwaway keys
and party ids at every start (in-memory storage); the bootstrap writes the ids to
`local/out/topology.json`, which is git-ignored.

Claims are marked **[run]** (verified by running it here), **[src]** (read in source, file:line at
tag `v3.8.1` of digital-asset/canton or in the release tarball) or **[inf]** (inferred).

## Layout

| Path | What |
| --- | --- |
| `extractor/extractor.canton` | The proof extractor: one Scala class served over HTTP from inside the Canton JVM |
| `extractor/verify_proof.py` | Checks a `/proof` response with no Canton code (hashes, Merkle path, ECDSA signature) |
| `local/canton.conf`, `local/bootstrap.canton` | 1 sequencer, 1 mediator, 2 participants in one JVM; bootstrap starts the extractor and writes `out/topology.json` |
| `local/run.sh` | `./run.sh` (daemon), `./run.sh console`, `./run.sh docker` (DA's `canton-base:3.8.1` image) |
| `local/create-iou.sh`, `local/transfer-iou.sh` | Create a contract the relayer party observes: directly, or inside an exercise (nested view) |
| `ledger-client/` | Rust: tonic client generated from the tarball's Ledger API v2 protos; lists updates, fetches a proof, submits a command |

## Run it

```sh
# from this folder. Once: the release tarball (git-ignored)
mkdir -p canton-release && curl -sL https://github.com/digital-asset/canton/releases/download/v3.8.1/canton-open-source-3.8.1.tar.gz | tar xz -C canton-release

cd local && ./run.sh docker          # or ./run.sh (Java 17+; set JAVA_HOME if `java` on the path is older)
# wait for "U3 extractor listening on ..." (30-40 s), then in another shell:
read U C RT < <(./create-iou.sh)     # updateId, contractId, recordTime
curl -s "localhost:15080/proof?updateId=$U&contractId=$C&recordTime=$RT" > /tmp/proof.json
curl -s localhost:15080/mediators > /tmp/mediators.json
python3 ../extractor/verify_proof.py /tmp/proof.json /tmp/mediators.json   # needs python3-cryptography

cd ../ledger-client && cargo +stable run -- ../local/out/topology.json     # needs protoc
```

`ledger-client` has its own empty `[workspace]` table so cargo does not treat it as a member of
the repository workspace. Its `build.rs` reads the protos from `../canton-release/...` or from
`$CANTON_PROTOBUF`. Source paths cited as `programs/...` or `packages/...` are relative to the
repository root; Canton source paths are relative to digital-asset/canton at tag `v3.8.1`.
The "this machine" measurements below were taken on an 8-core, 15 GB Linux VM.

Ports: participant1 Ledger API 15011 (gRPC) / 15013 (JSON), participant2 (relayer) 15021 / 15023,
extractor 15080.

## 1. Extractor

### Choice

Run the extractor **inside the relayer participant's JVM, loaded by the bootstrap script**.

- `testing.sequencer_messages`, `testing.crypto_api` and `testing.state_inspection` exist only on
  `LocalParticipantTestingGroup` (`ParticipantAdministration.scala:504`), which only a
  `LocalParticipantReference` gets (`InstanceReference.scala:822`). A remote reference gets the
  plain `ParticipantTestingGroup` (`InstanceReference.scala:760`). **[src]** So a remote console
  cannot do route A, and a separate JVM that only links the jar has no node to ask: it would be
  route B (database plus private key). **[inf]**
- That leaves a script in the participant's own process. It works both as
  `canton daemon --no-tty -c canton.conf --bootstrap bootstrap.canton` and in the interactive
  console, natively and in `europe-docker.pkg.dev/da-images/public/docker/canton-base:3.8.1` with
  `--entrypoint /app/bin/canton`. **[run]**
- The bootstrap loads the class with `interp.load.module(path)`, then a line containing only `@`
  (Ammonite stage separator), then `new U3Extractor(participant2, psid, ec).start(host, port)`.
  The daemon keeps serving after the bootstrap script returns. **[run]**
- All logic is in a named class that gets its inputs through the constructor, so HTTP threads never
  touch the script wrapper object (the deadlock seen in the earlier spike). **[run]**
- Hardening option, not tested: precompile the class into a jar and add it with `EXTRA_CLASSPATH`
  (`bin/canton:146`). **[src]** It removes the compile at startup; the script is simpler for the PoC.

For the e2e container: the image has no `/app/dars` (mount the DAR), and `ledger-api` /
`http-ledger-api` need `address = "0.0.0.0"` to be reachable through published ports. **[run]**

### API

- `GET /proof?updateId=<hex>&contractId=<hex>[&recordTime=<ISO-8601>]` — 200 with the proof, 404
  if the request or the mediator's result is not in the participant's store (yet), 500 otherwise.
- `GET /mediators` — mediator groups now: index, threshold, each mediator's signing public key.
  Input for creating the light client.
- `GET /health`

`/proof` response (all bytes hex):

| Field | Meaning |
| --- | --- |
| `rootHash` | Transaction root hash; equals the Ledger API `updateId` **[run]** |
| `requestId` | Sequencing time of the confirmation request; equals the Ledger API `recordTime` **[run]** |
| `verdict.signedContent` | Serialized `TypedSignedProtocolMessageContent` wrapping the `ConfirmationResultMessage` (root hash + verdict) |
| `verdict.signedHash` | `0x1220 ‖ sha256(be32(38) ‖ signedContent)`; the signature is over these 34 bytes |
| `verdict.signatures` | `signedBy` fingerprint, format (DER), algorithm, signature |
| `verdict.mediatorGroup`, `mediatorGroupsAtRequest` | Group index from the common metadata; threshold and keys at the request's topology snapshot |
| `verdict.verifiedByParticipant` | Result of Canton's own `verifyMediatorSignatures` |
| `leaf` | `ViewParticipantData` of the view that creates the contract: `hashPurpose` (9), `salt`, `bytes`, `hash` |
| `viewCommonData`, `commonMetadata` | Same shape, purposes 8 and 6 |
| `merklePath` | Root to leaf. Each step: all child hashes of one inner node and the index the path takes |
| `timingMs` | Server-side breakdown |

Hash rules used by `verify_proof.py` (`MerkleTree.scala`, `HashBuilder.scala`,
`ProtocolMessage.scala:274-277` **[src]**, all confirmed by the script **[run]**):

```
hash(purpose, data) = 0x12 0x20 ‖ sha256(be32(purpose) ‖ data)
leaf                = hash(leaf.hashPurpose, be32(len(salt)) ‖ salt ‖ be32(len(bytes)) ‖ bytes)
inner node          = hash(3, be32(childCount) ‖ child hashes (34 bytes each))
signed hash         = hash(38, signedContent)
```

Path shape: root `[submitterMetadata, commonMetadata, participantMetadata, rootViews]` → MerkleSeq
nodes (1 child for a singleton, 2 for a branch) → view `[viewCommonData, viewParticipantData,
subviews?]` → ... → leaf. A directly created contract gives 3 steps; a contract created inside an
exercise the relayer does not otherwise see gives 5 (`transfer-iou.sh`). **[run]**

### Measurements (this machine, in-memory storage) **[run]**

- `/proof`: 6-17 ms server side, 8-40 ms by curl; first call after start about 40 ms.
- Without `recordTime` the extractor scans the whole sequenced event store; with it, finding the
  events drops from 7-11 ms to 1.4-2 ms at about 40 transactions. Always pass `recordTime`.
- Proof available immediately after `submit-and-wait` returned on the other participant.
- Start to "listening" 30-40 s in Docker: 27 s until the bootstrap wrote `topology.json`, the rest
  compiling and loading the extractor.
- Sizes for an Iou: leaf 823 bytes, signed content about 150 bytes, one DER signature.

### Operational requirements

- `canton.features.enable-testing-commands = yes` in the JVM that runs the relayer's participant.
  The flag is process-wide. `state_inspection` is documented as "use at your own risk ... API is
  subject to change in any way" (`ParticipantAdministration.scala:640-649`). **[src]**
- The script compiles against Canton internals at startup. On a Canton upgrade a mismatch fails the
  bootstrap (exit code 3, `Runner.scala:63-69`). **[src]**
- The relayer party must be a stakeholder or observer of the contract: the participant only holds
  views it is an informee of. **[run]** (the exercise case returns only the create subview)
- The participant must still have the sequenced events: nothing survives a restart with in-memory
  storage, and pruning removes them. **[inf]**
- No auth on the extractor port. Keep it on the container network.
- Mediator keys here are EC P-384 with ECDSA-SHA-384 (Canton's defaults in this config). **[run]**

## 2. Reading Canton events from Rust

Recommendation: **Ledger API v2 over gRPC with a tonic client generated from the protos in the
release tarball** (`protobuf/ledger-api`, `protobuf/ledger-api-value`, `protobuf/lib`).

- `ledger-client/build.rs` does it with `tonic-build 0.13` / `prost 0.13`, the versions the
  `ibc-contracts` workspace pins (`Cargo.toml:94-112`). It compiled first try. **[run]**
- `cargo run` output: ledger end, the relayer's 41 transactions via `UpdateService.GetUpdates`
  filtered by party, the proof for the newest one in 10 ms, then a `SubmitAndWait` as the relayer
  and the same update arriving on a live `GetUpdates` stream. 1.3 s end to end. **[run]**
- Existing crates on crates.io: `canton-ledger` 0.3.4 (nodejumper-org/canton-rust-sdk, one owner,
  first published 2026-07, about 500 downloads) and `daml-grpc` 0.3.0 (Cantor8/rust-daml-bindings,
  from 2022). Neither is from Digital Asset; I did not try them. Generating our own client is about
  20 lines and pins the protos to the Canton version we run.
- The JSON Ledger API also works unauthenticated (the shell scripts use it). **[run]** It is the
  easy path for the Go e2e harness; for the Rust side gRPC gives streaming and typed messages.

## 3. Submitting Daml commands (eth-to-canton)

- `CommandService.SubmitAndWait` (or `SubmitAndWaitForTransaction`) on the relayer's participant
  with `act_as = [relayer party]`, a `user_id`, a unique `command_id`. Template ids can use
  `#<package-name>` instead of a package id. **[run]**
- Local auth: none. Without `ledger-api.auth-services` the participant uses the wildcard auth
  service (`AuthServiceConfig.scala:52`, `GrpcAuthInterceptorFactory.scala:30` **[src]**); the
  `user_id` does not even have to exist. **[run]** (only `participant_admin` existed)
- With auth on (`config/jwt/*.conf` in the tarball: `unsafe-jwt-hmac-256`, `jwt-jwks`): create a
  user with `CanActAs(relayer)` (`participant.ledger_api.users.create(..., actAs = Set(relayer))`,
  `LedgerApiAdministration.scala:2853`) and send `authorization: Bearer <jwt>`. **[src]**

## 4. Mapping onto proof-api

The proof API prepares transactions; it does not listen, sign or submit
(`programs/proof-api/README.md`). Both modules follow `besu-to-eth` (`modules/besu-to-eth/src/lib.rs`).

Shared, in `packages/proof-api/lib`:

| Piece | Where | Notes |
| --- | --- | --- |
| `Canton: Chain` | `lib/src/chain.rs` | `TxId` = update id (34-byte hash), `Event` = packet event plus `update_id`, `contract_id`, `record_time` (the existing `EurekaEventWithHeight` cannot carry them; Solana has its own type too, `events/solana.rs:34`), `Height` = record time in microseconds (open choice, see risks) |
| `canton::ChainListener: ChainListenerService<Canton>` | `lib/src/listener/canton.rs` | `fetch_tx_events` → `UpdateService.GetUpdateById`; `fetch_events` → `GetUpdates` (offsets via `StateService.ConvertRecordTimeToOffset`), both as the relayer party |
| Ledger API client | new small crate, protos vendored under `proto/` | as `ledger-client/build.rs` |
| Extractor client | `lib/src/utils/canton.rs` | `reqwest` behind a trait, so route B can replace it |
| `parse_canton_update_ids` | `lib/src/service_utils.rs` | next to `parse_eth_tx_hashes` |

`canton-to-eth` module: `ProofApiModule` (`core/src/modules.rs`) + `ProofApiService` + a tx builder
shaped like `TxBuilderService<Canton, EthEureka>` (`lib/src/tx_builder.rs`).

- `relay_by_tx`: update ids → listener → for each packet contract `GET /proof` → ABI-encode for the
  Canton light client → multicall calldata, as `besu-to-eth` returns it.
- `create_client`: `GET /mediators` + synchronizer id → light client deployment calldata.
- `update_client`: nothing to do while the mediator group is static; a real one needs topology
  proofs, which the extractor does not produce.
- Needs: Ledger API (read as relayer), extractor (`/proof`, `/mediators`), EVM RPC for timeouts.

`eth-to-canton` module: `eth_eureka::ChainListener` as source (exists), Canton listener for
timeouts, tx builder shaped like `TxBuilderService<EthEureka, Canton>`.

- `relay_by_tx`: Besu header + commit seals + `eth_getProof` as in
  `besu-to-eth/src/tx_builder.rs:314-340` (worth moving to `lib`), encoded as arguments of a Daml
  choice. Returned `tx` = prost-encoded `com.daml.ledger.api.v2.Commands`, as the Cosmos modules
  return an encoded `TxBody` (`eth-to-cosmos/src/tx_builder.rs:546`); the caller submits it with
  `CommandService.SubmitAndWait`.
- Needs: Ledger API `StateService.GetActiveContracts` to find the current router / client contract
  ids, EVM RPC. No extractor.
- Register both in `programs/proof-api/src/bin/proof-api.rs:46-55`.
