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

## Reduced validator sets (15 Dec 2026, run [49543837805](https://github.com/lfdt-ibc/ibc-contracts/actions/runs/49543837805))

Same code, built from this branch (bench/mldsa65 at 2406a846). Fixtures from the Hub snapshot at height 34,323,399:
N = 180 (all validators), N = 50 (top 50 by voting power, powers unchanged, ranks 51+ dropped, 89.48% of the
power). Everyone signs (15 / 11 signatures), or the two largest validators are absent (38 at N = 50). 10 groth16
requests per scheme, one at a time with a 10 s gap; all 90 fulfilled, no lookup errors, no overlap, network gas
equal to the local execute on every request. Files in [results/49543837805](results/49543837805/).

| N | sigs | scheme | median time to proof | gap to Ed25519 | network median | prover gas | gas x Ed25519 |
|---:|---:|---|---:|---:|---:|---:|---:|
| 180 | 15 | Ed25519 | 21.6 s | - | 19.0 s | 7.89M | 1.00 |
| 180 | 15 | ML-DSA-65 + Keccak | 32.2 s | +10.6 s | 28.0 s | 65.72M | 8.33 |
| 180 | 15 | ML-DSA-65 raw | 37.7 s | +16.1 s | 34.0 s | 94.29M | 11.95 |
| 50 | 11 | Ed25519 | 21.3 s | - | 19.0 s | 2.93M | 1.00 |
| 50 | 11 | ML-DSA-65 + Keccak | 23.9 s | +2.7 s | 21.5 s | 30.30M | 10.36 |
| 50 | 11 | ML-DSA-65 raw | 26.6 s | +5.3 s | 24.0 s | 51.25M | 17.52 |
| 50 | 38 | Ed25519 | 23.6 s | - | 21.5 s | 5.46M | 1.00 |
| 50 | 38 | ML-DSA-65 + Keccak | 34.6 s | +11.1 s | 31.0 s | 76.06M | 13.93 |
| 50 | 38 | ML-DSA-65 raw | 45.8 s | +22.3 s | 40.5 s | 148.46M | 27.19 |

**Session drift.** The cluster was about 2x faster on 15 Dec than on 14 Dec: uc-n180-15 is the same
workload as uc-15 (180 validators, 15 signatures, gas within 0.15%), but its medians were 21.6 / 32.2 / 37.7 s
against 41.4 / 54.7 / 63.6 s on 14 Dec. Compare runs only within one session; the ML-DSA ratios to Ed25519
(1.49 / 1.75 vs 1.32 / 1.54) are steadier than the absolute times.

### cluster-uc-n180-15: N = 180, 15 signatures

| scheme | ours: median | p95 | min | max | network: median | p95 | min | max | gas (= local) | gas x Ed25519 | time x Ed25519 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Ed25519 | 21.6 | 26.2 | 19.4 | 26.5 | 19.0 | 22.5 | 16 | 23 | 7,889,039 | 1.00 | 1.00 |
| ML-DSA-65 + Keccak | 32.2 | 34.9 | 30.7 | 35.1 | 28.0 | 32.5 | 26 | 33 | 65,721,971 | 8.33 | 1.49 |
| ML-DSA-65 raw | 37.7 | 39.8 | 35.5 | 39.9 | 34.0 | 35.5 | 32 | 36 | 94,286,198 | 11.95 | 1.75 |

### cluster-uc-n50-11: N = 50, 11 signatures

| scheme | ours: median | p95 | min | max | network: median | p95 | min | max | gas (= local) | gas x Ed25519 | time x Ed25519 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Ed25519 | 21.3 | 21.4 | 19.2 | 21.4 | 19.0 | 20.0 | 17 | 20 | 2,925,673 | 1.00 | 1.00 |
| ML-DSA-65 + Keccak | 23.9 | 28.2 | 23.7 | 30.1 | 21.5 | 25.6 | 20 | 27 | 30,296,311 | 10.36 | 1.12 |
| ML-DSA-65 raw | 26.6 | 28.6 | 26.4 | 28.6 | 24.0 | 25.5 | 23 | 26 | 51,252,816 | 17.52 | 1.25 |

### cluster-uc-n50-38: N = 50, 38 signatures

| scheme | ours: median | p95 | min | max | network: median | p95 | min | max | gas (= local) | gas x Ed25519 | time x Ed25519 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Ed25519 | 23.6 | 26.6 | 21.4 | 27.5 | 21.5 | 24.5 | 19 | 25 | 5,460,898 | 1.00 | 1.00 |
| ML-DSA-65 + Keccak | 34.6 | 34.9 | 32.6 | 34.9 | 31.0 | 32.0 | 28 | 32 | 76,055,736 | 13.93 | 1.47 |
| ML-DSA-65 raw | 45.8 | 48.0 | 44.5 | 48.9 | 40.5 | 42.0 | 39 | 42 | 148,463,113 | 27.19 | 1.94 |

## Real Hub headers vs the synthetic fixture (15 Dec 2026, run [49559833868](https://github.com/lfdt-ibc/ibc-contracts/actions/runs/49559833868))

Sanity check of the synthetic fixtures: 10 real Cosmos Hub updates H -> H+100 (H = 34,339,483 ... 34,342,183, 300
blocks apart) through main's existing `operator fixtures update-client`, interleaved one request at a time with a
10 s gap with 10 requests on `fixtures/ed25519-n180-15.json`; same Ed25519 update-client ELF, groth16, private
cluster. Real blocks, validator sets and staking params came from **https://cosmos-rpc.polkachu.com**
(publicnode's `/status` reports an all-zero secp256k1 node key that tendermint-rs can't parse). All 20 fulfilled,
no lookup errors, no overlap. Per-request data in [results/49559833868/real-hub.csv](results/49559833868/real-hub.csv).

| | real Hub headers | synthetic ed25519-n180-15 |
|---|---:|---:|
| network time: median / min / max | 20.0 / 17 / 24 s | 18.5 / 17 / 21 s |
| wall time: median / min / max | 73.3 / 70.8 / 78.1 s | 30.6 / 29.5 / 33.6 s |
| prover gas | 7,874,958 - 7,894,827 | 7,889,039 |
| cycles | 7,329,380 - 7,355,972 | 7,348,631 |
| signatures verified | 15 on every request | 15 |

Gas and cycles agree within -0.18% / +0.07%, and the network times overlap: the synthetic fixture is
representative. Wall time differs because `fixtures update-client` spends ~50 s before submitting (RPC fetches and
computing the verifying keys of all four SP1 programs for its genesis), against ~11 s for `operator bench`; the
proving part is the same.

## Repeat of the reduced-set runs with no gap (16 Dec 2026, run [49700907994](https://github.com/lfdt-ibc/ibc-contracts/actions/runs/49700907994))

