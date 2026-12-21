#!/usr/bin/env python3
"""Standalone verifier: checks a proof.json without Canton.

Checks, in order:
  1. leaf hash of the ViewParticipantData   = SHA256(BE32 9 | BE32 |salt| | salt | BE32 |bytes| | bytes)
  2. Merkle path to the root                 inner = SHA256(BE32 3 | BE32 n | child multihashes)
  3. root == ConfirmationResultMessage.root_hash == update_id
  4. verdict == Approve, view_type == TransactionViewType, psid / mediator group from topology
  5. >= threshold distinct active mediators of the group signed SHA256(BE32 38 | content) (as multihash),
     each with the key their OwnerToKeyMapping lists, fingerprint == signed_by
  6. decode the created contract from the leaf bytes and print its fields and their byte offsets
  7. (bonus) topology transaction signatures: every exported signed topology tx verifies, and the
     mediator group / mediator key transactions are signed by keys delegated in the namespace
The only dependency is 'cryptography' (ECDSA verification); hashing and protobuf walking are hand-written.
"""
from __future__ import annotations

import hashlib
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import pb  # noqa: E402
from cryptography.exceptions import InvalidSignature  # noqa: E402
from cryptography.hazmat.primitives import hashes  # noqa: E402
from cryptography.hazmat.primitives.asymmetric import ec  # noqa: E402
from cryptography.hazmat.primitives.serialization import load_der_public_key  # noqa: E402

KEY_SPEC = {1: "EC-Curve25519", 2: "EC-P256", 3: "EC-P384", 4: "EC-Secp256k1"}
ALGO = {1: "Ed25519", 2: "EC-DSA-SHA256", 3: "EC-DSA-SHA384"}
HASH_FOR_ALGO = {2: hashes.SHA256(), 3: hashes.SHA384()}


def be32(n): return n.to_bytes(4, "big")
def mh(d): return b"\x12\x20" + d
def digest(purpose: int, data: bytes) -> bytes: return mh(hashlib.sha256(be32(purpose) + data).digest())
def fingerprint(spki_der: bytes) -> str: return digest(12, spki_der).hex()  # HashPurpose.PublicKeyFingerprint


def ok(msg): print(f"  OK   {msg}")


def fail(msg):
    print(f"  FAIL {msg}")
    sys.exit(1)


# ------------------------------------------------------------------ topology parsing

def parse_signature(b: bytes) -> dict:
    m = pb.parse(b)
    return {"format": pb.one(m, 1, 0), "sig": pb.one(m, 2), "signed_by": pb.one(m, 3, b"").decode(),
            "algo": pb.one(m, 4, 0), "delegation": pb.one(m, 5)}


def parse_signing_key(b: bytes) -> dict:
    """SigningPublicKey { format = 2; bytes public_key = 3; repeated usage = 5; key_spec = 6 }"""
    m = pb.parse(b)
    der = pb.one(m, 3)
    usage = []
    for u in pb.all_of(m, 5):  # packed repeated enum (or unpacked varints)
        if isinstance(u, int):
            usage.append(u)
        else:
            i = 0
            while i < len(u):
                v, i = pb.read_varint(u, i)
                usage.append(v)
    return {"der": der, "spec": KEY_SPEC.get(pb.one(m, 6, 0)), "usage": usage, "fingerprint": fingerprint(der)}


