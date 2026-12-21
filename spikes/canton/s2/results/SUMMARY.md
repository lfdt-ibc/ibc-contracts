## send: K parallel submitters, retry until done

| approach | K | ok | failed | ops/s | attempts rejected | ok first try | max attempts for one op | p50 s | p95 s | sequences_unique | rejections |
|---|---|---|---|---|---|---|---|---|---|---|---|
| A | 1 | 10 | 0 | 1.05 | 0% | 100% | 1 | 0.955 | 1.029 | True | none |
| A | 5 | 40 | 0 | 1.37 | 77% | 80% | 36 | 0.693 | 27.953 | True | LOCKED 125, INACTIVE 6, NOT_FOUND 2, UNKNOWN_SYNC 1 |
| A | 20 | 60 | 0 | 1.47 | 93% | 52% | 53 | 0.969 | 36.989 | True | LOCKED 760, NOT_FOUND 63, UNKNOWN_SYNC 22, INACTIVE 2 |
| B4 | 1 | 10 | 0 | 1.04 | 0% | 100% | 1 | 0.961 | 0.998 | True | none |
| B4 | 5 | 40 | 0 | 3.78 | 49% | 50% | 10 | 0.98 | 2.986 | True | LOCKED 26, INACTIVE 8, UNKNOWN_SYNC 3, NOT_FOUND 1 |
| B4 | 20 | 60 | 0 | 5.51 | 77% | 38% | 16 | 1.787 | 9.781 | True | LOCKED 174, INACTIVE 19, UNKNOWN_SYNC 4, NOT_FOUND 3 |
| B16 | 1 | 10 | 0 | 1.04 | 0% | 100% | 1 | 0.96 | 0.964 | True | none |
| B16 | 5 | 40 | 0 | 7.46 | 13% | 88% | 3 | 0.629 | 1.131 | True | LOCKED 4, INACTIVE 1, UNKNOWN_SYNC 1 |
| B16 | 20 | 60 | 0 | 12.35 | 47% | 57% | 7 | 0.897 | 3.57 | True | LOCKED 43, INACTIVE 8, NOT_FOUND 2, UNKNOWN_SYNC 1 |
| C | 1 | 10 | 0 | 1.08 | 0% | 100% | 1 | 0.959 | 0.966 | True | none |
| C | 5 | 40 | 0 | 1.33 | 78% | 90% | 39 | 0.665 | 28.873 | True | LOCKED 136, INACTIVE 5, NOT_FOUND 1 |
| C | 20 | 60 | 0 | 1.47 | 93% | 52% | 54 | 0.976 | 38.753 | True | LOCKED 799, NOT_FOUND 36, UNKNOWN_SYNC 10, INACTIVE 2 |
| D-range | 1 | 10 | 0 | 1.04 | 0% | 100% | 1 | 0.959 | 0.963 | True | none |
| D-range | 5 | 40 | 0 | 5.8 | 26% | 68% | 3 | 0.661 | 1.345 | True | LOCKED 9, INACTIVE 5 |
| D-range | 20 | 60 | 0 | 23.17 | 12% | 87% | 2 | 0.657 | 1.221 | True | INACTIVE 6, LOCKED 2 |
| D-slots | 1 | 10 | 0 | 1.04 | 0% | 100% | 1 | 0.96 | 0.964 | True | none |
| D-slots | 5 | 40 | 0 | 6.6 | 15% | 90% | 5 | 0.647 | 1.17 | True | LOCKED 5, INACTIVE 2 |
| D-slots | 20 | 60 | 0 | 20.99 | 13% | 87% | 3 | 0.669 | 1.252 | True | INACTIVE 3, LOCKED 3, NOT_FOUND 2, UNKNOWN_SYNC 1 |
| D-one-sender | 5 | 40 | 0 | 1.42 | 78% | 82% | 37 | 0.66 | 25.812 | True | LOCKED 132, INACTIVE 7, NOT_FOUND 1 |

## recv: K parallel submitters, retry until done

