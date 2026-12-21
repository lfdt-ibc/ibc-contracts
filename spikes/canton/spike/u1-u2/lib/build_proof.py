#!/usr/bin/env python3
"""Relayer side: build proof.json for one case directory (out/<case>/) + out/topology. No Canton code.

The proof proves ONE created contract, identified by contract id, inside a decrypted LightTransactionViewTree."""
from __future__ import annotations

import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import pb  # noqa: E402
import ibc_ref  # noqa: E402
from spike_build import gen_transaction_tree, find_paths, proof_path, signed_protocol_messages_from_sequenced_event, parse_crm  # noqa: E402


def created_contracts(vpd_leaf: bytes) -> list[dict]:
    vpd, _ = pb.unwrap_versioned(vpd_leaf)
    out = []
    for cc in pb.all_of(pb.parse(vpd), 3):
        ccm = pb.parse(cc)
        fat = pb.parse(pb.one(pb.parse(pb.one(ccm, 1)), 2))
        tid = pb.parse(pb.one(fat, 3))
        out.append({"contract_id": pb.one(fat, 1).hex(), "entity": ".".join(x.decode() for x in pb.all_of(tid, 3))})
    return out


def main(case_dir: str, out_file: str):
    meta = dict(l.rstrip("\n").split("\t", 1) for l in open(os.path.join(case_dir, "meta.tsv")))
    hits = []
    for f in sorted(os.listdir(case_dir)):
        if not (f.startswith("light_view_tree_") and f.endswith(".bin")):
            continue
        data, _ = pb.unwrap_versioned(open(os.path.join(case_dir, f), "rb").read())
        root = gen_transaction_tree(pb.one(pb.parse(data), 1))
        for leaf, path in find_paths(root, "ViewParticipantData"):
            for idx, c in enumerate(created_contracts(leaf.leaf[2])):
                if c["contract_id"] == meta["contract_id"]:
                    hits.append((f, root, leaf, path, idx))
    assert hits, f"contract {meta['contract_id'][:20]} not found in any decrypted view of {case_dir}"
    f, root, leaf, path, idx = hits[0]
    view_node, vpd_pos = path[-1]
    vcd = view_node.children[0]
    assert vpd_pos == 1 and vcd.kind == "ViewCommonData" and vcd.leaf is not None, "ViewCommonData of the create's view must be unblinded"

    content, sigs = None, None
    for c, s in signed_protocol_messages_from_sequenced_event(open(os.path.join(case_dir, "result_sequenced_event.bin"), "rb").read()):
        crm = parse_crm(c)
        if crm and crm["root_hash"] == root.h.hex():
            content, sigs = c, s
    assert content is not None, "confirmation result not found"
    topo_dir = os.path.join(os.path.dirname(case_dir.rstrip("/")), "topology")
    exp_path, exp_value = ibc_ref.expected_from_meta(meta)
    proof = {
        "case": os.path.basename(case_dir.rstrip("/")),
        "update_id": meta["update_id"],
        "expected": {"package_id": meta["package_id"], "module": "Ibc", "entity": "Commitment", "core": meta["core"], "ift": meta["ift"],
                     "path_hex": exp_path.hex(), "value_hex": exp_value.hex()},
        "vpd": {"salt": leaf.leaf[1].hex(), "bytes": leaf.leaf[2].hex()},
        "vcd": {"salt": vcd.leaf[1].hex(), "bytes": vcd.leaf[2].hex()},
        "created_index": idx,
        "path": proof_path(path),
        "confirmation_result": {"content": content.hex(), "signatures": [s.hex() for s in sigs]},
        "topology": [{"file": t, "hex": open(os.path.join(topo_dir, t), "rb").read().hex()} for t in sorted(os.listdir(topo_dir)) if t.endswith(".bin")],
        "_debug": {"tree_file": f, "levels": [(l["node"], len(l["children"]), l["index"]) for l in proof_path(path)],
                   "created_in_view": created_contracts(leaf.leaf[2]), "leaf_path_text": meta["leaf_path"], "leaf_value_text": meta["leaf_value"]},
    }
    json.dump(proof, open(out_file, "w"), indent=1)
    print(f"{proof['case']}: {f}, levels={proof['_debug']['levels']}, created_index={idx}, vpd {len(leaf.leaf[2])} B, vcd {len(vcd.leaf[2])} B")


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
