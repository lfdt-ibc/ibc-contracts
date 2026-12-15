# ML-DSA-65 vs Ed25519 in the SP1 Tendermint light client

**What and why.** If Cosmos Hub validators move from Ed25519 to ML-DSA-65 keys (CometBFT `ml_dsa_65`:
1,952-byte keys, 3,309-byte signatures), every IBC Eureka update of the SP1 Tendermint light client on
Ethereum has to verify ML-DSA-65 inside SP1, which has no ML-DSA precompile. This benchmark measures
what that costs the real `update-client` program: cycles and prover gas (local execute), and time to
proof on Succinct's private cluster, for three builds of the same program:

- **Ed25519**: the default build, today's validator keys.
- **ML-DSA-65 + Keccak**: `--features mldsa65-keccak-precompile`; ML-DSA's SHAKE runs on SP1's
  `KECCAK_PERMUTE` precompile (`patches/keccak-0.2.3-sp1-keccak.patch`).
- **ML-DSA-65 raw**: `--features mldsa65`; no precompile.

ML-DSA-65 verification comes from cometbft/tendermint-rs
[PR #1533](https://github.com/cometbft/tendermint-rs/pull/1533) (`a488fa5c`, RustCrypto `ml-dsa` 0.1.3),
with `patches/tendermint-rs-pr1533-compat.patch` (crate versions 0.41 -> 0.40.4, prost 0.14 -> 0.13; the
ML-DSA code is unchanged). `bench.sh setup` fetches both patched crates into `deps/` (gitignored).

Each fixture is a skipping update (H -> H+100) on the Cosmos Hub's 180-validator voting-power snapshot
(`snapshot/cosmoshub-validators.json`, height 34285856), the same validator set on both blocks:
**15 signatures** (everyone signs; the verifier stops once it has 2/3 of the power) and **63 signatures**
(the two largest validators absent, the realistic bad case).

## How to run

```sh
cd ibc-solidity/programs/benchmarks/mldsa65
./bench.sh setup            # fetch + patch tendermint-rs PR #1533 and keccak 0.2.3
./bench.sh build            # the three update-client ELFs (SP1 toolchain via sp1up) and the operator
./bench.sh execute          # local execute at 15 and 63 signatures -> out/uc-{15,63}.*
export NETWORK_PRIVATE_KEY=0x...
./bench.sh cluster uc-15    # 3 schemes x 10 groth16 requests on the private cluster -> out/cluster-uc-15.*
./bench.sh cluster uc-63
```

Cluster requests are strictly one at a time (send, wait for the proof, 10 s gap, next), round-robin
Ed25519 -> Keccak -> raw. Each run writes `<name>.execute.csv`, `<name>.prove.csv` (request ID, explorer
link, our time to proof, and the network's own gas, cycles and timestamps) and a `<name>.summary.md` table.

From GitHub Actions (`.github/workflows/bench-mldsa65.yml`, pushes to `bench/mldsa65` only): every push
builds and runs `bench.sh execute`, never touching the prover key. Cluster runs happen only if the head
commit message contains `[bench-cluster uc-15]` and/or `[bench-cluster uc-63]`, one after another in
the same job. `[skip ci]` starts nothing.

The fixtures are deterministic: `operator bench fixtures --snapshot snapshot/cosmoshub-validators.json
--out-dir fixtures` (run from this directory with the built operator) regenerates them byte for byte.

## Results

**[RESULTS.md](RESULTS.md)**: medians, p95, min/max, gas, ratios to Ed25519 and 63 vs 15 signatures for
GitHub Actions run [49248661248](https://github.com/lfdt-ibc/ibc-contracts/actions/runs/49248661248)
(cluster-uc-15 and cluster-uc-63), measured with tendermint-rs PR #1533 + RustCrypto ml-dsa 0.1.3 at branch
`bench/mldsa` commit `ec14ccf`. Raw files in `results/49248661248/`.

`bench/mldsa` keeps the full history (Step 0, uc-and-membership, earlier fixtures).

The cluster results were measured with ELFs built from branch `bench/mldsa` at `ec14ccf` (same code, benchmark folder `mldsa-steps1-2`). This branch's ELFs give the same gas to within 0.15%, only because SP1 embeds the source path of the patched dependencies (now `mldsa65/deps`) in the ELF, which shifts its layout slightly; the code is unchanged (ec14ccf rebuilt with only the folder renamed gives exactly this branch's numbers). Both built at the GitHub Actions path `/home/runner/work/ibc-contracts/ibc-contracts`:

| execute-only prover gas | ec14ccf (bench/mldsa, measured on the cluster) | this branch | difference |
|---|---:|---:|---:|
| 15 sigs, Ed25519 | 7,880,370 | 7,868,782 | -0.15% |
| 15 sigs, ML-DSA-65 + Keccak | 65,710,313 | 65,721,684 | +0.02% |
| 15 sigs, ML-DSA-65 raw | 94,285,920 | 94,285,910 | -10 gas |
| 63 sigs, Ed25519 | 12,390,956 | 12,379,420 | -0.09% |
| 63 sigs, ML-DSA-65 + Keccak | 147,540,341 | 147,552,223 | +0.01% |
| 63 sigs, ML-DSA-65 raw | 267,584,646 | 267,584,636 | -10 gas |
