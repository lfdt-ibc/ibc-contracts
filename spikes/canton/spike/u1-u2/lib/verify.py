#!/usr/bin/env python3
"""Standalone U2 verifier (no Canton code). Exit code 0 = proof accepted, 1 = rejected (prints the failing check).

Trusted inputs (light-client state): mediator group from topology, core and ift party ids, Commitment template id.
Untrusted inputs: everything else in proof.json (leaves, path, signatures, result content)."""
from __future__ import annotations

import hashlib
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import pb  # noqa: E402
import spike_verify as sv  # noqa: E402  (topology parsing + ECDSA verification from the first spike)

CHECKS = []


def ok(name, msg):
    CHECKS.append(name)
    print(f"  OK   [{name}] {msg}")


FAILED = []
ALL = os.environ.get("ALL_CHECKS") == "1"   # ALL_CHECKS=1: keep going after a failure to show every check that catches it


class _Stop(Exception):
    pass


def fail(name, msg):
    print(f"  FAIL [{name}] {msg}")
    FAILED.append(name)
    if not ALL:
        print("REJECTED")
        sys.exit(1)


def be32(n): return n.to_bytes(4, "big")
def mh(d): return b"\x12\x20" + d
def leaf_hash(purpose, salt, data): return mh(hashlib.sha256(be32(purpose) + be32(len(salt)) + salt + be32(len(data)) + data).digest())


def inner(children): return mh(hashlib.sha256(be32(3) + be32(len(children)) + b"".join(children)).digest())


def embedded_salt(leaf: bytes) -> bytes:
    return pb.one(pb.parse(pb.one(pb.parse(pb.unwrap_versioned(leaf)[0]), 1)), 2)


def varints(b):
    out, i = [], 0
    while i < len(b):
        v, i = pb.read_varint(b, i)
        out.append(v)
    return out


