# mldsa-step0: ML-DSA-65 vs Ed25519 inside SP1 (execute-only estimate)

Step 0 of estimating what moving Cosmos Hub validators from Ed25519 to ML-DSA-65
(CometBFT `ml_dsa_65`, `crypto/mldsa65`: pure ML-DSA-65 via cloudflare/circl, deterministic,
empty context; pk 1952 B, sig 3309 B) costs the SP1 Tendermint light client.

Everything runs locally with `client.execute(elf, stdin).calculate_gas(true)` from sp1-sdk 6.9.0.
Nothing is proven and nothing talks to the Succinct network.
**Measured results: [results/results.md](results/results.md)** (raw data: `results/results.json`).

## What is measured

Each guest reads N (pk, msg, sig) triples and verifies them all. The host runs N = 0, 1, 15, 60
and 174 and records total instructions (`total_instruction_count()`), prover gas
(`ExecutionReport::gas()`), syscall counts and cycle trackers. Per-signature figures are the
least-squares slope over N.

| ELF | Code | Precompiles |
|---|---|---|
| `ed25519` | tendermint-rs 0.40.4 `crypto::default::signature::Verifier` (ed25519-consensus): the verifier that update-client's `ProdVerifier` uses | ibc-contracts' sp1-patches (curve25519-dalek-ng, sha2) |
| `mldsa-libcrux-precompile` | libcrux-ml-dsa 0.0.13, `ml_dsa_65::portable::verify(vk, msg, b"", sig)` | keccak-f[1600] via `KECCAK_PERMUTE` (patched libcrux-sha3) |
| `mldsa-libcrux-raw` | same | none |
| `mldsa-rustcrypto-precompile` | RustCrypto ml-dsa 0.1.3, `VerifyingKey::decode` + `verify_with_context(msg, &[], sig)` | keccak-f[1600] via `KECCAK_PERMUTE` (patched keccak 0.2) |
| `mldsa-rustcrypto-raw` | same | none |
| `*-ct` | the same code with the `cycle-tracker` feature (per-step breakdown) | as above |
| `valset-hash` | tendermint-rs `merkle::simple_hash_from_byte_vectors::<Sha256>` over 180 SimpleValidator leaves | sp1-patches sha2 |

Neither ML-DSA crate uses `sha3 0.10.8`: RustCrypto ml-dsa uses `shake 0.1` and `keccak 0.2`, and
libcrux uses its own `libcrux-sha3`. The sp1-patches `sha3` patch therefore can't give them the
precompile, so `vendor/` holds two small patches that call `syscall_keccak_permute` behind an
`sp1-precompile` feature. The raw variants are built in a separate workspace (`programs/raw`)
with **no** sp1-patches and with upstream keccak and libcrux-sha3 from crates.io. The host fails
if a raw run makes any `KECCAK_PERMUTE` call (they make none) or if a precompile run makes none.

`vendor/ml-dsa-0.1.3` and `vendor/libcrux-ml-dsa-0.0.13` only add `ct!` cycle-tracker
markers, which compile to nothing unless the `cycle-tracker` feature is on. The uninstrumented
ELFs gave identical instruction counts and gas before and after these patches. Every patch is
marked `Bench patch (mldsa-step0)`; diff against the crates.io sources to review them.

## Test vectors and interop

`go-vectors/` uses CometBFT itself (commit 9f002bb8c670, circl v1.6.5):
- `mldsa65.GenPrivKeyFromSeed` and `ed25519.GenPrivKeyFromSecret` with fixed seeds
- `types.VoteSignBytes` for a cosmoshub-4 precommit (112-113 bytes, with a distinct timestamp per
  validator), signed with `PrivKey.Sign`
- `Validator.Bytes()` and `ValidatorSet.Hash()` for the 180-validator sets

The output is `vectors/vectors.json` (committed). The host checks natively that all 174 circl
signatures verify with both Rust crates and that a flipped message bit is rejected. The guests
then assert that every signature verifies and that the validator-set root equals CometBFT's.

## Reproduce

You need Rust, the SP1 toolchain (`curl -L https://sp1up.succinct.xyz | bash && sp1up`; these
results were built with cargo-prove v6.10.0 for the `riscv64im-succinct-zkvm-elf` target) and
`protoc`. Go >= 1.26 is needed only to regenerate the vectors.

```sh
cd ibc-solidity/programs/benchmarks/mldsa-step0
(cd go-vectors && go run . -o ../vectors/vectors.json)   # optional: the output is committed
./build-guests.sh                                          # -> elfs/
(cd host && cargo run --release -- --dir ..)               # -> results/results.json (~3 min on 8 cores)
python3 summarize.py .                                     # -> results/results.md
```

The host pins the whole sp1-* stack to 6.9.0, as ibc-contracts' lockfiles do. It enables
sp1-sdk's `profiling` feature so that cycle trackers are reported; instruction counts and gas
were identical with and without it.

## Caveats

- Execute only: no proof was generated, so there is no proving-latency figure, and prover gas
  stands in for it. "Cycles" are RISC-V instructions, and a precompile call counts as one, so
  compare the precompile variants by gas rather than by cycles.
- Only signature verification and validator-set hashing are measured, not a full update-client
  run with ML-DSA keys (tendermint-rs 0.40.4 has no ML-DSA key type). CometBFT proto-encodes the
  validator-set leaves on the host; the guest only hashes them.
- The KECCAK_PERMUTE wiring for keccak 0.2 and libcrux-sha3 exists only in this benchmark. It is
  not an sp1-patches release.
