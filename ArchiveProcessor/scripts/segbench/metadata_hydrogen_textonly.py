#!/usr/bin/env python3
"""W46.p22-hydrogen-shipped-routes, half 1: the app's text-only unified metadata request on Gemini 4 Hydrogen.

Off the measured gateway (a direct Gemini key or OpenRouter) `UnifiedMetadata.ask` sends the Swift-rendered
`UnifiedMetadata.prompt` with no images to the selected model, and `DateRoute.route` then has no image pass
(`imageNoRoute`). This script renders that prompt with the current app code on the frozen 150-document lead panel,
reads it through the Google subscription (`agy`, Gemini 4 Hydrogen (Low), $0 of real money; owner, 2026-12-10), and
replays the replies through the app's trace, inheritance and sent-with rules beside the W46.p21 gateway replies.

    python3 metadata_hydrogen_textonly.py prepare
    heavy-run.py run -- python3 metadata_hydrogen_textonly.py collect [--limit N] [--workers K]
    python3 metadata_hydrogen_textonly.py score

Replies, prompts and results stay in the bench cache; only aggregates reach segbench-results.
"""
import argparse
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
from pathlib import Path
import shutil
import statistics
import subprocess
import threading
import time

import metadata_gateway_replay as R
import metadata_gateway_score as S
import metadata_unified_lead as Lead

P21 = R.ROOT
ROOT = R.G.REHEARSAL / "W46.p22-hydrogen-shipped-routes"
BUILD = ROOT / "build"
REPLIES = ROOT / "replies"
MODEL = "Gemini 4 Hydrogen (Low)"
WRAPPER = "Do not call any tools. Reply with ONLY the requested JSON object.\n\n"   # Lead.ask_agy, text-only branch
OUT = R.PROCESSOR / "segbench-results/metadata-hydrogen-textonly"


def sha(text):
    return hashlib.sha256(text.encode()).hexdigest()


def panel():
    """The frozen 150, as W46.p21's prepare wrote them after `metadata_gateway_replay.panel` checked the order SHA-256.

    The order can no longer be recomputed here: the corpus pairing table and the 1,600 px upload copies it reads are
    rebuildable scratch cleared since W52, and regenerating them would re-run Vision over the frozen text. The ids are
    checked against the p21 attempts instead, and `score` checks that the p21 replies reproduce p21's results."""
    ids = {d["id"] for d in R.read(P21 / "docs.json")}
    for stage in ("unified", "trace"):
        if {p.stem for p in (P21 / "attempts" / stage).glob("*.json")} != ids or len(ids) != R.SIZE:
            raise SystemExit("The W46.p21 panel and its attempts disagree")
    docs = [d for d in R.M.IR.load_docs() if d["id"] in ids]
    if len(docs) != R.SIZE:
        raise SystemExit("Panel documents missing from the item-field set")
    return docs


def requests():
    return {r["id"]: r for r in R.read(BUILD / "images/requests.json")}


def prepare():
    """Render the current app prompts. Builds in this item's cache so the p21 request hashes stay reproducible."""
    BUILD.mkdir(mode=0o700, parents=True, exist_ok=True)
    (BUILD / "images").mkdir(exist_ok=True)
    shutil.copyfile(P21 / "docs.json", BUILD / "docs.json")
    R.ROOT = BUILD
    R.build()
    subprocess.run([BUILD / "replay", "prompts", BUILD / "docs.json", BUILD / "images/requests.json"], check=True)
    old = {r["id"]: r["unified"] for r in R.read(P21 / "images/requests.json")}
    new = requests()
    same = sum(old[i] == r["unified"] for i, r in new.items())
    print(f"{len(new)} prompts rendered; {same} identical to the W46.p21 gateway prompt", flush=True)


