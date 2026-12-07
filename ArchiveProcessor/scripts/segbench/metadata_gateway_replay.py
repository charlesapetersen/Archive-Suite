#!/usr/bin/env python3
"""Replay W46.p21 on the frozen lead panel, with private inputs and a durable per-attempt budget."""
import argparse
import base64
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
import fcntl
import hashlib
import json
import math
import os
from pathlib import Path
import subprocess
import time

from PIL import Image
import requests

import corpus_pairs as CP
import corpus_survey as CS
import gateway_gemini as G
import metadata_unified as M
import metadata_unified_lead as Lead
import ocr_truth as OT

HERE = Path(__file__).resolve().parent
PROCESSOR = HERE.parents[1]
ROOT = G.REHEARSAL / "W46.p21-unified-route-measure"
SIZE = 150
PANEL_SHA = "f086bad769a6832ecf4032a65cb9f25655d5539bda0327ae68c4e15cbfd6d780"
CAP = 7_000_000_000  # USD nanodollars; avoid rounding away any part of the cap.
INPUT, OUTPUT = 750, 3750
CAPS = {"unified": 8192, "trace": 4096, "dateImage": 4096}
ENDPOINT = G.API + "/chat/completions"
RATE_KEYS = ("input_cost_per_token", "output_cost_per_token", "output_cost_per_reasoning_token")
SWIFT_APP = PROCESSOR / "macOS/Sources/ArchiveProcessor"


def read(path):
    return json.loads(path.read_text())


def write(path, value):
    tmp = path.with_suffix(".tmp")
    tmp.write_text(json.dumps(value, ensure_ascii=False, sort_keys=True) + "\n")
    tmp.replace(path)


