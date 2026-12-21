#!/usr/bin/env python3
"""proof.json -> Foundry fixture (the exact calldata fields the Solidity client takes) + ecrecover-style signatures."""
import hashlib
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import ecrec  # noqa: E402
import spike_verify as sv  # noqa: E402

p = json.load(open(sys.argv[1]))
content = bytes.fromhex(p["confirmation_result"]["content"])
z = int.from_bytes(hashlib.sha256(b"\x12\x20" + hashlib.sha256((38).to_bytes(4, "big") + content).digest()).digest(), "big")
topo = [sv.parse_topology_tx(bytes.fromhex(t["hex"])) for t in p["topology"]]
keys = {k["fingerprint"]: (t["member"], k) for t in topo if t["kind"] == "OwnerToKeyMapping" for k in t["signing_keys"]}
mds = [t for t in topo if t["kind"] == "MediatorSynchronizerState"][-1]
mediators = []
for t in topo:  # trusted: addresses of the active mediators' protocol keys (light-client state, from topology)
    if t["kind"] == "OwnerToKeyMapping" and t["member"][5:] in mds["active"]:
        mediators += [ecrec.address_of(ecrec.spki_point(k["der"])) for k in t["signing_keys"] if 4 in k["usage"]]
sigs = []
for sb in p["confirmation_result"]["signatures"]:
    s = sv.parse_signature(bytes.fromhex(sb))
    r, sval = ecrec.der_to_rs(s["sig"])
    want = ecrec.address_of(ecrec.spki_point(keys[s["signed_by"]][1]["der"]))
    v = [v for v in (27, 28) if (q := ecrec.ecrecover(z, v, r, sval)) and ecrec.address_of(q) == want][0]
    sigs.append({"v": v, "r": f"{r:#066x}", "s": f"{sval:#066x}"})
lvl0, up = p["path"][0], p["path"][1:]
fx = {
    "vpd": "0x" + p["vpd"]["bytes"], "vcd": "0x" + p["vcd"]["bytes"],
    "viewExtra": ["0x" + c[4:] for c in lvl0["children"][2:]],
    "arity": [len(l["children"]) for l in up], "index": [l["index"] for l in up],
    "siblings": ["0x" + c[4:] for l in up for c in l["children"] if c is not None],
    "createdIndex": p["created_index"],
    "content": "0x" + content.hex(),
    "sigV": [s["v"] for s in sigs], "sigR": [s["r"] for s in sigs], "sigS": [s["s"] for s in sigs],
    "mediators": mediators, "mediatorThreshold": mds["threshold"],
    "packageId": p["expected"]["package_id"], "core": p["expected"]["core"], "ift": p["expected"]["ift"],
    "path": "0x" + p["expected"]["path_hex"], "value": "0x" + p["expected"]["value_hex"],
    "rootHash": "0x" + p["update_id"][4:],
}
json.dump(fx, open(sys.argv[2], "w"), indent=1)
print(f"fixture {sys.argv[2]}: levels above view={len(up)}, sigs v={[s['v'] for s in sigs]}")
