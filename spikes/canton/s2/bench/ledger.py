# SPDX-License-Identifier: Apache-2.0

"""Minimal JSON Ledger API v2 client for the S2 experiment (stdlib + requests)."""
import json, os, threading, uuid
import requests

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TOPO = json.load(open(os.path.join(HERE, "out", "topology.json")))
P1 = os.environ.get("S2_P1", "http://127.0.0.1:17513")  # hosts ibc-core and the senders
P2 = os.environ.get("S2_P2", "http://127.0.0.1:17523")  # hosts the relayer
CORE, RELAYER, SENDERS = TOPO["core"], TOPO["relayer"], TOPO["senders"]
PKG = "#s2-ibc:Ibc:"

_local = threading.local()


def _session():
    if not hasattr(_local, "s"):
        _local.s = requests.Session()
    return _local.s


class Rejected(Exception):
    def __init__(self, status, body):
        self.status = status
        try:
            j = json.loads(body)
        except Exception:
            j = {}
        self.code = j.get("code", f"HTTP_{status}")
        self.cause = j.get("cause", body[:300])
        super().__init__(f"{self.code}: {self.cause[:200]}")

    def kind(self):
        """Fold Canton's error codes into the few cases a client has to tell apart."""
        c, cause = self.code, self.cause
        if "ALREADY_RECEIVED" in cause:
            return "ALREADY_RECEIVED"
        for tag in ("WRONG_SHARD", "OUT_OF_RANGE", "UNKNOWN_SENDER"):
            if tag in cause:
                return tag
        return c


def post(base, path, body, timeout=120):
    r = _session().post(base + path, json=body, timeout=timeout)
    if r.status_code != 200:
        raise Rejected(r.status_code, r.text)
    return r.json()


def get(base, path):
    r = _session().get(base + path, timeout=60)
    if r.status_code != 200:
        raise Rejected(r.status_code, r.text)
    return r.json()


def submit(base, act_as, commands, want_tx=False):
    body = {"commands": commands, "userId": "s2", "commandId": uuid.uuid4().hex, "actAs": [act_as]}
    if want_tx:
        return post(base, "/v2/commands/submit-and-wait-for-transaction", {"commands": body})["transaction"]
    return post(base, "/v2/commands/submit-and-wait", body)


def create(template, args):
    return {"CreateCommand": {"templateId": PKG + template, "createArguments": args}}


def exercise(template, cid, choice, arg):
    return {"ExerciseCommand": {"templateId": PKG + template, "contractId": cid, "choice": choice, "choiceArgument": arg}}


def acs(base, party, template, where=None):
    """Active contracts of one template visible to party, as (contractId, payload) pairs."""
    body = {
        "eventFormat": {
            "filtersByParty": {party: {"cumulative": [{"identifierFilter": {"TemplateFilter": {"value": {
                "templateId": PKG + template, "includeCreatedEventBlob": False}}}}]}},
            "verbose": False,
        },
        "maxPageSize": 1000,
    }
    out = []
    while True:
        page = post(base, "/v2/state/active-contracts-page", body)
        for e in page["activeContracts"]:
            ev = e.get("contractEntry", {}).get("JsActiveContract", {}).get("createdEvent")
            if ev and (where is None or where(ev["createArgument"])):
                out.append((ev["contractId"], ev["createArgument"]))
        if not page.get("nextPageToken"):
            return out
        body["activeAtOffset"] = page["activeAtOffset"]
        body["pageToken"] = page["nextPageToken"]


def created(tx, template):
    """Payloads of contracts of a template created by a transaction."""
    out = []
    for e in tx["events"]:
        ev = e.get("CreatedEvent")
        if ev and ev["templateId"].endswith(":Ibc:" + template):
            out.append(ev["createArgument"])
    return out


EMPTY_SET = {"map": []}