def sha_file(path):
    with path.open("rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()


def lock():
    ROOT.mkdir(mode=0o700, parents=True, exist_ok=True)
    handle = (ROOT / "lock").open("a")
    fcntl.flock(handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
    return handle


def build():
    # Compile app-only date helpers verbatim with the core library. A moved or renamed
    # source boundary should fail the build rather than silently switch to a Python port.
    build_dir = ROOT / "swift"
    package = PROCESSOR / "ProcessorCore"
    subprocess.run(["swift", "build", "--disable-sandbox", "--package-path", package,
                    "--scratch-path", build_dir], check=True)
    date = (SWIFT_APP / "Tagging/DateRoute+Run.swift").read_text()
    enclosure = (SWIFT_APP / "Tagging/DocumentSegmenter.swift").read_text()
    date_inheritance = date.split("    struct Inheritance {", 1)[1].split("    /// The trace call", 1)[0]
    date_apply = date.split("extension DateRoute.Decision {", 1)[1].split("    /// W46.date-route-header", 1)[0]
    sent_with = enclosure.split("enum EnclosureDates {", 1)[1].split("    /// An operator-typed Sent-with", 1)[0]
    tagger = (SWIFT_APP / "Tagging/TagGenerator.swift").read_text()
    parse_tags = tagger.split("    private func parseTagResponse", 1)[1].rsplit("}", 1)[0]
    typed = (SWIFT_APP / "Tagging/TypedDateTags.swift").read_text()
    typed_date = typed.split("    static func date(year:", 1)[1].split("    static func write(", 1)[0]
    source = build_dir / "ProductionDates.swift"
    source.write_text("import Foundation\nimport ArchiveCore\nimport ProcessorCore\n"
                      "extension DateRoute {\n    struct Inheritance {" + date_inheritance + "}\n"
                      "extension DateRoute.Decision {" + date_apply + "}\n"
                      "enum EnclosureDates {" + sent_with + "}\n"
                      "enum TypedDateTags {\n    static func date(year:" + typed_date + "}\n"
                      "enum ReplayTagger {\n    static func parseTagResponse" + parse_tags + "}\n")
    product = build_dir / "debug"
    subprocess.run(["swiftc", "-module-cache-path", build_dir / "clang-cache", "-I", product, "-L", product, "-lProcessorCore",
                    SWIFT_APP / "OCR/ImageEncoding.swift", source,
                    HERE / "metadata_gateway_replay.swift", "-o", ROOT / "replay"], check=True)


def panel():
    docs = M.docs()
    ids, _ = Lead.order(docs)
    ids = ids[:SIZE]
    if M.sha(json.dumps(ids)) != PANEL_SHA:
        raise SystemExit("Frozen lead panel identity changed")
    selected = set(ids)
    return [d for d in docs if d["id"] in selected]


def prepare():
    docs = panel()
    build()
    sources = read(Path(M.IR.CACHE, "pages.json"))
    originals = {p: j for p, j, *_ in CP.read_pairs() if j}
    turns = M.IR.display_turns()
    by_first = {d["pages"][0]: d["id"] for d in docs}
    rendered = ROOT / "rendered"
    rendered.mkdir(exist_ok=True)
    image_dir = ROOT / "images"
    image_dir.mkdir(exist_ok=True)
    specs = []
    known = M.IR.labelled_segments()
    label_counts = Counter()
    for d in sorted(docs, key=lambda x: (str(Path(x["pages"][0]).parent), CS.order_key(Path(x["pages"][0]).name))):
        first = d["pages"][0]
        segments = known.get(str(Path(first).parent), [])
        idx = next((i for i, s in enumerate(segments) if s["pages"][0] == first), None)
        previous = segments[idx - 1]["pages"][0] if idx and segments[idx - 1]["kind"] == "doc" else None
        near = M.neighbours(d)
        pages = []
        for p in d["pages"]:
            key = M.IR.key(p)
            source = sources.get(p)
            # OCR may lack a middle page outside both image caps. It will never be encoded.
            if source is None:
                if p in M.IR.capped(d["pages"]) or p in d["pages"][:2]:
                    raise SystemExit(f"Missing image source for page {key}")
                pages.append({"source": "", "rotation": 0, "image": key})
                continue
            if source["source"] == "original":
                src = Path(CP.JPEGS, originals[p])
                rotation = -source.get("rotated", 0) + turns.get(key, 0)
            elif source["source"] == "pdf":
                # Keep the frozen panel's pixel source for known rejected JPEG pairings.
                src = rendered / (key + ".jpg")
                if not src.exists():
                    OT.extract("pdf", Path(CS.CORPUS, p), src)
                rotation = turns.get(key, 0)
            else:
                raise SystemExit(f"Unknown image source on page {key}")
            label_counts[source["source"]] += 1
            pages.append({"source": str(src), "rotation": rotation, "image": key})
        specs.append({"id": d["id"], "texts": [M.IR.page_text(p).strip() for p in d["pages"] if M.IR.page_lines(p) is not None],
                      "near": [{"label": label, "distance": int(label[1:]) * (1 if label[0] == "P" else -1),
                                "text": t, "id": M.IR.key(p)} for (label, t), p in zip(near, d["near"], strict=True)],
                      "previous": by_first.get(previous), "cover": None, "pages": pages})
    write(ROOT / "docs.json", specs)
    subprocess.run([ROOT / "replay", "prepare", ROOT / "docs.json", image_dir / "requests.json"], check=True)
    rs = read(image_dir / "requests.json")
    print("source pages", dict(label_counts), "date image triggers", sum(r["needsImage"] for r in rs), flush=True)


def route():
    # The public rates page is SSO-gated. This authenticated catalogue exposes the actual alias and its rates.
    headers = {"Authorization": "Bearer " + G.api_key()}
    r = requests.get(G.API.removesuffix("/v1") + "/model/info", headers=headers, timeout=25,
                     allow_redirects=False)
    r.raise_for_status()
    rows = [x for x in r.json()["data"] if x["model_name"] == G.MODEL]
    expected = (INPUT / 1e9, OUTPUT / 1e9, OUTPUT / 1e9)
    if not rows or any(not x["model_info"].get("supports_vision")
                       or tuple(x["model_info"].get(k) for k in RATE_KEYS) != expected
                       or x["litellm_params"]["model"] != "vertex_ai/" + G.MODEL for x in rows):
        raise SystemExit("Gateway routing or rates changed")
    return {"endpoint": ENDPOINT, "alias": G.MODEL, "upstream": "vertex_ai/" + G.MODEL,
            "deployments": len(rows), "input_per_million": INPUT / 1000, "output_per_million": OUTPUT / 1000}


def jobs(stages):
    folder = ROOT / "images"
    for r in read(folder / "requests.json"):
        for stage in stages:
            pages = r["unifiedPages"] if stage == "unified" else r["datePages"] if stage == "dateImage" else []
            if stage == "dateImage" and not r["needsImage"]:
                continue
            # Text: upper bound of one token per UTF-8 byte plus message framing.
            # Images: a conservative 384 px grid (twice Google's documented 768 px grid per axis).
            prompt = r[stage]
            image_tokens = 0
            assets = []
            for page in pages:
                path = folder / page
                with Image.open(path) as image:
                    image_tokens += 258 * math.ceil(image.width / 384) * math.ceil(image.height / 384)
                assets.append((path, sha_file(path)))
            input_tokens = len(prompt.encode()) + 128 + image_tokens
            worst = INPUT * input_tokens + OUTPUT * CAPS[stage]
            yield (stage, r["id"], prompt, assets, worst)


def reservation(jobs):
    total = Counter()
    for stage, _, _, _, worst in jobs:
        total[stage] += worst
    return dict(total)


def estimate(planned):
    """Planning assumptions only. Reservations use each request's upper bound."""
    output = {"unified": 1500, "trace": 500, "dateImage": 600}
    total = Counter()
    for stage, _, prompt, assets, _ in planned:
        tiles = 0
        for path, _ in assets:
            with Image.open(path) as image:
                tiles += math.ceil(image.width / 768) * math.ceil(image.height / 768)
        total[stage] += (INPUT * (len(prompt.encode()) / 3 + 128 + 258 * tiles) + OUTPUT * output[stage]) / 1e9
    return dict(total)


def prior_attempts():
    for p in ROOT.glob("attempts/*/*.json"):
        yield read(p)


def charged(attempt):
    return max(attempt.get("bill", attempt["reserved"]), attempt.get("calculated", 0))


def body(stage, prompt, assets):
    content = prompt
    if assets:
        content = []
        for path, identity in assets:
            data = path.read_bytes()
            if hashlib.sha256(data).hexdigest() != identity:
                raise SystemExit("Prepared image identity changed")
            content.append({"type": "image_url", "image_url": {
                "url": "data:image/jpeg;base64," + base64.b64encode(data).decode("ascii")}})
        content.append({"type": "text", "text": prompt})
    return {"model": G.MODEL, "temperature": 0, "max_tokens": CAPS[stage], "reasoning_effort": "low",
            "messages": [{"role": "user", "content": content}]}


def payload_for(job):
    stage, _, prompt, assets, _ = job
    return json.dumps(body(stage, prompt, assets), separators=(",", ":"), ensure_ascii=False).encode()


def send(job, attempt, path, payload, headers):
    stage, _, _, _, worst = job
    start = time.monotonic()
    try:
        r = requests.post(ENDPOINT, headers=headers, data=payload,
                          timeout=180 if stage == "unified" else 120, allow_redirects=False)
        attempt["status"] = r.status_code
        j = r.json()
        if r.ok:
            attempt["response_model"] = j.get("model")
            attempt["deployment"] = r.headers.get("x-litellm-model-id")
            attempt["usage"] = u = j["usage"]
            c = max(u["completion_tokens"], u.get("total_tokens", 0) - u["prompt_tokens"])
            attempt["calculated"] = INPUT * u["prompt_tokens"] + OUTPUT * c
            cost = G.gateway_cost(r)
            if cost is not None and math.isfinite(cost) and cost > 0:
                attempt["bill"] = math.ceil(cost * 1e9)
            choice = j["choices"][0]
            attempt["finish_reason"] = choice.get("finish_reason")
            attempt["raw"] = choice["message"].get("content")
    except (requests.RequestException, KeyError, IndexError, TypeError, ValueError) as err:
        attempt["error_type"] = type(err).__name__
    attempt["wall_s"] = time.monotonic() - start
    write(path, attempt)
    return (attempt.get("status") == 200 and 0 < attempt.get("bill", 0) <= worst
            and charged(attempt) <= worst and attempt.get("response_model") in {G.MODEL, "vertex_ai/" + G.MODEL}
            and "error_type" not in attempt)


def run(stages, limit, workers):
    prior = {(a["stage"], a["id"]): a for a in prior_attempts()}
    if any(a.get("status") != 200 or not a.get("bill") or a.get("error_type")
           or a.get("response_model") not in {G.MODEL, "vertex_ai/" + G.MODEL}
           or charged(a) > a["reserved"] for a in prior.values()):
        raise SystemExit("Earlier attempt has unsettled billing or route; no new requests sent")
    planned = list(jobs(CAPS))
    if prior.keys() - {j[:2] for j in planned} or any(
        hashlib.sha256(payload_for(j)).hexdigest() != prior[j[:2]]["request_sha256"]
        for j in planned if j[:2] in prior
    ):
        raise SystemExit("A previously sent request no longer matches the prepared request")
    todo = [j for j in planned if j[0] in stages and j[:2] not in prior][:limit]
    spent = sum(charged(a) for a in prior.values())
    headers = {"Authorization": "Bearer " + G.api_key(), "Content-Type": "application/json"}
    write(ROOT / "route.json", route())
    for i in range(0, len(todo), workers):
        batch = todo[i:i + workers]
        if spent + sum(j[-1] for j in batch) >= CAP:
            raise SystemExit("Cap reached with pending requests")
        pending = []
        for job in batch:
            stage, ident, _, _, worst = job
            path = ROOT / "attempts" / stage / (ident + ".json")
            path.parent.mkdir(parents=True, exist_ok=True)
            payload = payload_for(job)
            a = {"stage": stage, "id": ident, "reserved": worst, "request_sha256": hashlib.sha256(payload).hexdigest()}
            write(path, a)
            pending.append((job, a, path, payload))
        with ThreadPoolExecutor(max_workers=workers) as pool:
            ok = list(pool.map(lambda q: send(*q, headers), pending))
        spent = sum(charged(a) for a in prior_attempts())
        print(f"{i + len(batch)}/{len(todo)} new attempts, accounted ${spent / 1e9:.6f}", flush=True)
        if not all(ok):
            raise SystemExit("Unexpected gateway response or price; remaining requests were held")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("prepare", "price", "run", "score"))
    parser.add_argument("--stages", nargs="+", choices=CAPS, default=list(CAPS))
    parser.add_argument("--limit", type=int)
    parser.add_argument("--workers", type=int, default=4)
    a = parser.parse_args()
    if a.workers < 1 or (a.limit is not None and a.limit < 1):
        parser.error("workers and any request limit must be positive")
    with lock():
        if a.action == "prepare":
            prepare()
        elif a.action == "price":
            print(route())
            planned = list(jobs(a.stages))
            print("Forecast", {k: round(v, 6) for k, v in estimate(planned).items()})
            print("Sum of reservations", {k: round(v / 1e9, 6) for k, v in reservation(planned).items()})
        elif a.action == "run":
            run(a.stages, a.limit, a.workers)
        else:
            import metadata_gateway_score as scoring
            build()
            scoring.score()


if __name__ == "__main__":
    main()
