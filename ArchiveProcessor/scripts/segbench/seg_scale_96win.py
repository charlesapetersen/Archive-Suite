#!/usr/bin/env python3
"""W46.seg-scale-96win-probe (1C-3): Optional 96-window segmenter scale diagnostic (2B vs 9B vs 27B-FP8).

Usage:
  seg_scale_96win.py select --public-root DIR --out FREEZE_JSON
  seg_scale_96win.py pack   --public-root DIR --freeze FREEZE_JSON --out PACK_DIR \
      --shipped-adapter DIR --strict-all-adapter DIR
  seg_scale_96win.py score  --public-root DIR --freeze FREEZE_JSON --results RES_DIR \
      [--out-json PATH] [--out-md PATH] [--queue-wait-s SEC] [--cu-used CU]

Selection is strictly 2B-only (zero access to ground truth):
  1. Flag every gap where overlapping stride-3 windows in the cached shipped-c1 2B replies disagree
     on `decision` ("new" vs "cont"), and include every window covering any flagged gap.
  2. Fill remaining slots up to 96 windows with evenly-spaced unflagged adjacent window pairs across
     all five available dev screen boxes (Stanton, RG165, Sasha, CREST, Lincoln) so both missed 2B
     errors and any larger-model regressions on unflagged gaps are measured.
  3. Freeze the 96-window list and SHA-256 digests before any GPU reply is collected.
"""
from __future__ import annotations

import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path
import shutil
import sys
import time
from typing import Any

HERE = Path(__file__).resolve().parent
if str(HERE) not in sys.path:
    sys.path.insert(0, str(HERE))
if str(HERE / "institutional-compute") not in sys.path:
    sys.path.insert(0, str(HERE / "institutional-compute"))

import data
import method_local as L
import method_openrouter as R
import method_window as W
import public_segmentation as P
from score import PHOTO, doc_unsure

TAG = "W46.seg-scale-96win-probe"
BASE_2B_MODEL = "Qwen/Qwen3.5-2B"
BASE_2B_REV = "15852e8c16360a2fea060d615a32b45270f8a8fc"
BOX_SPECS = (
    ("Stanton", "owner", "fs-seg-2b", False),
    ("RG165", "owner", "fs-seg-2b", False),
    ("Sasha", "owner", "seg-2b-8bit", True),
    ("crest", "public", "fs-seg-2b", False),
    ("lincoln", "public", "fs-seg-2b", False),
)
CANDIDATES = (
    {
        "cid": "scale-seg-2b-shipped",
        "label": "2B shipped-c1 (bf16 vLLM)",
        "adapter_slot": "shipped-c1",
        "base_model": BASE_2B_MODEL,
        "base_revision": BASE_2B_REV,
        "max_model_len": 32768,
        "concurrency": 16,
        "args": ["--gpu-memory-utilization", "0.90"],
    },
    {
        "cid": "scale-seg-2b-strict-all",
        "label": "2B strict-all (bf16 vLLM)",
        "adapter_slot": "strict-all",
        "base_model": BASE_2B_MODEL,
        "base_revision": BASE_2B_REV,
        "max_model_len": 32768,
        "concurrency": 16,
        "args": ["--gpu-memory-utilization", "0.90"],
    },
    {
        "cid": "scale-qwen3.5-9b",
        "label": "Qwen3.5-9B base (bf16 vLLM)",
        "max_model_len": 32768,
        "concurrency": 16,
        "args": ["--gpu-memory-utilization", "0.90"],
    },
    {
        "cid": "scale-qwen3.6-27b-fp8",
        "label": "Qwen3.6-27B-FP8 base (vLLM)",
        "max_model_len": 32768,
        "concurrency": 16,
        "args": ["--gpu-memory-utilization", "0.90"],
    },
)
DEFAULT_SHIPPED_ADAPTER = Path.home() / "Models/archive-suite/seg-2b-shipped-c1-adapter/adapter"
DEFAULT_STRICT_ALL_ADAPTER = (
    Path.home() / ".local/state/archive-autonomous/artifacts/seg-general-train-results-20261129/strict-all/adapter"
)
RESULTS_DIR = HERE.parents[1] / "segbench-results"


def _sha256_bytes(blob: bytes) -> str:
    return hashlib.sha256(blob).hexdigest()


def _sha256_file(path: Path) -> str:
    return hashlib.file_digest(path.open("rb"), "sha256").hexdigest()


def load_boxes(public_root: Path) -> list[tuple[Any, Path, str, bool]]:
    """Load the 5 dev screen boxes with their frozen Vision OCR text."""
    orig_cache = data.CACHE_DIR
    loaded = []
    try:
        for name, kind, key, use_local in BOX_SPECS:
            if kind == "owner":
                data.CACHE_DIR = orig_cache
                col = data.load(name, with_exif=False)
                cache_dir = orig_cache
            else:
                col, _ = P.load(name, public_root)
                cache_dir = public_root / "cache"
                data.CACHE_DIR = cache_dir
            for page in col.pages:
                ocr_path = cache_dir / "ocr" / col.name / f"{page.n}.txt"
                if not ocr_path.is_file():
                    raise FileNotFoundError(f"missing frozen Vision OCR for {col.name} page {page.n}: {ocr_path}")
                page._text = ocr_path.read_text(encoding="utf-8")
            loaded.append((col, cache_dir, key, use_local))
    finally:
        data.CACHE_DIR = orig_cache
    return loaded


