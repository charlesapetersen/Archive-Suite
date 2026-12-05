"""Replay note-link detections locally and export only aggregate scores."""
from __future__ import annotations

from collections import Counter
from itertools import combinations
import json
from pathlib import Path
import random
import re
import statistics
import subprocess
import tempfile
import unicodedata

import note_link_vlm_chatgpt as run
import note_link_vlm_pilot as pilot

NEON = "gemini-4-neon-low"
NAMES = {**run.MODELS, NEON: "Gemini 4 Neon"}
LAYOUTS = dict(pilot.WORKS)
ENDNOTES = {key for key, layout in pilot.WORKS if layout.endswith("endnotes")}
EXPECTED = dict(zip(LAYOUTS, (13, 45, 42, 39, 5), strict=True))
ROUNDS = 5000


def label(value):
    return unicodedata.normalize("NFKC", value.strip())


def markers(raw):
    """Accept exactly the marker-box schema. None denotes an unusable reply."""
    try:
        answer = json.loads(raw)
    except (ValueError, TypeError):
        return None
    if not isinstance(answer, list):
        return None
    cleaned = []
    for marker in answer:
        if not isinstance(marker, dict) or set(marker) != {"label", "box_2d"}:
            return None
        value, box = marker["label"], marker["box_2d"]
        if not isinstance(value, str) or not re.fullmatch(r"[1-9][0-9]{0,2}|[*†‡§]", label(value)):
            return None
        if not isinstance(box, list) or len(box) != 4 or not all(type(n) is int and 0 <= n <= 1000 for n in box):
            return None
        y0, x0, y1, x1 = box
        if y0 >= y1 or x0 >= x1:
            return None
        cleaned.append({"label": label(value), "box_2d": box})
    return cleaned


def score_page(truth, detected, same_flags):
    """W49 credit by page and destination kind. Match repeated labels by count."""
    expected_labels = Counter(label(m["label"]) for m in truth)
    expected_kinds = Counter(m["has_same_page_note"] for m in truth)
    found = sum((expected_kinds & Counter(same_flags)).values())
    return Counter(pages=1, gt=len(truth), detected=len(detected), matched_markers=sum(
        (expected_labels & Counter(m["label"] for m in detected)).values()),
        correct_links=found, wrong_links=len(same_flags) - found)


def load_arms(root, pages, models):
    arms = {}
    for model in models:
        replies = [run.cached(root, p, model) for p in pages]
        missing = replies.count(None)
        if missing:
            raise ValueError(f"{model}: {missing} replies pending. Complete collection before scoring.")
        arms[model] = [(markers(r["text"]), r["seconds"], r["usage"]) for r in replies]

    neon = []
    for page in pages:
        path = pilot.PILOT_CACHE / "preds" / NEON / f"{page.work}_{page.stem}.json"
        reply = json.loads(path.read_text())
        detections = markers(json.dumps(reply["markers"])) if reply["parse_ok"] else None
        if detections is None or reply["finish"] != "STOP":
            raise ValueError("A cached W49 Neon reply differs from the published 81 usable pages.")
        neon.append((detections, reply["latency_s"], None))
    arms[NEON] = neon
    return arms


def load_truth(pages):
    truth = []
    counts = Counter()
    for page in pages:
        data = (pilot.BASE_CACHE / "truth" / page.work / f"{page.stem}.json").read_bytes()
        if run.sha256(data) != page.truth_hash:
            raise ValueError("The W49 truth freeze checksum differs.")
        found = json.loads(data)["truth"]["markers"]
        truth.append(found)
        counts[page.work] += len(found)
    if counts != EXPECTED:
        raise ValueError("The frozen W49 marker counts differ from the pilot.")
    return truth


def replay_pages(diag, vision, predictions):
    indices = {page["index"] for page in diag}
    if predictions.keys() - indices or indices - vision.keys():
        raise ValueError("The W49 replay is missing required frozen Vision pages.")
    pages = []
    for page in sorted(diag, key=lambda p: p["index"]):
        i = page["index"]
        source = vision[i]
        sites = pilot.replay_markers(predictions[i], page["lines"]) if i in predictions else source["markers"]
        pages.append({"index": i, "lines": page["lines"], "rules": page.get("rules", []),
                      "raised_labels": source["raised_labels"], "markers": sites})
    return pages


