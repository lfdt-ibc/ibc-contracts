"""Python reference for the IBC v2 values the Daml code computes (ICS24Host.sol semantics)."""
import hashlib
import json


def sha(b: bytes) -> bytes:
    return hashlib.sha256(b).digest()


def packet_path(client_id: str, seq: int) -> bytes:
    # ICS24Host.packetCommitmentPathCalldata: abi.encodePacked(clientId, uint8(1), uint64ToBigEndian(sequence))
    return client_id.encode() + b"\x01" + seq.to_bytes(8, "big")


def hash_payload(p: dict) -> bytes:
    return sha(sha(p["sourcePort"].encode()) + sha(p["destPort"].encode()) + sha(p["version"].encode())
               + sha(p["encoding"].encode()) + sha(p["value"]))


def packet_commitment(dest_client: str, timeout: int, payloads: list) -> bytes:
    return sha(b"\x02" + sha(dest_client.encode()) + sha(timeout.to_bytes(8, "big")) + sha(b"".join(hash_payload(p) for p in payloads)))


def ift_payload(amount: int, sender: str, receiver: str) -> dict:
    # must match IftApp.SendTransfer's JSON exactly
    value = ('{"denom":"ift","amount":"%d","sender":"%s","receiver":"%s"}' % (amount, sender, receiver)).encode()
    return {"sourcePort": "transfer", "destPort": "transfer", "version": "ics20-1", "encoding": "application/json", "value": value}


def expected_from_meta(m: dict) -> tuple[bytes, bytes]:
    path = packet_path(m["client_id"], int(m["seq"]))
    value = packet_commitment(m["dest_client"], int(m["timeout_ts"]), [ift_payload(int(m["amount"]), m["user"], m["receiver"])])
    return path, value