| approach | K | ok | failed | ops/s | attempts rejected | ok first try | max attempts for one op | p50 s | p95 s | receipts_exactly_once | rejections |
|---|---|---|---|---|---|---|---|---|---|---|---|
| A | 1 | 10 | 0 | 1.02 | 0% | 100% | 1 | 0.961 | 1.21 | True | none |
| A | 5 | 40 | 0 | 1.45 | 78% | 88% | 37 | 0.666 | 25.618 | True | LOCKED 127, INACTIVE 8, NOT_FOUND 3 |
| A | 20 | 60 | 0 | 1.42 | 94% | 52% | 58 | 0.947 | 39.67 | True | LOCKED 794, NOT_FOUND 75, UNKNOWN_SYNC 20, INACTIVE 1 |
| B4 | 1 | 10 | 0 | 1.04 | 0% | 100% | 1 | 0.961 | 0.965 | True | none |
| B4 | 5 | 40 | 0 | 4.09 | 40% | 38% | 3 | 1.289 | 1.996 | True | LOCKED 18, INACTIVE 9 |
| B4 | 20 | 60 | 0 | 5.83 | 77% | 62% | 17 | 0.717 | 9.595 | True | LOCKED 164, INACTIVE 20, NOT_FOUND 9, UNKNOWN_SYNC 6 |
| B16 | 1 | 10 | 0 | 1.04 | 0% | 100% | 1 | 0.959 | 0.965 | True | none |
| B16 | 5 | 40 | 0 | 7.66 | 0% | 100% | 1 | 0.645 | 0.928 | True | none |
| B16 | 20 | 60 | 0 | 17.03 | 38% | 53% | 5 | 0.847 | 1.33 | True | LOCKED 16, INACTIVE 9, UNKNOWN_SYNC 8, NOT_FOUND 4 |
| C | 1 | 10 | 0 | 1.15 | 0% | 100% | 1 | 0.959 | 0.965 | True | none |
| C | 5 | 40 | 0 | 1.49 | 77% | 88% | 35 | 0.654 | 24.773 | True | LOCKED 120, INACTIVE 12, UNKNOWN_SYNC 2 |
| C | 20 | 60 | 0 | 1.4 | 93% | 47% | 53 | 2.393 | 40.396 | True | LOCKED 810, NOT_FOUND 28, UNKNOWN_SYNC 7, INACTIVE 2 |
| D-range | 1 | 10 | 0 | 1.04 | 0% | 100% | 1 | 0.959 | 0.966 | True | none |
| D-range | 5 | 40 | 0 | 3.05 | 56% | 45% | 6 | 1.371 | 3.603 | True | LOCKED 39, INACTIVE 11 |
| D-range | 20 | 60 | 0 | 5.36 | 78% | 18% | 12 | 2.59 | 7.534 | True | LOCKED 202, INACTIVE 7, NOT_FOUND 2 |
| D-slots | 1 | 10 | 0 | 1.16 | 0% | 100% | 1 | 0.942 | 0.994 | True | none |
| D-slots | 5 | 40 | 0 | 6.6 | 0% | 100% | 1 | 0.668 | 0.951 | True | none |
| D-slots | 20 | 60 | 0 | 15.45 | 0% | 100% | 1 | 1.023 | 1.822 | True | none |

## mixed: 10 senders (40 sends) and 5 relayer workers (40 receives) at once

| approach | side | ok | ops/s | attempts rejected | p50 s | p95 s | correct | rejections |
|---|---|---|---|---|---|---|---|---|
| A | send | 40 | 0.67 | 94% | 1.258 | 58.111 | True | LOCKED 567, NOT_FOUND 61, UNKNOWN_SYNC 24, INACTIVE 4 |
| A | recv | 40 | 0.75 | 86% | 0.787 | 51.355 | True | LOCKED 226, NOT_FOUND 16, UNKNOWN_SYNC 7, INACTIVE 3 |
| B4 | send | 40 | 4.98 | 65% | 1.305 | 5.199 | True | LOCKED 51, INACTIVE 13, UNKNOWN_SYNC 6, NOT_FOUND 3 |
| B4 | recv | 40 | 5.45 | 31% | 0.68 | 1.332 | True | LOCKED 14, INACTIVE 4 |
| B16 | send | 40 | 8.7 | 32% | 0.661 | 2.132 | True | LOCKED 13, INACTIVE 5, NOT_FOUND 1 |
| B16 | recv | 40 | 8.19 | 0% | 0.548 | 0.793 | True | none |
| C | send | 40 | 1.5 | 88% | 0.675 | 25.501 | True | LOCKED 263, NOT_FOUND 14, INACTIVE 11, UNKNOWN_SYNC 3 |
| C | recv | 40 | 1.54 | 78% | 0.671 | 25.207 | True | LOCKED 122, INACTIVE 12, NOT_FOUND 6 |
| D-range | send | 40 | 13.02 | 9% | 0.646 | 1.085 | True | LOCKED 2, INACTIVE 1, UNKNOWN_SYNC 1 |
| D-range | recv | 40 | 3.38 | 52% | 1.308 | 3.211 | True | LOCKED 34, INACTIVE 9 |
| D-slots | send | 40 | 14.45 | 7% | 0.512 | 1.163 | True | INACTIVE 2, LOCKED 1 |
| D-slots | recv | 40 | 7.93 | 0% | 0.639 | 0.805 | True | none |

## correctness