Same three runs and fixtures as run 49543837805, in the same order, but with **no gap** between requests: the next
request is submitted as soon as the previous proof has arrived and been looked up (about 0.03 s later). All runs
before this one (up to 49559833868) used a 10 s gap. Requests were still strictly one at a time. All 90 fulfilled,
no lookup errors, no overlap, network gas equal to the local execute on every request. Files in
[results/49700907994](results/49700907994/).

| N | sigs | scheme | median time to proof | gap to Ed25519 | network median | prover gas | gas x Ed25519 |
|---:|---:|---|---:|---:|---:|---:|---:|
| 180 | 15 | Ed25519 | 20.3 s | - | 18.5 s | 7.89M | 1.00 |
| 180 | 15 | ML-DSA-65 + Keccak | 30.4 s | +10.2 s | 27.0 s | 65.72M | 8.33 |
| 180 | 15 | ML-DSA-65 raw | 36.4 s | +16.1 s | 32.5 s | 94.29M | 11.95 |
| 50 | 11 | Ed25519 | 21.0 s | - | 18.5 s | 2.93M | 1.00 |
| 50 | 11 | ML-DSA-65 + Keccak | 23.6 s | +2.6 s | 22.0 s | 30.30M | 10.36 |
| 50 | 11 | ML-DSA-65 raw | 28.3 s | +7.3 s | 24.5 s | 51.25M | 17.52 |
| 50 | 38 | Ed25519 | 23.4 s | - | 21.0 s | 5.46M | 1.00 |
| 50 | 38 | ML-DSA-65 + Keccak | 34.7 s | +11.3 s | 31.0 s | 76.06M | 13.93 |
| 50 | 38 | ML-DSA-65 raw | 46.0 s | +22.6 s | 40.0 s | 148.46M | 27.19 |

### cluster-uc-n180-15: N = 180, 15 signatures

| scheme | ours: median | p95 | min | max | network: median | p95 | min | max | gas (= local) | gas x Ed25519 | time x Ed25519 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Ed25519 | 20.3 | 23.2 | 19.1 | 23.2 | 18.5 | 20.5 | 17 | 21 | 7,889,039 | 1.00 | 1.00 |
| ML-DSA-65 + Keccak | 30.4 | 31.6 | 28.3 | 32.5 | 27.0 | 28.0 | 24 | 28 | 65,721,971 | 8.33 | 1.50 |
| ML-DSA-65 raw | 36.4 | 41.7 | 33.4 | 43.6 | 32.5 | 37.6 | 29 | 39 | 94,286,198 | 11.95 | 1.80 |

### cluster-uc-n50-11: N = 50, 11 signatures

| scheme | ours: median | p95 | min | max | network: median | p95 | min | max | gas (= local) | gas x Ed25519 | time x Ed25519 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Ed25519 | 21.0 | 22.1 | 18.9 | 23.0 | 18.5 | 20.0 | 17 | 20 | 2,925,673 | 1.00 | 1.00 |
| ML-DSA-65 + Keccak | 23.6 | 30.1 | 23.5 | 33.8 | 22.0 | 27.4 | 20 | 31 | 30,296,311 | 10.36 | 1.13 |
| ML-DSA-65 raw | 28.3 | 32.3 | 26.2 | 32.3 | 24.5 | 29.0 | 23 | 29 | 51,252,816 | 17.52 | 1.35 |

### cluster-uc-n50-38: N = 50, 38 signatures

| scheme | ours: median | p95 | min | max | network: median | p95 | min | max | gas (= local) | gas x Ed25519 | time x Ed25519 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Ed25519 | 23.4 | 25.6 | 21.3 | 25.7 | 21.0 | 23.5 | 18 | 24 | 5,460,898 | 1.00 | 1.00 |
| ML-DSA-65 + Keccak | 34.7 | 34.7 | 34.6 | 34.7 | 31.0 | 31.5 | 30 | 32 | 76,055,736 | 13.93 | 1.48 |
| ML-DSA-65 raw | 46.0 | 47.0 | 44.9 | 47.1 | 40.0 | 40.5 | 39 | 41 | 148,463,113 | 27.19 | 1.97 |

### Session drift (medians, our time / network time)

Start times (UTC): run 49248661248 cluster-uc-15 Mon 14 Dec 09:10 (10 s gap); run 49543837805 Tue 15 Dec 13:04 /
13:25 / 13:43 (10 s gap); this run Wed 16 Dec 02:40 / 02:55 / 03:08 (no gap). The 14 Dec run is the 180-validator,
15-signature workload from the earlier snapshot (gas within 0.15%).

| N / sigs | scheme | Mon 14 Dec | Tue 15 Dec | Wed 16 Dec | 16 vs 15 Dec | time x Ed25519: 14 / 15 / 16 Dec |
|---|---|---:|---:|---:|---:|---:|
| 180 / 15 | Ed25519 | 41.4 / 39.0 | 21.6 / 19.0 | 20.3 / 18.5 | 0.94 | 1.00 / 1.00 / 1.00 |
| 180 / 15 | ML-DSA-65 + Keccak | 54.7 / 51.5 | 32.2 / 28.0 | 30.4 / 27.0 | 0.95 | 1.32 / 1.49 / 1.50 |
| 180 / 15 | ML-DSA-65 raw | 63.6 / 59.0 | 37.7 / 34.0 | 36.4 / 32.5 | 0.97 | 1.54 / 1.75 / 1.80 |
| 50 / 11 | Ed25519 | - | 21.3 / 19.0 | 21.0 / 18.5 | 0.99 | - / 1.00 / 1.00 |
| 50 / 11 | ML-DSA-65 + Keccak | - | 23.9 / 21.5 | 23.6 / 22.0 | 0.99 | - / 1.12 / 1.13 |
| 50 / 11 | ML-DSA-65 raw | - | 26.6 / 24.0 | 28.3 / 24.5 | 1.06 | - / 1.25 / 1.35 |
| 50 / 38 | Ed25519 | - | 23.6 / 21.5 | 23.4 / 21.0 | 0.99 | - / 1.00 / 1.00 |
| 50 / 38 | ML-DSA-65 + Keccak | - | 34.6 / 31.0 | 34.7 / 31.0 | 1.00 | - / 1.47 / 1.48 |
| 50 / 38 | ML-DSA-65 raw | - | 45.8 / 40.5 | 46.0 / 40.0 | 1.00 | - / 1.94 / 1.97 |

Tue 15 Dec and Wed 16 Dec agree within about 6% in absolute time at a different time of day and with or without
the 10 s gap; the ratios to Ed25519 agree within about 0.1. Mon 14 Dec was about twice as slow in absolute
time, while its ratios (1.32 / 1.54) moved much less than the times did. Compare absolute times only within a
session; the ratios to Ed25519 are the steadier measure.

## Real-Hub baseline, then the reduced-set runs (16 Dec 2026, run [49711595873](https://github.com/lfdt-ibc/ibc-contracts/actions/runs/49711595873))

