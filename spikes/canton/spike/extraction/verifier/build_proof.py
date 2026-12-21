#!/usr/bin/env python3
"""Relayer side: turn the artifacts exported from P2 into a compact, self-contained proof (proof.json).

Inputs (from extract.canton / export_db.sh):
  light_view_tree_0_0.bin       decrypted LightTransactionViewTree (versioned proto)
  crm_signed_protocol_message.bin  OR db/result_event.bin (raw sequenced event from P2's Postgres)
  topology/*.bin                signed topology transactions of the synchronizer store
Nothing here links Canton; it is plain protobuf walking + hashing.
"""
from __future__ import annotations

import hashlib
import json
import os
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import pb  # noqa: E402

PURPOSE = {"SubmitterMetadata": 5, "CommonMetadata": 6, "ParticipantMetadata": 7,
           "ViewCommonData": 8, "ViewParticipantData": 9, "MerkleTreeInnerNode": 3}


def be32(n: int) -> bytes:
    return n.to_bytes(4, "big")


def mh(d: bytes) -> bytes:  # sha256 multihash: 0x12 0x20 || digest
    return b"\x12\x20" + d


def leaf_hash(purpose: int, salt: bytes, data: bytes) -> bytes:
    return mh(hashlib.sha256(be32(purpose) + be32(len(salt)) + salt + be32(len(data)) + data).digest())


def inner_hash(children: list[bytes]) -> bytes:
    return mh(hashlib.sha256(be32(3) + be32(len(children)) + b"".join(children)).digest())


def salt_of(leaf_bytes: bytes) -> bytes:
    data, _ = pb.unwrap_versioned(leaf_bytes)
    salt_msg = pb.parse(pb.one(pb.parse(data), 1))  # every leaf has Salt as field 1
    return pb.one(salt_msg, 2)                      # Salt { hmac = 1; bytes salt = 2 }


class Node:
    """A node of the GenTransactionTree with its hash and, for the target, the path."""

    def __init__(self, h: bytes, kind: str, children=None, leaf=None):
        self.h, self.kind, self.children, self.leaf = h, kind, children or [], leaf


def blindable(bn: bytes, purpose_name: str | None, parse_inner):
    """BlindableNode { bytes unblinded = 1; bytes blinded_hash = 2; }"""
    m = pb.parse(bn)
    blinded = pb.one(m, 2)
    if blinded is not None:
        return Node(blinded, "blinded:" + (purpose_name or "inner"))
    unblinded = pb.one(m, 1)
    if purpose_name is not None:
        p = PURPOSE[purpose_name]
        s = salt_of(unblinded)
        return Node(leaf_hash(p, s, unblinded), purpose_name, leaf=(p, s, unblinded))
    return parse_inner(unblinded)


def merkle_seq_element(b: bytes, parse_data) -> Node:
    """MerkleSeqElement { BlindableNode first = 1; second = 2; data = 3; } (versioned)"""
    data, _ = pb.unwrap_versioned(b)
    m = pb.parse(data)
    if pb.one(m, 3) is not None:  # Singleton: inner node with one child
        kids = [blindable(pb.one(m, 3), None, parse_data)]
        kind = "MerkleSeq.Singleton"
    else:                          # Branch: inner node (first, second)
        kids = [blindable(pb.one(m, 1), None, lambda x: merkle_seq_element(x, parse_data)),
                blindable(pb.one(m, 2), None, lambda x: merkle_seq_element(x, parse_data))]
        kind = "MerkleSeq.Branch"
    return Node(inner_hash([k.h for k in kids]), kind, kids)


def merkle_seq_roots(ms: bytes, parse_data) -> list[Node]:
    """MerkleSeq { BlindableNode root_or_empty = 1; } -> zero or one subtree"""
    root = pb.one(pb.parse(ms), 1)
    if root is None:
        return []
    return [blindable(root, None, lambda x: merkle_seq_element(x, parse_data))]


def view_node(b: bytes) -> Node:
    """ViewNode { view_common_data = 1; view_participant_data = 2; MerkleSeq subviews = 3; } (versioned)"""
    data, _ = pb.unwrap_versioned(b)
    m = pb.parse(data)
    kids = [blindable(pb.one(m, 1), "ViewCommonData", None),
            blindable(pb.one(m, 2), "ViewParticipantData", None)]
    kids += merkle_seq_roots(pb.one(m, 3, b""), view_node)
    return Node(inner_hash([k.h for k in kids]), "TransactionView", kids)


def gen_transaction_tree(b: bytes) -> Node:
    """GenTransactionTree { submitter_metadata = 1; common_metadata = 2; participant_metadata = 3; MerkleSeq root_views = 4; }"""
    m = pb.parse(b)
    kids = [blindable(pb.one(m, 1), "SubmitterMetadata", None),
            blindable(pb.one(m, 2), "CommonMetadata", None),
            blindable(pb.one(m, 3), "ParticipantMetadata", None)]
    kids += merkle_seq_roots(pb.one(m, 4, b""), view_node)
    return Node(inner_hash([k.h for k in kids]), "GenTransactionTree", kids)


def find_paths(node: Node, kind: str, path=()):
    for i, k in enumerate(node.children):
        here = path + ((node, i),)
        if k.kind == kind and k.leaf is not None:
            yield k, here
        yield from find_paths(k, kind, here)