def select_windows_2b_only(
    box_windows: dict[str, list[tuple[int, int]]],
    box_answers: dict[str, dict[tuple[int, int], dict | None]],
    target_windows: int = 96,
) -> tuple[list[dict[str, Any]], dict[str, list[int]]]:
    """Select up to `target_windows` windows using ONLY 2B overlap disagreement + evenly-spaced unflagged pairs.

    Never reads ground truth. Returns (selected_entries, flagged_gaps_by_box).
    """
    flagged_gaps_by_box: dict[str, list[int]] = {}
    flagged_wins_by_box: dict[str, set[tuple[int, int]]] = {}
    win_flagged_gaps: dict[tuple[str, int, int], list[int]] = {}

    for box_name, wins in box_windows.items():
        gap_votes: dict[int, list[str]] = {}
        gap_wins: dict[int, list[tuple[int, int]]] = {}
        answers = box_answers[box_name]
        for w in wins:
            ans = answers.get(w)
            if not ans:
                continue
            for left_n, info in ans["boundaries"].items():
                gap_votes.setdefault(int(left_n), []).append(info["decision"])
                gap_wins.setdefault(int(left_n), []).append(w)
        fg = sorted(n for n, vs in gap_votes.items() if len(set(vs)) > 1)
        flagged_gaps_by_box[box_name] = fg
        fw: set[tuple[int, int]] = set()
        for n in fg:
            for w in gap_wins[n]:
                fw.add(w)
                win_flagged_gaps.setdefault((box_name, w[0], w[1]), []).append(n)
        flagged_wins_by_box[box_name] = fw

    total_flagged = sum(len(s) for s in flagged_wins_by_box.values())
    if total_flagged > target_windows:
        raise ValueError(f"flagged windows ({total_flagged}) exceed target_windows ({target_windows})")

    # Remaining slots filled with evenly-spaced unflagged adjacent window pairs across boxes
    remaining = target_windows - total_flagged
    control_wins_by_box: dict[str, set[tuple[int, int]]] = {b: set() for b in box_windows}
    if remaining > 0:
        avail_pairs: dict[str, list[tuple[tuple[int, int], tuple[int, int]]]] = {}
        for box_name, wins in box_windows.items():
            fw = flagged_wins_by_box[box_name]
            pairs = []
            i = 0
            while i + 1 < len(wins):
                if wins[i] not in fw and wins[i + 1] not in fw:
                    pairs.append((wins[i], wins[i + 1]))
                    i += 2  # non-overlapping pairs so each pair contributes 2 distinct windows
                else:
                    i += 1
            avail_pairs[box_name] = pairs

        # Round-robin pair allocation across boxes, ordered by box size descending for extra pairs
        pair_budget = remaining // 2
        box_order = sorted(box_windows.keys(), key=lambda b: (-len(box_windows[b]), b))
        pair_counts: dict[str, int] = {b: 0 for b in box_windows}
        # First pass: 1 pair per box that has at least 1 available pair
        for b in box_order:
            if pair_budget > 0 and avail_pairs[b]:
                pair_counts[b] += 1
                pair_budget -= 1
        # Additional passes: distribute remaining pairs to boxes with capacity
        while pair_budget > 0:
            progressed = False
            for b in box_order:
                if pair_budget > 0 and pair_counts[b] < len(avail_pairs[b]):
                    pair_counts[b] += 1
                    pair_budget -= 1
                    progressed = True
            if not progressed:
                break

        for b, k in pair_counts.items():
            pairs = avail_pairs[b]
            if k <= 0:
                continue
            # Evenly-spaced indices in [0, len(pairs)-1]
            if k == 1:
                idxs = [len(pairs) // 2]
            else:
                idxs = [round(j * (len(pairs) - 1) / (k - 1)) for j in range(k)]
            for idx in idxs:
                w1, w2 = pairs[idx]
                control_wins_by_box[b].add(w1)
                control_wins_by_box[b].add(w2)

        # If remaining was odd, add 1 single evenly-spaced unflagged window from the largest box with room
        leftover = target_windows - total_flagged - sum(len(s) for s in control_wins_by_box.values())
        for b in box_order:
            if leftover <= 0:
                break
            used = flagged_wins_by_box[b] | control_wins_by_box[b]
            unflagged = [w for w in box_windows[b] if w not in used]
            if unflagged:
                control_wins_by_box[b].add(unflagged[len(unflagged) // 2])
                leftover -= 1

    selected: list[dict[str, Any]] = []
    for box_name, wins in box_windows.items():
        fw = flagged_wins_by_box[box_name]
        cw = control_wins_by_box[box_name]
        for a, b in wins:
            if (a, b) in fw:
                role = "flagged"
            elif (a, b) in cw:
                role = "control"
            else:
                continue
            selected.append({
                "box": box_name,
                "lo": a,
                "hi": b,
                "role": role,
                "flagged_gaps": sorted(win_flagged_gaps.get((box_name, a, b), [])),
            })
    return selected, flagged_gaps_by_box


def combine_subset_votes(
    answers: dict[tuple[int, int], dict | None],
) -> dict[int, dict[str, Any]]:
    """Combine overlapping window votes for all gaps covered by `answers` using method_window's rule.

    Each valid vote contributes 1.0 for 'new' or 0.0 for 'cont', weighted by confidence (default 1.0).
    Threshold >= 0.5 -> 'New', < 0.5 -> 'Cont'.
    """
    gap_votes: dict[int, list[tuple[float, float]]] = {}
    for ans in answers.values():
        if not ans:
            continue
        for left_n, info in ans["boundaries"].items():
            val = 1.0 if info["decision"] == "new" else 0.0
            conf = float(info.get("confidence", 1.0))
            gap_votes.setdefault(int(left_n), []).append((val, conf))
    out: dict[int, dict[str, Any]] = {}
    for left_n, votes in gap_votes.items():
        wsum = sum(c for _, c in votes)
        score = sum(v * c for v, c in votes) / wsum if wsum > 0 else sum(v for v, _ in votes) / len(votes)
        pred = "New" if score >= 0.5 else "Cont"
        out[left_n] = {"pred": pred, "score": round(score, 4), "votes": len(votes)}
    return out


def known_gaps_of(col) -> dict[int, str]:
    """Return {left_page_n: right_truth_label} for all known non-photo non-unsure gaps in `col`."""
    truth = col.labels
    unsure = doc_unsure(truth)
    out = {}
    for i, (lt, rt) in enumerate(zip(truth, truth[1:])):
        if lt in PHOTO or rt in PHOTO or i + 1 in unsure:
            continue
        out[col.pages[i].n] = rt
    return out


def support_modules() -> list[Path]:
    """Bench modules cluster_seg.py imports, as paths relative to segbench."""
    import cluster_seg  # noqa: F401
    out = set()
    for m in list(sys.modules.values()):
        f = getattr(m, "__file__", None)
        if f and Path(f).resolve().is_relative_to(HERE) and "site-packages" not in f:
            out.add(Path(f).resolve().relative_to(HERE))
    return sorted(out)


def cmd_select(args: argparse.Namespace) -> None:
    loaded = load_boxes(args.public_root)
    orig_cache = data.CACHE_DIR
    box_windows: dict[str, list[tuple[int, int]]] = {}
    box_answers: dict[str, dict[tuple[int, int], dict | None]] = {}
    box_requests: dict[tuple[str, int, int], tuple[str, list[Path], list[int]]] = {}
    box_meta: dict[str, dict[str, Any]] = {}

    try:
        for col, cache_dir, key, use_local in loaded:
            data.CACHE_DIR = cache_dir
            wins = list(W.windows(len(col.pages)))
            box_windows[col.name] = wins
            cache = L.cache(key) if use_local else R.cache(key)
            answers: dict[tuple[int, int], dict | None] = {}
            missing = 0
            for a, b in wins:
                prompt, thumbs, nums = L.request(col, a, b)
                box_requests[(col.name, a, b)] = (prompt, thumbs, nums)
                ck = L.cache_key(key, prompt, thumbs) if use_local else R.cache_key(key, prompt, thumbs)
                hit = cache.get(ck)
                if hit is None:
                    missing += 1
                    answers[(a, b)] = None
                else:
                    answers[(a, b)] = W.parse_answer(hit["result"], nums) if hit["status"] == "ok" else None
            if missing:
                raise RuntimeError(f"{col.name}: {missing} windows missing cached 2B ({key}) replies")
            box_answers[col.name] = answers
            src_hash = hashlib.sha256()
            for p in col.pages:
                src_hash.update(json.dumps([p.n, p.label, data.file_hash(p.path)]).encode())
            src_hash.update(json.dumps(list(col.unsure)).encode())
            box_meta[col.name] = {
                "pages": len(col.pages),
                "total_windows": len(wins),
                "selection_2b_key": key,
                "source_sha256": src_hash.hexdigest(),
            }
    finally:
        data.CACHE_DIR = orig_cache

    selected, flagged_gaps_by_box = select_windows_2b_only(box_windows, box_answers, target_windows=args.target_windows)

    enriched = []
    for item in selected:
        prompt, thumbs, nums = box_requests[(item["box"], item["lo"], item["hi"])]
        enriched.append({
            **item,
            "nums": nums,
            "prompt_sha256": _sha256_bytes(prompt.encode("utf-8")),
            "thumb_sha256s": [_sha256_file(t) for t in thumbs],
        })

    for bname, meta in box_meta.items():
        b_sel = [w for w in enriched if w["box"] == bname]
        meta["flagged_gaps"] = flagged_gaps_by_box[bname]
        meta["selected_flagged_windows"] = sum(w["role"] == "flagged" for w in b_sel)
        meta["selected_control_windows"] = sum(w["role"] == "control" for w in b_sel)

    payload = {
        "tag": TAG,
        "rule": "2b-overlap-disagreement + evenly-spaced unflagged adjacent pairs",
        "target_windows": args.target_windows,
        "selected_windows": len(enriched),
        "flagged_windows": sum(w["role"] == "flagged" for w in enriched),
        "control_windows": sum(w["role"] == "control" for w in enriched),
        "boxes": box_meta,
        "windows": enriched,
    }
    payload["freeze_sha256"] = _sha256_bytes(json.dumps(payload, sort_keys=True).encode("utf-8"))
    args.out.parent.mkdir(parents=True, exist_ok=True)
    args.out.write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")
    print(f"Froze {len(enriched)} windows ({payload['flagged_windows']} flagged + {payload['control_windows']} control) -> {args.out}")
    print(f"freeze_sha256: {payload['freeze_sha256']}")


def _copy_adapter(src: Path, dst: Path) -> dict[str, str]:
    if not (src / "adapter_model.safetensors").is_file() or not (src / "adapter_config.json").is_file():
        raise FileNotFoundError(f"incomplete adapter directory: {src}")
    dst.mkdir(parents=True, exist_ok=True)
    hashes: dict[str, str] = {}
    for p in sorted(src.iterdir()):
        if p.is_file() and not p.name.startswith("."):
            shutil.copy2(p, dst / p.name)
            hashes[p.name] = _sha256_file(dst / p.name)
    return hashes


def cmd_pack(args: argparse.Namespace) -> None:
    freeze = json.loads(args.freeze.read_text(encoding="utf-8"))
    out = args.out
    if out.exists():
        raise SystemExit(f"{out} already exists; pick a new path")
    tmp = out.with_name(out.name + ".tmp")
    if tmp.exists():
        shutil.rmtree(tmp)
    tmp.mkdir(parents=True)

    loaded = load_boxes(args.public_root)
    by_name = {col.name: (col, cache_dir) for col, cache_dir, _, _ in loaded}
    orig_cache = data.CACHE_DIR
    reqs = []
    pages = set()
    try:
        for w in freeze["windows"]:
            col, cache_dir = by_name[w["box"]]
            data.CACHE_DIR = cache_dir
            prompt, thumbs, nums = L.request(col, w["lo"], w["hi"])
            if nums != w["nums"] or _sha256_bytes(prompt.encode("utf-8")) != w["prompt_sha256"]:
                raise RuntimeError(f"frozen request mismatch for {w['box']} {w['lo']}..{w['hi']}")
            for n, t in zip(nums, thumbs):
                if (col.name, n) not in pages:
                    img_path = tmp / "images" / col.name / f"{n}.jpg"
                    img_path.parent.mkdir(parents=True, exist_ok=True)
                    img_path.write_bytes(R.image_jpeg(t, L.MAX_SIDE))
                    pages.add((col.name, n))
            reqs.append((col.name, w["lo"], w["hi"], prompt, thumbs, nums))
    finally:
        data.CACHE_DIR = orig_cache

    adapter_sources = {
        "shipped-c1": args.shipped_adapter,
        "strict-all": args.strict_all_adapter,
    }
    adapter_hashes: dict[str, dict[str, str]] = {}
    for slot, src in adapter_sources.items():
        adapter_hashes[slot] = _copy_adapter(src, tmp / "adapters" / slot)

    cands_cfg = []
    for c in CANDIDATES:
        key = c["cid"]
        model = R.entry(key)[0]
        if R.side_of(key) != L.MAX_SIDE:
            raise SystemExit(f"{key} side {R.side_of(key)} != {L.MAX_SIDE}")
        d = tmp / key
        d.mkdir()
        rows = [
            {"box": box, "window": nums, "cache_key": R.cache_key(key, prompt, thumbs), "prompt": prompt}
            for box, _, _, prompt, thumbs, nums in reqs
        ]
        (d / "windows.jsonl").write_text("".join(json.dumps(r) + "\n" for r in rows), encoding="utf-8")
        (d / "pack.json").write_text(json.dumps({
            "key": key,
            "model": model,
            "side": R.side_of(key),
            "max_tokens": R.MAX_TOKENS,
            "prompt_version": R.PROMPT_VERSION,
            "prompt_id": "c1",
            "boxes": sorted({r["box"] for r in rows}),
            "pages": len(pages),
            "windows": len(rows),
            "freeze_sha256": freeze["freeze_sha256"],
            "made": time.strftime("%Y-%m-%dT%H:%M:%S"),
        }, indent=2) + "\n", encoding="utf-8")
        entry_cfg: dict[str, Any] = {
            "key": key,
            "model": model,
            "max_model_len": c["max_model_len"],
            "concurrency": c["concurrency"],
            "args": list(c["args"]),
        }
        if "adapter_slot" in c:
            entry_cfg["adapter_rel"] = f"adapters/{c['adapter_slot']}"
            entry_cfg["base_model"] = c["base_model"]
            entry_cfg["base_revision"] = c["base_revision"]
            entry_cfg["adapter_sha256"] = adapter_hashes[c["adapter_slot"]]
        cands_cfg.append(entry_cfg)

    for rel in support_modules():
        dst = tmp / "segbench" / rel
        dst.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(HERE / rel, dst)

    (tmp / "freeze.json").write_text(json.dumps(freeze, indent=2) + "\n", encoding="utf-8")
    (tmp / "pack-type.json").write_text(json.dumps({
        "pack_type": "vllm-seg",
        "tag": TAG,
        "freeze_sha256": freeze["freeze_sha256"],
        "candidates": cands_cfg,
    }, indent=2) + "\n", encoding="utf-8")
    tmp.rename(out)
    print(f"Packed {len(reqs)} windows ({len(pages)} unique pages) x {len(cands_cfg)} candidates -> {out}")


def _load_candidate_answers(
    res_dir: Path,
    key: str,
    expected_keys: dict[str, tuple[str, int, int, list[int]]],
) -> tuple[dict[tuple[str, int, int], dict | None], dict[str, Any]]:
    from cluster_seg import answer_lines

    ans_path = res_dir / key / "answers.jsonl"
    if not ans_path.is_file():
        raise FileNotFoundError(f"missing answers for {key}: {ans_path}")
    latest: dict[str, dict] = {}
    for rec in answer_lines(ans_path):
        ck = rec["cache_key"]
        if ck not in expected_keys:
            raise ValueError(f"{key}: unexpected cache_key {ck}")
        latest[ck] = rec
    parsed: dict[tuple[str, int, int], dict | None] = {}
    ok_n = 0
    fail_n = 0
    missing_n = 0
    for ck, (box, lo, hi, nums) in expected_keys.items():
        rec = latest.get(ck)
        if rec is None:
            missing_n += 1
            parsed[(box, lo, hi)] = None
        elif rec.get("status") == "ok":
            parsed[(box, lo, hi)] = W.parse_answer(rec["result"], nums)
            ok_n += 1
        else:
            parsed[(box, lo, hi)] = None
            fail_n += 1
    metrics_path = res_dir / f"{key}-metrics.json"
    metrics = json.loads(metrics_path.read_text(encoding="utf-8")) if metrics_path.is_file() else {}
    summaries = sorted((res_dir / key).glob("summary-*.json"))
    summary = json.loads(summaries[-1].read_text(encoding="utf-8")) if summaries else {}
    return parsed, {
        "windows_ok": ok_n,
        "windows_failed": fail_n,
        "windows_missing": missing_n,
        "metrics": metrics,
        "summary": summary,
    }


def _tally_gaps(
    pred_by_box: dict[str, dict[int, dict[str, Any]]],
    truth_by_box: dict[str, dict[int, str]],
    gap_subset_by_box: dict[str, set[int]],
) -> dict[str, Any]:
    known = 0
    answered = 0
    correct = 0
    false_splits = 0
    missed_starts = 0
    per_gap: dict[tuple[str, int], str] = {}
    for bname, gset in gap_subset_by_box.items():
        truth = truth_by_box[bname]
        preds = pred_by_box[bname]
        for n in sorted(gset):
            if n not in truth:
                continue
            known += 1
            if n not in preds:
                per_gap[(bname, n)] = "unanswered"
                continue
            answered += 1
            if preds[n]["pred"] == truth[n]:
                correct += 1
                per_gap[(bname, n)] = "correct"
            elif truth[n] == "New":
                missed_starts += 1
                per_gap[(bname, n)] = "missed_start"
            else:
                false_splits += 1
                per_gap[(bname, n)] = "false_split"
    acc = round(100.0 * correct / answered, 2) if answered else None
    return {
        "known_gaps": known,
        "answered_gaps": answered,
        "unanswered_gaps": known - answered,
        "correct": correct,
        "false_splits": false_splits,
        "missed_starts": missed_starts,
        "gap_accuracy_pct": acc,
        "_per_gap": per_gap,
    }


def _paired_diff(ref_map: dict[tuple[str, int], str], cand_map: dict[tuple[str, int], str]) -> dict[str, Any]:
    common = [k for k in ref_map if k in cand_map and ref_map[k] != "unanswered" and cand_map[k] != "unanswered"]
    ref_ok = sum(ref_map[k] == "correct" for k in common)
    cand_ok = sum(cand_map[k] == "correct" for k in common)
    fixed = sum(ref_map[k] != "correct" and cand_map[k] == "correct" for k in common)
    regressed = sum(ref_map[k] == "correct" and cand_map[k] != "correct" for k in common)
    delta_pp = round(100.0 * (cand_ok - ref_ok) / len(common), 2) if common else None
    return {
        "common_gaps": len(common),
        "ref_correct": ref_ok,
        "cand_correct": cand_ok,
        "fixed": fixed,
        "regressed": regressed,
        "net": fixed - regressed,
        "delta_pp": delta_pp,
    }


def cmd_score(args: argparse.Namespace) -> None:
    freeze = json.loads(args.freeze.read_text(encoding="utf-8"))
    loaded = load_boxes(args.public_root)
    by_name = {col.name: (col, cache_dir, key, use_local) for col, cache_dir, key, use_local in loaded}
    orig_cache = data.CACHE_DIR

    truth_by_box: dict[str, dict[int, str]] = {}
    full_2b_audit: dict[str, Any] = {}
    expected_by_cand: dict[str, dict[str, tuple[str, int, int, list[int]]]] = {c["cid"]: {} for c in CANDIDATES}

    # Build expected cache keys + full-box 2B flag-rule audit
    try:
        for bname, (col, cache_dir, key2b, use_local) in by_name.items():
            data.CACHE_DIR = cache_dir
            truth_by_box[bname] = known_gaps_of(col)
            cache = L.cache(key2b) if use_local else R.cache(key2b)
            wins = list(W.windows(len(col.pages)))
            full_ans = {}
            for a, b in wins:
                prompt, thumbs, nums = L.request(col, a, b)
                ck = L.cache_key(key2b, prompt, thumbs) if use_local else R.cache_key(key2b, prompt, thumbs)
                hit = cache.get(ck)
                full_ans[(a, b)] = W.parse_answer(hit["result"], nums) if (hit and hit["status"] == "ok") else None
            comb = combine_subset_votes(full_ans)
            fg = set(freeze["boxes"][bname]["flagged_gaps"])
            known = truth_by_box[bname]
            errs = {n for n, t in known.items() if n in comb and comb[n]["pred"] != t}
            fg_known = fg & set(known.keys())
            caught = errs & fg_known
            full_2b_audit[bname] = {
                "known_gaps": len(known),
                "flagged_known_gaps": len(fg_known),
                "2b_errors": len(errs),
                "errors_caught_by_flag": len(caught),
                "errors_missed_by_flag": len(errs - fg_known),
            }

        for w in freeze["windows"]:
            col, cache_dir, _, _ = by_name[w["box"]]
            data.CACHE_DIR = cache_dir
            prompt, thumbs, nums = L.request(col, w["lo"], w["hi"])
            for c in CANDIDATES:
                ck = R.cache_key(c["cid"], prompt, thumbs)
                expected_by_cand[c["cid"]][ck] = (col.name, w["lo"], w["hi"], nums)
    finally:
        data.CACHE_DIR = orig_cache

    # Gap subsets covered by the 96 windows
    flagged_known_by_box: dict[str, set[int]] = {b: set() for b in by_name}
    covered_known_by_box: dict[str, set[int]] = {b: set() for b in by_name}
    control_win_known_by_box: dict[str, set[int]] = {b: set() for b in by_name}
    for w in freeze["windows"]:
        b = w["box"]
        known = truth_by_box[b]
        w_gaps = {n for n in w["nums"][:-1] if n in known}
        covered_known_by_box[b] |= w_gaps
        if w["role"] == "control":
            control_win_known_by_box[b] |= w_gaps
        for fg in w["flagged_gaps"]:
            if fg in known:
                flagged_known_by_box[b].add(fg)
    unflagged_known_by_box = {b: covered_known_by_box[b] - flagged_known_by_box[b] for b in by_name}

    models_out: dict[str, Any] = {}
    per_gap_maps: dict[str, dict[str, dict[tuple[str, int], str]]] = {}

    for c in CANDIDATES:
        key = c["cid"]
        parsed, run_meta = _load_candidate_answers(args.results, key, expected_by_cand[key])
        pred_by_box: dict[str, dict[int, dict[str, Any]]] = {}
        for bname in by_name:
            b_ans = {(lo, hi): ans for (b, lo, hi), ans in parsed.items() if b == bname}
            pred_by_box[bname] = combine_subset_votes(b_ans)
        t_flagged = _tally_gaps(pred_by_box, truth_by_box, flagged_known_by_box)
        t_unflagged = _tally_gaps(pred_by_box, truth_by_box, unflagged_known_by_box)
        t_control = _tally_gaps(pred_by_box, truth_by_box, control_win_known_by_box)
        t_all = _tally_gaps(pred_by_box, truth_by_box, covered_known_by_box)
        per_box = {}
        for bname in by_name:
            pb_f = _tally_gaps(pred_by_box, truth_by_box, {bname: flagged_known_by_box[bname]})
            pb_a = _tally_gaps(pred_by_box, truth_by_box, {bname: covered_known_by_box[bname]})
            per_box[bname] = {
                "flagged": {k: v for k, v in pb_f.items() if k != "_per_gap"},
                "all_covered": {k: v for k, v in pb_a.items() if k != "_per_gap"},
            }
        per_gap_maps[key] = {
            "flagged": t_flagged.pop("_per_gap"),
            "unflagged": t_unflagged.pop("_per_gap"),
            "control": t_control.pop("_per_gap"),
            "all": t_all.pop("_per_gap"),
        }
        models_out[key] = {
            "label": c["label"],
            "model": R.entry(key)[0],
            "run": run_meta,
            "flagged": t_flagged,
            "unflagged": t_unflagged,
            "control_windows": t_control,
            "all_covered": t_all,
            "per_box": per_box,
        }

    paired: dict[str, dict[str, Any]] = {}
    for ref in ("scale-seg-2b-shipped", "scale-seg-2b-strict-all"):
        for cand in ("scale-seg-2b-strict-all", "scale-qwen3.5-9b", "scale-qwen3.6-27b-fp8"):
            if ref == cand:
                continue
            paired[f"{cand}_vs_{ref}"] = {
                slice_name: _paired_diff(per_gap_maps[ref][slice_name], per_gap_maps[cand][slice_name])
                for slice_name in ("flagged", "unflagged", "control", "all")
            }

    tot_audit = {
        k: sum(v[k] for v in full_2b_audit.values())
        for k in ("known_gaps", "flagged_known_gaps", "2b_errors", "errors_caught_by_flag", "errors_missed_by_flag")
    }
    report = {
        "tag": TAG,
        "generated": time.strftime("%Y-%m-%dT%H:%M:%S"),
        "freeze_sha256": freeze["freeze_sha256"],
        "selected_windows": freeze["selected_windows"],
        "flagged_windows": freeze["flagged_windows"],
        "control_windows": freeze["control_windows"],
        "queue_wait_s": args.queue_wait_s,
        "cu_used": args.cu_used,
        "flag_rule_audit": {"per_box": full_2b_audit, "total": tot_audit},
        "models": models_out,
        "paired": paired,
    }
    out_json = args.out_json or (RESULTS_DIR / "seg-scale-96win.json")
    out_md = args.out_md or (RESULTS_DIR / "seg-scale-96win.md")
    out_json.parent.mkdir(parents=True, exist_ok=True)
    out_json.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    out_md.write_text(render_markdown(report), encoding="utf-8")
    print(f"Wrote {out_json} and {out_md}")


def render_markdown(report: dict[str, Any]) -> str:
    models = report["models"]
    paired = report["paired"]
    audit = report["flag_rule_audit"]["total"]
    catch_pct = 100.0 * audit["errors_caught_by_flag"] / max(1, audit["2b_errors"])
    flag_rate = 100.0 * audit["flagged_known_gaps"] / max(1, audit["known_gaps"])

    s_ship = models["scale-seg-2b-shipped"]
    s_str = models["scale-seg-2b-strict-all"]
    s_9b = models["scale-qwen3.5-9b"]
    s_27b = models["scale-qwen3.6-27b-fp8"]

    # Determine 9B gate verdict (>= +8 pp vs best 2B on flagged gaps and overall)
    d9_ship_f = paired["scale-qwen3.5-9b_vs_scale-seg-2b-shipped"]["flagged"]["delta_pp"]
    d9_str_f = paired["scale-qwen3.5-9b_vs_scale-seg-2b-strict-all"]["flagged"]["delta_pp"]
    d27_ship_f = paired["scale-qwen3.6-27b-fp8_vs_scale-seg-2b-shipped"]["flagged"]["delta_pp"]
    d27_str_f = paired["scale-qwen3.6-27b-fp8_vs_scale-seg-2b-strict-all"]["flagged"]["delta_pp"]

    gpu_name = s_ship["run"]["metrics"].get("gpu_name", "Colab GPU")
    gpu_mem = s_ship["run"]["metrics"].get("gpu_mem_total_mib")
    cu_str = f"{report['cu_used']:.2f} CU" if report.get("cu_used") is not None else "recorded in ledger"
    q_str = f"{report['queue_wait_s']:.1f} s" if report.get("queue_wait_s") is not None else "n/a"

    lines = [
        "# 96-window segmenter scale diagnostic (2B vs 9B vs 27B-FP8)",
        "",
        f"One-shot scale-ceiling diagnostic (`W46.seg-scale-96win-probe` / 1C-3) comparing both fine-tuned 2B arms "
        f"(`shipped-c1` and `strict-all`) against untrained `Qwen3.5-9B` and `Qwen3.6-27B-FP8` on the exact same "
        f"96 frozen development windows (`freeze_sha256` `{report['freeze_sha256'][:12]}`) on one Colab `{gpu_name}` "
        f"({f'{gpu_mem} MiB' if gpu_mem else '80+ GB'}, queue wait {q_str}, {cu_str}).",
        "",
        "## Flagged and control accuracy",
        "",
        "| Model | Flagged gaps | Flagged acc | False splits / missed starts | Unflagged gaps | Unflagged acc | All covered acc | Failed wins |",
        "|---|---:|---:|---|---:|---:|---:|---:|",
    ]
    for c in CANDIDATES:
        m = models[c["cid"]]
        f = m["flagged"]
        u = m["unflagged"]
        a = m["all_covered"]
        lines.append(
            f"| {m['label']} | {f['answered_gaps']}/{f['known_gaps']} | {f['gap_accuracy_pct']:.2f}% | "
            f"{f['false_splits']} / {f['missed_starts']} | {u['answered_gaps']}/{u['known_gaps']} | "
            f"{u['gap_accuracy_pct']:.2f}% | {a['gap_accuracy_pct']:.2f}% | {m['run']['windows_failed']} |"
        )

    lines += [
        "",
        "## Paired comparisons (fixes vs regressions on common answered gaps)",
        "",
        "| Comparison | Slice | Common gaps | Fixed | Regressed | Net | Delta (pp) |",
        "|---|---|---:|---:|---:|---:|---:|",
    ]
    for name, label in (
        ("scale-seg-2b-strict-all_vs_scale-seg-2b-shipped", "2B strict-all vs 2B shipped-c1"),
        ("scale-qwen3.5-9b_vs_scale-seg-2b-shipped", "9B base vs 2B shipped-c1"),
        ("scale-qwen3.5-9b_vs_scale-seg-2b-strict-all", "9B base vs 2B strict-all"),
        ("scale-qwen3.6-27b-fp8_vs_scale-seg-2b-shipped", "27B-FP8 vs 2B shipped-c1"),
        ("scale-qwen3.6-27b-fp8_vs_scale-seg-2b-strict-all", "27B-FP8 vs 2B strict-all"),
    ):
        for sl in ("flagged", "unflagged", "all"):
            d = paired[name][sl]
            lines.append(
                f"| {label} | {sl} | {d['common_gaps']} | {d['fixed']} | {d['regressed']} | "
                f"{d['net']:+d} | {d['delta_pp']:+.2f} |"
            )

    lines += [
        "",
        "## Per-box breakdown (all covered known gaps / flagged known gaps)",
        "",
        "| Box | Flagged known | 2B shipped-c1 | 2B strict-all | 9B base | 27B-FP8 |",
        "|---|---:|---:|---:|---:|---:|",
    ]
    for bname in ("Stanton", "RG165", "Sasha", "CREST", "Lincoln"):
        fk = s_ship["per_box"][bname]["flagged"]["known_gaps"]
        row = [bname, str(fk)]
        for c in CANDIDATES:
            pb = models[c["cid"]]["per_box"][bname]
            a_acc = pb["all_covered"]["gap_accuracy_pct"]
            f_acc = pb["flagged"]["gap_accuracy_pct"]
            row.append(f"{a_acc:.1f}% ({f_acc:.1f}%)" if f_acc is not None else f"{a_acc:.1f}% (n/a)")
        lines.append("| " + " | ".join(row) + " |")

    lines += [
        "",
        "## 2B-only overlap-disagreement flag rule audit (full 5 boxes)",
        "",
        f"Across all 5 development boxes ({audit['known_gaps']} known gaps), the 2B-only overlap-disagreement rule "
        f"flagged **{audit['flagged_known_gaps']}** known gaps ({flag_rate:.1f}% of known gaps) across "
        f"**{report['flagged_windows']}** windows. It caught **{audit['errors_caught_by_flag']}/{audit['2b_errors']}** "
        f"({catch_pct:.1f}%) of cached 2B errors and missed **{audit['errors_missed_by_flag']}** errors.",
        "",
        "| Box | Known gaps | Flagged known | 2B errors | Caught by flag | Missed by flag |",
        "|---|---:|---:|---:|---:|---:|",
    ]
    for bname in ("Stanton", "RG165", "Sasha", "CREST", "Lincoln"):
        ba = report["flag_rule_audit"]["per_box"][bname]
        lines.append(
            f"| {bname} | {ba['known_gaps']} | {ba['flagged_known_gaps']} | {ba['2b_errors']} | "
            f"{ba['errors_caught_by_flag']} | {ba['errors_missed_by_flag']} |"
        )

    lines += [
        "",
        "## Runtime, memory, and throughput on Colab",
        "",
        "| Model | Merge (s) | vLLM load (s) | Run (s) | GPU mem (MiB) | Pages/GPU-hr | Mean prompt tok | Mean gen tok |",
        "|---|---:|---:|---:|---:|---:|---:|---:|",
    ]
    for c in CANDIDATES:
        m = models[c["cid"]]
        met = m["run"]["metrics"]
        summ = m["run"]["summary"]
        mem = met.get("gpu_mem_after_run_mib") or met.get("gpu_mem_after_load_mib") or "n/a"
        pph = summ.get("pages_per_hour_per_gpu")
        mpt = summ.get("mean_prompt_tokens")
        mgt = summ.get("mean_gen_tokens")
        lines.append(
            f"| {m['label']} | {met.get('merge_s', 0.0):.1f} | {met.get('load_s', 0.0):.1f} | "
            f"{met.get('run_s', 0.0):.1f} | {mem} | {f'{pph:.1f}' if pph else 'n/a'} | "
            f"{f'{mpt:.0f}' if mpt else 'n/a'} | {f'{mgt:.0f}' if mgt else 'n/a'} |"
        )

    lines += [
        "",
        "## Interpretation",
        "",
        f"- **9B base vs 2B:** On flagged gaps, untrained `Qwen3.5-9B` scored `{d9_ship_f:+.2f} pp` vs `shipped-c1` and "
        f"`{d9_str_f:+.2f} pp` vs `strict-all`. Full 9B fine-tuning remains **OFF** unless 1C-1 fails, a scale probe "
        f"shows `>= +8 pp`, and the owner approves the Mac 4-bit 9B footprint (`colab-dec27-finetune-plan.md` §5.4).",
        f"- **27B-FP8 base vs 2B:** On flagged gaps, untrained `Qwen3.6-27B-FP8` scored `{d27_ship_f:+.2f} pp` vs "
        f"`shipped-c1` and `{d27_str_f:+.2f} pp` vs `strict-all`.",
        "",
        "## Measurement card",
        "",
        "- **Truth.** Same audited ground truth and unsure-gap exclusions as `seg-general-train.md` / `seg-general-scale.md` "
        "for the five available development screen boxes (`Stanton`, `RG165`, `Sasha`, `CREST`, `Lincoln`). `Lincoln II` "
        "was not present in the local or Archive Test offloads; the sealed test shelf (`box-01`..`box-03`) was not touched.",
        "- **Selection.** Strictly 2B-only (`select_windows_2b_only`, zero ground-truth access): all 82 windows covering "
        "any gap where overlapping stride-3 cached `shipped-c1` 2B windows disagreed on `new`/`cont`, plus 14 evenly-spaced "
        "unflagged adjacent control windows across all five boxes (96 windows total, frozen in `freeze.json` before GPU execution).",
        "- **Comparison.** All four models served on the same Colab GPU with vLLM (`temperature=0`, `enable_thinking=False`, "
        "`max_tokens=1500` with one retry at `3000`, `concurrency=16`), receiving identical 1,024 px JPEGs and cached Apple Vision "
        "OCR text (`c1` prompt). Both 2B arms merged their pinned LoRA adapters onto `Qwen/Qwen3.5-2B@15852e8c` in bf16 on Colab. "
        "Votes combined with `method_window`'s confidence-weighted average (`>= 0.5` -> `New`).",
        "- **Noise.** Single greedy pass (`temperature=0`) on 96 fixed windows; no rerun variance estimate.",
        "- **Scope.** Diagnostic scale-ceiling comparator on development boxes only — compares fine-tuned 2B against untrained "
        "9B and 27B-FP8 bases on `c1`. Does not test a fine-tuned 9B/27B, 4-bit Mac quantization loss, or reviewer time.",
        "",
    ]
    return "\n".join(lines)


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__)
    sub = ap.add_subparsers(dest="cmd", required=True)

    p_sel = sub.add_parser("select")
    p_sel.add_argument("--public-root", type=Path, required=True)
    p_sel.add_argument("--out", type=Path, required=True)
    p_sel.add_argument("--target-windows", type=int, default=96)

    p_pack = sub.add_parser("pack")
    p_pack.add_argument("--public-root", type=Path, required=True)
    p_pack.add_argument("--freeze", type=Path, required=True)
    p_pack.add_argument("--out", type=Path, required=True)
    p_pack.add_argument("--shipped-adapter", type=Path, default=DEFAULT_SHIPPED_ADAPTER)
    p_pack.add_argument("--strict-all-adapter", type=Path, default=DEFAULT_STRICT_ALL_ADAPTER)

    p_score = sub.add_parser("score")
    p_score.add_argument("--public-root", type=Path, required=True)
    p_score.add_argument("--freeze", type=Path, required=True)
    p_score.add_argument("--results", type=Path, required=True)
    p_score.add_argument("--out-json", type=Path, default=None)
    p_score.add_argument("--out-md", type=Path, default=None)
    p_score.add_argument("--queue-wait-s", type=float, default=None)
    p_score.add_argument("--cu-used", type=float, default=None)

    args = ap.parse_args()
    if args.cmd == "select":
        cmd_select(args)
    elif args.cmd == "pack":
        cmd_pack(args)
    elif args.cmd == "score":
        cmd_score(args)


if __name__ == "__main__":
    main()
