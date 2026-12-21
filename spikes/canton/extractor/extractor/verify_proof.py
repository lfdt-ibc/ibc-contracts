#!/usr/bin/env python3
"""Checks a /proof response without any Canton code: recomputes the transaction root hash from the
leaf, its salt and the Merkle path, compares it with the root hash inside the content the mediator
signed, and verifies the mediator signatures with the keys from /mediators (or the proof).

Usage: verify_proof.py proof.json [mediators.json]
"""
import hashlib
import json
import struct
import sys

from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec

SHA256_MULTIHASH_PREFIX = bytes([0x12, 0x20])  # Hash.getCryptographicEvidence: algorithm, length


def canton_hash(purpose: int, data: bytes) -> bytes:
    return SHA256_MULTIHASH_PREFIX + hashlib.sha256(struct.pack(">i", purpose) + data).digest()


def leaf_hash(leaf: dict) -> bytes:
    salt, body = bytes.fromhex(leaf["salt"]), bytes.fromhex(leaf["bytes"])
    data = struct.pack(">i", len(salt)) + salt + struct.pack(">i", len(body)) + body
    return canton_hash(leaf["hashPurpose"], data)


def main() -> None:
    proof = json.load(open(sys.argv[1]))
    groups = (
        json.load(open(sys.argv[2]))["mediatorGroups"]
        if len(sys.argv) > 2
        else proof["verdict"]["mediatorGroupsAtRequest"]
    )

    # 1. Leaves hash to what the extractor says, and the leaf really contains the contract id.
    for name in ("leaf", "viewCommonData", "commonMetadata"):
        assert leaf_hash(proof[name]).hex() == proof[name]["hash"], f"{name} hash mismatch"
    assert bytes.fromhex(proof["contractId"]) in bytes.fromhex(proof["leaf"]["bytes"]), "contract id not in leaf"

    # 2. Fold the Merkle path bottom-up: each step lists all child hashes of an inner node.
    current = leaf_hash(proof["leaf"])
    for step in reversed(proof["merklePath"]):
        children = [bytes.fromhex(c) for c in step["children"]]
        assert children[step["index"]] == current, "path does not continue at the given index"
        current = canton_hash(
            proof["innerNodeHashPurpose"], struct.pack(">i", len(children)) + b"".join(children)
        )
    assert current.hex() == proof["rootHash"] == proof["updateId"], "root hash mismatch"
    top, view = proof["merklePath"][0], proof["merklePath"][-1]
    assert top["children"][1] == proof["commonMetadata"]["hash"], "common metadata is not child 1 of the root"
    assert view["children"][0] == proof["viewCommonData"]["hash"], "view common data is not child 0 of the view"

    # 3. The signed content names that root hash, and the signatures are the mediators'.
    verdict = proof["verdict"]
    signed = bytes.fromhex(verdict["signedContent"])
    assert current in signed, "signed content does not contain the root hash"
    signed_hash = canton_hash(verdict["signedContentHashPurpose"], signed)
    assert signed_hash.hex() == verdict["signedHash"]
    group = next(g for g in groups if g["index"] == verdict["mediatorGroup"])
    keys = {k["fingerprint"]: k for k in group["keys"]}
    valid = set()
    for sig in verdict["signatures"]:
        key = keys.get(sig["signedBy"])
        if key is None:
            continue
        assert sig["algorithm"] == "SIGNING_ALGORITHM_SPEC_EC_DSA_SHA_384", sig["algorithm"]
        public_key = serialization.load_der_public_key(bytes.fromhex(key["publicKey"]))
        public_key.verify(bytes.fromhex(sig["signature"]), signed_hash, ec.ECDSA(hashes.SHA384()))
        valid.add(key["mediator"])
    assert len(valid) >= group["threshold"], f"{len(valid)} valid signatures, need {group['threshold']}"

    print(f"OK root={current.hex()} pathDepth={len(proof['merklePath'])} "
          f"signatures={len(valid)}/{group['threshold']} verdict={verdict['kind']}")


if __name__ == "__main__":
    main()
