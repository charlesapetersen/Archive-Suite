#!/usr/bin/env python3
"""Offline request and resume preflight for W46.model-sweep's three Stanford relay arms."""

import argparse
from collections import Counter
from decimal import Decimal
import fcntl
import hashlib
import json
import os
from pathlib import Path

import date_route_pipeline as dating
import gateway_gemini as gateway
import method_gemini as gemini
import method_window as windows
import method_window_cues as cues
import rotation_routes as rotation
import seg_tabme as tabme


ENDPOINT = gateway.API + "/chat/completions"
ARTIFACTS = Path(os.environ.get("AGENT_STATE", Path.home() / ".local/state/archive-autonomous")) / "artifacts"
SHARED_CAP = Decimal("7")
SETTLED = {"ok", "length", "unparsed"}
UNRESOLVED = {"reserved", "error", "uncertain"}
# Prospective allocations. Rates, model aliases and the cost of finishing need post-reset confirmation.
ARMS = {
    "dating": ("gemini-3.8-flash", Decimal("1.50")),
    "a04": ("gemini-3.1-flash-lite", Decimal("4.25")),
    "rotation": ("gemini-3.8-flash", Decimal("1.00")),
}
STREAM_SHA = "241d4b2384341eb41971efd2df615b5b22abf84985aea0a0e0014cc4c39a527d"


def fingerprint(value):
    return hashlib.sha256(json.dumps(value, sort_keys=True).encode()).hexdigest()


def request_identity(arm, job, body):
    return fingerprint([ENDPOINT, arm, job, body])


def dating_requests(model):
    targets = [d for d in dating.targets()
               if dating.readable(d) and dating.wants_image_38(d, dating.doc_of(d))]
    if len(targets) != 179:
        raise ValueError(f"dating selection changed: {len(targets)} targets")
    for d in targets:
        images = dating.images_of(d)
        if not images:
            raise ValueError("missing frozen dating image")
        yield ["image", d["id"]], {**dating.DU.image_body(images), "model": model}


def a04_requests(model, pack):
    freeze = json.loads((pack / "freeze.json").read_text())
    stream_path = pack / "stream.json"
    windows_path = pack / "teacher-t/windows.jsonl"
    for path in (stream_path, windows_path):
        if tabme.sha(path) != freeze["files"][str(path.relative_to(pack))]:
            raise ValueError(f"frozen A04 file changed: {path.name}")
    stream = tabme.summary(json.loads(stream_path.read_text()))
    if stream["stream_sha256"] != STREAM_SHA or stream["pages"] != 6237:
        raise ValueError("frozen A04 stream changed")
    rows = [json.loads(line) for line in windows_path.read_text().splitlines()]
    spans = windows.windows(stream["pages"])
    if len(rows) != 2080 or [r["window"] for r in rows] != [list(range(lo + 1, hi + 1)) for lo, hi in spans]:
        raise ValueError("frozen A04 windows changed")
    if len({n for row in rows for n in row["window"][:-1]}) != stream["gaps"]:
        raise ValueError("A04 has an uncovered gap")
    answer = cues._ANSWER.format()
    for row in rows:
        if row["box"] != tabme.BOX or row["arms"] != ["t"] or row["images"]:
            raise ValueError("expected the frozen public text-only arm")
        # The local teacher uses inline JSON instructions. Restore g1's gateway form and schema,
        # just as seg_window_gateway.request does for the historical Gemini 3.7 text baseline.
        if row["prompt"].count(answer) != 1:
            raise ValueError("frozen A04 answer instructions changed")
        prompt = row["prompt"].replace(answer, cues._ANSWER_G, 1)
        prompt += "\nReturn only one JSON object matching this schema:\n" + json.dumps(gemini.RESPONSE_SCHEMA)
        yield row["window"], {
            "model": model, "temperature": 0, "max_tokens": 4096, "reasoning_effort": "low",
            "response_format": {"type": "json_object"},
            "messages": [{"role": "user", "content": [{"type": "text", "text": prompt}]}],
        }


def rotation_requests(model):
    previous = rotation.SET
    rotation.use_set("heldout")
    try:
        pages = {p["id"]: p for p in rotation.page_list()}
        keys = sorted(set(rotation.escalations()) | set(rotation.turned_check()))
        if len(pages) != 119 or len(keys) != 61 or set(keys) != rotation.done("gw-order0").keys():
            raise ValueError("held-out rotation selection differs from the frozen 3.7 arm")
        for page, turn in keys:
            candidates = rotation.candidates(pages[page]["path"], turn)
            yield [page, turn, 0], rotation.gateway_body(model, 0, candidates)
    finally:
        rotation.use_set(previous)


