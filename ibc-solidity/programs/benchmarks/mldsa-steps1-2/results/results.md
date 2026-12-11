# mldsa-steps1-2: execute-only results (measured locally, sp1-sdk 6.9.0, no proving)

cycles / prover gas; ratio = prover gas / Ed25519 prover gas of the same row.

## update-client

| sigs | overlap | Ed25519 | ML-DSA-65 + Keccak | x | ML-DSA-65 raw | x | stdin (Ed / ML-DSA) |
|---:|---|---:|---:|---:|---:|---:|---:|
| 15 | same | 7.3M / 7.9M | 34.5M / 55.5M | 7.1 | 51.8M / 68.8M | 8.8 | 43 kB / 1.32 MB |
| 15 | partial | 7.3M / 7.9M | 34.5M / 55.5M | 7.1 | 51.8M / 68.7M | 8.8 | 43 kB / 1.32 MB |
| 60 | same | 10.8M / 12.1M | 69.8M / 102.6M | 8.5 | 138.9M / 155.7M | 12.9 | 43 kB / 1.31 MB |
| 60 | partial | 10.8M / 12.1M | 69.9M / 102.6M | 8.5 | 138.9M / 155.7M | 12.9 | 43 kB / 1.31 MB |
| 174 | same | 19.7M / 22.8M | 159.4M / 220.8M | 9.7 | 359.8M / 374.7M | 16.4 | 43 kB / 1.30 MB |
| 174 | partial | 19.7M / 22.8M | 159.4M / 220.8M | 9.7 | 359.8M / 374.7M | 16.4 | 43 kB / 1.30 MB |

## uc-and-membership, 1 pkt

| sigs | overlap | Ed25519 | ML-DSA-65 + Keccak | x | ML-DSA-65 raw | x | stdin (Ed / ML-DSA) |
|---:|---|---:|---:|---:|---:|---:|---:|
| 15 | same | 7.6M / 8.1M | 34.7M / 55.7M | 6.8 | 52.0M / 69.0M | 8.5 | 45 kB / 1.33 MB |
| 15 | partial | 7.6M / 8.1M | 34.7M / 55.7M | 6.8 | 52.0M / 69.0M | 8.5 | 45 kB / 1.33 MB |
| 60 | same | 11.1M / 12.4M | 70.2M / 102.9M | 8.3 | 139.2M / 156.0M | 12.6 | 44 kB / 1.32 MB |
| 60 | partial | 11.1M / 12.4M | 70.2M / 102.9M | 8.3 | 139.2M / 156.0M | 12.6 | 44 kB / 1.32 MB |
| 174 | same | 20.0M / 23.1M | 159.7M / 221.2M | 9.6 | 360.1M / 375.1M | 16.2 | 44 kB / 1.31 MB |
| 174 | partial | 20.0M / 23.1M | 159.7M / 221.2M | 9.6 | 360.1M / 375.0M | 16.2 | 44 kB / 1.31 MB |

## uc-and-membership, 25 pkt

| sigs | overlap | Ed25519 | ML-DSA-65 + Keccak | x | ML-DSA-65 raw | x | stdin (Ed / ML-DSA) |
|---:|---|---:|---:|---:|---:|---:|---:|
| 15 | same | 14.6M / 15.5M | 41.7M / 63.0M | 4.1 | 59.0M / 76.2M | 4.9 | 81 kB / 1.36 MB |
| 15 | partial | 14.6M / 15.5M | 41.7M / 63.0M | 4.1 | 59.0M / 76.2M | 4.9 | 81 kB / 1.36 MB |
| 60 | same | 18.1M / 19.7M | 77.1M / 110.0M | 5.6 | 146.2M / 163.1M | 8.3 | 81 kB / 1.35 MB |
| 60 | partial | 18.1M / 19.7M | 77.1M / 110.0M | 5.6 | 146.2M / 163.1M | 8.3 | 81 kB / 1.35 MB |
| 174 | same | 27.0M / 30.5M | 166.6M / 228.3M | 7.5 | 367.0M / 382.2M | 12.5 | 80 kB / 1.34 MB |
| 174 | partial | 27.0M / 30.5M | 166.6M / 228.3M | 7.5 | 367.0M / 382.2M | 12.5 | 80 kB / 1.34 MB |

## Syscalls (update-client, same set)

| variant | sigs | syscalls |
|---|---:|---|
| Ed25519 | 15 | ED_ADD 11467, ED_DECOMPRESS 30, SHA_COMPRESS 2030, SHA_EXTEND 2030 |
| Ed25519 | 60 | ED_ADD 45943, ED_DECOMPRESS 120, SHA_COMPRESS 2030, SHA_EXTEND 2030 |
| Ed25519 | 174 | ED_ADD 133071, ED_DECOMPRESS 348, SHA_COMPRESS 2030, SHA_EXTEND 2030 |
| ML-DSA-65 + Keccak precompile | 15 | KECCAK_PERMUTE 2775, SHA_COMPRESS 29090, SHA_EXTEND 29090 |
| ML-DSA-65 + Keccak precompile | 60 | KECCAK_PERMUTE 11100, SHA_COMPRESS 29090, SHA_EXTEND 29090 |
| ML-DSA-65 + Keccak precompile | 174 | KECCAK_PERMUTE 32190, SHA_COMPRESS 29090, SHA_EXTEND 29090 |
| ML-DSA-65 raw | 15 | SHA_COMPRESS 29090, SHA_EXTEND 29090 |
| ML-DSA-65 raw | 60 | SHA_COMPRESS 29090, SHA_EXTEND 29090 |
| ML-DSA-65 raw | 174 | SHA_COMPRESS 29090, SHA_EXTEND 29090 |

