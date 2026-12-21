# S2: send-sequence allocation and receive dedup on Canton

Unmerged spike for the Besu<->Canton IBC proof of concept; nothing here is wired into the repo's
build, tests or CI. Paths below are relative to this folder (`spikes/canton/s2`).

Experiment S2 for that proof of concept. Canton has no unique contract keys, so
"this sequence is used once" and "this packet is received once" can only come from consuming a
contract, and everything that consumes the same contract runs one at a time. This compares four
ways of laying out that state.

Results from the last full run are in `results/SUMMARY.md` (tables) and `results/*.json` (raw).

## Layout

- `model/daml/Ibc.daml`: all four approaches in one package (`s2-ibc`). `PacketCommitment` and
  `PacketReceipt` are the same templates in every approach.
- `canton/`: Canton config and bootstrap. Same topology as `docker-bootstrap/`: one JVM, in-memory,
  1 sequencer, 2 mediators at threshold 2 with secp256k1 keys, 2 participants. P1 hosts `ibc-core`
  and 20 sender parties, P2 hosts `relayer`.
- `scripts/canton-up.sh`: (re)starts the container `s2-canton`; JSON Ledger API on
  127.0.0.1:17513 (P1) and :17523 (P2).
- `bench/ledger.py`: small JSON Ledger API v2 client. `bench/bench.py`: the tests.
  `bench/report.py`: builds `results/SUMMARY.md`.
- `rebuild.sh`: builds the DAR, runs every test (Canton restarted per test family), writes the
  summary, removes the container. About 20 minutes.
- `docker-bootstrap/`: the earlier sizing smoke test (task U4) that S2's Canton setup is based on.
  See its section below.

## Versions and downloads

- Canton 3.8.1 open source, run from Digital Asset's public image
  `europe-docker.pkg.dev/da-images/public/docker/canton-base:3.8.1` (pulls without login; override
  with `CANTON_IMAGE`). The scripts bypass the image's entrypoint and call `/app/bin/canton`.
- The same release as a tarball, needed only for `docker-bootstrap/` (it supplies
  `dars/CantonExamples.dar`):
  https://github.com/digital-asset/canton/releases/download/v3.8.1/canton-open-source-3.8.1.tar.gz
- Daml SDK 3.8.1, installed with dpm. The installer installed 3.7.7 on 18 Dec 2026, so 3.8.1 is
  added explicitly; `model/daml.yaml` pins `sdk-version: 3.8.1`.
- Measured on an 8-core, 16 GB Linux machine with Docker 29.

## Rebuild

    # once: Daml SDK (dpm installs itself under $HOME/.dpm)
    curl -sSL https://get.digitalasset.com/install/install.sh | sh
    "$HOME/.dpm/bin/dpm" install 3.8.1
    # then
    ./rebuild.sh

Needs docker and python3 with `requests`. `rebuild.sh` adds `$HOME/.dpm/bin` to `PATH`; the
scripts otherwise use paths relative to this folder. Host ports 17513 and 17523 are fixed in
`scripts/canton-up.sh` and `bench/ledger.py` (`S2_P1`, `S2_P2` override the client side).
One test alone: `./scripts/canton-up.sh && python3 bench/bench.py recv D-slots`.

## What is not committed

- Build output (`model/.daml/`, including the DAR), `out/topology.json`, and the run logs
  (`rebuild.log`, `results/*.log`). `rebuild.sh` recreates all of them.
- The Canton release and the Daml SDK.
- No keys or credentials. Canton generates fresh keys in memory on every start and none are
  exported. `results/*.json` contains a few contract ids and a synchronizer id from a throwaway
  local ledger; they identify nothing outside that run.

## The approaches

| | send | receive |
|---|---|---|
| A | `ClientStateA` holds the counter and the received set; every send and receive consumes it | same contract |
| B4, B16 | N `SendShardB`; sequence = shard * 2^40 + local counter; the sender picks a shard at random | N `RecvShardB`; receipt goes to shard `sequence mod N`, which holds that shard's received set |
| C | one `SendCounterC` | one `ReceiptSetC` holding the received set (`C_RecvBatch` takes many sequences in one transaction) |
| D-range | one `SenderCounterD` per sender; sequence = sender index * 2^40 + local counter; indexes come from a consumed `SenderRegistryD` | `RecvRangeD` contracts are the sequences NOT yet received, as ranges; a receive consumes the range holding the sequence and recreates the parts on either side |
| D-slots | as D-range | as D-range, after the relayer has cut sequences 1..300 into one-sequence ranges in one `D_Presplit` transaction |

## The tests

- `correctness`: (1) 8 submitters hold the same contract id for the same receive and fire at once,
  5 times; (2) 10 sequences x 4 submitters, all 40 at once, each retrying to a final answer;
  (3) 8 stale sends against one counter. Then the ledger is read back.
- `send`: K = 1, 5, 20 distinct sender parties in parallel (10, 40, 60 sends).
  `D-one-sender` is 5 parallel submissions from a single sender.
- `recv`: K = 1, 5, 20 relayer workers receiving sequences 1..n, the contiguous sequences a Solidity
  router sends.
- `mixed`: 10 senders and 5 relayer workers at the same time on one client.
- `views`: what P2's Ledger API returns to the relayer party for one send and one receive
  (ledger-effects shape).
- `growth`: one receive and one send with 0, 1 000, 10 000 and 50 000 entries in the received set.
- `batch`: 20 receipts in one `C_RecvBatch` transaction.

Retry policy in all tests: on any rejection re-read the state contract from the active contract set
and resubmit after sleeping uniform(0, min(20 ms x attempt, 300 ms)). "Attempts rejected" counts
rejected submissions over all submissions.

## Limits of the model

- No proof verification, app callback, acknowledgement or timeout: only allocation and dedup.
- A duplicate receive is rejected (A, B, C) or finds no range to consume (D). The Solidity router
  instead succeeds as a no-op. A relayer has to treat both as "already received".
- Nothing here stops `ibc-core` from creating a second state contract for the same client. All
  approaches rely on those being created once.
- Absolute numbers are for this single-JVM in-memory network, where one transaction takes about
  0.65-1 s end to end. Compare approaches by ratio.
## docker-bootstrap: the U4 smoke test

The Canton setup sized for the e2e suite: one container, one JVM, 1 sequencer, 2 mediators at
threshold 2 with secp256k1 signing keys, 2 participants, in-memory storage. The bootstrap uploads
`CantonExamples.dar`, allocates `ibc-core` and `ift-issuer` on P1 and `relayer` on P2, and writes
`out/topology.json` (synchronizer id, party ids, participant ids, package id, mediator keys and
threshold).

    tar xzf canton-open-source-3.8.1.tar.gz
    ./docker-bootstrap/run.sh canton-open-source-3.8.1/dars   # prints time to a finished bootstrap
    ./docker-bootstrap/submit.sh                              # create on P1, read back on P2
    docker rm -f canton-smoke

- `topology.conf`, `bootstrap.canton`: as used in the sizing run.
- `submit.sh`: as used, with the hard-coded `$HOME/canton-smoke` path replaced by its own folder.
- `run.sh`: the `docker run` command from the sizing run, written down as a script afterwards.

On the machine above, bootstrap finished about 48 s after `docker run` (about 23 s of that in the
bootstrap script) and the container used about 1.7 GiB. `canton.features.enable-testing-commands`
is process-wide, so in one JVM it is on for both participants.
