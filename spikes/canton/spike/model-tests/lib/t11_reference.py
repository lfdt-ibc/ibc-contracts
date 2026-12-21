#!/usr/bin/env python3
"""T11 inputs + Python reference for the IBC v2 packet commitment (ICS24Host.packetCommitmentBytes32), keccak256 and a
secp256k1 signature. Writes <out>/t11_inputs.tsv (read by the Canton script) and <out>/t11_inputs.json (read by forge)."""
import hashlib
import json
import os
import subprocess
import sys

from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec

out = sys.argv[1]
os.makedirs(out, exist_ok=True)
sha = lambda b: hashlib.sha256(b).digest()

dest_client = "07-tendermint-0"
timeout = 1797600000  # unix seconds
payloads = [
    {"sourcePort": "transfer", "destPort": "transfer", "version": "ics20-1", "encoding": "application/json",
     "valueHex": json.dumps({"denom": "uatom", "amount": "100", "sender": "cosmos1abc", "receiver": "0xdead"}).encode().hex()},
    {"sourcePort": "gmp", "destPort": "gmp", "version": "ics27-2", "encoding": "application/x-solidity-abi",
     "valueHex": bytes(range(0, 40)).hex()},
]


def hash_payload(p):
    return sha(sha(p["sourcePort"].encode()) + sha(p["destPort"].encode()) + sha(p["version"].encode())
               + sha(p["encoding"].encode()) + sha(bytes.fromhex(p["valueHex"])))


app = b"".join(hash_payload(p) for p in payloads)
commitment = sha(b"\x02" + sha(dest_client.encode()) + sha(timeout.to_bytes(8, "big")) + sha(app)).hex()

keccak_input = bytes(range(200, 256)).hex() + "00ff"
keccak = subprocess.run([os.path.expanduser("~/.foundry/bin/cast"), "keccak", "0x" + keccak_input], capture_output=True, text=True, check=True).stdout.strip()[2:]

key = ec.generate_private_key(ec.SECP256K1())
msg = b"ibc packet commitment " + bytes.fromhex(commitment)
sig = key.sign(msg, ec.ECDSA(hashes.SHA256()))
bad = key.sign(msg + b"!", ec.ECDSA(hashes.SHA256()))
pk = key.public_key().public_bytes(serialization.Encoding.DER, serialization.PublicFormat.SubjectPublicKeyInfo)

vals = {"destClient": dest_client, "timeoutTs": str(timeout), "keccakInput": keccak_input, "sigDer": sig.hex(),
        "msgHex": msg.hex(), "pkDer": pk.hex(), "badSigDer": bad.hex(),
        "expectedCommitment": commitment, "expectedKeccak": keccak, "expectedSha256OfRaw": sha(bytes.fromhex(keccak_input)).hex(),
        "expectedTimeoutHex": timeout.to_bytes(8, "big").hex()}
with open(os.path.join(out, "t11_inputs.tsv"), "w") as f:
    for k, v in vals.items():
        f.write(f"{k}\t{v}\n")
    for i, p in enumerate(payloads):
        for k, v in p.items():
            f.write(f"payload{i}.{k}\t{v}\n")
json.dump({"destClient": dest_client, "timeoutTimestamp": timeout, "payloads": payloads, "expected": "0x" + commitment},
          open(os.path.join(out, "t11_inputs.json"), "w"), indent=1)
print(f"python reference commitment={commitment} keccak={keccak}")
