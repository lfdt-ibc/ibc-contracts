# SPDX-License-Identifier: Apache-2.0

"""S2 benchmark: send-sequence allocation and receive dedup, approaches A-D.

usage: bench.py <correctness|send|recv|mixed|growth|views|batch> [approach ...]
Results are merged into results/<test>.json.
"""
import json, os, random, sys, threading, time, uuid
from collections import Counter
from concurrent.futures import ThreadPoolExecutor

import requests

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from ledger import (CORE, EMPTY_SET, HERE, P1, P2, RELAYER, SENDERS, Rejected, acs, create, created,
                    exercise, post, submit)

MAX_INT = 9223372036854775807
RUN = uuid.uuid4().hex[:6]
RESULTS = os.path.join(HERE, "results")
CAUSES = {}  # first cause seen per error kind, for the record


class NoSlot(Exception):
    """D only: no un-received range holds the sequence, i.e. it was already received."""


def one(xs, what):
    if len(xs) != 1:
        raise RuntimeError(f"expected exactly one {what}, found {len(xs)}")
    return xs[0][0]


class Approach:
    label = "?"

    def __init__(self, tag):
        self.client = f"{self.label}-{tag}-{RUN}"

    def mine(self, a):
        return a["clientId"] == self.client

    def base(self):
        return {"core": CORE, "relayer": RELAYER, "clientId": self.client}

    def send(self, sender, payload="p"):
        """One attempt. Returns (sequence, updateId)."""
        template, cid, choice, arg = self.send_target(sender, payload)
        tx = submit(P1, sender, [exercise(template, cid, choice, arg)], want_tx=True)
        return int(created(tx, "PacketCommitment")[0]["sequence"]), tx["updateId"]

    def recv(self, seq):
        """One attempt. Returns updateId."""
        template, cid, choice, arg = self.recv_target(seq)
        return submit(P2, RELAYER, [exercise(template, cid, choice, arg)])["updateId"]


class A(Approach):
    label = "A"

    def setup(self):
        submit(P1, CORE, [create("ClientStateA", {**self.base(), "senders": SENDERS, "nextSeq": "1", "received": EMPTY_SET})])

    def send_target(self, sender, payload):
        cid = one(acs(P1, sender, "ClientStateA", self.mine), "ClientStateA")
        return "ClientStateA", cid, "A_Send", {"sender": sender, "payload": payload}

    def recv_target(self, seq):
        cid = one(acs(P2, RELAYER, "ClientStateA", self.mine), "ClientStateA")
        return "ClientStateA", cid, "A_Recv", {"sequence": str(seq)}


class B(Approach):
    def __init__(self, tag, n):
        self.n = n
        self.label = f"B{n}"
        super().__init__(tag)

    def setup(self):
        cmds = []
        for i in range(self.n):
            cmds.append(create("SendShardB", {**self.base(), "senders": SENDERS, "shard": str(i), "next": "1"}))
            cmds.append(create("RecvShardB", {**self.base(), "shard": str(i), "nShards": str(self.n), "received": EMPTY_SET}))
        submit(P1, CORE, cmds)

    def send_target(self, sender, payload, shard=None):
        shard = random.randrange(self.n) if shard is None else shard
        cid = one(acs(P1, sender, "SendShardB", lambda a: self.mine(a) and int(a["shard"]) == shard), "SendShardB")
        return "SendShardB", cid, "B_Send", {"sender": sender, "payload": payload}

    def recv_target(self, seq):
        shard = seq % self.n
        cid = one(acs(P2, RELAYER, "RecvShardB", lambda a: self.mine(a) and int(a["shard"]) == shard), "RecvShardB")
        return "RecvShardB", cid, "B_Recv", {"sequence": str(seq)}