def collect(limit, workers):
    ids = [d["id"] for d in panel()]
    rs = requests()
    REPLIES.mkdir(parents=True, exist_ok=True)
    todo = [i for i in ids if not (REPLIES / f"{i}.json").exists()][:limit]
    stop = threading.Event()
    lock = threading.Lock()
    failures = []

    def one(ident):
        if stop.is_set():
            return
        prompt = rs[ident]["unified"]
        start = time.monotonic()
        try:
            raw, usage, _ = Lead.ask_agy(MODEL, prompt, [])
        except Exception as e:  # noqa: BLE001 - one attempt per request, the reason is recorded
            if str(e) == "limit":
                stop.set()
            with lock:
                failures.append((ident, str(e)[:160]))
            return
        R.write(REPLIES / f"{ident}.json", {
            "id": ident, "raw": raw, "usage": usage, "model": MODEL, "route": "agy",
            "prompt_sha256": sha(prompt), "wrapper_sha256": sha(WRAPPER), "images": [],
            "wall_s": time.monotonic() - start, "at": time.strftime("%Y-%m-%dT%H:%M:%S%z")})

    with ThreadPoolExecutor(max_workers=workers) as pool:
        list(pool.map(one, todo))
    done = sum((REPLIES / f"{i}.json").exists() for i in ids)
    print(f"{done}/{len(ids)} replies saved; {len(failures)} failed this run"
          + ("; usage limit reached" if stop.is_set() else ""), flush=True)
    for f in failures[:10]:
        print("  failed", f, flush=True)


def p21_answers():
    """The W46.p21 gateway answers as metadata_gateway_score.score assembles them, read-only. The request-hash check
    there re-reads image files cleared since; `score` instead requires these answers to reproduce p21's results."""
    docs = panel()
    index = {(a["stage"], a["id"]): a for a in R.prior_attempts()}
    out = {}
    for d in docs:
        i = d["id"]
        controls = {}
        for label, path in (("item", S.S.IR.reply_path("drafts/gemini", i)), ("tagging", S.S.IR.reply_path("tagging", i))):
            controls[label] = R.read(Path(path)).get("raw") if Path(path).exists() else None
        out[i] = {"unified": S.get_attempt(index, "unified", i), "trace": S.get_attempt(index, "trace", i),
                  "image": S.get_attempt(index, "dateImage", i), **controls}
    return docs, out


def evaluate(name, answers):
    path = BUILD / f"answers-{name}.json"
    out = BUILD / f"results-{name}.json"
    R.write(path, answers)
    subprocess.run([BUILD / "replay", "evaluate", BUILD / "docs.json", out, path], check=True)
    return {r["id"]: r for r in R.read(out)}


