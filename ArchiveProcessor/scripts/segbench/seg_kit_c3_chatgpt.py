#!/usr/bin/env python3
"""W52.gpt-seg-c3-teacher-check: replay the original c3 teacher pack via ChatGPT.

  python3 seg_kit_c3_chatgpt.py plan
  python3 seg_kit_c3_chatgpt.py collect gpt-6.2-sol --limit 30
  python3 seg_kit_c3_chatgpt.py collect gpt-6.2-astra --limit 30
  python3 seg_kit_c3_chatgpt.py score

Use the existing W47 pack's prompts and JPEG bytes. Only collect calls Codex.
Raw replies and the resume lock stay under the local Archive Suite bench cache.
"""
from __future__ import annotations

import argparse
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
import datetime as dt
import fcntl
import hashlib
import json
from pathlib import Path
import random
import statistics
import tempfile

import data
import method_local as local
import method_window as window
import seg_kit_c3_teacher as teacher
import seg_magazine_c3_chatgpt as subscription

TAG = "W52.gpt-seg-c3-teacher-check"
MODELS = {"gpt-6.2-sol": "GPT-6.2 Sol", "gpt-6.2-astra": "GPT-6.2 Astra"}
EFFORT = "low"
STORE = teacher.PACK.parent.parent / TAG
KNOWN_GAPS = {"Sasha": 175, "IllustratedReview": 146, "SC0122": 188}
TARGET = {"Sasha": 0.897, "IllustratedReview": 0.93}
PANEL_WINDOWS = 179
PANEL_PAGES = 527
ATTEMPTS = 2
BATCH = 3
REPORT = teacher.RESULTS / "seg-kit-c3-chatgpt.json"


@dataclass(frozen=True)
class Request:
    box: str
    pages: tuple[int, ...]
    prompt: str
    images: tuple[bytes, ...]

    def key(self, model):
        return data.response_cache_key(
            model, EFFORT, "c3", self.prompt, [hashlib.sha256(image).hexdigest() for image in self.images]
        )


def panel(pack):
    """Load W47's finished pack and check every request against the locked window schedule."""
    candidate = pack / "colab-qwen3.6-27b-c3"
    meta = json.loads((candidate / "pack.json").read_text())
    if (meta["prompt_id"], meta["side"], meta["windows"], meta["pages"], tuple(meta["boxes"])) != (
        "c3", 1024, PANEL_WINDOWS, PANEL_PAGES, teacher.BOXES
    ):
        raise ValueError("Unexpected W47 c3 pack metadata")
    rows = [json.loads(line) for line in (candidate / "windows.jsonl").read_text().splitlines()]
    jobs = teacher.windows()
    expected = [(col.name, [page.n for page in col.pages[a:b]]) for col, a, b in jobs]
    if [(row["box"], row["window"]) for row in rows] != expected or len(rows) != PANEL_WINDOWS:
        raise ValueError("W47 c3 pack differs from the locked window schedule")
    page_ids = {(box, n) for box, pages in expected for n in pages}
    images = {(box, n): (pack / "images" / box / f"{n}.jpg").read_bytes() for box, n in page_ids}
    if len(images) != PANEL_PAGES:
        raise ValueError("Unexpected W47 c3 image count")
    return jobs, [Request(box, tuple(row["window"]), row["prompt"],
                          tuple(images[box, n] for n in row["window"]))
                  for (box, _), row in zip(expected, rows)]


def receipt(root, model, request):
    return root / model / f"{request.key(model)}.json"


def read(path):
    return json.loads(path.read_text()) if path.exists() else []


def complete(records):
    return bool(records) and (records[-1]["valid"] or len(records) == ATTEMPTS)


def answer(records, pages):
    if not complete(records):
        raise ValueError("Window has no completed reply")
    if not records[-1]["valid"]:
        return local.neutral(pages)
    return window.parse_answer(records[-1]["raw"], list(pages))


