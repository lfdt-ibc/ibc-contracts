#!/usr/bin/env python3
"""Reproduce, in plain Python integers, exactly what a Solidity verifier would compute for the mediator signatures:

  h1     = sha256(uint32(38) ++ content)            // HashPurpose.SignedProtocolMessageSignature
  digest = sha256(0x1220 ++ h1)                      // ECDSA-SHA256 over the 34-byte multihash Canton signs
  (r, s) = DER-decode(signature)
  addr   = ecrecover(digest, v, r, s) for v in {27, 28}; accept if it equals the mediator key's address

The expected address is keccak256(X || Y)[12:] of the secp256k1 key from the mediator's OwnerToKeyMapping.
No third-party code: secp256k1 point arithmetic and Keccak-256 are implemented below.
Also writes foundry/test/fixture.json for the Foundry test.
"""
from __future__ import annotations

import hashlib
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import verify  # noqa: E402  (reuses protobuf/topology parsing only)

# ---- secp256k1
P = 2**256 - 2**32 - 977
N = 0xFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFEBAAEDCE6AF48A03BBFD25E8CD0364141
G = (0x79BE667EF9DCBBAC55A06295CE870B07029BFCDB2DCE28D959F2815B16F81798,
     0x483ADA7726A3C4655DA4FBFC0E1108A8FD17B448A68554199C47D08FFB10D4B8)


def add(a, b):
    if a is None: return b
    if b is None: return a
    if a[0] == b[0] and (a[1] + b[1]) % P == 0: return None
    lam = ((3 * a[0] * a[0]) * pow(2 * a[1], -1, P) if a == b else (b[1] - a[1]) * pow(b[0] - a[0], -1, P)) % P
    x = (lam * lam - a[0] - b[0]) % P
    return (x, (lam * (a[0] - x) - a[1]) % P)


def mul(k, pt):
    out = None
    while k:
        if k & 1: out = add(out, pt)
        pt, k = add(pt, pt), k >> 1
    return out


