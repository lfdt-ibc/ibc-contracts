# Canton extraction spike: proving a Daml contract was created, to an outside verifier

**Result: it works**, on a local Canton 3.8.1 synchronizer, with no changes to Canton.
Everything below was verified by running unless it is marked *inferred*.

## What gets proven

From artifacts that only P2 (the relayer's participant) holds, a verifier that does not link Canton checks that:

1. the salted `ViewParticipantData` leaf, which contains the `Commitment` create node with `path` and `value`, hashes into
2. the transaction's Merkle root, and that root is both
3. the `update_id` the Ledger API reported (`update_id = "1220" || hex(root)`) and the `root_hash` of a
4. `ConfirmationResultMessage` with verdict **Approve** and `view_type = TransactionViewType`, signed by
5. at least `threshold` (2 of 2) **distinct active mediators** of group 0, each with a **secp256k1** key listed in its
   `OwnerToKeyMapping`. The key's fingerprint equals `signed_by` and the key has usage PROTOCOL.
6. Bonus: all 32 signatures on the 22 exported topology transactions verify. `MediatorSynchronizerState` is signed by the
   synchronizer owner's namespace key. Each mediator `OwnerToKeyMapping` is signed by its namespace root key and by each key it lists.

The same checks run in Python (`verifier/verify.py`) and in Solidity (`foundry/`: `ecrecover`, about 120k gas including
on-chain extraction of the payload fields).

## Reproduce

```
./run_all.sh            # about 1 minute: fresh synchronizer, contract, extraction, both decryption routes, all verifiers, forge test
```
Prerequisites I installed on this machine:
- OpenJDK 21 (`/usr/lib/jvm/java-21-openjdk-amd64`)
- PostgreSQL 16 with superuser `canton` / password `canton` on localhost
- `zstd`, python3 with `cryptography`
- dpm (Daml SDK 3.7.7)
- Foundry 1.10.1, plus forge-std cloned into `foundry/lib`

| path | what |
|---|---|
| `fixtures/` | artifacts captured from one run (proof.json, view tree, sequenced events); not needed by the scripts |
| `topology/spike.conf` | node config: 1 sequencer (BFT, in-memory), 2 mediators (secp256k1), P1/P2 on Postgres, testing commands on |
| `topology/common.canton` | bootstrap (mediator threshold 2), parties `ibc`@P1 and `relayer`@P2, DAR upload, create the `Commitment` |
| `topology/extract.canton` | P2-side extraction with console commands plus Canton's own decryptor (route A) |
| `topology/export_db.sh` | raw sequenced events from P2's Postgres (route B) |
| `verifier/decrypt_from_db.py` | route B decryption without Canton code (ECIES and AES-GCM in Python) |
| `verifier/build_proof.py` | relayer: artifacts to `proof.json` (leaf, path, result content, signatures, topology) |
| `verifier/verify.py` | standalone verifier |
| `verifier/ecrecover_repro.py` | exactly what Solidity computes, in plain integers (secp256k1 and keccak written by hand) |
| `foundry/` | `CantonProof.sol` and tests: accept, tampered leaf, tampered result, duplicate signer |
| `daml/` | `template Commitment with owner, relayer, path, value; signatory owner; observer relayer` |

## Extraction routes (both verified)

**A. Console route.** Requires `canton.features.enable-testing-commands = yes`, which is config only.
- `participant2.testing.sequencer_messages(psid)` returns P2's stored `SignedContent[SequencedEvent]`s (ParticipantAdministration.scala:583-605).
- The result event holds a `SignedProtocolMessage[ConfirmationResultMessage]` with 2 mediator signatures.
- The request event at `requestId` holds the `EncryptedViewMessage`. Decrypt it with
  `EncryptedViewMessage.decryptFor` (EncryptedViewMessage.scala:637), using `testing.crypto_api()` (ParticipantAdministration.scala:614)
  for P2's crypto, and a `LightTransactionViewTree` deserializer.
- Ammonite gotcha: callbacks that Canton runs on other threads must not be lambdas defined at the script's top level,
  or they deadlock on the script object's class-init lock. Use a named class (see `extract.canton`).

**B. DB and keys route, no Canton code.** Requires read access to P2's Postgres only.
- `common_sequenced_events.sequenced_event` at the request and result timestamps (DbSequencedEventStore.scala:122). The bytes are identical to route A's.
- `common_crypto_private_keys` row with `purpose=1`: P2's P-256 encryption key, stored **unwrapped** as PKCS#8 when there is no KMS.
- Decrypt the randomness with ECIES as BouncyCastle does it: IV16 || ephemeral point || AES-128-CBC || HMAC-SHA256,
  KDF2-SHA256 over (point || x) (JcePureCrypto.scala:137-155, 600-660).
- Then AES-128-GCM (IV12 || ct || tag, JceSymmetricEncryption.scala:46-51, 107-108), then zstd
  (EncryptedViewMessage.scala:261-279), then `UncompressedViewTrees.view_trees`. The result is byte-identical to route A's view tree.

## Formats (as verified against running Canton 3.8.1, PV 38)

- Leaf hash = `sha256(BE32 purpose || BE32 |salt| || salt || BE32 |bytes| || bytes)`. Inner node = `sha256(BE32 3 || BE32 n || n × (0x1220 || digest))`.
  See MerkleTree.scala:155-197 and HashBuilder.scala:67-86, 179-207. The leaf `bytes` are the **versioned** wrapper
  `UntypedVersionedMessage{data, version=32}` exactly as carried in the `BlindableNode.unblinded` field.
- Tree shape for a single-create transaction: GenTransactionTree(4: submitter, common, participant metadata, root views)
  → MerkleSeq.Singleton(1) → TransactionView(2: ViewCommonData, ViewParticipantData; no subviews).
  That is a 3-level path with 4 sibling hashes (GenTransactionTree.scala:87-92, TransactionView.scala:65-66, MerkleSeq.scala:390).
- The signed bytes are the 147 B `TypedSignedProtocolMessageContent` (versioned) wrapping the versioned `ConfirmationResultMessage`
  (synchronization.proto:13-29, mediator.proto:49-57). The mediator signs ECDSA-SHA256 over the **34-byte multihash**
  `0x1220 || sha256(BE32 38 || content)` (ProtocolMessage.scala:267-282, Signing.scala:75-81, JcePureCrypto.scala:252-300).
  On-chain: `digest = sha256(0x1220 || sha256(uint32(38) || content))`, then `ecrecover(digest, v, r, s)` with v ∈ {27, 28}.
- Payload path inside the leaf: `data(1) → created_core(3) → contract(1) → lf.Versioned.payload(2) → FatContractInstance.create_arg(4)
  → Value.record(13) → fields[i](1) → value(1) → text(8)`. Fields are positional and unlabelled. In the 927 B leaf,
  `path` sits at bytes [408, 465) and `value` at [471, 537). That is 9 nested protobuf length-delimited hops, about 60 lines of Solidity.
- Key fingerprint = `0x1220 || sha256(BE32 12 || SPKI DER)` (CryptoKeys.scala:93-97).
- Topology tx hash = `sha256(BE32 11 || versioned tx bytes)` (TopologyTransaction.scala:181-187).

## Proof size (this transaction)

- Leaf: 927 B
- Salt: 32 B
- Path: 4 × 32 B plus arities and indices
- Result content: 147 B
- 2 signatures: 2 × 65 B as (r, s, v)
- Total ABI calldata for `verify(...)`: **2 244 B**

The topology needed to establish the mediator keys is extra: all 22 exported transactions total 20 KB. The mediator-relevant
subset is 3417 B (measured): owner NSD and DND, 2 mediator NSDs, 2 OwnerToKeyMappings, MediatorSynchronizerState.
*Inferred:* in a light client this would be set once in the client state and updated on topology changes, not sent with every proof.

## Caveats found while running (not in the original background)

- **The source and the binary are not identical builds.** In the open-source mirror, tags v3.7.5 through v3.8.1 all point to 3694e3fb, but
  the 3.8.1 jar comes from a release branch. Its default signing key is EC-P384 (the source says Ed25519). Some protos are
  Stable in the release but Alpha in the source, and the release has an extra `max_sequencers_per_synchronizer` limit. Every format
  the verifier relies on behaved exactly as the source says.
- **High-S signatures.** BouncyCastle does not normalize S, and one of the mediator signatures had a high S. The raw `ecrecover`
  precompile accepts it. OpenZeppelin `ECDSA.recover` would reject it, so use the raw precompile.
- `MediatorSynchronizerState.active` lists `mediator1::<ns>` without the `MED::` prefix. `OwnerToKeyMapping.member` has the prefix.
- Mediators also have a separate secp256k1 `sequencer-auth` key. Only the PROTOCOL-usage key signs verdicts.
- Session signing keys (`SignatureDelegation`) were not used by the mediators in this setup. The verifier rejects signatures that carry one.
