#!/usr/bin/env python3
"""Dump the shape of Canton transaction trees found in raw sequenced events (no Canton code).

  tree_dump.py event <sequenced_event.bin>     every envelope of the event: InformeeMessage trees (mediator) are
                                               dumped; encrypted view messages are listed (recipients' key ids).
  tree_dump.py light <light_view_tree.bin>     a decrypted LightTransactionViewTree (versioned)

For every Merkle node it prints BLINDED(<hash>) or the unblinded kind; for leaves it prints a short summary.
"""
from __future__ import annotations

import hashlib
import os
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import pb  # noqa: E402

STATS = {"blinded": [], "unblinded": []}


def p(depth, s):
    print("  " * depth + s)


def blindable(bn: bytes, kind: str, depth: int, inner=None):
    m = pb.parse(bn)
    h = pb.one(m, 2)
    if h is not None:
        p(depth, f"{kind}: BLINDED {h.hex()[:20]}..")
        STATS["blinded"].append(kind)
        return
    STATS["unblinded"].append(kind)
    data = pb.one(m, 1)
    if inner:
        inner(data, depth)
    else:
        leaf_summary(kind, data, depth)


def strings(b):
    out = []
    for f, wt, v in pb.parse(b):
        if wt == 2:
            try:
                out.append((f, v.decode()))
            except UnicodeDecodeError:
                out.append((f, f"<{len(v)} bytes>"))
        else:
            out.append((f, v))
    return out


def leaf_summary(kind, data, depth):
    inner, ver = pb.unwrap_versioned(data)
    m = pb.parse(inner)
    if kind == "ViewCommonData":
        informees = [v.decode() for v in pb.all_of(m, 2)]
        quorums = []
        for q in pb.all_of(m, 3):
            qm = pb.parse(q)
            conf = []
            for pc in pb.all_of(qm, 1):  # PartyIndexAndWeight { index = 1; weight = 2 }
                pm = pb.parse(pc)
                conf.append((pb.one(pm, 1, 0), pb.one(pm, 2, 0)))
            quorums.append({"confirmers(index,weight)": conf, "threshold": pb.one(qm, 2, 0)})
        p(depth, f"{kind} (v{ver}): informees={[i.split('::')[0] for i in informees]} quorums={quorums}")
    elif kind == "ViewParticipantData":
        created = pb.all_of(m, 3)
        names = []
        for c in created:
            contract = pb.one(pb.parse(c), 1)
            fat = pb.parse(pb.one(pb.parse(contract), 2))
            t = pb.parse(pb.one(fat, 3))
            names.append(".".join(x.decode() for x in pb.all_of(t, 3)))
        p(depth, f"{kind} (v{ver}): core_inputs={len(pb.all_of(m, 2))} created={names} ({len(data)} B)")
    else:
        p(depth, f"{kind} (v{ver}) ({len(data)} B)")


def merkle_seq(b, depth, elem):
    root = pb.one(pb.parse(b), 1) if b else None
    if root is None:
        return
    blindable(root, "MerkleSeqElement", depth, lambda d, dd: seq_element(d, dd, elem))


def seq_element(b, depth, elem):
    data, _ = pb.unwrap_versioned(b)
    m = pb.parse(data)
    if pb.one(m, 3) is not None:
        blindable(pb.one(m, 3), "TransactionView", depth, elem)
    else:
        blindable(pb.one(m, 1), "MerkleSeqElement", depth, lambda d, dd: seq_element(d, dd, elem))
        blindable(pb.one(m, 2), "MerkleSeqElement", depth, lambda d, dd: seq_element(d, dd, elem))


def view(b, depth):
    data, _ = pb.unwrap_versioned(b)
    m = pb.parse(data)
    p(depth, "TransactionView")
    blindable(pb.one(m, 1), "ViewCommonData", depth + 1)
    blindable(pb.one(m, 2), "ViewParticipantData", depth + 1)
    merkle_seq(pb.one(m, 3, b""), depth + 1, view)


def gen_tree(b, depth=0):
    m = pb.parse(b)
    p(depth, "GenTransactionTree")
    blindable(pb.one(m, 1), "SubmitterMetadata", depth + 1)
    blindable(pb.one(m, 2), "CommonMetadata", depth + 1)
    blindable(pb.one(m, 3), "ParticipantMetadata", depth + 1)
    merkle_seq(pb.one(m, 4, b""), depth + 1, view)


def zstd_d(b):
    return subprocess.run(["zstd", "-d", "-c", "-q"], input=b, capture_output=True, check=True).stdout


def event(b):
    sc, _ = pb.unwrap_versioned(b)
    se, _ = pb.unwrap_versioned(pb.one(pb.parse(sc), 1))
    sem = pb.parse(se)
    print(f"SequencedEvent ts={pb.one(sem, 2)}")
    batch = pb.one(sem, 5)
    if batch is None:
        print("  (no batch)")
        return
    envs = pb.all_of(pb.parse(batch), 3)
    print(f"  envelopes: {len(envs)}")
    for i, env in enumerate(envs):
        if env[:4] == b"\x28\xb5\x2f\xfd":
            env = zstd_d(env)
        e = pb.parse(env)
        if pb.all_of(e, 2):
            print(f"  [{i}] signed protocol message ({len(pb.all_of(e, 2))} signatures)")
            continue
        content, _ = pb.unwrap_versioned(pb.one(e, 1))
        c = pb.parse(content)
        f = c[0][0]
        name = {1: "InformeeMessage", 2: "EncryptedMultipleViewsMessage", 5: "RootHashMessage",
                6: "TopologyTransactionsBroadcast", 7: "AcsCommitment"}.get(f, f"content#{f}")
        print(f"  [{i}] {name}")
        if f == 1:
            im = pb.parse(c[0][2])
            fit = pb.parse(pb.one(im, 1))
            gen_tree(pb.one(fit, 1), 2)
        elif f == 2:
            evm = pb.parse(c[0][2])
            keys = [pb.one(pb.parse(x), 3).decode()[:16] for x in pb.all_of(evm, 5)]
            print(f"      view hashes={[h.hex()[:16] for h in pb.all_of(evm, 2)]} encrypted for keys={keys} ciphertext={len(pb.one(evm, 1))} B")
        elif f == 5:
            rh = pb.parse(c[0][2])
            print(f"      root_hash={pb.one(rh, 1).hex()}")


def main():
    mode, path = sys.argv[1], sys.argv[2]
    b = open(path, "rb").read()
    if mode == "event":
        event(b)
    else:
        data, _ = pb.unwrap_versioned(b)
        gen_tree(pb.one(pb.parse(data), 1))
    print(f"SUMMARY unblinded={STATS['unblinded']} blinded={STATS['blinded']}")


if __name__ == "__main__":
    main()
