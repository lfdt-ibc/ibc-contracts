#!/usr/bin/env python3
"""Collects results/*.execute.json (written by operator bench --execute-only) into results/results.md."""
import glob
import json
import sys
from pathlib import Path

d = Path(sys.argv[1] if len(sys.argv) > 1 else Path(__file__).parent)
rows = []
for f in sorted(glob.glob(str(d / "results/*.execute.json"))):
    rows.extend(json.loads(Path(f).read_text()))


def variant(r):
    e = r["elf"].rsplit("/", 1)[-1]
    if e.endswith("-mldsa65-keccak"):
        return "ML-DSA-65 + Keccak precompile"
    if e.endswith("-mldsa65-raw"):
        return "ML-DSA-65 raw"
    return "Ed25519"


def prog(r):
    return "update-client" if r["program"] == "UpdateClient" else f"uc-and-membership, {r['packets']} pkt"


key = {}
for r in rows:
    key[(prog(r), variant(r), r["signatures_verified"], r["overlap"])] = r

out = ["# mldsa-steps1-2: execute-only results (measured locally, sp1-sdk 6.9.0, no proving)", ""]
out.append("cycles / prover gas; ratio = prover gas / Ed25519 prover gas of the same row.")
out.append("")
for p in ["update-client", "uc-and-membership, 1 pkt", "uc-and-membership, 25 pkt"]:
    out += [f"## {p}", "", "| sigs | overlap | Ed25519 | ML-DSA-65 + Keccak | x | ML-DSA-65 raw | x | stdin (Ed / ML-DSA) |", "|---:|---|---:|---:|---:|---:|---:|---:|"]
    for n in [15, 60, 174]:
        for o in ["same", "partial"]:
            e = key.get((p, "Ed25519", n, o))
            k = key.get((p, "ML-DSA-65 + Keccak precompile", n, o))
            w = key.get((p, "ML-DSA-65 raw", n, o))
            if not (e and k and w):
                continue
            f = lambda r: f"{r['cycles'] / 1e6:.1f}M / {r['prover_gas'] / 1e6:.1f}M"
            out.append(
                f"| {n} | {o} | {f(e)} | {f(k)} | {k['prover_gas'] / e['prover_gas']:.1f} | {f(w)} | {w['prover_gas'] / e['prover_gas']:.1f} | {e['stdin_bytes'] / 1e3:.0f} kB / {k['stdin_bytes'] / 1e6:.2f} MB |"
            )
    out.append("")
out += ["## Syscalls (update-client, same set)", "", "| variant | sigs | syscalls |", "|---|---:|---|"]
for v in ["Ed25519", "ML-DSA-65 + Keccak precompile", "ML-DSA-65 raw"]:
    for n in [15, 60, 174]:
        r = key.get(("update-client", v, n, "same"))
        if r:
            out.append(f"| {v} | {n} | " + ", ".join(f"{k} {c}" for k, c in r["syscalls"].items()) + " |")
out.append("")
(d / "results/results.md").write_text("\n".join(out) + "\n")
print("\n".join(out))