def collect_window(root, model, request, call):
    path = receipt(root, model, request)
    records = read(path)
    if complete(records):
        return
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="c3-teacher-", dir=root) as temp:
        scratch = Path(temp)
        files = []
        for page, image in zip(request.pages, request.images):
            dest = scratch / window.fname(page)
            dest.write_bytes(image)
            files.append(dest)
        while not complete(records):
            (scratch / "answer.txt").unlink(missing_ok=True)
            reply = call(request.prompt, scratch, files, subscription_only=True)
            raw = reply["result"]
            try:
                window.parse_answer(raw, list(request.pages))
                valid = True
            except (ValueError, TypeError, KeyError, AttributeError):
                valid = False
            records.append({"raw": raw, "valid": valid, "wall_s": reply["_wall_s"], "usage": reply["_usage"],
                            "date": dt.date.today().isoformat()})
            pending = path.with_suffix(".tmp")
            pending.write_text(json.dumps(records) + "\n")
            pending.replace(path)
    outcome = "ok" if valid else "invalid twice"
    print(f"{model}: {request.box} {request.pages[0]}–{request.pages[-1]} {outcome}", flush=True)


def collect(root, model, requests, limit):
    root.mkdir(parents=True, exist_ok=True, mode=0o700)
    with (root / "collect.lock").open("a") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise SystemExit("The c3 subscription collector is already running.") from None
        pending = [req for req in requests if not complete(read(receipt(root, model, req)))]
        if not pending:
            return
        client = subscription.wc()
        subscription.require_subscription()
        client.CODEX_MODEL, client.CODEX_EFFORT = model, EFFORT
        work = pending[:limit]
        print(f"{model}: sending up to {len(work)} of {len(pending)} pending windows", flush=True)
        with ThreadPoolExecutor(max_workers=BATCH) as executor:
            for start in range(0, len(work), BATCH):
                if client.used_pct("codex") >= client.GUARD["codex"]:
                    raise SystemExit("Codex subscription guard reached. Resume after its reset.")
                tasks = [executor.submit(collect_window, root, model, req, client.call_codex)
                         for req in work[start:start + BATCH]]
                for task in tasks:
                    task.result()


def summarize(root, jobs, requests):
    import kit_gate

    records = {model: [read(receipt(root, model, req)) for req in requests] for model in MODELS}
    for model, replies in records.items():
        missing = sum(not complete(r) for r in replies)
        if missing:
            raise ValueError(f"{model}: {missing} windows still pending. Collect before scoring.")
    replies = {model: {(req.box, a, b): answer(rec, req.pages)
                       for (_, a, b), req, rec in zip(jobs, requests, receipts)}
               for model, receipts in records.items()}

    def judge(model):
        def cached(col, a, b, allow_call=False):
            return replies[model][col.name, a, b]
        return cached

    cols = {col.name: col for col, _, _ in jobs}
    observed, paired = [], {}
    for box, col in cols.items():
        rows, docs = teacher.score_box(col, {model: judge(model) for model in MODELS})
        if any(row["known gaps"] != KNOWN_GAPS[box] for row in rows):
            raise ValueError(f"{box}: the known-gap support changed")
        observed.extend(rows)
        sol, astra = MODELS
        interval = kit_gate.bootstrap(docs, sol, astra, KNOWN_GAPS[box], random.Random(kit_gate.SEED))
        paired[box] = {metric: [interval[metric]["lo"], interval[metric]["hi"]]
                       for metric in ("gap accuracy", "pages exact")}

    prior = json.loads((teacher.RESULTS / "seg-kit-c3-teacher.json").read_text())
    reference = {row["box"]: row["gap accuracy"] for row in prior["observed"]
                 if row["route"] == "colab-qwen3.6-27b-c3"}
    gemini = json.loads((teacher.RESULTS / "seg-magazine-rule.json").read_text())
    summary = {}
    for model, rec in records.items():
        results = {row["box"]: row for row in observed if row["route"] == model}
        attempts = [r for group in rec for r in group]
        valid_times = [r["wall_s"] for r in attempts if r["valid"]]
        metered = [r["usage"] for r in attempts if r["usage"] is not None]
        summary[model] = {
            "pooled": sum(row["right"] for row in results.values()) / sum(KNOWN_GAPS.values()),
            "targets_met": {box: results[box]["gap accuracy"] >= target for box, target in TARGET.items()},
            "valid_windows": sum(group[-1]["valid"] for group in rec),
            "returned_replies": len(attempts),
            "invalid_replies": sum(not r["valid"] for r in attempts),
            "median_valid_seconds": round(statistics.median(valid_times), 1) if valid_times else None,
            "metered_replies": len(metered),
            "codex_tokens": {key: sum(u[key] for u in metered)
                             for key in ("input_tokens", "cached_input_tokens", "output_tokens")},
        }
    return {
        "tag": TAG, "date": max(r["date"] for rec in records.values() for group in rec for r in group),
        "route": "signed-in Codex CLI (ChatGPT subscription)", "reasoning_effort": EFFORT,
        "spent_usd": 0, "models": MODELS, "prompt": "c3", "image_max_side": 1024,
        "windows": dict(Counter(req.box for req in requests)), "photographed_pages": PANEL_PAGES,
        "observed": observed, "summary": summary, "target": TARGET, "w47_fit": teacher.fit(observed),
        "qwen36_c3_reference": reference, "gemini37_g2_magazine": gemini["review"]["g2"]["gap accuracy"],
        "paired_astra_minus_sol_pp_95": paired,
        "paired_draws": kit_gate.DRAWS, "paired_seed": kit_gate.SEED,
    }


