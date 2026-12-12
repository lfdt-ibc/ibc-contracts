#!/usr/bin/env python3
"""Writes results/results.md from results/update-client-<n>.execute.json (run-execute.sh) and the
earlier libcrux-fork figures in results/libcrux-8e33b88.md."""
import json
import sys
from pathlib import Path

d = Path(sys.argv[1] if len(sys.argv) > 1 else Path(__file__).parent)
res = d / "results"
NAMES = ["Ed25519", "ML-DSA-65 + Keccak", "ML-DSA-65 raw"]

out = [
    "# mldsa-steps1-2 results",
    "",
    "## Current code: tendermint-rs PR #1533 + RustCrypto ml-dsa 0.1.3 (execute-only)",
    "",
    "update-client, same validator set, measured locally with `operator bench update-client --execute-only`",
    "(sp1-sdk 6.9.0, ELFs built with SP1 6.9.0). Ratio = prover gas / Ed25519 prover gas of the same row.",
    "KECCAK_PERMUTE is the precompile call count (175 per ML-DSA-65 signature in the Keccak build, 0 in the raw build).",
    "",
    "| sigs | scheme | cycles | prover gas | x Ed25519 | KECCAK_PERMUTE | stdin |",
    "|---:|---|---:|---:|---:|---:|---:|",
]
for n in (15, 63):
    rows = json.loads((res / f"update-client-{n}.execute.json").read_text())
    base = rows[0]["prover_gas"]
    for name, r in zip(NAMES, rows):
        assert r["signatures_verified"] == n, (n, r["config"])
        out.append(
            f"| {n} | {name} | {r['cycles']:,} | {r['prover_gas']:,} | {r['prover_gas'] / base:.2f} "
            f"| {r['syscalls'].get('KECCAK_PERMUTE', 0):,} | {r['stdin_bytes'] / 1e3:,.0f} kB |"
        )
out += [
    "",
    "Cycles and gas depend slightly (well under 1%) on the source paths compiled into the ELF; the numbers",
    "above come from ELFs built at the GitHub Actions checkout path, so the workflow's execute job should",
    "reproduce them exactly.",
    "",
]
legacy = res / "libcrux-8e33b88.md"
if legacy.exists():
    out.append(legacy.read_text().rstrip("\n"))
    out.append("")
(res / "results.md").write_text("\n".join(out) + "\n")
print("\n".join(out))
