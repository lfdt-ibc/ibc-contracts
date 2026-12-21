#!/usr/bin/env python3
"""out/<case>/ (decrypted views, result event, meta.tsv) + out/topology -> out/fixtures/<case>.json for Foundry.

The GMP packet (abi.encode(GMPPacketData)) is rebuilt here independently of Daml; the router recomputes the packet
commitment from it and the client compares that with the value proven from the Canton leaf, so any encoding
mismatch between Daml and Solidity fails the test."""
from __future__ import annotations

import hashlib
import json
import os
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import ecrec  # noqa: E402
import pb  # noqa: E402
import spike_verify as sv  # noqa: E402
from spike_build import find_paths, gen_transaction_tree, parse_crm, proof_path, signed_protocol_messages_from_sequenced_event  # noqa: E402


def word(n: int) -> bytes:
    return n.to_bytes(32, "big")


def dyn(b: bytes) -> bytes:
    return word(len(b)) + b + b"\x00" * ((-len(b)) % 32)


def abi_gmp(sender: str, receiver: str, salt: bytes, payload: bytes, memo: str) -> bytes:
    tails = [dyn(sender.encode()), dyn(receiver.encode()), dyn(salt), dyn(payload), dyn(memo.encode())]
    offs, o = [], 5 * 32
    for t in tails:
        offs.append(o)
        o += len(t)
    return word(32) + b"".join(word(x) for x in offs) + b"".join(tails)


def mint_call(recipient: str, amount: int) -> bytes:
    out = subprocess.run([os.path.expanduser("~/.foundry/bin/cast"), "calldata", "iftMint(address,uint256)", "0x" + recipient, str(amount)],
                         capture_output=True, text=True, check=True).stdout.strip()
    return bytes.fromhex(out[2:])


def created_ids(vpd_leaf: bytes) -> list[str]:
    vpd, _ = pb.unwrap_versioned(vpd_leaf)
    return [pb.one(pb.parse(pb.one(pb.parse(pb.one(pb.parse(cc), 1)), 2)), 1).hex() for cc in pb.all_of(pb.parse(vpd), 3)]


def main(case_dir: str, out_file: str):
    meta = dict(l.rstrip("\n").split("\t", 1) for l in open(os.path.join(case_dir, "meta.tsv")))
    hit = None
    for f in sorted(os.listdir(case_dir)):
        if f.startswith("light_view_tree_") and f.endswith(".bin"):
            data, _ = pb.unwrap_versioned(open(os.path.join(case_dir, f), "rb").read())
            root = gen_transaction_tree(pb.one(pb.parse(data), 1))
            for leaf, path in find_paths(root, "ViewParticipantData"):
                ids = created_ids(leaf.leaf[2])
                if meta["contract_id"] in ids:
                    hit = (root, leaf, path, ids.index(meta["contract_id"]))
    assert hit, f"{case_dir}: contract not found in the relayer's decrypted views"
    root, leaf, path, idx = hit
    view_node, _ = path[-1]
    vcd = view_node.children[0]
    content, sigs = None, None
    for c, s in signed_protocol_messages_from_sequenced_event(open(os.path.join(case_dir, "result_sequenced_event.bin"), "rb").read()):
        crm = parse_crm(c)
        if crm and crm["root_hash"] == root.h.hex():
            content, sigs = c, s
    assert content is not None
    topo_dir = os.path.join(os.path.dirname(case_dir.rstrip("/")), "topology")
    topo = [sv.parse_topology_tx(open(os.path.join(topo_dir, t), "rb").read()) for t in sorted(os.listdir(topo_dir)) if t.endswith(".bin")]
    keys = {k["fingerprint"]: k for t in topo if t["kind"] == "OwnerToKeyMapping" for k in t["signing_keys"]}
    mds = [t for t in topo if t["kind"] == "MediatorSynchronizerState"][-1]
    mediators = [ecrec.address_of(ecrec.spki_point(k["der"])) for t in topo
                 if t["kind"] == "OwnerToKeyMapping" and t["member"][5:] in mds["active"] for k in t["signing_keys"] if 4 in k["usage"]]
    z = int.from_bytes(hashlib.sha256(b"\x12\x20" + hashlib.sha256((38).to_bytes(4, "big") + content).digest()).digest(), "big")
    sv_, sr, ss = [], [], []
    for sb in sigs:
        s = sv.parse_signature(sb)
        r, sval = ecrec.der_to_rs(s["sig"])
        want = ecrec.address_of(ecrec.spki_point(keys[s["signed_by"]]["der"]))
        sv_.append([v for v in (27, 28) if (q := ecrec.ecrecover(z, v, r, sval)) and ecrec.address_of(q) == want][0])
        sr.append(f"{r:#066x}")
        ss.append(f"{sval:#066x}")
    lvl0, up = proof_path(path)[0], proof_path(path)[1:]
    gmp_abi = abi_gmp(meta["gmp_sender"], meta["gmp_receiver"], b"", mint_call(meta["evm_recipient"], int(meta["amount"])), "")
    fx = {
        "vpd": "0x" + leaf.leaf[2].hex(), "vcd": "0x" + vcd.leaf[2].hex(),
        "viewExtra": ["0x" + c[4:] for c in lvl0["children"][2:]],
        "arity": [len(l["children"]) for l in up], "index": [l["index"] for l in up],
        "siblings": ["0x" + c[4:] for l in up for c in l["children"] if c is not None],
        "createdIndex": idx, "content": "0x" + content.hex(), "sigV": sv_, "sigR": sr, "sigS": ss,
        "mediators": mediators, "mediatorThreshold": mds["threshold"],
        "packageId": meta["package_id"], "core": meta["core"], "ift": meta["ift"], "x": meta["x"],
        "sourceClient": meta["source_client"], "destClient": meta["dest_client"], "seq": int(meta["seq"]),
        "timeoutTs": int(meta["timeout_ts"]), "gmpAbi": "0x" + gmp_abi.hex(),
    }
    os.makedirs(os.path.dirname(out_file), exist_ok=True)
    json.dump(fx, open(out_file, "w"), indent=1)
    print(f"{os.path.basename(case_dir.rstrip('/'))}: {meta['entity']} levels above view={len(up)} vpd={len(leaf.leaf[2])} B gmpAbi={len(gmp_abi)} B")


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
