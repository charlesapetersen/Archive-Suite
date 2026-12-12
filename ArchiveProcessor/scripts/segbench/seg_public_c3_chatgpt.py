#!/usr/bin/env python3
"""Run the frozen CREST and Lincoln c3 window benchmark through the ChatGPT subscription.

Pass --inputs with the frozen image tree and its cache/{ocr,thumbs} directories.
Only collect calls Codex. Plan and score use local files, and score requires a valid
reply for every window. Raw replies stay in the item cache for offline replay.
"""
from __future__ import annotations

import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path
from statistics import median

import data
import method_window as window
import public_segmentation as public
import seg_kit_c3_chatgpt as collector
import seg_magazine_c3_chatgpt as subscription

TAG = "W46.gpt-seg-crest-lincoln-c3"
MODEL = "gpt-6.2-sol"
STORE = collector.STORE.parent / TAG
RECEIPTS = STORE / "receipts"
RESULT = public.MANIFESTS.parent / "seg-public-c3-chatgpt.json"
PANEL = {"CREST": (128, 44), "Lincoln": (261, 88)}
ROUTE = "window-cues-codex-gpt-6.2-sol-c3"


def panel(root):
    data.CACHE_DIR = root / "cache"
    columns, requests, digests = {}, {}, {}
    for box, (pages, expected_windows) in PANEL.items():
        col, manifest = public.load(box.lower(), root)
        jobs = window.windows(len(col.pages))
        if (col.name, len(col.pages), len(jobs)) != (box, pages, expected_windows):
            raise ValueError(f"{box}: frozen panel size changed")
        images = {}
        for page in col.pages:
            if not data.ocr_cache_path(box, page.n).is_file():
                raise ValueError(f"{box} page {page.n}: frozen Vision text is missing")
            image = data.CACHE_DIR / "thumbs" / str(window.THUMB_PX) / box / f"{page.n}.jpg"
            images[page.n] = image.read_bytes()
        columns[box] = col
        digests[box] = hashlib.sha256(json.dumps(manifest, sort_keys=True).encode()).hexdigest()
        for a, b in jobs:
            prompt, _, nums = subscription.request(col, a, b)
            requests[box, a, b] = collector.Request(box, tuple(nums), prompt, tuple(images[n] for n in nums))
    return columns, requests, digests


def records(request):
    return collector.read(collector.receipt(RECEIPTS, MODEL, request))


def summarize(columns, requests, digests):
    import rescore
    from seg_lincoln_cloud import score_sources

    rescore.no_network()
    responses = {key: records(req) for key, req in requests.items()}
    unscorable = Counter(
        box for (box, a, b), rec in responses.items() if not rec or not rec[-1]["valid"]
    )
    if unscorable:
        raise ValueError(f"Cannot score without every validated window. Missing or invalid: {dict(unscorable)}")

    def predict(col):
        def judge(c, a, b, allow_call=False):
            key = c.name, a, b
            return collector.answer(responses[key], requests[key].pages)

        return window.assemble(col, window.combine(col, judge), False)

    boxes = {}
    for box, col in columns.items():
        scored = score_sources(col, {ROUTE: predict}, rescore.CATALOGUE_COUNT[box])
        if scored["missing"]:
            raise ValueError(scored["missing"])
        receipts = [rec for (name, a, b), rec in responses.items() if name == box]
        attempts = [attempt for rec in receipts for attempt in rec]
        metered = [r["usage"] for r in attempts if r["usage"] is not None]
        boxes[box] = {
            "pages": scored["pages"],
            "windows": len(receipts),
            "truth_sha256": digests[box],
            "request_set_sha256": data.response_cache_key(
                [req.key(MODEL) for req in requests.values() if req.box == box]
            ),
            "score": scored["sources"][ROUTE],
            "returned_replies": len(attempts),
            "invalid_replies": sum(not r["valid"] for r in attempts),
            "median_valid_seconds": round(median(rec[-1]["wall_s"] for rec in receipts), 1),
            "metered_replies": len(metered),
            "codex_tokens": {key: sum(usage[key] for usage in metered)
                             for key in ("input_tokens", "cached_input_tokens", "output_tokens")},
        }
    return {
        "tag": TAG,
        "date": max(r["date"] for rec in responses.values() for r in rec),
        "route": "signed-in Codex CLI (ChatGPT subscription)",
        "route_id": ROUTE,
        "model": MODEL,
        "reasoning_effort": collector.EFFORT,
        "prompt": "c3",
        "image_max_side": window.THUMB_PX,
        "spent_usd": 0,
        "boxes": boxes,
    }


