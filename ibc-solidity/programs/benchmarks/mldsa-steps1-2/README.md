# mldsa-steps1-2: ML-DSA-65 in the real SP1 Tendermint programs

Steps 1 and 2 of the ML-DSA-65 benchmark (Step 0, the standalone execute-only estimate, is in this branch's history). Everything here was
run locally: execute only, plus the prove path tested with SP1's mock prover. No request was
sent to the Succinct network. **Results: [results/results.md](results/results.md).**

## What is here

| Path | What |
|---|---|
| `setup-deps.sh` | fetches the patched dependencies into `deps/` (gitignored): cometbft/tendermint-rs PR #1533 at `a488fa5c` + `patches/tendermint-rs-pr1533-compat.patch`, and keccak 0.2.3 from crates.io (sha256-checked) + `patches/keccak-0.2.3-sp1-keccak.patch`. Run it before any cargo command in the root or sp1-programs workspace; `build-programs.sh`, `run-cluster.sh` and the workflow call it. |
| `patches/tendermint-rs-pr1533-compat.patch` | makes PR #1533 fit ibc-contracts' dependency graph without changing its ML-DSA code (see below) |
| `patches/keccak-0.2.3-sp1-keccak.patch` | an `sp1-precompile` feature that routes keccak 0.2's keccak-f[1600] through SP1's `KECCAK_PERMUTE` syscall; RustCrypto ml-dsa's SHAKE (`shake 0.1` -> `keccak 0.2`) uses it in the `mldsa65-keccak-precompile` builds |
| `build-programs.sh` | builds the real `update-client` and `uc-and-membership` programs three times each into `elfs/`: default (Ed25519), `--features mldsa65` (raw), `--features mldsa65-keccak-precompile` |
| `snapshot/` | Cosmos Hub `/validators` (height 34285856, 180 validators), fetched once |
| `go-membership/` | builds a Cosmos SDK multistore (cosmossdk.io/store rootmulti + IAVL, 25 stores, 300k keys in `ibc`) and exports 25 real ICS23 proofs of IBC v2 packet commitments as an ABCI `store/ibc/key` query returns them |
| `fixtures/` | the fixtures the cluster runs use + `membership.json` |
| `vectors/vectors.json` | ML-DSA-65 keys and signatures produced by CometBFT (circl), used by the fixture generator's test that RustCrypto ml-dsa reproduces them byte for byte |
| `run-execute.sh`, `run-cluster.sh`, `summarize.py`, `results/` | execute-only and cluster runs and their summary |

Code outside this directory (same branch):
- `Cargo.toml` and `ibc-solidity/programs/sp1-programs/Cargo.toml`: `[patch.crates-io]` points tendermint, tendermint-proto and tendermint-light-client-verifier (and, in the root, -config and -testgen) at `deps/tendermint-rs/`; tendermint-rpc stays on crates.io 0.40.4, whose source is identical to the `a2aa5bff` revision used before. sp1-programs also patches keccak to `deps/keccak-0.2.3/`. Both workspaces need `setup-deps.sh` to have run.
- `update-client` and `uc-and-membership` programs: features `mldsa65` and `mldsa65-keccak-precompile`. The default build is unchanged Ed25519.
- `packages/sp1-ics07-tendermint-prover`: `update_client_stdin` / `uc_and_membership_stdin`, and `request` / `wait` (submit without waiting).
- `ibc-solidity/programs/operator`: `operator bench fixtures|update-client|uc-and-membership` (`src/runners/bench`).

## tendermint-rs: PR #1533

ML-DSA-65 verification comes from cometbft/tendermint-rs [PR #1533](https://github.com/cometbft/tendermint-rs/pull/1533) (zmanian, `zaki/mldsa65-verify`, head `a488fa5c`, based on main `7d4a5859`; it includes #1532, the v0.38.26 proto regeneration). It adds `PublicKey::MlDsa65` behind an `mldsa65` feature and verifies pure ML-DSA-65 with an empty context using RustCrypto `ml-dsa` (0.1.2, pinned in both lockfiles).

PR #1533 does not build into ibc-contracts as a plain git dependency: its crates are 0.41.0 (ibc-rs 0.57 requires tendermint ^0.40, so a 0.41 [patch] would be ignored) and use prost 0.14 (ibc-proto 0.51 uses prost 0.13). `patches/tendermint-rs-pr1533-compat.patch` (6 files, +18/-15) changes only that:
- crate versions 0.41.0 -> 0.40.4 in tendermint, tendermint-proto, tendermint-light-client-verifier, tendermint-config and tendermint-testgen;
- prost 0.14.3 -> 0.13 in tendermint and tendermint-proto;
- `google/protobuf/any.rs`: the one prost-0.14 API it uses (`DecodeError::new_unexpected_type_url`) is replaced by the prost-0.13 form tendermint-rs used before.

The generated proto code from #1532 compiles unchanged against prost 0.13. The ML-DSA code of the PR is not touched.

**Earlier results used a different verifier.** The cluster runs cluster-uc-15 (run 48901324101) and cluster-uc-63 (run 48909075312), the Step 0 numbers and `results/` of this directory were measured with our own tendermint-rs fork that verified with libcrux-ml-dsa 0.0.13 and a libcrux-sha3 Keccak patch, at commit `8e33b88` of this branch. Cycles and gas of the ML-DSA builds differ with PR #1533 + RustCrypto ml-dsa; rerun before comparing.

The operator's fixture code now uses RustCrypto ml-dsa too (`ExpandedSigningKey::from_seed` = FIPS 204 `ML-DSA.KeyGen_internal`, `sign_deterministic(msg, b"")`), and its test checks that it reproduces all 174 CometBFT (circl) keys and signatures in `vectors/vectors.json` byte for byte (`cargo test -p sp1-ics07-tendermint-operator mldsa65_keys`). The committed fixtures regenerate byte-identically.

## Fixtures

`operator bench fixtures` builds a trusted block at height H and a target block at H+100 (a skipping update) on chain `cosmoshub-4` with the snapshot's 180 voting powers and deterministic keys. Trust level 1/3, trusting period 14 days, unbonding 21 days. Every precommit has its own timestamp. The target block's app hash is the root that the membership proofs prove against.

| name | signatures verified | absent in the target commit |
|---|---:|---|
| `*-15-*` | 15 | none (everyone signs; 2/3 is reached at the 15th validator) |
| `*-60-*` | 60 | top 2 + 1 more |
| `*-174-*` | 174 | top 2 + 4 others chosen so 2/3 is reached only at the last present validator |

`same`: the same set on both blocks. `partial`: 30 validators of the trusted set (ranks 5, 10, ...) replaced by new keys with the same power (150 of 180 shared). The counts are checked by replaying tendermint-rs's own `check_enough_trust_and_signers` with a counting verifier; the generator refuses to write a fixture whose replay disagrees.

## Reproduce locally

```sh
# from the repo root, with the SP1 toolchain (sp1up), protoc and Go >= 1.26
ibc-solidity/programs/benchmarks/mldsa-steps1-2/setup-deps.sh
cargo build --release -p sp1-ics07-tendermint-operator
cd ibc-solidity/programs/benchmarks/mldsa-steps1-2
./build-programs.sh                                         # -> elfs/ (~3 min)
(cd go-membership && go run . -o ../fixtures/membership.json)   # optional, committed (~1 min)
../../../../target/release/operator bench fixtures \
  --snapshot snapshot/cosmoshub-validators-page1.json --snapshot snapshot/cosmoshub-validators-page2.json \
  --membership fixtures/membership.json --out-dir fixtures    # optional, committed; deterministic
./run-execute.sh                                            # -> results/*.execute.{csv,json} (~3 min)
python3 summarize.py .                                      # -> results/results.md
```

## Cluster runs

`run-cluster.sh` runs the four planned cluster runs one after another, each with Ed25519, ML-DSA-65 + Keccak and ML-DSA-65 raw on the same validator set, 10 groth16 requests per scheme, `--private-cluster`. Requests are strictly one at a time: `operator bench` sends a request, waits until its proof is fulfilled (or it fails or times out), pauses `--gap` seconds (default 10), then sends the next, round-robin over the `--run` configurations (Ed25519 -> ML-DSA-65 + Keccak -> ML-DSA-65 raw). No two of our requests are on the cluster at once.

| name | program | signatures |
|---|---|---:|
| `cluster-uc-15` | update-client | 15 |
| `cluster-uc-174` | update-client | 174 |
| `cluster-ucm1-15` | uc-and-membership, 1 packet | 15 |
| `cluster-ucm1-174` | uc-and-membership, 1 packet | 174 |

An extra run, `cluster-uc-63` (update-client, 63 signatures), is selectable only with `--only cluster-uc-63`. Its fixtures `*-63-same.json` come from `operator bench fixtures ... --top-absent 2`: the same set on both blocks with exactly the two largest validators absent, which is the realistic bad case for the current Hub voting-power distribution (with everyone signing, the verifier stops after 15 signatures).

```sh
ibc-solidity/programs/benchmarks/mldsa-steps1-2/setup-deps.sh   # from the repo root
cargo build --release -p sp1-ics07-tendermint-operator
cd ibc-solidity/programs/benchmarks/mldsa-steps1-2
./build-programs.sh                                         # ELFs are not committed
export NETWORK_PRIVATE_KEY=0x...                            # requester key allowed on the reserved cluster
./run-cluster.sh --smoke                                    # 1 request per scheme, update-client, 15 sigs
./run-cluster.sh                                            # the 4 runs -> results/cluster-*.{execute,prove}.{csv,json}
```

Before sending anything the script checks that the operator binary, the six ELFs and the fixtures exist and that `NETWORK_PRIVATE_KEY` is exported (a `.env` file is not checked), refuses to overwrite earlier `prove.csv` files without `--force`, and prints an estimated duration. Because requests are sequential, a run takes the sum of its proof times plus the gaps. The estimate assumes about 40 s + 0.5 s per million prover gas per request, from the one measured PoC (55.5M gas, 68 s): roughly 37 min for each 15-signature run and 77 min for each 174-signature run, about 3.8 h for all four, and 4 min for `--smoke`. Treat these as planning numbers only. `--execute-only` and `--mock` (SP1 mock prover) run the same commands without touching the network. `OUT_DIR`, `REQUESTS`, `GAP` and `OPERATOR` override the defaults.

Each run writes `<name>.execute.{csv,json}` from a local execute first, then `<name>.prove.{csv,json}` with every request's ID, explorer link, submit time, completion time, time to proof, proof type and stdin size; the file is rewritten after every event, so a partial run keeps its data.

After each proof, the operator asks the network for the request's details (`get_proof_request`) and adds `network_gas_used`, `network_gas_limit`, `network_cycles`, `created_at`, `fulfilled_at`, `network_seconds` (fulfilled_at - created_at, whole seconds), `fulfillment_status` and `execution_status`; if the lookup fails the columns stay empty and `lookup_error` says why. `time_to_proof_seconds` is still the client-side time from submit to proof.

`operator bench lookup <request_id> [--private-cluster]` prints the same fields for one request. It is read-only, but sp1-sdk builds its network client around a requester key, so it needs `NETWORK_PRIVATE_KEY` too.

The fixtures in `fixtures/` on the `bench/mldsa` branch are only those the four runs use (15 and 174 signatures, same set). `operator bench fixtures` regenerates all twelve byte-for-byte (it is deterministic); `run-execute.sh` needs all twelve.