One job, strictly one request at a time with no gap: first 10 real Cosmos Hub updates H -> H+100 (H = 34,348,099
... 34,350,799, 300 blocks apart) through main's unchanged `operator fixtures update-client`, blocks from
https://cosmos-rpc.polkachu.com, Ed25519 update-client ELF, groth16, private cluster; then uc-n180-15, uc-n50-11,
uc-n50-38 (3 schemes x 10 each). 100 requests, all fulfilled, no lookup errors, no overlap. Files in
[results/49711595873](results/49711595873/).

### real-hub-baseline (Wed 16 Dec 03:56 UTC)

| | real Hub headers (10) | synthetic Ed25519 uc-n180-15, same run (10) |
|---|---:|---:|
| network time: median / min / max | 19.0 / 17 / 21 s | 19.0 / 18 / 22 s |
| wall time: median / min / max | 75.5 / 73.6 / 77.9 s | (time to proof) 21.7 / 19.4 / 25.4 s |
| prover gas | 7,860,721 - 7,893,306 | 7,889,039 |
| cycles | 7,316,180 - 7,354,075 | 7,348,631 |
| signatures verified | 15 on every request | 15 |

Real and synthetic agree: network medians 19.0 s each, gas within -0.36% / +0.05%. Wall time includes the ~50 s that
`fixtures update-client` spends before submitting.

| N | sigs | scheme | median time to proof | gap to Ed25519 | network median | prover gas | gas x Ed25519 |
|---:|---:|---|---:|---:|---:|---:|---:|
| 180 | 15 | Ed25519 | 21.7 s | - | 19.0 s | 7.89M | 1.00 |
| 180 | 15 | ML-DSA-65 + Keccak | 31.0 s | +9.3 s | 27.0 s | 65.72M | 8.33 |
| 180 | 15 | ML-DSA-65 raw | 37.0 s | +15.3 s | 32.5 s | 94.29M | 11.95 |
| 50 | 11 | Ed25519 | 19.9 s | - | 18.0 s | 2.93M | 1.00 |
| 50 | 11 | ML-DSA-65 + Keccak | 24.5 s | +4.6 s | 22.0 s | 30.30M | 10.36 |
| 50 | 11 | ML-DSA-65 raw | 28.3 s | +8.4 s | 24.5 s | 51.25M | 17.52 |
| 50 | 38 | Ed25519 | 24.7 s | - | 22.0 s | 5.46M | 1.00 |
| 50 | 38 | ML-DSA-65 + Keccak | 35.1 s | +10.4 s | 31.0 s | 76.06M | 13.93 |
| 50 | 38 | ML-DSA-65 raw | 45.9 s | +21.2 s | 39.0 s | 148.46M | 27.19 |

### cluster-uc-n180-15: N = 180, 15 signatures

| scheme | ours: median | p95 | min | max | network: median | p95 | min | max | gas (= local) | gas x Ed25519 | time x Ed25519 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Ed25519 | 21.7 | 24.6 | 19.4 | 25.4 | 19.0 | 21.5 | 18 | 22 | 7,889,039 | 1.00 | 1.00 |
| ML-DSA-65 + Keccak | 31.0 | 33.0 | 28.6 | 33.1 | 27.0 | 30.0 | 26 | 30 | 65,721,971 | 8.33 | 1.43 |
| ML-DSA-65 raw | 37.0 | 39.3 | 33.8 | 40.3 | 32.5 | 34.0 | 28 | 34 | 94,286,198 | 11.95 | 1.71 |

### cluster-uc-n50-11: N = 50, 11 signatures

| scheme | ours: median | p95 | min | max | network: median | p95 | min | max | gas (= local) | gas x Ed25519 | time x Ed25519 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Ed25519 | 19.9 | 22.0 | 18.8 | 22.9 | 18.0 | 19.5 | 16 | 20 | 2,925,673 | 1.00 | 1.00 |
| ML-DSA-65 + Keccak | 24.5 | 25.6 | 23.5 | 25.6 | 22.0 | 23.1 | 20 | 24 | 30,296,311 | 10.36 | 1.23 |
| ML-DSA-65 raw | 28.3 | 28.4 | 26.3 | 28.4 | 24.5 | 26.0 | 22 | 26 | 51,252,816 | 17.52 | 1.42 |

### cluster-uc-n50-38: N = 50, 38 signatures

| scheme | ours: median | p95 | min | max | network: median | p95 | min | max | gas (= local) | gas x Ed25519 | time x Ed25519 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Ed25519 | 24.7 | 25.7 | 21.6 | 25.7 | 22.0 | 23.0 | 19 | 23 | 5,460,898 | 1.00 | 1.00 |
| ML-DSA-65 + Keccak | 35.1 | 36.3 | 33.2 | 37.1 | 31.0 | 32.5 | 29 | 33 | 76,055,736 | 13.93 | 1.42 |
| ML-DSA-65 raw | 45.9 | 46.2 | 45.7 | 46.3 | 39.0 | 40.0 | 38 | 40 | 148,463,113 | 27.19 | 1.86 |

### Session drift (medians, our time / network time)

Start times (UTC): Mon 14 Dec 09:10 (run 49248661248, uc-15, 10 s gap); Tue 15 Dec 13:04 / 13:25 / 13:43 (run
49543837805, 10 s gap); Wed 16 Dec 02:40 / 02:55 / 03:08 (run 49700907994, no gap); Wed 16 Dec 04:08 / 04:24 / 04:37
(this run, no gap, after the real-Hub baseline).

| N / sigs | scheme | Mon 14 Dec | Tue 15 Dec | Wed 16 Dec 02:40 | Wed 16 Dec 04:08 | time x Ed25519: 14 / 15 / 16a / 16b |
|---|---|---:|---:|---:|---:|---:|
| 180 / 15 | Ed25519 | 41.4 / 39.0 | 21.6 / 19.0 | 20.3 / 18.5 | 21.7 / 19.0 | 1.00 / 1.00 / 1.00 / 1.00 |
| 180 / 15 | ML-DSA-65 + Keccak | 54.7 / 51.5 | 32.2 / 28.0 | 30.4 / 27.0 | 31.0 / 27.0 | 1.32 / 1.49 / 1.50 / 1.43 |
| 180 / 15 | ML-DSA-65 raw | 63.6 / 59.0 | 37.7 / 34.0 | 36.4 / 32.5 | 37.0 / 32.5 | 1.54 / 1.75 / 1.79 / 1.71 |
| 50 / 11 | Ed25519 | - | 21.3 / 19.0 | 21.0 / 18.5 | 19.9 / 18.0 | - / 1.00 / 1.00 / 1.00 |
| 50 / 11 | ML-DSA-65 + Keccak | - | 23.9 / 21.5 | 23.6 / 22.0 | 24.5 / 22.0 | - / 1.12 / 1.12 / 1.23 |
| 50 / 11 | ML-DSA-65 raw | - | 26.6 / 24.0 | 28.3 / 24.5 | 28.3 / 24.5 | - / 1.25 / 1.35 / 1.42 |
| 50 / 38 | Ed25519 | - | 23.6 / 21.5 | 23.4 / 21.0 | 24.7 / 22.0 | - / 1.00 / 1.00 / 1.00 |
| 50 / 38 | ML-DSA-65 + Keccak | - | 34.6 / 31.0 | 34.7 / 31.0 | 35.1 / 31.0 | - / 1.47 / 1.48 / 1.42 |
| 50 / 38 | ML-DSA-65 raw | - | 45.8 / 40.5 | 46.0 / 40.0 | 45.9 / 39.0 | - / 1.94 / 1.97 / 1.86 |