def render(result):
    from seg_card import card

    lines = [
        "# GPT-6.2 Sol segmentation on CREST and the Lincoln Papers", "",
        f"GPT-6.2 Sol ran through the signed-in Codex CLI at low reasoning effort on {result['date']}. "
        "The ChatGPT subscription run incurred $0 in additional charges.", "",
        "| Box | Windows | Pages in exact documents | False splits | False merges | Boundaries found | PQ | Kappa | MNDD |",
        "|---|---:|---:|---:|---:|---:|---:|---:|---:|",
    ]
    for box, row in result["boxes"].items():
        c, m = row["score"]["counts"], row["score"]["metrics"]
        lines.append(f"| {box} | {row['windows']} | {c['pages_exact']}/{c['doc_pages']} "
                     f"({m['pages_in_exact_doc']:.1%}) | {c['false_splits']} | {c['false_merges']} | "
                     f"{c['tp']}/{c['truth_bounds']} | {m['pq']:.3f} | {m['kappa']:.3f} | {m['mndd']} |")
    lincoln = result["boxes"]["Lincoln"]["score"]["metrics"]
    prior = json.loads((public.MANIFESTS / "lincoln-scores.json").read_text())
    claude = prior["models"]["window-cues-claude"]["metrics"]
    lines += [
        "",
        f"On Lincoln, Sol put {lincoln['pages_in_exact_doc']:.1%} of pages in exact documents, "
        f"compared with {claude['pages_in_exact_doc']:.1%} for Claude Sonnet 5.5 c1. Their exactness "
        f"on resolved pages was {lincoln['pages_in_exact_doc_resolved']:.1%} and "
        f"{claude['pages_in_exact_doc_resolved']:.1%}, respectively. Sol's boundary F1 was "
        f"{lincoln['boundary_f1']:.3f} and its PQ was {lincoln['pq']:.3f}. Claude's boundary F1 "
        f"was {claude['boundary_f1']:.3f} and its PQ was {claude['pq']:.3f}.",
    ]
    lines += ["", "## Collection", ""]
    for box, row in result["boxes"].items():
        lines.append(f"- **{box}.** {row['windows']} valid windows from {row['returned_replies']} replies, "
                     f"including {row['invalid_replies']} invalid replies. Median time per valid reply "
                     f"was {row['median_valid_seconds']:.1f} seconds.")
        if row["metered_replies"]:
            tokens = row["codex_tokens"]
            lines.append(f"  Codex reported {tokens['input_tokens']:,} input tokens "
                         f"({tokens['cached_input_tokens']:,} cached) and {tokens['output_tokens']:,} output "
                         f"tokens on {row['metered_replies']} replies. Input includes the CLI's own context.")
    lines += ["", "[Public box selection and audit](public-segmentation.md). "
              "[Other hosted runs](seg-lincoln-gateway.md).", ""]
    lines += card(
        truth="The initial audit checked every supplied page against the ten document rules. The frozen manifests "
              "incorporate the owner's rulings on disputed gaps. Four unsure gaps on CREST and three on Lincoln "
              "are excluded from the boundary counts. Exact-document scores use each route's own call at those gaps.",
        selection="All 132 windows across the two frozen public boxes, covering 128 CREST pages and 261 "
                  "Lincoln Papers pages. Seven-page windows at stride three with the existing short end windows.",
        comparison="Prompt c3 adds the article-within-issue rule to the established c1 request. Each request "
                   "uses the backed-up 1600-pixel benchmark thumbnails in page order with cached Apple Vision text. "
                   "Truth labels and catalogue counts stay with the scorer. It combines overlapping gap votes "
                   "and uses the model's photo labels. Existing Claude and Gemini rows vary in prompt and route.",
        noise="One validated collection per window gives a single-run estimate. "
              "Response time is end-to-end CLI time for a successful reply.",
        scope="These two selections measure document segmentation on the supplied public pages.",
    )
    return "\n".join(lines)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--inputs", type=Path, default=STORE / "inputs")
    parser.add_argument("command", choices=("plan", "collect", "score"))
    parser.add_argument("--limit", type=int, default=sum(windows for _, windows in PANEL.values()))
    args = parser.parse_args()
    if args.limit < 1:
        parser.error("--limit must be positive")
    columns, requests, digests = panel(args.inputs)
    if args.command == "collect":
        try:
            collector.collect(RECEIPTS, MODEL, list(requests.values()), args.limit)
        except window.UsageLimit as error:
            raise SystemExit(f"Subscription limit reached. Resume after reset. {error}") from None
    elif args.command == "plan":
        for box, (_, total) in PANEL.items():
            replies = [records(r) for r in requests.values() if r.box == box]
            complete = sum(bool(rec and rec[-1]["valid"]) for rec in replies)
            failed = sum(collector.complete(rec) and not rec[-1]["valid"] for rec in replies)
            print(f"{box}: {complete}/{total} valid windows, {failed} exhausted validation retries")
        print(subscription.codex_reading())
    else:
        result = summarize(columns, requests, digests)
        RESULT.write_text(json.dumps(result, indent=2) + "\n")
        RESULT.with_suffix(".md").write_text(render(result))


if __name__ == "__main__":
    main()
