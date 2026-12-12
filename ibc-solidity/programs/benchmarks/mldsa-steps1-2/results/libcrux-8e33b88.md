## Earlier results: libcrux fork, commit 8e33b88

**Not comparable with the table above.** These were measured on this branch at commit `8e33b88`, with our own tendermint-rs fork that verified ML-DSA-65 with libcrux-ml-dsa 0.0.13 (Keccak build: a libcrux-sha3 patch). The uc-and-membership figures of that time are in the git history at `8e33b88`.

### Execute-only, update-client (libcrux fork, commit 8e33b88)

cycles / prover gas; partial-overlap rows were within 0.1% of these.

| sigs | Ed25519 | ML-DSA-65 + Keccak | x | ML-DSA-65 raw | x |
|---:|---:|---:|---:|---:|---:|
| 15 | 7.3M / 7.9M | 34.5M / 55.5M | 7.1 | 51.8M / 68.8M | 8.8 |
| 60 | 10.8M / 12.1M | 69.8M / 102.6M | 8.5 | 138.9M / 155.7M | 12.9 |
| 174 | 19.7M / 22.8M | 159.4M / 220.8M | 9.7 | 359.8M / 374.7M | 16.4 |

### cluster-uc-15 on the private cluster (libcrux fork, commit 8e33b88)

Run https://github.com/lfdt-ibc/ibc-contracts/actions/runs/48901324101: 10 groth16 requests per scheme, one at a time, all fulfilled, no lookup errors, no overlap. Seconds; "ours" = submit to proof on the client, "network" = fulfilled_at - created_at.

| scheme | ours median | p95 | min | max | network median | p95 | min | max | network gas (= local) |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Ed25519 | 36.9 | 46.8 | 36.3 | 48.6 | 34.0 | 44.6 | 33 | 46 | 7,858,188 |
| ML-DSA-65 + Keccak | 54.1 | 63.7 | 47.8 | 66.5 | 50.5 | 59.8 | 44 | 63 | 55,491,238 |
| ML-DSA-65 raw | 56.5 | 63.7 | 52.4 | 68.9 | 52.0 | 59.6 | 49 | 65 | 68,751,237 |

### cluster-uc-63 on the private cluster (libcrux fork, commit 8e33b88)

Run https://github.com/lfdt-ibc/ibc-contracts/actions/runs/48909075312: 10 groth16 requests per scheme, one at a time, all fulfilled, no lookup errors, no overlap. Seconds; "ours" = submit to proof on the client, "network" = fulfilled_at - created_at.

| scheme | ours median | p95 | min | max | network median | p95 | min | max | network gas (= local) |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Ed25519 | 45.5 | 55.2 | 42.2 | 60.7 | 42.0 | 51.7 | 39 | 58 | 12,369,179 |
| ML-DSA-65 + Keccak | 66.1 | 76.5 | 61.8 | 78.3 | 62.0 | 72.1 | 58 | 73 | 105,719,121 |
| ML-DSA-65 raw | 81.7 | 88.7 | 79.5 | 89.6 | 77.0 | 84.1 | 74 | 85 | 161,441,873 |