def proof_path(path) -> list[dict]:
    """Bottom-up list of levels: sibling multihashes and our position among the children."""
    levels = []
    for node, idx in reversed(path):
        levels.append({"node": node.kind, "index": idx,
                       "children": [None if j == idx else c.h.hex() for j, c in enumerate(node.children)]})
    return levels


# ---------------------------------------------------------------- confirmation result

def zstd_decompress(b: bytes) -> bytes:
    return subprocess.run(["zstd", "-d", "-c", "-q"], input=b, capture_output=True, check=True).stdout


def signed_protocol_messages_from_sequenced_event(ev: bytes):
    """SignedContent{content=1 (SequencedEvent, versioned), signatures=2} -> SequencedEvent.batch(5)
    -> CompressedBatch.compressed_envelopes(3) -> zstd -> EnvelopeWithoutRecipients{content=1, signatures=2}"""
    sc_data, _ = pb.unwrap_versioned(ev)
    sc = pb.parse(sc_data)
    se_data, _ = pb.unwrap_versioned(pb.one(sc, 1))
    se = pb.parse(se_data)
    batch = pb.parse(pb.one(se, 5))
    for env in pb.all_of(batch, 3):
        if env[:4] == b"\x28\xb5\x2f\xfd":
            env = zstd_decompress(env)
        e = pb.parse(env)
        sigs = pb.all_of(e, 2)
        if sigs:  # content is a TypedSignedProtocolMessageContent
            yield pb.one(e, 1), sigs


def parse_crm(content: bytes) -> dict:
    """TypedSignedProtocolMessageContent (versioned) { confirmation_result = 3 } -> ConfirmationResultMessage (versioned)"""
    data, ver = pb.unwrap_versioned(content)
    crm_bytes = pb.one(pb.parse(data), 3)
    if crm_bytes is None:
        return None
    d, v2 = pb.unwrap_versioned(crm_bytes)
    m = pb.parse(d)
    verdict = pb.parse(pb.one(m, 5))
    return {"psid": pb.one(m, 1).decode(), "view_type": pb.one(m, 2), "request_id_micros": pb.one(m, 3),
            "root_hash": pb.one(m, 4).hex(), "verdict": {1: "approve", 2: "participant_reject", 3: "mediator_reject"}[verdict[0][0]],
            "versions": [ver, v2]}


def parse_signature(b: bytes) -> dict:
    m = pb.parse(b)
    return {"format": pb.one(m, 1), "signature": pb.one(m, 2).hex(), "signed_by": pb.one(m, 3).decode(),
            "algorithm": pb.one(m, 4), "has_delegation": pb.one(m, 5) is not None}


# ---------------------------------------------------------------- topology

def main(out_dir: str, proof_file: str):
    tree_bytes = open(os.path.join(out_dir, "light_view_tree_0_0.bin"), "rb").read()
    ltvt, ltvt_ver = pb.unwrap_versioned(tree_bytes)
    root = gen_transaction_tree(pb.one(pb.parse(ltvt), 1))  # LightTransactionViewTree { GenTransactionTree tree = 1; ... }
    vpds = list(find_paths(root, "ViewParticipantData"))
    assert len(vpds) == 1, f"expected one unblinded ViewParticipantData, got {len(vpds)}"
    leaf, path = vpds[0]
    purpose, salt, data = leaf.leaf

    # (a) signed confirmation result: prefer the raw event from P2's DB (independent of the console)
    db_ev = os.path.join(out_dir, "db", "result_event.bin")
    src = db_ev if os.path.exists(db_ev) else os.path.join(out_dir, "result_sequenced_event.bin")
    found = []
    for content, sigs in signed_protocol_messages_from_sequenced_event(open(src, "rb").read()):
        crm = parse_crm(content)
        if crm and crm["root_hash"] == root.h.hex():
            found.append((content, sigs, crm))
    assert len(found) == 1, f"confirmation result for root {root.h.hex()} not found in {src}"
    content, sigs, crm = found[0]
    console_content = os.path.join(out_dir, "crm_content.bin")
    if os.path.exists(console_content):
        assert open(console_content, "rb").read() == content, "DB bytes differ from console export"

    topo_dir = os.path.join(out_dir, "topology")
    topology = [{"file": f, "hex": open(os.path.join(topo_dir, f), "rb").read().hex()}
                for f in sorted(os.listdir(topo_dir)) if f.endswith(".bin")]

    meta = dict(l.strip().split("=", 1) for l in open(os.path.join(out_dir, "result_meta.txt")) if "=" in l)
    proof = {
        "update_id": meta["update_id"],
        "contract_id": meta["contract_id"],
        "leaf": {"purpose": purpose, "salt": salt.hex(), "bytes": data.hex()},
        "path": proof_path(path),
        "confirmation_result": {"content": content.hex(), "signatures": [s.hex() for s in sigs], "source": os.path.relpath(src, out_dir)},
        "topology": topology,
        "_debug": {"computed_root": root.h.hex(), "parsed_result": crm,
                   "tree_shape": [(lvl["node"], len(lvl["children"])) for lvl in proof_path(path)]},
    }
    json.dump(proof, open(proof_file, "w"), indent=1)
    print(f"proof written to {proof_file}: leaf {len(data)} B, {len(proof['path'])} levels, "
          f"result content {len(content)} B, {len(sigs)} signatures; root {root.h.hex()}")


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "out",
         sys.argv[2] if len(sys.argv) > 2 else "out/proof.json")