def render(out):
    import seg_card

    def box_name(box):
        return "Illustrated Review" if box == "IllustratedReview" else box

    lines = [
        "# GPT-6.2 c3 segmentation teacher check", "",
        f"Sol and Astra ran at low reasoning effort through the signed-in Codex CLI on {out['date']}. "
        f"Each model completed {sum(out['windows'].values())} windows from the original W47 pack. "
        "The subscription run incurred $0 in additional charges.", "",
        "| Model | Box | Gaps correct | Gap accuracy | False splits | False merges | Pages exact | Failed windows |",
        "|---|---|---:|---:|---:|---:|---:|---:|",
    ]
    for r in out["observed"]:
        lines.append(f"| {out['models'][r['route']]} | {box_name(r['box'])} | {r['right']}/{r['known gaps']} | "
                     f"{r['gap accuracy']:.1%} | {r['false splits']} | {r['false merges']} | "
                     f"{r['pages exact']:.1%} | {r['failed windows']} |")
    lines += [
        "",
        f"The subscription screen uses **{out['target']['Sasha']:.1%} on Sasha** and "
        f"**{out['target']['IllustratedReview']:.0%} on the Illustrated Review**. "
        "Sasha uses the shipped 2B's score. The magazine target is close to Gemini 3.7 Flash's "
        f"{out['gemini37_g2_magazine']:.1%} on its article-rule g2 prompt. The original W47 screen used the "
        f"shipped 2B's {teacher.BAR['IllustratedReview']:.1%} on the magazine. "
        "[Original c3 teacher check](seg-kit-c3-teacher.md) · [Gemini g2](seg-magazine-rule.md).", "",
        "| Model | Pooled gap accuracy | Sasha target | Magazine target | Original W47 screen |",
        "|---|---:|---|---|---|",
    ]
    yes = {True: "met", False: "missed"}
    for model, r in out["summary"].items():
        m = r["targets_met"]
        lines.append(f"| {out['models'][model]} | {r['pooled']:.1%} | {yes[m['Sasha']]} | "
                     f"{yes[m['IllustratedReview']]} | {yes[out['w47_fit'][model]]} |")
    qualified = [out["models"][key] for key, row in out["summary"].items() if all(row["targets_met"].values())]
    verdict = (" and ".join(qualified) + " cleared both targets. The result supports testing a targeted relabel "
               "in W47.wh-seg-kit-c3-teacher-v2." if qualified else
               "Neither model cleared both targets. A subscription replacement remains unproven for "
               "W47.wh-seg-kit-c3-teacher-v2.")
    references = ", ".join(f"{box_name(box)} {value:.1%}" for box, value in out["qwen36_c3_reference"].items())
    lines += [
        "", f"The Qwen3.6 27B c3 teacher scored {references} on the same inputs.",
        "", verdict,
        "", "## Paired differences", "",
        "95% intervals for Astra minus Sol in percentage points, resampling the same documents for both models.", "",
        "| Box | Gap accuracy | Pages exact |", "|---|---:|---:|",
    ]
    for box, intervals in out["paired_astra_minus_sol_pp_95"].items():
        gap, exact = (f"{lo:+.1f} to {hi:+.1f}" for lo, hi in (intervals["gap accuracy"], intervals["pages exact"]))
        lines.append(f"| {box_name(box)} | {gap} | {exact} |")
    lines += ["", "## Collection", ""]
    for model, r in out["summary"].items():
        timing = r["median_valid_seconds"]
        lines.append(f"- **{out['models'][model]}.** {r['valid_windows']} valid windows, "
                     f"{r['returned_replies']} returned replies including {r['invalid_replies']} invalid."
                     + (f" Median time per valid reply was {timing:.1f} seconds." if timing is not None else ""))
        if r["metered_replies"]:
            tokens = r["codex_tokens"]
            lines.append(f"  Codex reported {tokens['input_tokens']:,} input tokens "
                         f"({tokens['cached_input_tokens']:,} cached) and {tokens['output_tokens']:,} output tokens "
                         f"on {r['metered_replies']} replies. Input totals include the CLI's own context.")
    lines += ["", "Offline replay uses `python3 ArchiveProcessor/scripts/segbench/seg_kit_c3_chatgpt.py score` "
              "with the local W47 pack and response cache.", ""]
    lines += seg_card.card(
        truth="The three locked boxes use the owner's photo labels and exclude unsure gaps. Exactness is measured "
              "on resolved document pages. SC0122 includes teacher-drafted truth and serves as an agreement diagnostic.",
        selection=f"Every window of the locked W47 pack, {out['photographed_pages']} photos across Sasha (61 windows), "
                  "the Illustrated Review (50), and SC0122 (68), in seven-page windows at stride three.",
        comparison="Both GPT models received the original W47 c3 prompt with cached Apple Vision text and the same "
                   "1024-pixel JPEG bytes in page order. The W47 scorer combines overlapping gap votes and applies "
                   "the original neutral vote after two invalid replies. The published Qwen3.6 c3 comparator used "
                   "vLLM at temperature zero with thinking off. Codex uses low reasoning effort and provider-managed "
                   "generation settings. Gemini's earlier g2 run uses the same article rule with a different request.",
        noise=f"{out['paired_draws']:,} paired document draws per box (seed {out['paired_seed']}). "
              "The intervals describe document-sample uncertainty on these boxes. One scored run per model "
              "and no measured GPT rerun floor.",
        scope="The screen measures a possible teacher on three boxes. The Illustrated Review informed the rule, and "
              "SC0122's truth is partly teacher-drafted. A targeted relabel's training benefit and its subscription "
              "usage still need measurement against the Qwen3.6-distilled student.",
    )
    return "\n".join(lines)