class C(Approach):
    label = "C"

    def setup(self):
        submit(P1, CORE, [
            create("SendCounterC", {**self.base(), "senders": SENDERS, "nextSeq": "1"}),
            create("ReceiptSetC", {**self.base(), "received": EMPTY_SET}),
        ])

    def send_target(self, sender, payload):
        cid = one(acs(P1, sender, "SendCounterC", self.mine), "SendCounterC")
        return "SendCounterC", cid, "C_Send", {"sender": sender, "payload": payload}

    def recv_target(self, seq):
        cid = one(acs(P2, RELAYER, "ReceiptSetC", self.mine), "ReceiptSetC")
        return "ReceiptSetC", cid, "C_Recv", {"sequence": str(seq)}


class D(Approach):
    """Per-sender counters; receives consume the un-received range holding the sequence.
    presplit=k cuts sequences 1..k into single-sequence slots up front (one relayer transaction)."""

    def __init__(self, tag, presplit=0):
        self.presplit = presplit
        self.label = "D-slots" if presplit else "D-range"
        super().__init__(tag)

    def setup(self):
        submit(P1, CORE, [
            create("SenderRegistryD", {**self.base(), "nextIdx": "1"}),
            create("RecvRangeD", {**self.base(), "lo": "1", "hi": str(MAX_INT)}),
        ])
        reg = one(acs(P1, CORE, "SenderRegistryD", self.mine), "SenderRegistryD")
        submit(P1, CORE, [exercise("SenderRegistryD", reg, "D_Register", {"newSenders": SENDERS})])
        if self.presplit:
            top = one(acs(P2, RELAYER, "RecvRangeD", self.mine), "RecvRangeD")
            submit(P2, RELAYER, [exercise("RecvRangeD", top, "D_Presplit", {"upTo": str(self.presplit)})])

    def send_target(self, sender, payload):
        cid = one(acs(P1, sender, "SenderCounterD", lambda a: self.mine(a) and a["sender"] == sender), "SenderCounterD")
        return "SenderCounterD", cid, "D_Send", {"payload": payload}

    def recv_target(self, seq):
        hit = acs(P2, RELAYER, "RecvRangeD", lambda a: self.mine(a) and int(a["lo"]) <= seq <= int(a["hi"]))
        if not hit:
            raise NoSlot()
        return "RecvRangeD", one(hit, "RecvRangeD"), "D_Recv", {"sequence": str(seq)}


FACTORIES = {
    "A": lambda tag: A(tag),
    "B4": lambda tag: B(tag, 4),
    "B16": lambda tag: B(tag, 16),
    "C": lambda tag: C(tag),
    "D-range": lambda tag: D(tag, 0),
    "D-slots": lambda tag: D(tag, 300),
}
TERMINAL = {"ALREADY_RECEIVED", "NO_SLOT"}


def with_retry(fn, max_attempts=300):
    """Retry policy used everywhere: re-read the state contract and resubmit after a jittered
    backoff of uniform(0, min(20 ms * attempt, 300 ms))."""
    errs, t0 = [], time.time()
    for n in range(1, max_attempts + 1):
        try:
            return {"ok": True, "res": fn(), "attempts": n, "errs": errs, "lat": time.time() - t0}
        except Rejected as e:
            kind = e.kind()
            CAUSES.setdefault(kind, e.cause[:400])
        except NoSlot:
            kind = "NO_SLOT"
        except requests.RequestException as e:
            kind = "HTTP_EXC"
            CAUSES.setdefault(kind, repr(e)[:300])
        errs.append(kind)
        if kind in TERMINAL:
            return {"ok": False, "terminal": kind, "attempts": n, "errs": errs, "lat": time.time() - t0}
        time.sleep(random.uniform(0, min(0.02 * n, 0.3)))
    return {"ok": False, "terminal": "GAVE_UP", "attempts": max_attempts, "errs": errs, "lat": time.time() - t0}


def pct(xs, p):
    xs = sorted(xs)
    return round(xs[min(len(xs) - 1, int(p * len(xs)))], 3) if xs else None