def replay(root, pages, arms):
    with tempfile.TemporaryDirectory(prefix="replay-", dir=root) as folder:
        scratch = Path(folder)
        binary = pilot.build_replay_bin(scratch)
        in_path, out_path = scratch / "input.json", scratch / "output.json"
        result = {name: {} for name in arms}
        for work in LAYOUTS:
            diag = json.loads((pilot.DIAG_CACHE / f"{work}.json").read_text())
            data = json.loads((pilot.BASE_CACHE / "linker_out" / f"{work}.json").read_text())
            vision = {p["index"]: p for p in data["pages"]}
            for name, replies in arms.items():
                predictions = {p.index: r[0] or [] for p, r in zip(pages, replies, strict=True) if p.work == work}
                in_path.write_text(json.dumps(replay_pages(diag, vision, predictions)))
                subprocess.run([str(binary), str(in_path), str(out_path)], check=True)
                for link in json.loads(out_path.read_text())["links"]:
                    i = link["source"]
                    if i in predictions:
                        result[name].setdefault((work, i), []).append(link["target"] == i)
        return result


def page_scores(pages, truth, replies, links):
    rows = []
    for page, expected, (detected, _, _) in zip(pages, truth, replies, strict=True):
        row = score_page(expected, detected or [], links.get((page.work, page.index), []))
        row["usable_replies"] = int(detected is not None)
        rows.append(row)
    return rows


def aggregate(rows, indices):
    total = Counter()
    for i in indices:
        total.update(rows[i])
    return dict(total)


def paired(a, b, by_work):
    """Resample paired pages within each work and pool numerators/denominators."""
    metrics = ("matched_markers", "correct_links")
    strata = [[(a[i]["gt"], *(a[i][k] - b[i][k] for k in metrics)) for i in inds] for inds in by_work]
    all_pages = [row for work in strata for row in work]
    gt, *deltas = map(sum, zip(*all_pages))
    sims = {metric: [] for metric in metrics}
    rng = random.Random(52)
    for _ in range(ROUNDS):
        draw = [row for work in strata for row in rng.choices(work, k=len(work))]
        denom, *nums = map(sum, zip(*draw))
        if denom:
            for metric, num in zip(metrics, nums, strict=True):
                sims[metric].append(100 * num / denom)
    out = {}
    for col, (metric, delta) in enumerate(zip(metrics, deltas, strict=True), 1):
        samples = sorted(sims[metric])
        out[metric] = {"delta_pp": round(100 * delta / gt, 2),
                       "interval_pp": [round(samples[int(q * (len(samples) - 1))], 2) for q in (0.025, 0.975)],
                       "page_wins_ties_losses": [sum(row[col] > 0 for row in all_pages),
                                                 sum(row[col] == 0 for row in all_pages),
                                                 sum(row[col] < 0 for row in all_pages)]}
    out["wrong_links_delta"] = sum(a[i]["wrong_links"] - b[i]["wrong_links"] for work in by_work for i in work)
    return out


def summarize(pages, truth, arms, links):
    groups = {layout: [i for i, page in enumerate(pages) if page.work == key] for key, layout in LAYOUTS.items()}
    endnotes = [groups[LAYOUTS[key]] for key in LAYOUTS if key in ENDNOTES]
    strata = {"pooled": list(groups.values()), "backmatter_endnotes": endnotes}
    for name, group in strata.items():
        groups[name] = [i for work in group for i in work]
    scores = {name: page_scores(pages, truth, replies, links[name]) for name, replies in arms.items()}
    results = {}
    for name, rows in scores.items():
        replies = arms[name]
        results[name] = {"name": NAMES[name], "groups": {key: aggregate(rows, ids) for key, ids in groups.items()}}
        if name != NEON:
            metered = [usage for _, _, usage in replies if usage is not None]
            results[name].update(median_seconds=round(statistics.median(s for _, s, _ in replies), 2),
                                 metered_replies=len(metered),
                                 codex_tokens={k: sum(u.get(k, 0) for u in metered) for k in (
                                     "inputTokens", "cachedInputTokens", "outputTokens", "reasoningOutputTokens")})
    comparisons = [{"model": a, "comparator": b,
                    "groups": {name: paired(scores[a], scores[b], group) for name, group in strata.items()}}
                   for a, b in combinations(arms, 2)]
    historical_neon = {"label_recall": [144, 144], "pooled_links": [105, 144],
                       "backmatter_endnote_links": [74, 84], "wrong_links": 0}
    return {"tag": run.TAG, "source": "W49 frozen development pages and cached Gemini 4 Neon replies",
            "reasoning_effort": run.EFFORT, "spent_usd": 0, "historical_neon": historical_neon,
            "arms": results, "paired": comparisons, "bootstrap_rounds": ROUNDS}


def publish(root, pages, models):
    arms = load_arms(root, pages, models)
    truth = load_truth(pages)
    data = summarize(pages, truth, arms, replay(root, pages, arms))
    path = pilot.RESULTS / "gpt-note-link-vlm-pilot.json"
    path.write_text(json.dumps(data, indent=2) + "\n")
    print(path)