The three sessions from Tue 15 Dec on agree within about 10% in absolute time, and most ratios to Ed25519 within
about 0.1. The exception is N = 50 / 11 raw (1.25 / 1.35 / 1.42): at ~20 s Ed25519 medians, a 1-2 s shift moves the
ratio a lot. Only Mon 14 Dec was about twice as slow in absolute time.

## Concurrency test (16 Dec 2026, run [49742911192](https://github.com/lfdt-ibc/ibc-contracts/actions/runs/49742911192))

Can requests run in parallel without hurting latency? ML-DSA-65 + Keccak ELF on mldsa65-n180-15, groth16,
private cluster, `operator bench update-client --concurrency <k>`, 4 phases of 4 requests run one after
another (Wed 16 Dec 07:32-07:40 UTC). All 16 fulfilled, no lookup errors. File:
[results/49742911192/concurrency-test.csv](results/49742911192/concurrency-test.csv).

| phase | k | our time: median / min / max | network: median / min / max | phase wall | most at once on cluster |
|---|---:|---:|---:|---:|---:|
| A | 1 | 30.1 / 28.1 / 32.3 s | 27.0 / 25 / 28 s | 120.7 s | 1 |
| B | 2 | 42.4 / 38.3 / 46.3 s | 40.0 / 35 / 43 s | 86.7 s | 2 |
| C | 4 | 67.3 / 50.9 / 74.6 s | 62.0 / 46 / 70 s | 74.6 s | 4 |
| D | 1 | 30.2 / 30.1 / 32.2 s | 27.5 / 27 / 28 s | 122.7 s | 1 |

- Against the average of A and D (30.15 s ours / 27.25 s network): B is 1.41x / 1.47x slower per request,
  C 2.23x / 2.28x. A and D agree, so there was no drift during the test.
- B and C really ran in parallel, by the cluster's own created_at / fulfilled_at: in B, 3 pairs of
  requests overlapped (never more than 2 at once); in C, all 4 were created within 1 s and all 6 pairs
  overlapped.
- Network gas 65,721,971 (cycles 47,372,407) on every request, equal to the local execute.
- Throughput goes up (about 30 s per request at k = 1, 21.7 s at k = 2, 18.7 s at k = 4), but each
  request's latency goes up more: the cluster shares its capacity among our requests.

Verdict: neither k = 2 nor k = 4 is safe for latency benchmarking; keep --concurrency 1 (the default).

## Concurrency test, Ed25519 (16 Dec 2026, run [49750163060](https://github.com/lfdt-ibc/ibc-contracts/actions/runs/49750163060))

The same test as run 49742911192, with the Ed25519 update-client ELF on ed25519-n180-15: groth16, private cluster,
`operator bench update-client --concurrency <k>`, 4 phases of 4 requests (A k=1, B k=2, C k=4, D k=1) run one after
another (Wed 16 Dec 08:22-08:28 UTC). All 16 fulfilled, no lookup errors. File:
[results/49750163060/concurrency-test-ed25519.csv](results/49750163060/concurrency-test-ed25519.csv).

| phase | k | our time: median / min / max | network: median / min / max | phase wall | most at once on cluster |
|---|---:|---:|---:|---:|---:|
| A | 1 | 22.2 / 20.0 / 22.4 s | 18.5 / 18 / 19 s | 87.0 s | 1 |
| B | 2 | 23.4 / 20.0 / 27.8 s | 21.5 / 18 / 23 s | 52.1 s | 2 |
| C | 4 | 34.8 / 28.0 / 38.7 s | 31.0 / 24 / 34 s | 38.7 s | 4 |
| D | 1 | 22.1 / 20.1 / 22.5 s | 19.0 / 18 / 20 s | 87.0 s | 1 |

- Against the average of A and D (22.15 s ours / 18.75 s network): B is 1.06x / 1.15x slower per request,
  C 1.57x / 1.65x. A and D agree.
- In B, 3 pairs overlapped on the cluster's created_at / fulfilled_at (never more than 2 at once); in C, all 4
  were created within 2 s and all 6 pairs overlapped. A and D never overlapped, and no phase overlapped another.
- Network gas 7,889,039 (cycles 7,348,631) on every request, equal to the local execute.

### Side by side with ML-DSA-65 + Keccak (run 49742911192)

| | Ed25519 | ML-DSA-65 + Keccak |
|---|---:|---:|
| gas per request | 7,889,039 | 65,721,971 |
| slowdown at k = 2, ours / network | 1.06x / 1.15x | 1.41x / 1.47x |
| slowdown at k = 4, ours / network | 1.57x / 1.65x | 2.23x / 2.28x |
| gas throughput A (k = 1) | 0.363 Mgas/s | 2.18 Mgas/s |
| gas throughput B (k = 2) | 0.606 Mgas/s | 3.03 Mgas/s |
| gas throughput C (k = 4) | 0.815 Mgas/s | 3.52 Mgas/s |
| gas throughput D (k = 1) | 0.363 Mgas/s | 2.14 Mgas/s |

Gas throughput = total network gas of the phase's 4 requests / phase wall time (first submit to last proof).

Ed25519 slows down less under concurrency than ML-DSA-65, but it still slows down: by about 6-15% at k = 2 and
about 60% at k = 4. Concurrency would change the measured ratios to Ed25519, so keep --concurrency 1 for
latency benchmarks.

## 50 requests per scheme, real-Hub baseline x50 first (16 Dec 2026, run [49756412216](https://github.com/lfdt-ibc/ibc-contracts/actions/runs/49756412216))

