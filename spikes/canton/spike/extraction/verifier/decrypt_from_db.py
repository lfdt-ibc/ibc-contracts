#!/usr/bin/env python3
"""DB-only extraction route, without Canton code: decrypt P2's view of a confirmation request from
  - the raw sequenced event stored in P2's Postgres (common_sequenced_events.sequenced_event), and
  - P2's encryption private key, read from P2's Postgres (common_crypto_private_keys, unwrapped PKCS#8).

Steps (each mirrors a Canton source location, see README):
  SignedContent -> SequencedEvent.batch -> CompressedBatch.compressed_envelopes (zstd) -> EnvelopeWithoutRecipients
  -> EnvelopeContent{encrypted_multiple_views_message=2} -> EncryptedMultipleViewsMessage
     session_key_lookup[i] (AsymmetricEncrypted for our key fingerprint): IV16 || BouncyCastle IES(ephemeral P-256
       point || AES-128-CBC ciphertext || HMAC-SHA256 tag), KDF2-SHA256 over (ephemeral point || ECDH x) -> 16 B randomness
     compressed_view_trees: IV12 || AES-128-GCM(randomness as key) -> zstd -> UncompressedViewTrees{view_trees=1}
  -> each view tree = LightTransactionViewTree bytes (identical to what Canton's own decryptor produced)

Usage: decrypt_from_db.py <request_event.bin> <encryption_private_key_row.bin> <out_dir>
"""
from __future__ import annotations

import hashlib
import hmac
import os
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import pb  # noqa: E402
from cryptography.hazmat.primitives import padding  # noqa: E402
from cryptography.hazmat.primitives.asymmetric import ec  # noqa: E402
from cryptography.hazmat.primitives.ciphers import Cipher, algorithms, modes  # noqa: E402
from cryptography.hazmat.primitives.ciphers.aead import AESGCM  # noqa: E402
from cryptography.hazmat.primitives.serialization import Encoding, PublicFormat, load_der_private_key  # noqa: E402


def zstd_d(b: bytes) -> bytes:
    return subprocess.run(["zstd", "-d", "-c", "-q"], input=b, capture_output=True, check=True).stdout


def kdf2_sha256(z: bytes, n: int) -> bytes:
    out, c = b"", 1
    while len(out) < n:
        out += hashlib.sha256(z + c.to_bytes(4, "big")).digest()
        c += 1
    return out[:n]


def ies_decrypt(priv: ec.EllipticCurvePrivateKey, blob: bytes) -> bytes:
    """Canton: JcePureCrypto.decryptWith, EciesHkdfHmacSha256Aes128Cbc (ECIESwithSHA256andAES-CBC, mac 512 bit,
    cipher 128 bit, empty derivation/encoding vectors). blob = IV(16) || V(65) || C || T(32)."""
    iv, rest = blob[:16], blob[16:]
    V, C, T = rest[:65], rest[65:-32], rest[-32:]
    eph = ec.EllipticCurvePublicKey.from_encoded_point(ec.SECP256R1(), V)
    Z = priv.exchange(ec.ECDH(), eph)
    K = kdf2_sha256(V + Z, 16 + 64)
    k_enc, k_mac = K[:16], K[16:]
    # BouncyCastle IESEngine: tag = HMAC(K2, C || P2 || L2) with P2 empty and L2 = 8-byte bit length of P2 (= 0)
    tag = hmac.new(k_mac, C + b"\x00" * 8, hashlib.sha256).digest()
    if not hmac.compare_digest(tag, T):
        raise ValueError("IES MAC mismatch")
    d = Cipher(algorithms.AES(k_enc), modes.CBC(iv)).decryptor()
    pt = d.update(C) + d.finalize()
    u = padding.PKCS7(128).unpadder()
    return u.update(pt) + u.finalize()


def load_private_key(row: bytes):
    """common_crypto_private_keys.data = UntypedVersionedMessage{ EncryptionPrivateKey{ id = 1; format = 2; private_key = 3 } }"""
    data, _ = pb.unwrap_versioned(row)
    m = pb.parse(data)
    return pb.one(m, 1).decode(), load_der_private_key(pb.one(m, 3), password=None)


def encrypted_view_messages(ev: bytes):
    sc, _ = pb.unwrap_versioned(ev)
    se, _ = pb.unwrap_versioned(pb.one(pb.parse(sc), 1))
    batch = pb.parse(pb.one(pb.parse(se), 5))
    for env in pb.all_of(batch, 3):
        if env[:4] == b"\x28\xb5\x2f\xfd":
            env = zstd_d(env)
        e = pb.parse(env)
        if pb.all_of(e, 2):
            continue  # signed protocol message, not an EnvelopeContent
        content, _ = pb.unwrap_versioned(pb.one(e, 1))
        evm = pb.one(pb.parse(content), 2)  # EnvelopeContent.encrypted_multiple_views_message
        if evm is not None:
            yield pb.parse(evm)


def main(event_path: str, key_path: str, out_dir: str):
    key_id, priv = load_private_key(open(key_path, "rb").read())
    print(f"P2 encryption key {key_id[:16]}.. ({priv.curve.name})")
    os.makedirs(out_dir, exist_ok=True)
    n = 0
    for i, evm in enumerate(encrypted_view_messages(open(event_path, "rb").read())):
        lookups = [pb.parse(x) for x in pb.all_of(evm, 5)]
        mine = [l for l in lookups if pb.one(l, 3).decode() == key_id]
        if not mine:
            print(f"view message {i}: not encrypted for us ({len(lookups)} recipients)")
            continue
        randomness = ies_decrypt(priv, pb.one(mine[0], 1))
        ct = pb.one(evm, 1)
        plain = AESGCM(randomness).decrypt(ct[:12], ct[12:], None)
        trees = pb.all_of(pb.parse(zstd_d(plain)), 1)
        print(f"view message {i}: randomness {len(randomness)} B, {len(ct)} B ciphertext -> {len(trees)} view tree(s)")
        for j, t in enumerate(trees):
            p = os.path.join(out_dir, f"light_view_tree_{i}_{j}.bin")
            open(p, "wb").write(t)
            print(f"  wrote {p} ({len(t)} B)")
            n += 1
    if not n:
        sys.exit("nothing decrypted")


if __name__ == "__main__":
    main(*sys.argv[1:4])