def parse_topology_tx(b: bytes) -> dict:
    stx_data, _ = pb.unwrap_versioned(b)
    stx = pb.parse(stx_data)
    tx_bytes = pb.one(stx, 1)
    tx_data, _ = pb.unwrap_versioned(tx_bytes)
    tx = pb.parse(tx_data)
    mapping = pb.parse(pb.one(tx, 3))
    code, mbytes = mapping[0][0], mapping[0][2]
    mm = pb.parse(mbytes)
    out = {"op": pb.one(tx, 1, 0), "serial": pb.one(tx, 2, 0), "code": code, "tx_bytes": tx_bytes,
           "hash": digest(11, tx_bytes),  # HashPurpose.TopologyTransactionSignature
           "signatures": [parse_signature(s) for s in pb.all_of(stx, 2)],
           "multi": [(pb.all_of(pb.parse(x), 1), [parse_signature(s) for s in pb.all_of(pb.parse(x), 2)]) for x in pb.all_of(stx, 4)],
           "proposal": bool(pb.one(stx, 3, 0))}
    if code == 1:    # NamespaceDelegation { namespace = 1; SigningPublicKey target_key = 2; restriction 4/5/6 }
        out.update(kind="NamespaceDelegation", namespace=pb.one(mm, 1).decode(), target=parse_signing_key(pb.one(mm, 2)),
                   restriction={4: "all", 5: "all-but-nsd", 6: "specific"}.get(next((f for f, _, _ in mm if f in (4, 5, 6)), 0)))
    elif code == 3:  # DecentralizedNamespaceDefinition { decentralized_namespace = 1; threshold = 2; owners = 3 }
        out.update(kind="DecentralizedNamespaceDefinition", namespace=pb.one(mm, 1).decode(), threshold=pb.one(mm, 2),
                   owners=[o.decode() for o in pb.all_of(mm, 3)])
    elif code == 4:  # OwnerToKeyMapping { member = 1; repeated PublicKey public_keys = 2 }
        keys = []
        for pk in pb.all_of(mm, 2):
            s = pb.one(pb.parse(pk), 1)  # PublicKey { signing_public_key = 1; encryption_public_key = 2 }
            if s is not None:
                keys.append(parse_signing_key(s))
        out.update(kind="OwnerToKeyMapping", member=pb.one(mm, 1).decode(), signing_keys=keys)
    elif code == 12:  # MediatorSynchronizerState { synchronizer_id = 1; group = 2; threshold = 3; active = 4; observers = 5 }
        out.update(kind="MediatorSynchronizerState", synchronizer_id=pb.one(mm, 1).decode(), group=pb.one(mm, 2, 0),
                   threshold=pb.one(mm, 3), active=[a.decode() for a in pb.all_of(mm, 4)])
    else:
        out["kind"] = f"code{code}"
    return out


def verify_sig(key: dict, algo: int, sig: bytes, message: bytes) -> bool:
    """Canton's JCE provider: java.security.Signature(SHAxxxwithECDSA).update(message) -> DER signature."""
    if key["spec"] not in ("EC-Secp256k1", "EC-P256", "EC-P384") or algo not in HASH_FOR_ALGO:
        raise NotImplementedError(f"{key['spec']} / {ALGO.get(algo)}")
    try:
        load_der_public_key(key["der"]).verify(sig, message, ec.ECDSA(HASH_FOR_ALGO[algo]))
        return True
    except InvalidSignature:
        return False


# ------------------------------------------------------------------ contract payload

def decode_value(b: bytes):
    """com.digitalasset.daml.lf.value.Value (subset)"""
    f, _, v = pb.parse(b)[0]
    if f == 7: return ("party", v.decode())
    if f == 8: return ("text", v.decode())
    if f == 13: return ("record", [decode_value(pb.one(pb.parse(fld), 1)) for fld in pb.all_of(pb.parse(v), 1)])
    return (f"field{f}", v)


def decode_contract(leaf_bytes: bytes, template_fields: list[str]):
    """Leaf = versioned ViewParticipantData; created_core = 3 -> CreatedContract { bytes contract = 1 }
    -> lf Versioned { version = 1; payload = 2 } -> FatContractInstance { contract_id = 1; package_name = 2;
    template_id = 3; bytes create_arg = 4; ... } -> Value { record = 13 } -> Record { repeated Field fields = 1 }"""
    vpd, vpd_ver = pb.unwrap_versioned(leaf_bytes)
    base = pb.field_offset(leaf_bytes, 1)[0]                      # offset of ViewParticipantData inside the leaf
    created = pb.all_of(pb.parse(vpd), 3)
    assert len(created) == 1
    cc_off = base + pb.field_offset(vpd, 3)[0]
    contract = pb.one(pb.parse(created[0]), 1)
    c_off = cc_off + pb.field_offset(created[0], 1)[0]
    versioned = pb.parse(contract)
    lf_version, fat = pb.one(versioned, 1).decode(), pb.one(versioned, 2)
    fat_off = c_off + pb.field_offset(contract, 2)[0]
    fm = pb.parse(fat)
    tid = pb.parse(pb.one(fm, 3))
    template = f"{pb.one(tid, 1).decode()}:{'.'.join(x.decode() for x in pb.all_of(tid, 2))}:{'.'.join(x.decode() for x in pb.all_of(tid, 3))}"
    arg = pb.one(fm, 4)
    arg_off = fat_off + pb.field_offset(fat, 4)[0]
    value, val_off = arg, arg_off  # create_arg is a plain lf Value (record with positional, unlabelled fields)
    kind, fields = decode_value(value)
    assert kind == "record" and len(fields) == len(template_fields)
    named = dict(zip(template_fields, (v for _, v in fields)))
    offsets = {}
    for name, (_, v) in zip(template_fields, fields):
        enc = v.encode()
        idx = leaf_bytes.find(enc, val_off)
        offsets[name] = (idx, len(enc))
    return {"vpd_version": vpd_ver, "lf_version": lf_version, "contract_id": pb.one(fm, 1).hex(), "package_name": pb.one(fm, 2).decode(),
            "template": template, "fields": named, "offsets": offsets, "create_arg_offset": val_off,
            "signatories": [x.decode() for x in pb.all_of(fm, 5)], "stakeholders": [x.decode() for x in pb.all_of(fm, 6)]}