Two sequential jobs, strictly one request at a time with no gap, groth16, private cluster, round-robin Ed25519 ->
ML-DSA-65 + Keccak -> ML-DSA-65 raw. Job bench: 50 real Cosmos Hub updates H -> H+100 (H = 34,339,357 ... 34,354,057,
300 blocks apart, blocks from https://cosmos-rpc.polkachu.com) through main's unchanged `operator fixtures update-client`
with the Ed25519 update-client ELF (Wed 16 Dec 09:01-10:01 UTC), then uc-n180-15 x50 per scheme. Job bench-2, started
after bench had finished: uc-n50-11 then uc-n50-38, x50 per scheme. 500 requests, all fulfilled, no lookup errors; on
the cluster's created_at / fulfilled_at no two requests overlapped, including across runs and jobs. Files in
[results/49756412216](results/49756412216/).

Our time is quantized in ~2 s steps: the SP1 SDK polls for the proof every 2 s. Network time is in whole seconds. The
bootstrap intervals below (10,000 resamples of each scheme's 50 requests, 95%, ratio of medians) are therefore narrow
and lumpy; read them as "the median ratio is stable", not as precision to the last digit.

### Real-Hub baseline x50 vs synthetic Ed25519 uc-n180-15 x50

| | real Hub headers (50) | synthetic ed25519-n180-15 (50) |
|---|---:|---:|
| network: median / p95 / p99 / min / max | 19.0 / 21.0 / 22.5 / 16.0 / 23.0 s | 19.0 / 22.0 / 29.1 / 15.0 / 36.0 s |
| wall (real) / our time to proof (synthetic): median / p95 / p99 / min / max | 72.1 / 74.2 / 76.4 / 67.9 / 76.4 s | 21.8 / 23.9 / 32.3 / 17.7 / 38.3 s |
| prover gas | 7,854,108 - 7,897,816 | 7,889,039 |
| cycles | 7,305,332 - 7,357,323 | 7,348,631 |
| signatures verified | 15 on every request | 15 |

Difference of network medians, real - synthetic: +0.0 s (bootstrap 95% CI [+0.0, +1.0] s). Real gas is -0.44% to
+0.11% of the synthetic fixture's. The real requests' wall time includes ~50 s that `fixtures update-client` spends
before submitting, so it is not comparable with our time to proof.

### uc-n180-15-x50: N = 180, 15 signatures (10:01-11:21 UTC, job bench)

| scheme | ours: median | p95 | p99 | min | max | network: median | p95 | p99 | min | max | gas (= local) | gas x Ed25519 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Ed25519 | 21.8 | 23.9 | 32.3 | 17.7 | 38.3 | 19.0 | 22.0 | 29.1 | 15.0 | 36.0 | 7,889,039 | 1.00 |
| ML-DSA-65 + Keccak | 31.6 | 36.8 | 82.9 | 29.4 | 126.2 | 27.0 | 33.0 | 78.4 | 26.0 | 121.0 | 65,721,971 | 8.33 |
| ML-DSA-65 raw | 38.8 | 41.0 | 63.9 | 34.6 | 78.1 | 34.0 | 36.0 | 58.8 | 28.0 | 74.0 | 94,286,198 | 11.95 |

| ratio to Ed25519 (median) | ours [95% CI] | network [95% CI] | gap, ours |
|---|---:|---:|---:|
| ML-DSA-65 + Keccak | 1.45 [1.44, 1.45] | 1.42 [1.42, 1.47] | +9.8 s |
| ML-DSA-65 raw | 1.77 [1.77, 1.79] | 1.79 [1.74, 1.79] | +16.9 s |

### uc-n50-11-x50: N = 50, 11 signatures (11:40-12:37 UTC, job bench-2)

| scheme | ours: median | p95 | p99 | min | max | network: median | p95 | p99 | min | max | gas (= local) | gas x Ed25519 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Ed25519 | 18.9 | 20.9 | 21.0 | 16.9 | 21.0 | 17.0 | 18.0 | 18.5 | 15.0 | 19.0 | 2,925,673 | 1.00 |
| ML-DSA-65 + Keccak | 21.7 | 24.7 | 26.2 | 19.6 | 26.6 | 19.0 | 21.5 | 22.0 | 17.0 | 22.0 | 30,296,311 | 10.36 |
| ML-DSA-65 raw | 26.6 | 30.6 | 30.7 | 24.5 | 30.7 | 23.0 | 27.0 | 27.5 | 20.0 | 28.0 | 51,252,816 | 17.52 |

| ratio to Ed25519 (median) | ours [95% CI] | network [95% CI] | gap, ours |
|---|---:|---:|---:|
| ML-DSA-65 + Keccak | 1.15 [1.15, 1.20] | 1.12 [1.12, 1.18] | +2.8 s |
| ML-DSA-65 raw | 1.41 [1.36, 1.41] | 1.35 [1.29, 1.38] | +7.7 s |

### uc-n50-38-x50: N = 50, 38 signatures (12:38-14:02 UTC, job bench-2)

| scheme | ours: median | p95 | p99 | min | max | network: median | p95 | p99 | min | max | gas (= local) | gas x Ed25519 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Ed25519 | 21.4 | 23.5 | 24.5 | 21.3 | 25.4 | 19.0 | 21.0 | 22.0 | 18.0 | 22.0 | 5,460,898 | 1.00 |
| ML-DSA-65 + Keccak | 33.1 | 35.2 | 35.2 | 29.1 | 35.2 | 29.0 | 30.5 | 31.0 | 25.0 | 31.0 | 76,055,736 | 13.93 |
| ML-DSA-65 raw | 46.3 | 46.5 | 46.5 | 42.3 | 46.5 | 38.0 | 39.0 | 39.5 | 35.0 | 40.0 | 148,463,113 | 27.19 |

| ratio to Ed25519 (median) | ours [95% CI] | network [95% CI] | gap, ours |
|---|---:|---:|---:|
| ML-DSA-65 + Keccak | 1.55 [1.55, 1.55] | 1.53 [1.45, 1.53] | +11.8 s |
| ML-DSA-65 raw | 2.17 [2.08, 2.17] | 2.00 [1.90, 2.05] | +24.9 s |

### Summary (medians, 50 requests per scheme)

| N | sigs | scheme | time to proof | gap to Ed25519 | time x Ed25519 | network | prover gas | gas x Ed25519 |
|---:|---:|---|---:|---:|---:|---:|---:|---:|
| 180 | 15 | Ed25519 | 21.8 s | - | 1.00 | 19.0 s | 7.89M | 1.00 |
| 180 | 15 | ML-DSA-65 + Keccak | 31.6 s | +9.8 s | 1.45 | 27.0 s | 65.72M | 8.33 |
| 180 | 15 | ML-DSA-65 raw | 38.8 s | +16.9 s | 1.77 | 34.0 s | 94.29M | 11.95 |
| 50 | 11 | Ed25519 | 18.9 s | - | 1.00 | 17.0 s | 2.93M | 1.00 |
| 50 | 11 | ML-DSA-65 + Keccak | 21.7 s | +2.8 s | 1.15 | 19.0 s | 30.30M | 10.36 |
| 50 | 11 | ML-DSA-65 raw | 26.6 s | +7.7 s | 1.41 | 23.0 s | 51.25M | 17.52 |
| 50 | 38 | Ed25519 | 21.4 s | - | 1.00 | 19.0 s | 5.46M | 1.00 |
| 50 | 38 | ML-DSA-65 + Keccak | 33.1 s | +11.8 s | 1.55 | 29.0 s | 76.06M | 13.93 |
| 50 | 38 | ML-DSA-65 raw | 46.3 s | +24.9 s | 2.17 | 38.0 s | 148.46M | 27.19 |

### Compared with the 10-request runs (medians, ours / network; time x Ed25519)

10-request runs: Tue 15 Dec 13:04 (49543837805, 10 s gap), Wed 16 Dec 02:40 (49700907994, no gap), Wed 16 Dec 04:08
(49711595873, no gap). This run: Wed 16 Dec 10:01 / 11:40 / 12:38, no gap.

| N / sigs | scheme | Tue 15 | Wed 16 02:40 | Wed 16 04:08 | x50, Wed 16 | time x Ed25519: 15 / 16a / 16b / x50 |
|---|---|---:|---:|---:|---:|---:|
| 180 / 15 | Ed25519 | 21.6 / 19.0 | 20.3 / 18.5 | 21.7 / 19.0 | 21.8 / 19.0 | 1.00 / 1.00 / 1.00 / 1.00 |
| 180 / 15 | ML-DSA-65 + Keccak | 32.2 / 28.0 | 30.4 / 27.0 | 31.0 / 27.0 | 31.6 / 27.0 | 1.49 / 1.50 / 1.43 / 1.45 |
| 180 / 15 | ML-DSA-65 raw | 37.7 / 34.0 | 36.4 / 32.5 | 37.0 / 32.5 | 38.8 / 34.0 | 1.75 / 1.79 / 1.71 / 1.77 |
| 50 / 11 | Ed25519 | 21.3 / 19.0 | 21.0 / 18.5 | 19.9 / 18.0 | 18.9 / 17.0 | 1.00 / 1.00 / 1.00 / 1.00 |
| 50 / 11 | ML-DSA-65 + Keccak | 23.9 / 21.5 | 23.6 / 22.0 | 24.5 / 22.0 | 21.7 / 19.0 | 1.12 / 1.12 / 1.23 / 1.15 |
| 50 / 11 | ML-DSA-65 raw | 26.6 / 24.0 | 28.3 / 24.5 | 28.3 / 24.5 | 26.6 / 23.0 | 1.25 / 1.35 / 1.42 / 1.41 |
| 50 / 38 | Ed25519 | 23.6 / 21.5 | 23.4 / 21.0 | 24.7 / 22.0 | 21.4 / 19.0 | 1.00 / 1.00 / 1.00 / 1.00 |
| 50 / 38 | ML-DSA-65 + Keccak | 34.6 / 31.0 | 34.7 / 31.0 | 35.1 / 31.0 | 33.1 / 29.0 | 1.47 / 1.48 / 1.42 / 1.55 |
| 50 / 38 | ML-DSA-65 raw | 45.8 / 40.5 | 46.0 / 40.0 | 45.9 / 39.0 | 46.3 / 38.0 | 1.94 / 1.97 / 1.86 / 2.17 |

### Trend over the run (median of each block of 10 requests per scheme, in time order)

| run | scheme | our time, blocks 1-5 | network, blocks 1-5 |
|---|---|---|---|
| real-hub-baseline-x50 (09:01-10:01) | Ed25519, real | - | 19.5 / 19.5 / 19.0 / 19.0 / 19.0 |
| uc-n180-15-x50 | Ed25519 | 21.8 / 21.8 / 21.8 / 21.9 / 21.9 | 18.0 / 18.5 / 19.0 / 20.0 / 19.0 |
| uc-n180-15-x50 | ML-DSA-65 + Keccak | 31.5 / 31.6 / 31.6 / 32.8 / 31.7 | 27.0 / 27.5 / 27.0 / 28.0 / 27.5 |
| uc-n180-15-x50 | ML-DSA-65 raw | 38.7 / 38.9 / 38.8 / 38.8 / 38.9 | 34.0 / 34.0 / 33.5 / 34.0 / 34.0 |
| uc-n50-11-x50 | Ed25519 | 18.9 / 18.9 / 18.9 / 18.9 / 18.9 | 18.0 / 17.0 / 17.0 / 17.0 / 16.0 |
| uc-n50-11-x50 | ML-DSA-65 + Keccak | 23.6 / 21.7 / 21.7 / 21.7 / 21.6 | 20.0 / 19.0 / 20.0 / 19.0 / 19.0 |
| uc-n50-11-x50 | ML-DSA-65 raw | 26.6 / 24.6 / 26.6 / 26.6 / 26.6 | 23.0 / 22.0 / 22.5 / 22.5 / 23.0 |
| uc-n50-38-x50 | Ed25519 | 21.4 / 21.4 / 21.4 / 21.4 / 21.3 | 19.0 / 19.0 / 19.0 / 19.0 / 20.0 |
| uc-n50-38-x50 | ML-DSA-65 + Keccak | 33.1 / 33.1 / 33.2 / 33.2 / 32.1 | 29.0 / 29.0 / 29.0 / 29.0 / 28.5 |
| uc-n50-38-x50 | ML-DSA-65 raw | 46.3 / 45.4 / 45.4 / 45.4 / 45.3 | 38.5 / 38.0 / 38.5 / 38.0 / 38.5 |

No trend over the ~5 h: within every run the block medians stay within one ~2 s polling step of each other (in
uc-n50-11 the first Keccak block is one step higher and the second raw block one step lower). The only disturbance was a burst of four slow
requests in uc-n180-15 between 10:59 and 11:03 UTC (raw #37 49.1 s, raw #38 78.1 s, Ed25519 #39 38.3 s, Keccak #39
126.2 s, with matching network times), which sets that run's p99 and max but not its medians.

## 50 requests per scheme incl. uc-n180-63, real-Hub baseline x50 first (17 Dec 2026, run [50003762358](https://github.com/lfdt-ibc/ibc-contracts/actions/runs/50003762358))

Three strictly sequential jobs, one request at a time with no gap, groth16, private cluster, round-robin Ed25519 ->
ML-DSA-65 + Keccak -> ML-DSA-65 raw. Job bench: 50 real Cosmos Hub updates H -> H+100 (H = 34,354,088 ... 34,368,788, 300 blocks
apart, blocks from https://cosmos-rpc.polkachu.com) through main's unchanged `operator fixtures update-client` with the
Ed25519 update-client ELF (Thu 17 Dec 08:02-08:58 UTC), then uc-n180-15 x50 per scheme; job bench-2: uc-n180-63 x50;
job bench-3: uc-n50-11 then uc-n50-38 x50. Each job started after the previous one had finished. 650 requests, all
fulfilled, no lookup errors; on the cluster's created_at / fulfilled_at no two requests overlapped, including across
runs and jobs. Files in [results/50003762358](results/50003762358/). Our time moves in ~2 s polling steps (see run 49756412216), so the
bootstrap intervals (10,000 resamples, 95%, ratio of medians) are narrow and lopsided.

### Real-Hub baseline x50 vs synthetic Ed25519 uc-n180-15 x50

| | real Hub headers (50) | synthetic ed25519-n180-15 (50) |
|---|---:|---:|
| network: median / p95 / p99 / min / max | 16.0 / 18.0 / 18.5 / 14.0 / 19.0 s | 16.0 / 18.0 / 19.5 / 14.0 / 20.0 s |
| wall (real) / our time to proof (synthetic): median / p95 / p99 / min / max | 66.8 / 69.2 / 70.9 / 66.3 / 71.0 s | 19.5 / 19.8 / 22.7 / 17.5 / 23.7 s |
| prover gas | 7,854,153 - 7,892,291 | 7,889,039 |
| cycles | 7,305,324 - 7,353,584 | 7,348,631 |
| signatures verified | 15 on every request | 15 |

Difference of network medians, real - synthetic: +0.0 s (bootstrap 95% CI [-1.0, +0.0] s). Real gas is -0.44% to +0.04%
of the synthetic fixture's. The real wall time includes ~50 s of local work before submitting.

### uc-n180-15-x50: N = 180, 15 signatures (08:58-10:07 UTC, job bench)

| scheme | ours: median | p95 | p99 | min | max | network: median | p95 | p99 | min | max | gas (= local) | gas x Ed25519 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Ed25519 | 19.5 | 19.8 | 22.7 | 17.5 | 23.7 | 16.0 | 18.0 | 19.5 | 14.0 | 20.0 | 7,889,039 | 1.00 |
| ML-DSA-65 + Keccak | 29.2 | 31.4 | 31.5 | 27.0 | 31.5 | 25.0 | 27.0 | 27.5 | 23.0 | 28.0 | 65,721,971 | 8.33 |
| ML-DSA-65 raw | 34.2 | 34.4 | 34.5 | 32.1 | 34.5 | 29.0 | 30.0 | 30.0 | 26.0 | 30.0 | 94,286,198 | 11.95 |

| ratio to Ed25519 (median) | ours [95% CI] | network [95% CI] | gap, ours |
|---|---:|---:|---:|
| ML-DSA-65 + Keccak | 1.50 [1.49, 1.67] | 1.56 [1.47, 1.62] | +9.7 s |
| ML-DSA-65 raw | 1.75 [1.75, 1.95] | 1.81 [1.71, 1.81] | +14.7 s |

### uc-n180-63-x50: N = 180, 63 signatures (10:22-12:09 UTC, job bench-2)

| scheme | ours: median | p95 | p99 | min | max | network: median | p95 | p99 | min | max | gas (= local) | gas x Ed25519 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Ed25519 | 21.8 | 23.9 | 23.9 | 19.7 | 23.9 | 19.5 | 21.0 | 21.0 | 17.0 | 21.0 | 12,375,784 | 1.00 |
| ML-DSA-65 + Keccak | 42.7 | 44.7 | 44.7 | 40.6 | 44.8 | 38.0 | 39.0 | 39.5 | 35.0 | 40.0 | 147,554,555 | 11.92 |
| ML-DSA-65 raw | 62.9 | 65.1 | 66.1 | 60.9 | 67.1 | 53.0 | 55.0 | 56.0 | 51.0 | 57.0 | 267,586,968 | 21.62 |

| ratio to Ed25519 (median) | ours [95% CI] | network [95% CI] | gap, ours |
|---|---:|---:|---:|
| ML-DSA-65 + Keccak | 1.96 [1.95, 1.96] | 1.95 [1.90, 2.00] | +20.9 s |
| ML-DSA-65 raw | 2.88 [2.80, 2.89] | 2.72 [2.60, 2.79] | +41.1 s |

### uc-n50-11-x50: N = 50, 11 signatures (12:24-13:19 UTC, job bench-3)

| scheme | ours: median | p95 | p99 | min | max | network: median | p95 | p99 | min | max | gas (= local) | gas x Ed25519 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Ed25519 | 18.8 | 18.9 | 20.8 | 16.7 | 20.8 | 17.0 | 18.0 | 18.0 | 14.0 | 18.0 | 2,925,673 | 1.00 |
| ML-DSA-65 + Keccak | 21.4 | 23.5 | 23.5 | 19.4 | 23.5 | 19.0 | 21.0 | 21.0 | 17.0 | 21.0 | 30,296,311 | 10.36 |
| ML-DSA-65 raw | 25.2 | 27.3 | 28.2 | 24.1 | 28.2 | 22.0 | 23.5 | 24.5 | 20.0 | 25.0 | 51,252,816 | 17.52 |

| ratio to Ed25519 (median) | ours [95% CI] | network [95% CI] | gap, ours |
|---|---:|---:|---:|
| ML-DSA-65 + Keccak | 1.14 [1.14, 1.14] | 1.12 [1.12, 1.25] | +2.7 s |
| ML-DSA-65 raw | 1.34 [1.29, 1.39] | 1.29 [1.29, 1.38] | +6.4 s |

### uc-n50-38-x50: N = 50, 38 signatures (13:19-14:38 UTC, job bench-3)

| scheme | ours: median | p95 | p99 | min | max | network: median | p95 | p99 | min | max | gas (= local) | gas x Ed25519 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Ed25519 | 21.2 | 23.2 | 23.3 | 17.2 | 23.3 | 19.0 | 20.0 | 21.0 | 15.0 | 21.0 | 5,460,898 | 1.00 |
| ML-DSA-65 + Keccak | 28.8 | 33.8 | 35.7 | 26.6 | 36.7 | 25.0 | 30.0 | 32.0 | 23.0 | 33.0 | 76,055,736 | 13.93 |
| ML-DSA-65 raw | 43.3 | 45.4 | 72.1 | 39.2 | 95.9 | 37.0 | 39.5 | 64.5 | 33.0 | 88.0 | 148,463,113 | 27.19 |

| ratio to Ed25519 (median) | ours [95% CI] | network [95% CI] | gap, ours |
|---|---:|---:|---:|
| ML-DSA-65 + Keccak | 1.36 [1.35, 1.45] | 1.32 [1.32, 1.42] | +7.5 s |
| ML-DSA-65 raw | 2.04 [2.04, 2.04] | 1.95 [1.89, 1.95] | +22.1 s |

### Summary (medians, 50 requests per scheme)

| N | sigs | scheme | time to proof | gap to Ed25519 | time x Ed25519 | network | prover gas | gas x Ed25519 |
|---:|---:|---|---:|---:|---:|---:|---:|---:|
| 180 | 15 | Ed25519 | 19.5 s | - | 1.00 | 16.0 s | 7.89M | 1.00 |
| 180 | 15 | ML-DSA-65 + Keccak | 29.2 s | +9.7 s | 1.50 | 25.0 s | 65.72M | 8.33 |
| 180 | 15 | ML-DSA-65 raw | 34.2 s | +14.7 s | 1.75 | 29.0 s | 94.29M | 11.95 |
| 180 | 63 | Ed25519 | 21.8 s | - | 1.00 | 19.5 s | 12.38M | 1.00 |
| 180 | 63 | ML-DSA-65 + Keccak | 42.7 s | +20.9 s | 1.96 | 38.0 s | 147.55M | 11.92 |
| 180 | 63 | ML-DSA-65 raw | 62.9 s | +41.1 s | 2.88 | 53.0 s | 267.59M | 21.62 |
| 50 | 11 | Ed25519 | 18.8 s | - | 1.00 | 17.0 s | 2.93M | 1.00 |
| 50 | 11 | ML-DSA-65 + Keccak | 21.4 s | +2.7 s | 1.14 | 19.0 s | 30.30M | 10.36 |
| 50 | 11 | ML-DSA-65 raw | 25.2 s | +6.4 s | 1.34 | 22.0 s | 51.25M | 17.52 |
| 50 | 38 | Ed25519 | 21.2 s | - | 1.00 | 19.0 s | 5.46M | 1.00 |
| 50 | 38 | ML-DSA-65 + Keccak | 28.8 s | +7.5 s | 1.36 | 25.0 s | 76.06M | 13.93 |
| 50 | 38 | ML-DSA-65 raw | 43.3 s | +22.1 s | 2.04 | 37.0 s | 148.46M | 27.19 |

### Compared with run 49756412216 (Wed 16 Dec, 50 per scheme; medians ours / network)

| N / sigs | scheme | Wed 16 | Thu 17 | change, ours | time x Ed25519: Wed 16 -> Thu 17 |
|---|---|---:|---:|---:|---:|
| 180 / 15 | Ed25519 | 21.8 / 19.0 | 19.5 / 16.0 | -2.3 s | 1.00 -> 1.00 |
| 180 / 15 | ML-DSA-65 + Keccak | 31.6 / 27.0 | 29.2 / 25.0 | -2.4 s | 1.45 -> 1.50 |
| 180 / 15 | ML-DSA-65 raw | 38.8 / 34.0 | 34.2 / 29.0 | -4.5 s | 1.77 -> 1.75 |
| 50 / 11 | Ed25519 | 18.9 / 17.0 | 18.8 / 17.0 | -0.1 s | 1.00 -> 1.00 |
| 50 / 11 | ML-DSA-65 + Keccak | 21.7 / 19.0 | 21.4 / 19.0 | -0.2 s | 1.15 -> 1.14 |
| 50 / 11 | ML-DSA-65 raw | 26.6 / 23.0 | 25.2 / 22.0 | -1.4 s | 1.41 -> 1.34 |
| 50 / 38 | Ed25519 | 21.4 / 19.0 | 21.2 / 19.0 | -0.1 s | 1.00 -> 1.00 |
| 50 / 38 | ML-DSA-65 + Keccak | 33.1 / 29.0 | 28.8 / 25.0 | -4.4 s | 1.55 -> 1.36 |
| 50 / 38 | ML-DSA-65 raw | 46.3 / 38.0 | 43.3 / 37.0 | -3.0 s | 2.17 -> 2.04 |

### uc-n180-63 compared with Mon 14 Dec (uc-63, 10 requests per scheme, run 49248661248; our time medians)

| scheme | Mon 14 Dec | Thu 17 Dec | time x Ed25519: Mon 14 -> Thu 17 |
|---|---:|---:|---:|
| Ed25519 | 39.9 s | 21.8 s | 1.00 -> 1.00 |
| ML-DSA-65 + Keccak | 79.7 s | 42.7 s | 2.00 -> 1.96 |
| ML-DSA-65 raw | 118.3 s | 62.9 s | 2.96 -> 2.88 |

Mon 14 Dec was the ~2x slower session; the absolute times halved, while the ratios stayed about the same. The
fixtures are not identical: Mon 14 Dec's uc-63 is from the 34,285,856 snapshot, uc-n180-63 from 34,323,399 (prover gas
12,390,956 / 147,540,341 / 267,584,646 vs 12,375,784 / 147,554,555 / 267,586,968, within 0.13%).

### Trend over the run (median of each block of 10 requests per scheme, in time order)

| run | scheme | our time, blocks 1-5 | network, blocks 1-5 |
|---|---|---|---|
| real-hub-baseline-x50 (08:02-08:58) | Ed25519, real | - | 16.0 / 15.5 / 15.5 / 16.0 / 16.5 |
| uc-n180-15-x50 | Ed25519 | 19.6 / 17.6 / 19.5 / 19.6 / 19.6 | 16.0 / 16.0 / 17.0 / 16.5 / 16.0 |
| uc-n180-15-x50 | ML-DSA-65 + Keccak | 28.3 / 29.2 / 29.2 / 29.2 / 30.2 | 24.0 / 25.0 / 25.0 / 25.5 / 26.0 |
| uc-n180-15-x50 | ML-DSA-65 raw | 34.3 / 34.2 / 33.3 / 34.2 / 34.3 | 29.0 / 28.5 / 28.0 / 29.0 / 29.0 |
| uc-n180-63-x50 | Ed25519 | 21.9 / 21.8 / 21.8 / 21.8 / 21.9 | 20.0 / 19.5 / 19.0 / 19.0 / 20.0 |
| uc-n180-63-x50 | ML-DSA-65 + Keccak | 42.7 / 42.7 / 42.7 / 42.6 / 42.7 | 38.0 / 38.0 / 38.0 / 38.0 / 38.0 |
| uc-n180-63-x50 | ML-DSA-65 raw | 62.9 / 61.1 / 62.1 / 63.0 / 62.1 | 52.5 / 52.0 / 53.0 / 53.0 / 53.0 |
| uc-n50-11-x50 | Ed25519 | 18.8 / 18.8 / 18.8 / 18.8 / 18.8 | 16.0 / 16.5 / 17.0 / 16.0 / 17.0 |
| uc-n50-11-x50 | ML-DSA-65 + Keccak | 21.5 / 21.4 / 22.5 / 21.4 / 21.4 | 19.0 / 19.0 / 20.0 / 19.0 / 20.0 |
| uc-n50-11-x50 | ML-DSA-65 raw | 24.2 / 26.2 / 26.2 / 25.2 / 25.2 | 21.5 / 22.0 / 22.0 / 22.0 / 22.0 |
| uc-n50-38-x50 | Ed25519 | 21.2 / 21.2 / 21.2 / 21.3 / 21.2 | 19.0 / 19.0 / 18.5 / 19.0 / 19.5 |
| uc-n50-38-x50 | ML-DSA-65 + Keccak | 28.7 / 28.7 / 30.7 / 28.7 / 30.7 | 24.5 / 25.0 / 27.0 / 25.0 / 26.5 |
| uc-n50-38-x50 | ML-DSA-65 raw | 41.4 / 43.3 / 43.3 / 43.3 / 43.3 | 35.0 / 36.5 / 37.0 / 37.0 / 37.5 |

No trend over the ~6.6 h: block medians stay within about one ~2 s polling step, except a one-step creep in
uc-n180-15 Keccak (28.3 -> 30.2 s). The only outliers were the last two requests of the run, uc-n50-38 Keccak #49
(36.7 s) and raw #49 (95.9 s, network 88 s) at 14:35-14:38 UTC, which set that run's p99 and max but not its medians.
