# SPDX-License-Identifier: Apache-2.0

"""Turn results/*.json into the markdown tables in results/SUMMARY.md."""
import json, os

R = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "results")
ORDER = ["A", "B4", "B16", "C", "D-range", "D-slots", "D-one-sender"]


def load(name):
    p = os.path.join(R, name + ".json")
    return json.load(open(p)) if os.path.exists(p) else {}


def table(head, rows):
    print("| " + " | ".join(head) + " |")
    print("|" + "---|" * len(head))
    for r in rows:
        print("| " + " | ".join(str(x) for x in r) + " |")
    print()


def errs(e):
    short = {"LOCAL_VERDICT_LOCKED_CONTRACTS": "LOCKED", "LOCAL_VERDICT_INACTIVE_CONTRACTS": "INACTIVE",
             "CONTRACT_NOT_FOUND": "NOT_FOUND", "UNKNOWN_CONTRACT_SYNCHRONIZERS": "UNKNOWN_SYNC"}
    return ", ".join(f"{short.get(k, k)} {v}" for k, v in sorted(e.items(), key=lambda kv: -kv[1])) or "none"


for test, check in (("send", "sequences_unique"), ("recv", "receipts_exactly_once")):
    d = load(test)
    print(f"## {test}: K parallel submitters, retry until done\n")
    rows = []
    for a in ORDER:
        for k in (1, 5, 20):
            s = d.get(f"{a}/K={k}")
            if s:
                rows.append([a, k, s["ops_ok"], s["ops_failed"], s["ops_per_s"], f'{s["rejection_rate"]:.0%}',
                             f'{s["first_try_ok"]:.0%}', s["max_attempts_one_op"], s["lat_p50_s"], s["lat_p95_s"],
                             s[check], errs(s["errors"])])
    table(["approach", "K", "ok", "failed", "ops/s", "attempts rejected", "ok first try", "max attempts for one op",
           "p50 s", "p95 s", check, "rejections"], rows)

d = load("mixed")
print("## mixed: 10 senders (40 sends) and 5 relayer workers (40 receives) at once\n")
rows = []
for a in ORDER:
    if a in d:
        for side in ("send", "recv"):
            s = d[a][side]
            rows.append([a, side, s["ops_ok"], s["ops_per_s"], f'{s["rejection_rate"]:.0%}', s["lat_p50_s"], s["lat_p95_s"],
                         d[a]["sequences_unique"] and d[a]["receipts_exactly_once"], errs(s["errors"])])
table(["approach", "side", "ok", "ops/s", "attempts rejected", "p50 s", "p95 s", "correct", "rejections"], rows)

d = load("correctness")
print("## correctness\n")
rows = []
for a in ORDER:
    if a in d:
        c = d[a]
        rr = c["recv_retry_race_4x10"]
        rows.append([a, c["recv_stale_race_one_winner_each"], c["recv_retry_race_one_winner_each"],
                     c["receipts_on_ledger_exactly_once"], c["send_stale_race_one_winner"],
                     errs(rr["final_answers"]), rr["attempts"], errs(rr["errors"])])
table(["approach", "5x: 8 stale submits of one receive, 1 wins", "10 seqs x 4 retrying submitters, 1 wins each",
       "receipts on ledger exactly once", "8 stale sends on one counter, 1 wins", "final answers (retry race)",
       "attempts (retry race)", "rejections (retry race)"], rows)

d = load("views")
print("## what the relayer's participant sees of one send and one receive\n")
rows = [[a, "; ".join(d[a]["send"]["events"]), d[a]["send"]["json_bytes"], "; ".join(d[a]["recv"]["events"]),
         d[a]["recv"]["json_bytes"]] for a in ORDER if a in d]
table(["approach", "send: events", "send: JSON bytes", "recv: events", "recv: JSON bytes"], rows)

d = load("growth")
print("## cost of one operation as the received set grows\n")
rows = []
for a in ORDER:
    for r in d.get(a, []):
        rows.append([a, r["received_set_size"], r.get("recv_lat_s", r.get("error", "")), r.get("recv_relayer_view_bytes", ""),
                     r.get("send_lat_s", ""), r.get("send_relayer_view_bytes", "")])
table(["approach", "received set size", "recv latency s", "recv view bytes (relayer)", "send latency s", "send view bytes (relayer)"], rows)

d = load("batch")
if d:
    print("## batching\n")
    print(json.dumps({k: v for k, v in d.items() if not k.startswith("_")}))
    print()

causes = {}
for t in ("send", "recv", "mixed", "correctness", "growth"):
    causes.update(load(t).get("_causes", {}))
print("## first message seen for each rejection kind\n")
for k, v in sorted(causes.items()):
    print(f"- `{k}`: {v[:260]}")