def score(root, jobs, requests):
    import kit_gate

    kit_gate.no_network()
    out = summarize(root, jobs, requests)
    md = render(out)
    REPORT.write_text(json.dumps(out, indent=1) + "\n")
    REPORT.with_suffix(".md").write_text(md)
    print(md)


def main():
    cli = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    cli.add_argument("--pack", type=Path, default=teacher.PACK)
    cli.add_argument("--store", type=Path, default=STORE)
    sub = cli.add_subparsers(dest="cmd", required=True)
    sub.add_parser("plan")
    c = sub.add_parser("collect")
    c.add_argument("model", choices=MODELS)
    c.add_argument("--limit", type=int, default=30)
    sub.add_parser("score")
    args = cli.parse_args()
    jobs, requests = panel(args.pack)
    if args.cmd == "collect":
        if args.limit < 1:
            cli.error("--limit must be positive")
        try:
            collect(args.store, args.model, requests, args.limit)
        except window.UsageLimit as error:
            raise SystemExit(f"Subscription limit reached. Resume after reset. {error}") from None
    elif args.cmd == "plan":
        print(dict(Counter(r.box for r in requests)), subscription.codex_reading())
        for model in MODELS:
            done = sum(complete(read(receipt(args.store, model, req))) for req in requests)
            print(f"{model}/{EFFORT}: {done}/{len(requests)} windows complete")
    else:
        score(args.store, jobs, requests)


if __name__ == "__main__":
    main()