| approach | 5x: 8 stale submits of one receive, 1 wins | 10 seqs x 4 retrying submitters, 1 wins each | receipts on ledger exactly once | 8 stale sends on one counter, 1 wins | final answers (retry race) | attempts (retry race) | rejections (retry race) |
|---|---|---|---|---|---|---|---|
| A | True | True | True | True | ALREADY_RECEIVED 30, OK 10 | 244 | LOCKED 190, ALREADY_RECEIVED 30, NOT_FOUND 11, UNKNOWN_SYNC 3 |
| B4 | True | True | True | True | ALREADY_RECEIVED 30, OK 10 | 102 | LOCKED 62, ALREADY_RECEIVED 30 |
| B16 | True | True | True | True | ALREADY_RECEIVED 30, OK 10 | 70 | ALREADY_RECEIVED 30, LOCKED 30 |
| C | True | True | True | True | ALREADY_RECEIVED 30, OK 10 | 251 | LOCKED 202, ALREADY_RECEIVED 30, NOT_FOUND 5, UNKNOWN_SYNC 4 |
| D-range | True | True | True | True | NO_SLOT 30, OK 10 | 167 | LOCKED 124, NO_SLOT 30, NOT_FOUND 2, INACTIVE 1 |
| D-slots | True | True | True | True | NO_SLOT 30, OK 10 | 70 | LOCKED 30, NO_SLOT 30 |

## what the relayer's participant sees of one send and one receive

| approach | send: events | send: JSON bytes | recv: events | recv: JSON bytes |
|---|---|---|---|---|
| A | Exercised ClientStateA.A_Send; Created ClientStateA; Created PacketCommitment | 7075 | Exercised ClientStateA.A_Recv; Created ClientStateA; Created PacketReceipt | 6831 |
| B4 | Created PacketCommitment | 1853 | Exercised RecvShardB.B_Recv; Created RecvShardB; Created PacketReceipt | 3568 |
| B16 | Created PacketCommitment | 1855 | Exercised RecvShardB.B_Recv; Created RecvShardB; Created PacketReceipt | 3571 |
| C | Created PacketCommitment | 1840 | Exercised ReceiptSetC.C_Recv; Created ReceiptSetC; Created PacketReceipt | 3538 |
| D-range | Created PacketCommitment | 1858 | Exercised RecvRangeD.D_Recv; Created RecvRangeD; Created PacketReceipt | 3554 |
| D-slots | Created PacketCommitment | 1858 | Exercised RecvRangeD.D_Recv; Created PacketReceipt | 2407 |

## cost of one operation as the received set grows

| approach | received set size | recv latency s | recv view bytes (relayer) | send latency s | send view bytes (relayer) |
|---|---|---|---|---|---|
| A | 0 | 0.953 | 6855 | 0.916 | 7101 |
| A | 1000 | 0.962 | 23898 | 0.946 | 24147 |
| A | 10000 | 0.954 | 176937 | 0.981 | 177186 |
| A | 50000 | 1.279 | 856976 | 1.346 | 857225 |
| C | 0 | 0.961 | 3566 | 0.954 | 1838 |
| C | 1000 | 0.962 | 20605 | 0.946 | 1838 |
| C | 10000 | 0.959 | 173644 | 0.932 | 1838 |
| C | 50000 | 1.4 | 853683 | 0.815 | 1838 |
| D-slots | 0 | 0.956 | 2408 | 0.954 | 1856 |

## batching

{"C/20-in-one-tx": {"ops_per_s": 21.1, "receipts_exactly_once": true, "wall_s": 0.949}}

## first message seen for each rejection kind

- `ALREADY_RECEIVED`: Interpretation error: Error: User failure: UNHANDLED_EXCEPTION/DA.Exception.AssertionFailed:AssertionFailed (error category 9): ALREADY_RECEIVED
- `CONTRACT_NOT_FOUND`: Contract could not be found with id 00a0ba4b1262539e2333fd6dad3aea68f16cfdfa6c59ffcd73c1a5043fcf9f3771ca12122003c5d6f11da2cfb7ab35e6c9b131d5f73a54c725f8c8e8564b8a3b348f41d31b
- `LOCAL_VERDICT_INACTIVE_CONTRACTS`: Rejected transaction is referring to inactive contracts 
- `LOCAL_VERDICT_LOCKED_CONTRACTS`: Rejected transaction is referring to locked contracts 
- `UNKNOWN_CONTRACT_SYNCHRONIZERS`: The following contracts have been archived: List(0043ae0ec9a90b46017c0f49d4fbfe10fa22051dddc37d16059dd84c0a2780fdebca121220ba0b89c56d84451730aec37dcddf78fe4e2f8335e925f806c0c37999926028f6) on synchronizer ibc::1220b1311725....