# ------------------------------------------------------------------ main checks

def main(proof_path: str):
    p = json.load(open(proof_path))
    print(f"verifying {proof_path}")

    # 1. leaf
    leaf = p["leaf"]
    salt, data = bytes.fromhex(leaf["salt"]), bytes.fromhex(leaf["bytes"])
    if leaf["purpose"] != 9: fail("leaf is not a ViewParticipantData")
    embedded_salt = pb.one(pb.parse(pb.one(pb.parse(pb.unwrap_versioned(data)[0]), 1)), 2)
    if embedded_salt != salt: fail("salt in proof differs from the salt inside the leaf bytes")
    h = mh(hashlib.sha256(be32(9) + be32(len(salt)) + salt + be32(len(data)) + data).digest())
    ok(f"leaf hash {h.hex()} ({len(data)} B leaf, {len(salt)} B salt)")

    # 2. path
    for lvl in p["path"]:
        kids = [h if c is None else bytes.fromhex(c) for c in lvl["children"]]
        if sum(c is None for c in lvl["children"]) != 1 or lvl["children"][lvl["index"]] is not None: fail("bad path level")
        h = mh(hashlib.sha256(be32(3) + be32(len(kids)) + b"".join(kids)).digest())
    root = h
    ok(f"Merkle path ({len(p['path'])} levels, arities {[len(l['children']) for l in p['path']]}) -> root {root.hex()}")

    # 3/4. confirmation result
    content = bytes.fromhex(p["confirmation_result"]["content"])
    tspmc, v1 = pb.unwrap_versioned(content)
    crm_b, v2 = pb.unwrap_versioned(pb.one(pb.parse(tspmc), 3))
    crm = pb.parse(crm_b)
    psid, view_type, request_id, root_hash, verdict = (pb.one(crm, 1).decode(), pb.one(crm, 2), pb.one(crm, 3), pb.one(crm, 4), pb.parse(pb.one(crm, 5)))
    if root_hash != root: fail(f"root mismatch: result says {root_hash.hex()}")
    ok("root == ConfirmationResultMessage.root_hash")
    if root.hex() != p["update_id"]: fail("root != update_id")
    ok(f"root == update_id {p['update_id']}")
    if verdict[0][0] != 1: fail(f"verdict is not Approve: {verdict}")
    ok("verdict == Approve")
    if view_type != 1: fail("view type is not TransactionViewType")
    ok(f"view_type == TransactionViewType, request_id={request_id}, psid={psid}")

    # topology: mediator group + keys
    topo = [parse_topology_tx(bytes.fromhex(t["hex"])) | {"file": t["file"]} for t in p["topology"]]
    sync_uid = psid.rsplit("::", 1)[0]
    mds = [t for t in topo if t["kind"] == "MediatorSynchronizerState" and t["synchronizer_id"] == sync_uid and t["group"] == 0 and not t["proposal"]]
    mds = max(mds, key=lambda t: t["serial"])
    threshold = mds["threshold"]
    # MediatorSynchronizerState lists mediator UIDs ("mediator1::<ns>"); OwnerToKeyMapping members are "MED::mediator1::<ns>"
    active = ["MED::" + a if not a.startswith("MED::") else a for a in mds["active"]]
    print(f"         active mediators: {active}")
    ok(f"mediator group 0 from topology ({mds['file']}): threshold={threshold}, active={len(active)}")
    keys = {}  # fingerprint -> (member, key)
    for t in topo:
        if t["kind"] == "OwnerToKeyMapping" and t["member"] in active and not t["proposal"]:
            for k in t["signing_keys"]:
                keys[k["fingerprint"]] = (t["member"], k)

    # 5. mediator signatures
    msg = digest(38, content)  # HashPurpose.SignedProtocolMessageSignature, then the 34-byte multihash is what is signed
    signers = set()
    for sb in p["confirmation_result"]["signatures"]:
        s = parse_signature(bytes.fromhex(sb))
        if s["delegation"] is not None: fail("session-key delegation not handled by this spike")
        if s["signed_by"] not in keys: fail(f"signature by unknown key {s['signed_by']}")
        member, key = keys[s["signed_by"]]
        if 4 not in key["usage"]: fail(f"key {s['signed_by']} lacks SIGNING_KEY_USAGE_PROTOCOL: {key['usage']}")
        if not verify_sig(key, s["algo"], s["sig"], msg): fail(f"bad signature by {member}")
        signers.add(member)
        ok(f"{ALGO[s['algo']]} signature by {member.split('::')[1]} key {s['signed_by'][:16]}.. ({key['spec']}, {len(s['sig'])} B DER)")
    if len(signers) < threshold: fail(f"only {len(signers)} of {threshold} mediators signed")
    ok(f"{len(signers)} distinct active mediators >= threshold {threshold}")

    # 6. payload
    c = decode_contract(data, ["owner", "relayer", "path", "value"])
    ok(f"created contract {c['template']} (package {c['package_name']}, LF {c['lf_version']})")
    for k, v in c["fields"].items():
        off, n = c["offsets"][k]
        print(f"         {k:8s} = {v!r}  @ leaf bytes [{off}, {off + n})")
    print(f"         contract id (binary) {c['contract_id'][:20]}.., expected {p['contract_id'][:20]}..")
    if c["contract_id"] != p["contract_id"]: fail("contract id mismatch")
    ok("contract id in leaf == contract id reported by the Ledger API")

    # 7. bonus: topology signatures
    print("topology transactions (bonus):")
    ns_keys = {}  # namespace -> list of keys delegated in it
    for t in topo:
        if t["kind"] == "NamespaceDelegation":
            ns_keys.setdefault(t["namespace"], []).append(t["target"])
    all_keys = {k["fingerprint"]: k for ks in ns_keys.values() for k in ks}
    for t in topo:
        if t["kind"] == "OwnerToKeyMapping":
            for k in t["signing_keys"]:
                all_keys.setdefault(k["fingerprint"], k)
    bad = 0
    for t in topo:
        for s in t["signatures"]:
            k = all_keys.get(s["signed_by"])
            if k is None or not verify_sig(k, s["algo"], s["sig"], t["hash"]):
                bad += 1
                print(f"  FAIL topology sig {t['file']} by {s['signed_by'][:16]}")
        for hashes_, sigs in t["multi"]:
            if t["hash"] not in hashes_: bad += 1
            combined = mh(hashlib.sha256(be32(55) + be32(len(hashes_)) + b"".join(be32(len(x)) + x for x in sorted(hashes_))).digest())
            for s in sigs:
                k = all_keys.get(s["signed_by"])
                if k is None or not verify_sig(k, s["algo"], s["sig"], combined):
                    bad += 1
                    print(f"  FAIL topology multi-sig {t['file']} by {s['signed_by'][:16]}")
    nsig = sum(len(t["signatures"]) + sum(len(s) for _, s in t["multi"]) for t in topo)
    if bad: fail(f"{bad} topology signatures failed")
    ok(f"all {nsig} signatures on {len(topo)} topology transactions verify")
    dnd = [t for t in topo if t["kind"] == "DecentralizedNamespaceDefinition" and t["namespace"] == sync_uid.split("::")[1]]
    auth = dnd[0]["owners"] if dnd else [sync_uid.split("::")[1]]
    mds_signers = {s["signed_by"] for s in mds["signatures"]}
    owner_keys = {k["fingerprint"] for o in auth for k in ns_keys.get(o, [])}
    if not mds_signers & owner_keys: fail("MediatorSynchronizerState not signed by a synchronizer owner key")
    ok(f"MediatorSynchronizerState signed by synchronizer-owner namespace key(s) (decentralized namespace owners {[o[:12] for o in auth]}, threshold {dnd[0]['threshold'] if dnd else 1})")
    for m in active:
        o2k = [t for t in topo if t["kind"] == "OwnerToKeyMapping" and t["member"] == m][0]
        ns = m.split("::")[2]
        signers_ = {s["signed_by"] for s in o2k["signatures"]}
        need = {k["fingerprint"] for k in o2k["signing_keys"]}
        nskeys = {k["fingerprint"] for k in ns_keys.get(ns, [])}
        if not (signers_ & nskeys) or not need <= signers_: fail(f"OwnerToKeyMapping of {m} lacks namespace or proof-of-possession signatures")
        root_nsd = [t for t in topo if t["kind"] == "NamespaceDelegation" and t["namespace"] == ns][0]
        if root_nsd["target"]["fingerprint"] != ns: fail("namespace root key fingerprint != namespace")
    ok("each mediator OwnerToKeyMapping is signed by its namespace root key (fingerprint == namespace) and by each listed key")
    print("ALL CHECKS PASSED")


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "out/proof.json")