def main(proof_path: str):
    p = json.load(open(proof_path))
    exp = p["expected"]
    print(f"verifying {p['case']}")

    # 1. leaves: ViewParticipantData (purpose 9) and the ViewCommonData (purpose 8) of the same view
    vpd_salt, vpd = bytes.fromhex(p["vpd"]["salt"]), bytes.fromhex(p["vpd"]["bytes"])
    vcd_salt, vcd = bytes.fromhex(p["vcd"]["salt"]), bytes.fromhex(p["vcd"]["bytes"])
    if embedded_salt(vpd) != vpd_salt or embedded_salt(vcd) != vcd_salt: fail("salts", "salt differs from the one inside the leaf")
    vpd_inner, vpd_ver = pb.unwrap_versioned(vpd)
    vcd_inner, vcd_ver = pb.unwrap_versioned(vcd)
    if (vpd_ver, vcd_ver) != (32, 30): fail("versions", f"unexpected leaf versions VPD v{vpd_ver} VCD v{vcd_ver}")
    h = leaf_hash(9, vpd_salt, vpd)
    ok("leaf", f"VPD v{vpd_ver} {len(vpd)} B, VCD v{vcd_ver} {len(vcd)} B")

    # 2. Merkle path; the first level is the view node whose children are [VCD, VPD, subviews?]
    lvl0 = p["path"][0]
    if lvl0["index"] != 1 or len(lvl0["children"]) < 2 or len(lvl0["children"]) > 3: fail("view-node", "first level is not a TransactionView node")
    if bytes.fromhex(lvl0["children"][0]) != leaf_hash(8, vcd_salt, vcd): fail("view-node", "ViewCommonData is not the sibling of the VPD")
    for lvl in p["path"]:
        if sum(c is None for c in lvl["children"]) != 1 or lvl["children"][lvl["index"]] is not None: fail("path", "malformed level")
        h = inner([h if c is None else bytes.fromhex(c) for c in lvl["children"]])
    ok("path", f"{len(p['path'])} levels, arities {[len(l['children']) for l in p['path']]} -> root {h.hex()[:20]}..")

    # 3. confirmation result + mediator signatures
    content = bytes.fromhex(p["confirmation_result"]["content"])
    crm = pb.parse(pb.unwrap_versioned(pb.one(pb.parse(pb.unwrap_versioned(content)[0]), 3))[0])
    if pb.one(crm, 4) != h: fail("root", "Merkle root != ConfirmationResultMessage.root_hash")
    if h.hex() != p["update_id"]: fail("root", "root != update_id")
    if pb.parse(pb.one(crm, 5))[0][0] != 1 or pb.one(crm, 2) != 1: fail("verdict", "not an approved transaction")
    ok("result", "root == result.root_hash == update_id; Approve; TransactionViewType")
    topo = [sv.parse_topology_tx(bytes.fromhex(t["hex"])) for t in p["topology"]]
    sync_uid = pb.one(crm, 1).decode().rsplit("::", 1)[0]
    mds = max((t for t in topo if t["kind"] == "MediatorSynchronizerState" and t["synchronizer_id"] == sync_uid and t["group"] == 0), key=lambda t: t["serial"])
    active = ["MED::" + a for a in mds["active"]]
    keys = {k["fingerprint"]: (t["member"], k) for t in topo if t["kind"] == "OwnerToKeyMapping" and t["member"] in active for k in t["signing_keys"] if 4 in k["usage"]}
    msg = sv.digest(38, content)
    signers = set()
    for sb in p["confirmation_result"]["signatures"]:
        s = sv.parse_signature(bytes.fromhex(sb))
        if s["signed_by"] in keys and s["delegation"] is None and sv.verify_sig(keys[s["signed_by"]][1], s["algo"], s["sig"], msg):
            signers.add(keys[s["signed_by"]][0])
    if len(signers) < mds["threshold"]: fail("mediators", f"{len(signers)} valid mediator signatures < threshold {mds['threshold']}")
    ok("mediators", f"{len(signers)}/{len(active)} mediators signed, threshold {mds['threshold']}")

    # 4. the created contract
    vpdm = pb.parse(vpd_inner)
    if pb.one(vpdm, 8, 0): fail("rollback", "view is rolled back")
    created = pb.all_of(vpdm, 3)
    if p["created_index"] >= len(created): fail("created", "created_index out of range")
    ccm = pb.parse(created[p["created_index"]])
    if pb.one(ccm, 2, 0): fail("created", "contract is consumed within the same view (not active)")
    fat = pb.parse(pb.one(pb.parse(pb.one(ccm, 1)), 2))
    tid = pb.parse(pb.one(fat, 3))
    template = (pb.one(tid, 1).decode(), ".".join(x.decode() for x in pb.all_of(tid, 2)), ".".join(x.decode() for x in pb.all_of(tid, 3)))
    if template != (exp["package_id"], exp["module"], exp["entity"]): fail("template", f"template {template[1]}:{template[2]}@{template[0][:12]} != expected {exp['module']}:{exp['entity']}")
    ok("template", f"{template[1]}:{template[2]} @ {template[0][:16]}..")
    signatories = [x.decode() for x in pb.all_of(fat, 5)]   # FatContractInstance.non_maintainer_signatories (no key => all signatories)
    stakeholders = [x.decode() for x in pb.all_of(fat, 6)]  # non_signatory_stakeholders
    if not {exp["core"], exp["ift"]} <= set(signatories): fail("signatories", f"signatories {[s.split('::')[0] for s in signatories]} do not include core AND ift")
    ok("signatories", f"{[s.split('::')[0] for s in signatories]} (FatContractInstance field 5); observers {[s.split('::')[0] for s in stakeholders]}")
    fields = pb.all_of(pb.parse(pb.one(pb.parse(pb.one(fat, 4)), 13)), 1)  # create_arg: Value.record.fields (positional)
    vals = [pb.parse(pb.one(pb.parse(f), 1))[0] for f in fields]
    core_v, sender_v, _relayer_v, path_v, value_v = [v[2].decode() for v in vals]
    if core_v != exp["core"] or sender_v != exp["ift"]: fail("fields", "core/sender fields do not match")
    if path_v != exp["path_hex"]: fail("path", f"path {path_v} != expected {exp['path_hex']}")
    if value_v != exp["value_hex"]: fail("value", f"value {value_v} != expected {exp['value_hex']}")
    ok("payload", f"path={bytes.fromhex(path_v)!r} value=0x{value_v}")

    # 5. ift is a confirming party (weight >= 1) of this view (ViewCommonData.quorums)
    vcdm = pb.parse(vcd_inner)
    informees = [x.decode() for x in pb.all_of(vcdm, 2)]
    if exp["ift"] not in informees:
        fail("quorum", "ift is not an informee of the view")
        ift_idx = -1
    else:
        ift_idx = informees.index(exp["ift"])
    found = []
    for qb in pb.all_of(vcdm, 3):
        q = pb.parse(qb)
        weights = [(pb.one(pb.parse(pw), 1, 0), pb.one(pb.parse(pw), 2, 0)) for pw in pb.all_of(q, 1)]  # proto3: 0 values omitted
        w_ift = sum(w for i, w in weights if i == ift_idx)
        total, threshold = sum(w for _, w in weights), pb.one(q, 2, 0)
        # ift's approval is NECESSARY for this quorum: the others alone cannot reach the threshold
        if w_ift >= 1 and total - w_ift < threshold:
            found.append({"ift_weight": w_ift, "others": total - w_ift, "threshold": threshold})
    if not found: fail("quorum", "no quorum of the view requires ift's approval")
    ok("quorum", f"ift required by {found}; informees {[i.split('::')[0] for i in informees]}")
    if FAILED:
        print(f"REJECTED by checks: {FAILED}")
        sys.exit(1)
    print("ACCEPTED")


if __name__ == "__main__":
    main(sys.argv[1])