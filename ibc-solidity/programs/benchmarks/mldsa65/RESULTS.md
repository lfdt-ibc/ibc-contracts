# ML-DSA-65 vs Ed25519 on the SP1 update-client program: results

Code: tendermint-rs PR #1533 + RustCrypto ml-dsa 0.1.3, measured at branch `bench/mldsa` commit `ec14ccf` in GitHub Actions run [49248661248](https://github.com/lfdt-ibc/ibc-contracts/actions/runs/49248661248).

update-client, skipping update on a 180-validator Cosmos Hub voting-power snapshot, same validator set on both blocks;
15 signatures = everyone signs, 63 = the two largest validators absent. 10 groth16 requests per scheme on the
private (reserved) cluster, strictly one at a time with a 10 s gap. "ours" = submit to proof on the client,
"network" = the cluster's fulfilled_at - created_at (whole seconds); p95 of 10 samples is close to the max.
Network gas equalled the local execute on every request. Ratios use medians.

## Gas of this branch vs the measured build

The cluster results were measured with ELFs built from branch `bench/mldsa` at `ec14ccf` (same code, benchmark folder `mldsa-steps1-2`). This branch's ELFs give the same gas to within 0.15%, only because SP1 embeds the source path of the patched dependencies (now `mldsa65/deps`) in the ELF, which shifts its layout slightly; the code is unchanged (ec14ccf rebuilt with only the folder renamed gives exactly this branch's numbers). Both built at the GitHub Actions path `/home/runner/work/ibc-contracts/ibc-contracts`:

| execute-only prover gas | ec14ccf (bench/mldsa, measured on the cluster) | this branch | difference |
|---|---:|---:|---:|
| 15 sigs, Ed25519 | 7,880,370 | 7,868,782 | -0.15% |
| 15 sigs, ML-DSA-65 + Keccak | 65,710,313 | 65,721,684 | +0.02% |
| 15 sigs, ML-DSA-65 raw | 94,285,920 | 94,285,910 | -10 gas |
| 63 sigs, Ed25519 | 12,390,956 | 12,379,420 | -0.09% |
| 63 sigs, ML-DSA-65 + Keccak | 147,540,341 | 147,552,223 | +0.01% |
| 63 sigs, ML-DSA-65 raw | 267,584,646 | 267,584,636 | -10 gas |

## Summary (medians)

| sigs | scheme | our time to proof | network time | prover gas | gas x Ed25519 | time x Ed25519 |
|---:|---|---:|---:|---:|---:|---:|
| 15 | Ed25519 | 41.4 s | 39.0 s | 7.88M | 1.00 | 1.00 |
| 15 | ML-DSA-65 + Keccak | 54.7 s | 51.5 s | 65.71M | 8.34 | 1.32 |
| 15 | ML-DSA-65 raw | 63.6 s | 59.0 s | 94.29M | 11.96 | 1.54 |
| 63 | Ed25519 | 39.9 s | 37.0 s | 12.39M | 1.00 | 1.00 |
| 63 | ML-DSA-65 + Keccak | 79.7 s | 75.0 s | 147.54M | 11.91 | 2.00 |
| 63 | ML-DSA-65 raw | 118.3 s | 109.0 s | 267.58M | 21.60 | 2.96 |

## 63 vs 15 signatures (medians)

| scheme | our time | network time | gas |
|---|---:|---:|---:|
| Ed25519 | 0.96 | 0.95 | 1.57 |
| ML-DSA-65 + Keccak | 1.46 | 1.46 | 2.25 |
| ML-DSA-65 raw | 1.86 | 1.85 | 2.84 |

## Per run

### cluster-uc-15: 15 signatures

Run [49248661248](https://github.com/lfdt-ibc/ibc-contracts/actions/runs/49248661248), files in [results/49248661248](results/49248661248/). 30 requests: all fulfilled, no lookup errors; round-robin order exact; no two requests overlapped.

| scheme | ours: median | p95 | min | max | network: median | p95 | min | max | network gas (= local) | gas x Ed25519 | time x Ed25519 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Ed25519 | 41.4 | 45.7 | 33.3 | 47.5 | 39.0 | 43.6 | 31 | 45 | 7,880,370 | 1.00 | 1.00 |
| ML-DSA-65 + Keccak | 54.7 | 60.7 | 50.5 | 60.7 | 51.5 | 56.5 | 48 | 57 | 65,710,313 | 8.34 | 1.32 |
| ML-DSA-65 raw | 63.6 | 77.5 | 57.5 | 83.8 | 59.0 | 73.8 | 53 | 81 | 94,285,920 | 11.96 | 1.54 |

### cluster-uc-63: 63 signatures

Run [49248661248](https://github.com/lfdt-ibc/ibc-contracts/actions/runs/49248661248), files in [results/49248661248](results/49248661248/). 30 requests: all fulfilled, no lookup errors; round-robin order exact; no two requests overlapped.

| scheme | ours: median | p95 | min | max | network: median | p95 | min | max | network gas (= local) | gas x Ed25519 | time x Ed25519 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Ed25519 | 39.9 | 48.0 | 38.0 | 48.0 | 37.0 | 44.5 | 36 | 45 | 12,390,956 | 1.00 | 1.00 |
| ML-DSA-65 + Keccak | 79.7 | 84.8 | 74.4 | 86.6 | 75.0 | 79.2 | 69 | 81 | 147,540,341 | 11.91 | 2.00 |
| ML-DSA-65 raw | 118.3 | 126.9 | 114.3 | 130.6 | 109.0 | 117.8 | 106 | 121 | 267,584,646 | 21.60 | 2.96 |
