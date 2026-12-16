#!/usr/bin/env python3
"""Helpers for bench.sh real-hub (stdlib only, reads public CometBFT RPC data).

  real_hub.py heights [N]                   N (default 10) trusted heights H, 300 blocks apart, H+100 <= latest-200
  real_hub.py replay H                      signatures tendermint-rs's verifier checks for H -> H+100
  real_hub.py row KIND H LOOKUP_JSON WALL SIGS REQ_ID   one CSV row from an operator bench lookup JSON
"""
import json
import os
import sys
import time
import urllib.error
import urllib.request

RPC = os.environ.get("TENDERMINT_RPC_URL", "https://cosmos-rpc.polkachu.com").rstrip("/")
EXPLORER = "https://explorer.reserved.succinct.xyz/request/"


def get(path):
    """GET a CometBFT RPC result; retries rate limits (429), 5xx and network errors with backoff."""
    req = urllib.request.Request(RPC + path, headers={"User-Agent": "ibc-contracts-bench"})
    for wait in (5, 10, 20, 40, 60, 60, None):
        try:
            with urllib.request.urlopen(req, timeout=30) as r:
                return json.load(r)["result"]
        except urllib.error.HTTPError as e:
            if wait is None or (e.code != 429 and e.code < 500):
                raise
        except (urllib.error.URLError, TimeoutError):
            if wait is None:
                raise
        print(f"real_hub.py: retrying {path} in {wait} s", file=sys.stderr)
        time.sleep(wait)


def validators(h):
    out, page = [], 1
    while True:
        r = get(f"/validators?height={h}&per_page=100&page={page}")
        out += r["validators"]
        if len(out) >= int(r["total"]):
            # Validator-set order of tendermint-rs: voting power descending, then address.
            return sorted(((v["address"], int(v["voting_power"])) for v in out), key=lambda v: (-v[1], v[0]))
        page += 1


def replay(h):
    """check_enough_trust_and_signers: trusted next set (H+1) at 1/3, then the target set at 2/3;
    a signature is verified once and cached across both passes."""
    target = h + 100
    sigs = get(f"/commit?height={target}")["signed_header"]["commit"]["signatures"]
    signers = {s["validator_address"] for s in sigs if s["block_id_flag"] == 2}
    verified = set()
    for vals, (num, den) in ((validators(h + 1), (1, 3)), (validators(target), (2, 3))):
        total, tally = sum(p for _, p in vals), 0
        for addr, power in vals:
            if addr in signers:
                verified.add(addr)
                tally += power
                if tally * den > total * num:
                    break
        else:
            raise SystemExit(f"no quorum for {h} -> {target}")
    return len(verified)


def main():
    cmd = sys.argv[1]
    if cmd == "heights":
        st = get("/status")["sync_info"]
        latest, earliest = int(st["latest_block_height"]), int(st["earliest_block_height"])
        n = int(sys.argv[2]) if len(sys.argv) > 2 else 10
        hs = [latest - 300 - 300 * i for i in range(n)]
        assert min(hs) > earliest, (min(hs), earliest)
        # Some RPCs report earliest_block_height 0: check the oldest pair is really served.
        for h in (min(hs), min(hs) + 1, min(hs) + 100):
            get(f"/commit?height={h}")["signed_header"]
            get(f"/validators?height={h}&per_page=1")["validators"]
        print(" ".join(map(str, hs)))
    elif cmd == "replay":
        print(replay(int(sys.argv[2])))
    elif cmd == "row":
        kind, h, lookup, wall, sigs, rid = sys.argv[2:8]
        try:
            txt = open(lookup).read()
            n = json.loads(txt[txt.index("{"):])
        except (OSError, ValueError):
            n = {}
        src = RPC if kind == "real" else "fixture ed25519-n180-15 (snapshot 34323399)"
        vals = [kind, f"{h}->{int(h) + 100}", rid, EXPLORER + rid if rid else "", wall,
                n.get("network_seconds"), n.get("network_gas_used"), n.get("network_cycles"), sigs, src]
        print(",".join("" if v is None else str(v) for v in vals))


if __name__ == "__main__":
    main()