def summarize(results, wall):
    ok = [r for r in results if r["ok"]]
    attempts = sum(r["attempts"] for r in results)
    errs = Counter(e for r in results for e in r["errs"])
    return {
        "ops_ok": len(ok), "ops_failed": len(results) - len(ok), "wall_s": round(wall, 2),
        "ops_per_s": round(len(ok) / wall, 2) if wall else None,
        "attempts": attempts, "rejected_attempts": sum(errs.values()),
        "rejection_rate": round(sum(errs.values()) / attempts, 3) if attempts else None,
        "first_try_ok": round(sum(1 for r in ok if r["attempts"] == 1) / len(results), 3) if results else None,
        "max_attempts_one_op": max((r["attempts"] for r in results), default=0),
        "lat_p50_s": pct([r["lat"] for r in ok], 0.5), "lat_p95_s": pct([r["lat"] for r in ok], 0.95),
        "errors": dict(errs),
    }


def run_parallel(jobs, workers):
    """jobs: list of zero-arg callables. Returns (results, wall seconds)."""
    t0 = time.time()
    with ThreadPoolExecutor(max_workers=workers) as ex:
        results = list(ex.map(lambda j: j(), jobs))
    return results, time.time() - t0


def commitments(ap):
    return sorted(int(a["sequence"]) for _, a in acs(P1, CORE, "PacketCommitment", ap.mine))


def receipts(ap):
    return sorted(int(a["sequence"]) for _, a in acs(P1, CORE, "PacketReceipt", ap.mine))


def save(test, key, value):
    os.makedirs(RESULTS, exist_ok=True)
    path = os.path.join(RESULTS, test + ".json")
    data = json.load(open(path)) if os.path.exists(path) else {}
    data[key] = value
    data["_causes"] = {**data.get("_causes", {}), **CAUSES}
    json.dump(data, open(path, "w"), indent=1, sort_keys=True)
    print(test, key, json.dumps(value), flush=True)


# ---------------------------------------------------------------------------------------------

def t_send(names):
    """K distinct senders in parallel, each a different party on P1."""
    for name in names:
        for k, total in ((1, 10), (5, 40), (20, 60)):
            ap = FACTORIES[name](f"send{k}")
            ap.setup()
            jobs = [(lambda s=SENDERS[i % k]: with_retry(lambda: ap.send(s))) for i in range(total)]
            results, wall = run_parallel(jobs, k)
            got = [r["res"][0] for r in results if r["ok"]]
            on_ledger = commitments(ap)
            s = summarize(results, wall)
            s["sequences_unique"] = len(set(got)) == len(got) and on_ledger == sorted(got) and len(set(on_ledger)) == len(on_ledger)
            s["max_sequence"] = max(got) if got else None
            save("send", f"{ap.label}/K={k}", s)
    if "D-range" in names:  # per-sender counters stop helping when one sender submits in parallel
        ap = D("send5same")
        ap.setup()
        results, wall = run_parallel([(lambda: with_retry(lambda: ap.send(SENDERS[0]))) for _ in range(40)], 5)
        got = [r["res"][0] for r in results if r["ok"]]
        s = summarize(results, wall)
        s["sequences_unique"] = len(set(got)) == len(got) and commitments(ap) == sorted(got)
        save("send", "D-one-sender/K=5", s)


def t_recv(names):
    """K relayer workers in parallel, receiving the contiguous sequences a Solidity router hands out."""
    for name in names:
        for k, total in ((1, 10), (5, 40), (20, 60)):
            ap = FACTORIES[name](f"recv{k}")
            ap.setup()
            jobs = [(lambda q=q: with_retry(lambda: ap.recv(q))) for q in range(1, total + 1)]
            results, wall = run_parallel(jobs, k)
            s = summarize(results, wall)
            s["receipts_exactly_once"] = receipts(ap) == list(range(1, total + 1))
            save("recv", f"{ap.label}/K={k}", s)


