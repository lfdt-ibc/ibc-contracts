# mldsa-step0 results (measured, execute-only, sp1-sdk 6.9.0)

Notes:
- 174 CometBFT (circl) ML-DSA-65 signatures verify natively with ml-dsa 0.1.3 and libcrux-ml-dsa 0.0.13 (empty context); tampered messages are rejected by both
- 174 CometBFT Ed25519 signatures verify natively with ed25519-consensus
- vote sign-bytes length 112..113 bytes
- valset-ml_dsa_65: 180 leaves, 353160 leaf bytes, root matches CometBFT
- valset-ed25519: 180 leaves, 7200 leaf bytes, root matches CometBFT

## Per signature (least-squares slope over N = 1, 15, 60, 174)

| Variant | cycles / sig | x Ed25519 | prover gas / sig | x Ed25519 | N=1 run: cycles / gas | syscalls per sig |
|---|---:|---:|---:|---:|---:|---|
| Ed25519 (tendermint-rs / ed25519-consensus, sp1-patches) | 64,048 | 1.0 | 83,691 | 1.0 | 66,423 / 94,315 | ED_ADD 762.293, ED_DECOMPRESS 2 |
| ML-DSA-65 libcrux, KECCAK_PERMUTE precompile | 755,421 | 11.8 | 1,021,921 | 12.2 | 757,741 / 1,109,190 | KECCAK_PERMUTE 185 |
| ML-DSA-65 libcrux, no precompiles | 1,931,724 | 30.2 | 1,922,618 | 23.0 | 1,937,685 / 2,016,912 | none |
| ML-DSA-65 RustCrypto ml-dsa, KECCAK_PERMUTE precompile | 1,509,323 | 23.6 | 1,609,357 | 19.2 | 1,511,789 / 1,739,987 | KECCAK_PERMUTE 175 |
| ML-DSA-65 RustCrypto ml-dsa, no precompiles | 4,182,815 | 65.3 | 3,599,021 | 43.0 | 4,188,810 / 3,732,476 | none |

## N signatures in one execution (total cycles / prover gas)

| Variant | N=0 | N=1 | N=15 | N=60 | N=174 |
|---|---:|---:|---:|---:|---:|
| Ed25519 (tendermint-rs / ed25519-consensus, sp1-patches) | 1,884 / 4,295 | 66,423 / 94,315 | 963,186 / 1,265,897 | 3,845,042 / 5,030,934 | 11,146,687 / 14,572,730 |
| ML-DSA-65 libcrux, KECCAK_PERMUTE precompile | 1,879 / 4,250 | 757,741 / 1,109,190 | 11,335,132 / 15,417,478 | 45,327,995 / 61,402,834 | 131,446,221 / 177,902,087 |
| ML-DSA-65 libcrux, no precompiles | 5,422 / 7,707 | 1,937,685 / 2,016,912 | 28,983,428 / 28,935,033 | 115,909,846 / 115,451,719 | 336,126,594 / 334,630,437 |
| ML-DSA-65 RustCrypto ml-dsa, KECCAK_PERMUTE precompile | 1,890 / 4,288 | 1,511,789 / 1,739,987 | 22,642,448 / 24,271,015 | 90,562,023 / 96,692,201 | 262,624,659 / 280,158,777 |
| ML-DSA-65 RustCrypto ml-dsa, no precompiles | 5,422 / 7,707 | 4,188,810 / 3,732,476 | 62,748,357 / 54,106,855 | 250,975,072 / 216,024,518 | 727,815,796 / 626,356,936 |

## Cycle breakdown per ML-DSA-65 signature (instrumented builds, cycle-tracker)

| Step | mldsa-rustcrypto-precompile | mldsa-rustcrypto-raw | mldsa-libcrux-precompile | mldsa-libcrux-raw |
|---|---:|---:|---:|---:|
| decode pk (t1 unpack) | 17,647 (1%) | 17,634 (0%) | 9,667 (1%) | 9,667 (0%) |
| ExpandA (SHAKE128 rejection sampling, 6x5 polys) | 320,252 (21%) | 2,611,802 (62%) | 172,102 (22%) | 1,186,029 (61%) |
| tr = H(pk) (SHAKE256 over 1952 B) | 7,097 (0%) | 236,258 (6%) | 6,723 (1%) | 99,428 (5%) |
| mu = H(tr, 0, 0, M) (message hash) | 3,357 (0%) | 33,895 (1%) | 2,658 (0%) | 14,911 (1%) |
| decode sig (z, hint) + norm check | 81,514 (5%) | 81,498 (2%) | 23,001 (3%) | 23,001 (1%) |
| SampleInBall | 4,303 (0%) | 19,448 (0%) | 2,894 (0%) | 8,940 (0%) |
| NTT (z: 5, c: 1, t1*2^d: 6) | 327,234 (22%) | 327,227 (8%) | 212,464 (28%) | 212,464 (11%) |
| NTT-domain multiply/accumulate (A*z - c*t1) | 302,334 (20%) | 302,334 (7%) | 163,332 (21%) | 163,242 (8%) |
| inverse NTT (6) | 180,952 (12%) | 180,952 (4%) | 103,752 (13%) | 103,752 (5%) |
| UseHint + w1Encode | 251,176 (17%) | 251,194 (6%) | 36,731 (5%) | 36,731 (2%) |
| c~' = H(mu, w1Encode(w1')) (SHAKE256) | 4,133 (0%) | 111,090 (3%) | 4,712 (1%) | 47,797 (2%) |
| other (glue, copies, tracker overhead) | 17,201 (1%) | 17,203 (0%) | 32,357 (4%) | 32,356 (2%) |
| **total verify per sig** | 1,517,200 (uninstrumented: 1,509,278) | 4,190,535 (uninstrumented: 4,182,770) | 770,393 (uninstrumented: 755,458) | 1,938,317 (uninstrumented: 1,931,774) |

Breakdown runs use N = 15; values are per signature. Instrumentation adds a few println syscalls per step; compare with the uninstrumented total.

## Validator-set hash, 180 validators (SHA-256 simple Merkle tree, SP1 sha2 precompile)

| Key type | leaf size | cycles | prover gas | SHA_EXTEND / SHA_COMPRESS | hashing-only cycles (tracker) |
|---|---:|---:|---:|---:|---:|
| Ed25519 | 40 B | 460,142 | 702,094 | 539 / 539 | 450,115 |
| ML-DSA-65 | 1962 B | 2,315,942 | 5,733,792 | 5939 / 5939 | 2,305,915 |