def ecrecover(z: int, v: int, r: int, s: int):
    """Same math as the 0x01 precompile: R from (r, parity v-27), Q = r^-1 (sR - zG)."""
    if not (0 < r < N and 0 < s < N and v in (27, 28)): return None
    y2 = (pow(r, 3, P) + 7) % P
    y = pow(y2, (P + 1) // 4, P)
    if y * y % P != y2: return None
    if y % 2 != v - 27: y = P - y
    R = (r, y)
    rinv = pow(r, -1, N)
    return mul(rinv, add(mul(s, R), mul((-z) % N, G)))


# ---- keccak-256 (original Keccak padding, as in Ethereum)
RC = [0x0000000000000001, 0x0000000000008082, 0x800000000000808A, 0x8000000080008000, 0x000000000000808B, 0x0000000080000001,
      0x8000000080008081, 0x8000000000008009, 0x000000000000008A, 0x0000000000000088, 0x0000000080008009, 0x000000008000000A,
      0x000000008000808B, 0x800000000000008B, 0x8000000000008089, 0x8000000000008003, 0x8000000000008002, 0x8000000000000080,
      0x000000000000800A, 0x800000008000000A, 0x8000000080008081, 0x8000000000008080, 0x0000000080000001, 0x8000000080008008]
ROT = [[0, 36, 3, 41, 18], [1, 44, 10, 45, 2], [62, 6, 43, 15, 61], [28, 55, 25, 21, 56], [27, 20, 39, 8, 14]]
M64 = (1 << 64) - 1


def keccak_f(A):
    for rc in RC:
        C = [A[x][0] ^ A[x][1] ^ A[x][2] ^ A[x][3] ^ A[x][4] for x in range(5)]
        D = [C[(x - 1) % 5] ^ (((C[(x + 1) % 5] << 1) | (C[(x + 1) % 5] >> 63)) & M64) for x in range(5)]
        A = [[A[x][y] ^ D[x] for y in range(5)] for x in range(5)]
        B = [[0] * 5 for _ in range(5)]
        for x in range(5):
            for y in range(5):
                r = ROT[x][y]
                B[y][(2 * x + 3 * y) % 5] = ((A[x][y] << r) | (A[x][y] >> (64 - r))) & M64 if r else A[x][y]
        A = [[B[x][y] ^ ((~B[(x + 1) % 5][y]) & B[(x + 2) % 5][y]) for y in range(5)] for x in range(5)]
        A[0][0] ^= rc
    return A


def keccak256(data: bytes) -> bytes:
    rate = 136
    msg = bytearray(data) + b"\x01" + b"\x00" * ((-len(data) - 2) % rate) + b"\x80"
    if len(msg) % rate: raise AssertionError
    A = [[0] * 5 for _ in range(5)]
    for off in range(0, len(msg), rate):
        for i in range(rate // 8):
            A[i % 5][i // 5] ^= int.from_bytes(msg[off + 8 * i: off + 8 * i + 8], "little")
        A = keccak_f(A)
    return b"".join(A[i % 5][i // 5].to_bytes(8, "little") for i in range(4))


def address_of(pt) -> str:
    return "0x" + keccak256(pt[0].to_bytes(32, "big") + pt[1].to_bytes(32, "big"))[12:].hex()


def der_to_rs(sig: bytes):
    assert sig[0] == 0x30 and sig[2] == 0x02
    lr = sig[3]
    r = int.from_bytes(sig[4:4 + lr], "big")
    assert sig[4 + lr] == 0x02
    ls = sig[5 + lr]
    s = int.from_bytes(sig[6 + lr: 6 + lr + ls], "big")
    return r, s


def spki_point(der: bytes):
    """secp256k1 SubjectPublicKeyInfo: the last 65 bytes are the uncompressed point 04 || X || Y."""
    assert der[-65] == 0x04, "expected uncompressed point"
    return int.from_bytes(der[-64:-32], "big"), int.from_bytes(der[-32:], "big")


def main(proof_path: str, fixture_out: str | None):
    assert keccak256(b"").hex() == "c5d2460186f7233c927e7db2dcc703c0e500b653ca82273b7bfad8045d85a470"
    p = json.load(open(proof_path))
    content = bytes.fromhex(p["confirmation_result"]["content"])
    h1 = hashlib.sha256((38).to_bytes(4, "big") + content).digest()
    digest = hashlib.sha256(b"\x12\x20" + h1).digest()
    z = int.from_bytes(digest, "big")
    print(f"content {len(content)} B\nh1      {h1.hex()}\ndigest  {digest.hex()}  (= sha256(0x1220 || h1))")

    topo = [verify.parse_topology_tx(bytes.fromhex(t["hex"])) for t in p["topology"]]
    keys = {k["fingerprint"]: (t["member"], k) for t in topo if t["kind"] == "OwnerToKeyMapping" for k in t["signing_keys"]}
    sigs_out = []
    for sb in p["confirmation_result"]["signatures"]:
        s = verify.parse_signature(bytes.fromhex(sb))
        member, key = keys[s["signed_by"]]
        assert key["spec"] == "EC-Secp256k1" and s["algo"] == 2
        expected = address_of(spki_point(key["der"]))
        r, sv = der_to_rs(s["sig"])
        high_s = sv > N // 2
        matches = [v for v in (27, 28) if (q := ecrecover(z, v, r, sv)) and address_of(q) == expected]
        print(f"{member.split('::')[1]}: address {expected}  r={r:#066x}\n           s={sv:#066x} high_s={high_s} -> recovered with v={matches}")
        assert len(matches) == 1
        sigs_out.append({"r": f"{r:#066x}", "s": f"{sv:#066x}", "v": matches[0], "signer": expected, "high_s": high_s})

    if fixture_out:
        leaf = p["leaf"]
        fixture = {
            "content": "0x" + content.hex(),
            "expectedDigest": "0x" + digest.hex(),
            "rootHash": "0x" + p["update_id"][4:],
            "leafSalt": "0x" + leaf["salt"],
            "leafBytes": "0x" + leaf["bytes"],
            # path flattened for Solidity: per level arity and index, and all sibling digests (without 0x1220) in order
            "pathArity": [len(l["children"]) for l in p["path"]],
            "pathIndex": [l["index"] for l in p["path"]],
            "pathSiblings": ["0x" + c[4:] for l in p["path"] for c in l["children"] if c is not None],
            "sig0": sigs_out[0], "sig1": sigs_out[1],
        }
        os.makedirs(os.path.dirname(fixture_out), exist_ok=True)
        json.dump(fixture, open(fixture_out, "w"), indent=1)
        print(f"wrote {fixture_out}")


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "out/proof.json",
         sys.argv[2] if len(sys.argv) > 2 else os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "foundry", "test", "fixture.json"))