def request_plan(pack):
    requests = {
        "dating": dating_requests(ARMS["dating"][0]),
        "a04": a04_requests(ARMS["a04"][0], pack),
        "rotation": rotation_requests(ARMS["rotation"][0]),
    }
    plan = {}
    summaries = {}
    for arm, jobs in requests.items():
        ids = []
        seen = set()
        max_bytes = max_images = max_text = 0
        for job, body in jobs:
            body_sha = fingerprint(body)
            identity = request_identity(arm, job, body)
            size = len(json.dumps(body).encode())
            parts = body["messages"][0]["content"]
            images = sum(p["type"] == "image_url" for p in parts)
            if identity in plan or size > 32_000_000:
                raise ValueError(f"{arm}: duplicate request or relay size limit")
            if (arm == "a04" and images) or (arm == "dating" and not images) or (arm == "rotation" and images != 4):
                raise ValueError(f"{arm}: request has unexpected image count")
            ids.append(identity)
            seen.add(body_sha)
            plan[identity] = arm
            max_bytes = max(max_bytes, size)
            max_images = max(max_images, images)
            max_text = max(max_text, sum(len(p["text"].encode()) for p in parts if p["type"] == "text"))
        summaries[arm] = dict(candidate_model=ARMS[arm][0], requests=len(ids), unique_bodies=len(seen),
                              request_set_sha256=fingerprint(ids),
                              max_body_bytes=max_bytes, max_images=max_images, max_text_bytes=max_text)
    return plan, summaries


def amount(value):
    charge = Decimal(str(value))
    if not charge.is_finite() or charge < 0:
        raise ValueError("invalid ledger dollar amount")
    return charge


def reconcile(ledger, plan, replies):
    """Inspect the shared ledger. Each attempted relay job has one immutable route identity."""
    spent = Counter()
    states = {arm: Counter() for arm in ARMS}
    seen = set()
    for key, rec in ledger.items():
        arm = "earlier"
        if key.startswith("relay/"):
            identity = rec["request_sha256"]
            arm = plan.get(identity)
            if arm is None or key != f"relay/{arm}/{identity}" or rec["model"] != ARMS[arm][0]:
                raise ValueError("ledger relay job does not match the frozen route")
            seen.add(identity)
        status = rec["status"]
        reserved = amount(rec["reserved"])
        # Unknown/error outcomes retain the reservation. A larger recorded charge always counts.
        if status not in SETTLED | UNRESOLVED:
            raise ValueError("unrecognized shared ledger status")
        cost = amount(rec["cost"]) if rec.get("cost") is not None else None
        if status in SETTLED and cost is None:
            raise ValueError("settled ledger row lacks cost")
        charged = cost if status in SETTLED else max(reserved, cost or 0)
        spent[arm] += charged
        if arm == "earlier":
            if status in UNRESOLVED:
                raise ValueError("earlier sweep attempt needs reconciliation")
        else:
            if status in SETTLED:
                reply = replies / arm / f"{identity}.json"
                if not reply.is_file() or json.loads(reply.read_text()).get("request_sha256") != identity:
                    raise ValueError(f"{arm}: settled ledger row lacks a matching saved reply")
            states[arm][status] += 1
    for identity, arm in plan.items():
        if identity not in seen:
            states[arm]["pending"] += 1
    headroom = SHARED_CAP - sum(spent.values())
    unallocated = headroom - sum(max(0, cap - spent[arm]) for arm, (_, cap) in ARMS.items())
    if unallocated < 0 or any(spent[arm] > cap for arm, (_, cap) in ARMS.items()):
        raise ValueError("sweep or arm allocation exceeded")
    return {
        "earlier_rows": len(ledger) - len(seen), "earlier_usd": str(spent["earlier"]),
        "shared_remaining_usd": str(headroom), "unallocated_usd": str(unallocated),
        "arms": {arm: {"cap_usd": str(cap), "remaining_usd": str(cap - spent[arm]),
                       "needs_reconciliation": any(states[arm][s] for s in UNRESOLVED),
                       **states[arm]}
                 for arm, (_, cap) in ARMS.items()},
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--pack", type=Path, default=ARTIFACTS / tabme.PACK_NAME)
    parser.add_argument("--sweep", type=Path, default=ARTIFACTS / "model-sweep-20261128")
    args = parser.parse_args()
    plan, summaries = request_plan(args.pack)
    with (args.sweep / "spend-ledger.lock").open("rb") as lock:
        fcntl.flock(lock, fcntl.LOCK_SH)
        ledger = json.loads((args.sweep / "spend-ledger.json").read_text())
        resume = reconcile(ledger, plan, args.sweep / "relay-replies")
    print(json.dumps({"endpoint": ENDPOINT, "catalogue_verified": False,
                      "routes": summaries, "resume": resume}, indent=2))


if __name__ == "__main__":
    main()