def t_mixed(names):
    """10 senders (40 sends) and 5 relayer workers (40 receives) at the same time on one client."""
    for name in names:
        ap = FACTORIES[name]("mixed")
        ap.setup()
        box = {}

        def sends():
            box["send"] = run_parallel([(lambda s=SENDERS[i % 10]: with_retry(lambda: ap.send(s))) for i in range(40)], 10)

        def recvs():
            box["recv"] = run_parallel([(lambda q=q: with_retry(lambda: ap.recv(q))) for q in range(1, 41)], 5)

        ts = [threading.Thread(target=sends), threading.Thread(target=recvs)]
        [t.start() for t in ts]
        [t.join() for t in ts]
        got = [r["res"][0] for r in box["send"][0] if r["ok"]]
        save("mixed", ap.label, {
            "send": summarize(*box["send"]), "recv": summarize(*box["recv"]),
            "sequences_unique": commitments(ap) == sorted(got) and len(set(got)) == len(got),
            "receipts_exactly_once": receipts(ap) == list(range(1, 41)),
        })


def t_correctness(names):
    for name in names:
        ap = FACTORIES[name]("dup")
        ap.setup()
        out = {}
        # 1. Stale race: 8 submitters hold the same contract id for the same sequence and fire together.
        stale = []
        for seq in range(1, 6):
            target = ap.recv_target(seq)
            barrier = threading.Barrier(8)

            def fire():
                barrier.wait()
                try:
                    submit(P2, RELAYER, [exercise(*target)])
                    return "OK"
                except Rejected as e:
                    CAUSES.setdefault(e.kind(), e.cause[:400])
                    return e.kind()

            res, _ = run_parallel([fire] * 8, 8)
            stale.append(dict(Counter(res)))
        out["recv_stale_race_8x"] = stale
        out["recv_stale_race_one_winner_each"] = all(c.get("OK") == 1 for c in stale)
        # 2. Retrying race: 10 sequences x 4 submitters, all 40 at once, each retrying until a final answer.
        jobs = [(lambda q=q: (q, with_retry(lambda: ap.recv(q)))) for q in range(6, 16) for _ in range(4)]
        res, wall = run_parallel(jobs, 40)
        wins = Counter(q for q, r in res if r["ok"])
        finals = Counter(r.get("terminal", "OK") for _, r in res)
        out["recv_retry_race_4x10"] = {"wall_s": round(wall, 2), "final_answers": dict(finals),
                                       "attempts": sum(r["attempts"] for _, r in res),
                                       "errors": dict(Counter(e for _, r in res for e in r["errs"]))}
        out["recv_retry_race_one_winner_each"] = all(wins[q] == 1 for q in range(6, 16)) and len(wins) == 10
        out["receipts_on_ledger_exactly_once"] = receipts(ap) == list(range(1, 16))
        # 3. Stale send race: 8 submitters hold the same counter contract id and fire together.
        sender_of = (lambda i: SENDERS[0]) if name.startswith("D") else (lambda i: SENDERS[i])
        if name.startswith("B"):
            targets = [ap.send_target(sender_of(i), "x", shard=0) for i in range(8)]
        else:
            targets = [ap.send_target(sender_of(i), "x") for i in range(8)]
        barrier = threading.Barrier(8)

        def fire_send(i):
            barrier.wait()
            try:
                tx = submit(P1, sender_of(i), [exercise(*targets[i])], want_tx=True)
                return int(created(tx, "PacketCommitment")[0]["sequence"])
            except Rejected as e:
                CAUSES.setdefault(e.kind(), e.cause[:400])
                return e.kind()

        res, _ = run_parallel([(lambda i=i: fire_send(i)) for i in range(8)], 8)
        seqs = [r for r in res if isinstance(r, int)]
        out["send_stale_race_8x"] = dict(Counter("OK" if isinstance(r, int) else r for r in res))
        out["send_stale_race_one_winner"] = len(seqs) == 1 and commitments(ap) == seqs
        save("correctness", ap.label, out)


