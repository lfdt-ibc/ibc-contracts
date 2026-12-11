#!/usr/bin/env python3
"""Turns results/results.json (written by the host) into results/results.md."""
import json
import sys
from pathlib import Path

d = Path(sys.argv[1] if len(sys.argv) > 1 else Path(__file__).parent)
res = json.loads((d / "results/results.json").read_text())
runs = res["runs"]


def get(elf, n):
    for r in runs:
        if r["elf"] == elf and r["n"] == n:
            return r
    return None


def slope(elf, key):
    pts = [(r["n"], r[key]) for r in runs if r["elf"] == elf and r["n"] > 0]
    n = len(pts)
    mx = sum(p[0] for p in pts) / n
    my = sum(p[1] for p in pts) / n
    return sum((x - mx) * (y - my) for x, y in pts) / sum((x - mx) ** 2 for x, _ in pts)


def fmt(x):
    return f"{x:,.0f}"


out = ["# mldsa-step0 results (measured, execute-only, sp1-sdk 6.9.0)", ""]
out += ["Notes:"] + [f"- {n}" for n in res["notes"]] + [""]

variants = [
    ("ed25519", "Ed25519 (tendermint-rs / ed25519-consensus, sp1-patches)"),
    ("mldsa-libcrux-precompile", "ML-DSA-65 libcrux, KECCAK_PERMUTE precompile"),
    ("mldsa-libcrux-raw", "ML-DSA-65 libcrux, no precompiles"),
    ("mldsa-rustcrypto-precompile", "ML-DSA-65 RustCrypto ml-dsa, KECCAK_PERMUTE precompile"),
    ("mldsa-rustcrypto-raw", "ML-DSA-65 RustCrypto ml-dsa, no precompiles"),
]
base_c = slope("ed25519", "instructions")
base_g = slope("ed25519", "gas")
out += [
    "## Per signature (least-squares slope over N = 1, 15, 60, 174)",
    "",
    "| Variant | cycles / sig | x Ed25519 | prover gas / sig | x Ed25519 | N=1 run: cycles / gas | syscalls per sig |",
    "|---|---:|---:|---:|---:|---:|---|",
]
for elf, label in variants:
    if get(elf, 174) is None:
        continue
    c, g = slope(elf, "instructions"), slope(elf, "gas")
    one = get(elf, 1)
    sc = get(elf, 174)["syscalls"]
    sc0 = get(elf, 0)["syscalls"] if get(elf, 0) else {}
    per = ", ".join(f"{k} {(v - sc0.get(k, 0)) / 174:g}" for k, v in sc.items() if v - sc0.get(k, 0) > 0) or "none"
    out.append(
        f"| {label} | {fmt(c)} | {c / base_c:.1f} | {fmt(g)} | {g / base_g:.1f} | {fmt(one['instructions'])} / {fmt(one['gas'])} | {per} |"
    )
out.append("")

out += ["## N signatures in one execution (total cycles / prover gas)", ""]
ns = sorted({r["n"] for r in runs if r["elf"] == "ed25519"})
out.append("| Variant | " + " | ".join(f"N={n}" for n in ns) + " |")
out.append("|---|" + "---:|" * len(ns))
for elf, label in variants:
    if get(elf, 174) is None:
        continue
    cells = [f"{fmt(get(elf, n)['instructions'])} / {fmt(get(elf, n)['gas'])}" for n in ns]
    out.append(f"| {label} | " + " | ".join(cells) + " |")
out.append("")

out += ["## Cycle breakdown per ML-DSA-65 signature (instrumented builds, cycle-tracker)", ""]
labels = [
    ("decode_pk", "decode pk (t1 unpack)"),
    ("expand_a", "ExpandA (SHAKE128 rejection sampling, 6x5 polys)"),
    ("hash_tr_pk", "tr = H(pk) (SHAKE256 over 1952 B)"),
    ("hash_mu_msg", "mu = H(tr, 0, 0, M) (message hash)"),
    ("decode_sig", "decode sig (z, hint) + norm check"),
    ("sample_in_ball", "SampleInBall"),
    ("ntt", "NTT (z: 5, c: 1, t1*2^d: 6)"),
    ("ntt_pointwise_mul", "NTT-domain multiply/accumulate (A*z - c*t1)"),
    ("ntt_inverse", "inverse NTT (6)"),
    ("use_hint_encode_w1", "UseHint + w1Encode"),
    ("hash_ctilde", "c~' = H(mu, w1Encode(w1')) (SHAKE256)"),
]
cts = [r for r in runs if r["elf"].endswith("-ct")]
if cts:
    out.append("| Step | " + " | ".join(r["elf"].removesuffix("-ct") for r in cts) + " |")
    out.append("|---|" + "---:|" * len(cts))
    for key, label in labels:
        cells = []
        for r in cts:
            v = r["cycle_tracker"].get(key)
            tot = r["cycle_tracker"]["verify_all"]
            cells.append("n/a" if v is None else f"{fmt(v / r['n'])} ({100 * v / tot:.0f}%)")
        out.append(f"| {label} | " + " | ".join(cells) + " |")
    cells = []
    for r in cts:
        tot = r["cycle_tracker"]["verify_all"]
        rest = tot - sum(r["cycle_tracker"].get(k, 0) for k, _ in labels)
        cells.append(f"{fmt(rest / r['n'])} ({100 * rest / tot:.0f}%)")
    out.append("| other (glue, copies, tracker overhead) | " + " | ".join(cells) + " |")
    cells = []
    for r in cts:
        plain = get(r["elf"].removesuffix("-ct"), r["n"])
        pv = plain["cycle_tracker"].get("verify_all") if plain else None
        cells.append(
            f"{fmt(r['cycle_tracker']['verify_all'] / r['n'])}"
            + (f" (uninstrumented: {fmt(pv / r['n'])})" if pv else "")
        )
    out.append("| **total verify per sig** | " + " | ".join(cells) + " |")
    out.append("")
    out.append(f"Breakdown runs use N = {cts[0]['n']}; values are per signature. Instrumentation adds a few println syscalls per step; compare with the uninstrumented total.")
    out.append("")

out += ["## Validator-set hash, 180 validators (SHA-256 simple Merkle tree, SP1 sha2 precompile)", ""]
out.append("| Key type | leaf size | cycles | prover gas | SHA_EXTEND / SHA_COMPRESS | hashing-only cycles (tracker) |")
out.append("|---|---:|---:|---:|---:|---:|")
for elf, label, leaf in [("valset-ed25519", "Ed25519", "40 B"), ("valset-ml_dsa_65", "ML-DSA-65", "1962 B")]:
    r = get(elf, 180)
    if r is None:
        continue
    sc = r["syscalls"]
    out.append(
        f"| {label} | {leaf} | {fmt(r['instructions'])} | {fmt(r['gas'])} | {sc.get('SHA_EXTEND', 0)} / {sc.get('SHA_COMPRESS', 0)} | {fmt(r['cycle_tracker'].get('valset_hash', 0))} |"
    )
out.append("")
(d / "results/results.md").write_text("\n".join(out) + "\n")
print("\n".join(out))