def score():
    R.ROOT = P21
    docs, gateway_answers = p21_answers()
    R.ROOT = BUILD
    R.build()
    rs = requests()
    replies = {}
    for d in docs:
        rec = R.read(REPLIES / f"{d['id']}.json")
        if rec["prompt_sha256"] != sha(rs[d["id"]]["unified"]) or rec["model"] != MODEL:
            raise SystemExit("A saved Hydrogen reply no longer matches the current app prompt")
        replies[d["id"]] = rec
    gateway = evaluate("gateway", gateway_answers)
    recorded = {r["id"]: r for r in R.read(P21 / "results.json")}
    drift = [i for i, r in gateway.items() if any(r.get(k) != recorded[i].get(k) for k in
             ("combinedDate", "separateDate", "item", "separateItem", "names", "parsed"))]
    if drift:
        raise SystemExit(f"The current app code no longer reproduces W46.p21 on {len(drift)} documents")
    hydrogen = evaluate("hydrogen-text", {i: {"unified": r["raw"], "noImageRoute": True} for i, r in replies.items()})
    # The cached subscription image arm (W52.proc-promote-gemini4-hydrogen) separates the image effect from the route.
    image_arm = {}
    for d in docs:
        rec = R.read(Lead.M.CACHE / "replies" / "lead-gemini-4-hydrogen-image" / f"{d['id']}.json")
        # Lead.identity hashes the cleared upload copies; the prompt, route, model and effort are still checked.
        if (rec["meta"].get("prompt_sha256") != Lead.M.sha(Lead.M.prompt(d, Lead.M.LEAD_WINDOW))
                or rec["meta"].get("route") != "agy" or rec["meta"].get("model") != MODEL
                or rec["meta"].get("effort") != Lead.EFFORT or not rec["meta"].get("images")):
            raise SystemExit("Cached Hydrogen image arm identity mismatch")
        image_arm[d["id"]] = {"unified": rec["raw"], "image": gateway_answers[d["id"]]["image"]}
    image_arm = evaluate("hydrogen-image", image_arm)

    def versus(baseline, key, item="item"):
        rows = {i: {**r, "separateDate": baseline[i][key], "separateItem": baseline[i].get(item)}
                for i, r in hydrogen.items()}
        return {"dates": S.date_scores(docs, rows), "items": S.item_scores(rows, set(rows))[0]}

    def split(baseline, key):
        """Year results by whether the app's own-text rule wants the date image (no year candidate in the text):
        off the gateway those documents get no image pass, so they separate the route from the text reading."""
        out = {}
        for wanted in (False, True):
            rows = {"exact year": [], "exact year and month": [], "false explicit year": []}
            for i, (year, month, _) in S.IFS.owner_tags(docs).items():
                if year is None or rs[i]["needsImage"] != wanted:
                    continue
                b, h = baseline[i][key], hydrogen[i]["combinedDate"]
                rows["exact year"].append((b.get("year") == year, h.get("year") == year))
                rows["false explicit year"].append(tuple(d.get("year") not in (None, year) and not d["uncertain"]
                                                         for d in (b, h)))
                if month is not None:
                    rows["exact year and month"].append(tuple(d.get("year") == year and d.get("month") == month
                                                              for d in (b, h)))
            out["image wanted" if wanted else "year in own text"] = {k: S.pair(v) for k, v in rows.items()}
        return out

    usage = [r["usage"] or {} for r in replies.values()]
    p21_prompts = {r["id"]: r["unified"] for r in R.read(P21 / "images/requests.json")}
    result = {
        "panel_sha256": R.PANEL_SHA, "panel": len(docs), "model": MODEL, "route": "agy subscription, text only",
        "wrapper": WRAPPER.strip(),
        "prompts_identical_to_p21": sum(p21_prompts[i] == r["unified"] for i, r in rs.items()),
        "aggregate_prompt_sha256": sha(json.dumps(sorted((i, r["prompt_sha256"]) for i, r in replies.items()))),
        "parsed": {"hydrogen_text": sum(r["parsed"] for r in hydrogen.values()),
                   "gateway_combined": sum(r["parsed"] for r in gateway.values()),
                   "hydrogen_image": sum(r["parsed"] for r in image_arm.values())},
        "evidence": {"hydrogen_text": dict(Counter(r["combinedDate"]["evidence"] for r in hydrogen.values())),
                     "gateway_combined": dict(Counter(r["combinedDate"]["evidence"] for r in gateway.values())),
                     "gateway_separate": dict(Counter(r["separateDate"]["evidence"] for r in gateway.values()))},
        "date_image_wanted": sum(r["needsImage"] for r in rs.values()),
        "median_seconds": statistics.median(r["wall_s"] for r in replies.values()),
        "tokens": {k: sum(u.get(k, 0) for u in usage) for k in ("input_tokens", "output_tokens", "thinking_tokens")},
        "split_vs_gateway_combined": split(gateway, "combinedDate"),
        "split_vs_separate_path": split(gateway, "separateDate"),
        "vs_gateway_combined": versus(gateway, "combinedDate"),
        "vs_separate_path": versus(gateway, "separateDate", "separateItem"),
        "vs_hydrogen_image_arm": versus(image_arm, "combinedDate"),
        "entities": S.entity_scores(hydrogen, set(hydrogen)),
    }
    OUT.with_suffix(".json").write_text(json.dumps(result, ensure_ascii=False, indent=2, sort_keys=True) + "\n")
    print("Scored", result["panel"], "documents;", result["parsed"])


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("action", choices=("prepare", "collect", "score"))
    p.add_argument("--limit", type=int)
    p.add_argument("--workers", type=int, default=3)
    a = p.parse_args()
    ROOT.mkdir(mode=0o700, parents=True, exist_ok=True)
    {"prepare": prepare, "score": score}.get(a.action, lambda: collect(a.limit, a.workers))()


if __name__ == "__main__":
    main()