def relayer_view(update_id):
    """What the relayer's participant is shown of a transaction (ledger-effects shape)."""
    body = {"updateId": update_id, "updateFormat": {"includeTransactions": {
        "transactionShape": "TRANSACTION_SHAPE_LEDGER_EFFECTS",
        "eventFormat": {"filtersByParty": {RELAYER: {"cumulative": [{"identifierFilter": {"WildcardFilter": {"value": {"includeCreatedEventBlob": False}}}}]}}, "verbose": False}}}}
    for _ in range(50):
        try:
            tx = post(P2, "/v2/updates/update-by-id", body)
            break
        except Rejected:
            time.sleep(0.1)
    else:
        return {"events": ["not visible to the relayer"], "json_bytes": 0}
    tx = tx["update"]["Transaction"]["value"]
    evs = []
    for e in tx["events"]:
        (kind, ev), = e.items()
        tpl = ev["templateId"].split(":")[-1]
        evs.append(f"{kind.replace('Event', '')} {tpl}" + (f".{ev['choice']}" if "choice" in ev else ""))
    return {"events": evs, "json_bytes": len(json.dumps(tx))}


def t_views(names):
    for name in names:
        ap = FACTORIES[name]("view")
        ap.setup()
        _, send_id = ap.send(SENDERS[0])
        recv_id = ap.recv(1)
        save("views", ap.label, {"send": relayer_view(send_id), "recv": relayer_view(recv_id)})


def t_growth(names):
    """Cost of one receive (and, for A, one send) as the received set grows."""
    for name in names:
        ap = FACTORIES[name]("grow")
        ap.setup()
        size, rows = 0, []
        for target in (0, 1000, 10000, 50000):
            try:
                while size < target and name in ("A", "C"):
                    n = min(5000, target - size)
                    tpl, choice = ("ClientStateA", "A_Prefill") if name == "A" else ("ReceiptSetC", "C_Prefill")
                    cid = one(acs(P1, CORE, tpl, ap.mine), tpl)
                    submit(P1, CORE, [exercise(tpl, cid, choice, {"from": str(1000000 + size), "count": str(n)})])
                    size += n
            except Exception as e:  # record where growing the set stops working
                rows.append({"received_set_size": size, "prefill_to": target, "error": str(e)[:300]})
                save("growth", ap.label, rows)
                break
            if name not in ("A", "C") and target:
                break
            row = {"received_set_size": size}
            lats, ids = [], []
            for i in range(3):
                t0 = time.time()
                ids.append(ap.recv(100 + len(rows) * 10 + i))
                lats.append(time.time() - t0)
            row["recv_lat_s"] = round(sorted(lats)[1], 3)
            row["recv_relayer_view_bytes"] = relayer_view(ids[-1])["json_bytes"]
            t0 = time.time()
            _, sid = ap.send(SENDERS[0])
            row["send_lat_s"] = round(time.time() - t0, 3)
            row["send_relayer_view_bytes"] = relayer_view(sid)["json_bytes"]
            rows.append(row)
            save("growth", ap.label, rows)


def t_batch(_names):
    """Relayer-side batching on C: 20 receipts in one transaction."""
    ap = C("batch")
    ap.setup()
    cid = one(acs(P2, RELAYER, "ReceiptSetC", ap.mine), "ReceiptSetC")
    t0 = time.time()
    submit(P2, RELAYER, [exercise("ReceiptSetC", cid, "C_RecvBatch", {"sequences": [str(i) for i in range(1, 21)]})])
    wall = time.time() - t0
    save("batch", "C/20-in-one-tx", {"wall_s": round(wall, 3), "ops_per_s": round(20 / wall, 1),
                                      "receipts_exactly_once": receipts(ap) == list(range(1, 21))})


if __name__ == "__main__":
    test = sys.argv[1]
    names = sys.argv[2:] or list(FACTORIES)
    {"send": t_send, "recv": t_recv, "mixed": t_mixed, "correctness": t_correctness,
     "views": t_views, "growth": t_growth, "batch": t_batch}[test](names)