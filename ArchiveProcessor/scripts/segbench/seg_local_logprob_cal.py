"""W47.seg-local-logprob-cal: calibrate local 2B segmentation confidence with token logprobs and window disagreement.

    <lab venv>/bin/python seg_local_logprob_cal.py collect [Deaver ...] [--limit N]
    <lab venv>/bin/python seg_local_logprob_cal.py score

Extracts exact next-token log-probabilities for "new" vs "continue" at each boundary's `"decision"` token from
`mlx_vlm.stream_generate` on the 5 frozen owner boxes (DEV: Dean, Deaver, Herrnstein; TEST: Stanton, RG165).
Fits calibration / combination rules on DEV (leave-one-box-out + pooled DEV freeze) and scores TEST once.
"""
from __future__ import annotations

import argparse
import datetime as dt
import json
import math
import re
import sys
import tempfile
import time
from pathlib import Path

import numpy as np

import data
import ensemble as E
import method_local as L
import method_window as W
from score import PHOTO, derived, score_labels

CACHE_PATH = data.CACHE_DIR / "seg-local-logprob-cal.jsonl"
RESULTS_DIR = data.HERE.parent.parent / "segbench-results"
REPORT_MD = RESULTS_DIR / "seg-local-logprob-cal.md"
REPORT_JSON = RESULTS_DIR / "seg-local-logprob-cal.json"

BOUNDARY_RE = re.compile(
    r'"between"\s*:\s*\[\s*(\d+)\s*,\s*(\d+)\s*\][^{}]*?"decision"\s*:\s*"(new|continue)"',
    re.S,
)
DECISION_BEFORE_BETWEEN_RE = re.compile(
    r'"decision"\s*:\s*"(new|continue)"[^{}]*?"between"\s*:\s*\[\s*(\d+)\s*,\s*(\d+)\s*\]',
    re.S,
)


def extract_decision_logprobs(
    full_text: str,
    token_spans: list[tuple[int, int, int, str, float, float]],
    nums: list[int],
) -> dict[int, dict[str, float]]:
    """Map each boundary's `"decision"` value span in `full_text` to the token's (logp_new, logp_continue)."""
    found: dict[int, tuple[int, str]] = {}
    for m in BOUNDARY_RE.finditer(full_text):
        a, b, dec = int(m.group(1)), int(m.group(2)), m.group(3)
        if b == a + 1 and a in nums[:-1]:
            found[a] = (m.start(3), dec)
    if len(found) < len(nums) - 1:
        for m in DECISION_BEFORE_BETWEEN_RE.finditer(full_text):
            dec, a, b = m.group(1), int(m.group(2)), int(m.group(3))
            if b == a + 1 and a in nums[:-1] and a not in found:
                found[a] = (m.start(1), dec)

    out: dict[int, dict[str, float]] = {}
    for gap, (char_pos, dec) in found.items():
        for start, end, _tok_id, _txt, ln, lc in token_spans:
            if start <= char_pos < end:
                m = max(ln, lc)
                p_new = math.exp(ln - m) / (math.exp(ln - m) + math.exp(lc - m))
                out[gap] = {
                    "decision": dec,
                    "logp_new": round(ln, 6),
                    "logp_continue": round(lc, 6),
                    "logit_diff": round(ln - lc, 6),
                    "p_new": round(p_new, 6),
                }
                break
    return out


def load_cache() -> dict[str, dict]:
    records: dict[str, dict] = {}
    if not CACHE_PATH.exists():
        return records
    for line in CACHE_PATH.read_text().splitlines():
        if not line.strip():
            continue
        rec = json.loads(line)
        records[rec["key"]] = rec
    return records


def collect(names: list[str], limit: int | None = None, model_key: str = "seg-2b-8bit",
            *, frozen_collections=None) -> None:
    import model_store
    model_store.use()
    import mlx.core as mx
    from mlx_vlm import load, stream_generate
    from mlx_vlm.prompt_utils import apply_chat_template
    from mlx_vlm.tokenizer_utils import NaiveStreamingDetokenizer
    from PIL import Image

    existing = load_cache()
    collections = (frozen_collections if frozen_collections is not None
                   else [data.load(n, with_exif=False) for n in names])
    jobs = [(c, a, b) for c in collections for a, b in W.windows(len(c.pages))]
    todo = []
    for c, a, b in jobs:
        prompt, thumbs, nums = L.request(c, a, b)
        ck = L.cache_key(model_key, prompt, thumbs)
        if ck not in existing:
            todo.append((c, a, b, prompt, thumbs, nums, ck))
    if limit is not None:
        todo = todo[:limit]
    print(f"seg-local-logprob-cal ({model_key}): {len(jobs)} total windows, {len(todo)} to run", flush=True)
    if not todo:
        return

    mx.set_cache_limit(256 * 2**20)
    repo = L.MODELS[model_key][0]
    t0 = time.time()
    model, processor = load(repo)
    tok = processor.tokenizer
    # The BPE streamer can emit a compact JSON field on a later token or at finalization.
    # Use the incremental decoder so the decision text and its own logprobs share a span.
    processor.detokenizer = NaiveStreamingDetokenizer(tok)
    new_ids = tok.encode("new", add_special_tokens=False)
    cont_ids = tok.encode("continue", add_special_tokens=False)
    assert len(new_ids) == 1 and len(cont_ids) == 1, f"Expected single tokens: new={new_ids}, cont={cont_ids}"
    new_id, cont_id = new_ids[0], cont_ids[0]
    print(f"loaded {model_key} in {time.time() - t0:.1f}s (new_id={new_id}, cont_id={cont_id})", flush=True)

    CACHE_PATH.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="seg-lp-") as scratch, CACHE_PATH.open("a") as fh:
        tmp = Path(scratch)
        for idx, (col, a, b, prompt, thumbs, nums, ck) in enumerate(todo, 1):
            imgs = []
            for n, t in zip(nums, thumbs):
                im = Image.open(t).convert("RGB")
                im.thumbnail((L.MAX_SIDE, L.MAX_SIDE), Image.LANCZOS)
                p = str(tmp / f"{n}.jpg")
                im.save(p, quality=90)
                imgs.append(p)
            try:
                chat = apply_chat_template(processor, model.config, prompt, num_images=len(imgs), enable_thinking=False)
            except TypeError:
                chat = apply_chat_template(processor, model.config, prompt, num_images=len(imgs))

            status, text, parsed_bounds, lp_map, wall_s, peak_gb = "failed", "", {}, {}, 0.0, 0.0
            for attempt, max_tokens in enumerate((L.MAX_TOKENS, 2 * L.MAX_TOKENS)):
                t1 = time.time()
                spans: list[tuple[int, int, int, str, float, float]] = []
                acc = ""
                for r in stream_generate(model, processor, chat, image=imgs, max_tokens=max_tokens, temperature=0.0):
                    s0 = len(acc)
                    acc += r.text
                    s1 = len(acc)
                    token = int(r.token) if r.token is not None else -1
                    if r.logprobs is not None and token in (new_id, cont_id):
                        ln = float(r.logprobs[new_id])
                        lc = float(r.logprobs[cont_id])
                        if math.isfinite(ln) and math.isfinite(lc):
                            spans.append((s0, s1, token, r.text, ln, lc))
                wall_s = round(time.time() - t1, 2)
                peak_gb = round(mx.get_peak_memory() / 2**30, 2)
                text = L.strip_thinking(acc)
                # Adjust spans if strip_thinking removed a prefix
                offset = acc.find(text) if text else 0
                adj_spans = [(s0 - offset, s1 - offset, tid, tx, ln, lc) for (s0, s1, tid, tx, ln, lc) in spans if s1 > offset]
                try:
                    ans = W.parse_answer(text, nums)
                    parsed_bounds = {str(k): v for k, v in ans["boundaries"].items()}
                    lp_raw = extract_decision_logprobs(text, adj_spans, nums)
                    lp_map = {str(k): v for k, v in lp_raw.items()}
                    status = "ok"
                    break
                except (AttributeError, KeyError, TypeError, ValueError):
                    pass

            rec = {
                "key": ck,
                "model": model_key,
                "collection": col.name,
                "window": nums,
                "status": status,
                "boundaries": parsed_bounds,
                "logprobs": lp_map,
                "wall_s": wall_s,
                "peak_gb": peak_gb,
                "t": time.time(),
            }
            fh.write(json.dumps(rec) + "\n")
            fh.flush()
            if idx % 10 == 0 or idx == len(todo):
                print(
                    f"  [{idx}/{len(todo)}] {col.name} {nums[0]}-{nums[-1]} {status} "
                    f"lp={len(lp_map)}/{len(nums)-1} {wall_s:.1f}s peak={peak_gb:.2f}GB",
                    flush=True,
                )


def auroc(scores: list[float], is_error: list[int]) -> float:
    """AUROC for detecting errors: higher (1 - score) should predict is_error=1."""
    pos = [1.0 - s for s, e in zip(scores, is_error) if e == 1]
    neg = [1.0 - s for s, e in zip(scores, is_error) if e == 0]
    if not pos or not neg:
        return float("nan")
    wins = 0.0
    for p in pos:
        for n in neg:
            if p > n:
                wins += 1.0
            elif p == n:
                wins += 0.5
    return wins / (len(pos) * len(neg))


def sigmoid(x: float) -> float:
    if x >= 0:
        z = math.exp(-x)
        return 1.0 / (1.0 + z)
    z = math.exp(x)
    return z / (1.0 + z)


def combine_box(
    col,
    records: dict[str, dict],
    mode: str,
    temp: float = 1.0,
    model_key: str = "seg-2b-8bit",
) -> tuple[dict[int, tuple[str, float]], dict[int, bool]]:
    """Return ({gap_idx: (decision, score)}, {gap_idx: disagreed}) over document gaps."""
    per_gap_votes: dict[int, list[dict]] = {}
    for a, b in W.windows(len(col.pages)):
        prompt, thumbs, nums = L.request(col, a, b)
        ck = L.cache_key(model_key, prompt, thumbs)
        rec = records.get(ck)
        if rec is None:
            raise RuntimeError(f"Missing cached window {col.name} {nums}")
        for g_num in nums[:-1]:
            g_idx = g_num - 1
            if rec["status"] != "ok" or str(g_num) not in rec["boundaries"]:
                per_gap_votes.setdefault(g_idx, []).append({
                    "decision": "new", "v_conf": 0.5, "logit_diff": 0.0, "p_new": 0.5,
                })
            else:
                b_info = rec["boundaries"][str(g_num)]
                lp_info = rec["logprobs"].get(str(g_num))
                v_conf = float(b_info["confidence"])
                dec = b_info["decision"]
                if lp_info is not None:
                    ld = float(lp_info["logit_diff"])
                    p_new = sigmoid(ld / temp)
                else:
                    p_new = v_conf if dec == "new" else 1.0 - v_conf
                    ld = math.log(max(p_new, 1e-6) / max(1.0 - p_new, 1e-6))
                per_gap_votes.setdefault(g_idx, []).append({
                    "decision": dec, "v_conf": v_conf, "logit_diff": ld, "p_new": p_new,
                })

    doc_gaps = E.doc_gap_index(col.labels)
    out: dict[int, tuple[str, float]] = {}
    disagreed: dict[int, bool] = {}
    for g in doc_gaps:
        votes = per_gap_votes[g]
        decs = {v["decision"] for v in votes}
        dis = len(decs) > 1
        disagreed[g] = dis
        if mode == "verbalized":
            ps = [v["v_conf"] if v["decision"] == "new" else 1.0 - v["v_conf"] for v in votes]
            p = float(np.mean(ps))
            dec = "new" if p >= 0.5 else "continue"
            conf = max(p, 1.0 - p)
        elif mode == "verbalized_disagree":
            ps = [v["v_conf"] if v["decision"] == "new" else 1.0 - v["v_conf"] for v in votes]
            p = float(np.mean(ps))
            dec = "new" if p >= 0.5 else "continue"
            conf = 0.0 if dis else max(p, 1.0 - p)
        elif mode == "logprob_mean":
            ps = [v["p_new"] for v in votes]
            p = float(np.mean(ps))
            dec = "new" if p >= 0.5 else "continue"
            conf = max(p, 1.0 - p)
        elif mode == "logprob_min_disagree":
            ps = [v["p_new"] for v in votes]
            p = float(np.mean(ps))
            dec = "new" if p >= 0.5 else "continue"
            conf = 0.0 if dis else min(max(v["p_new"], 1.0 - v["p_new"]) for v in votes)
        elif mode == "logprob_mean_disagree":
            ps = [v["p_new"] for v in votes]
            p = float(np.mean(ps))
            dec = "new" if p >= 0.5 else "continue"
            conf = 0.0 if dis else max(p, 1.0 - p)
        elif mode == "logit_mean_disagree":
            ld = float(np.mean([v["logit_diff"] for v in votes]))
            p = sigmoid(ld / temp)
            dec = "new" if p >= 0.5 else "continue"
            conf = 0.0 if dis else max(p, 1.0 - p)
        else:
            raise ValueError(mode)
        out[g] = (dec, conf)
    return out, disagreed


def eval_single_box(col, preds: dict[int, tuple[str, float]], level: float) -> dict:
    """Evaluate a single box at threshold `level`: flag gap iff conf <= level."""
    doc_gaps = E.doc_gap_index(col.labels)
    unsure = {u - 1 for u in getattr(col.labels, "unsure", ())}
    ids = E.segment_ids(col.labels)
    truth = {i: "new" if ids[i] != ids[i + 1] else "continue" for i in doc_gaps}

    auto_labels = list(col.labels)
    after_labels = list(col.labels)
    flagged = 0
    unflagged_err = 0
    scores, errs = [], []

    for i in doc_gaps:
        dec, conf = preds[i]
        is_err = int(dec != truth[i] and i not in unsure)
        scores.append(conf)
        errs.append(is_err)
        if conf <= level:
            flagged += 1
            after_dec = truth[i]
        else:
            after_dec = dec
            if is_err:
                unflagged_err += 1
        auto_labels[i + 1] = "New" if dec == "new" else "Cont"
        after_labels[i + 1] = "New" if after_dec == "new" else "Cont"

    def to_labels(seq):
        out = []
        for idx, lab in enumerate(col.labels):
            if lab in PHOTO:
                out.append(lab)
            elif idx == 0 or col.labels[idx - 1] in PHOTO:
                out.append("New")
            else:
                out.append(seq[idx])
        return out

    auto_exact = derived(score_labels(col.labels, to_labels(auto_labels)))["pages_in_exact_doc"]
    after_exact = derived(score_labels(col.labels, to_labels(after_labels)))["pages_in_exact_doc"]
    return {
        "name": col.name,
        "pages": len(col.labels),
        "gaps": len(doc_gaps),
        "flagged": flagged,
        "checks_per_100": 100.0 * flagged / len(col.labels),
        "unflagged_err": unflagged_err,
        "auto_exact": auto_exact,
        "after_exact": after_exact,
        "auroc": auroc(scores, errs),
        "n_err": sum(errs),
    }


def fit_threshold(dev_boxes: list[tuple], bar: float = E.BAR) -> float:
    """Smallest threshold v where every box in `dev_boxes` reaches `bar` exactness after review."""
    cands = sorted({-1.0} | {round(conf, 6) for _, preds in dev_boxes for _, conf in preds.values()} | {1.000001})
    for v in cands:
        if all(eval_single_box(col, preds, v)["after_exact"] >= bar for col, preds in dev_boxes):
            return v
    return 1.000001


def score_all() -> None:
    records = load_cache()
    dev_cols = [data.load(n, with_exif=False) for n in data.DEV]
    test_cols = [data.load(n, with_exif=False) for n in data.TEST]

    modes = [
        ("verbalized", 1.0, "Verbalized JSON confidence (baseline)"),
        ("verbalized_disagree", 1.0, "Verbalized + window disagreement"),
        ("logprob_mean", 1.0, "Token logprob mean P(new)"),
        ("logprob_mean_disagree", 1.0, "Token logprob mean + window disagreement"),
        ("logprob_min_disagree", 1.0, "Token logprob min + window disagreement"),
        ("logit_mean_disagree", 1.0, "Mean logit_diff + window disagreement"),
    ]

    summary = {"date": dt.date.today().isoformat(), "bar": E.BAR, "modes": {}}
    lines = [
        "# W47.seg-local-logprob-cal — Local 2B Token Logprob Calibration",
        "",
        f"Date: {dt.date.today().isoformat()} · Model: `seg-2b-8bit` (Qwen3.5-2B 8-bit MLX) · Cost: `$0` (Mac-only)",
        f"DEV boxes: {', '.join(data.DEV)} · TEST boxes (scored once): {', '.join(data.TEST)} · Bar: {E.BAR:.0%} exact docs after review.",
        "",
        "## Results (DEV leave-one-box-out + TEST scored once at pooled DEV threshold)",
        "",
        "| Method | DEV LOO checks/100p | DEV LOO >=98% | DEV AUROC | Frozen threshold | TEST checks/100p | TEST >=98% | TEST after-review exact (Stanton / RG165) | TEST AUROC |",
        "|---|---:|---:|---:|---:|---:|---:|---:|---:|",
    ]

    for mode, temp, label in modes:
        dev_preds = [(c, combine_box(c, records, mode, temp)[0]) for c in dev_cols]
        test_preds = [(c, combine_box(c, records, mode, temp)[0]) for c in test_cols]

        # DEV leave-one-box-out
        loo_rows = []
        for i in range(len(dev_preds)):
            train = [dev_preds[j] for j in range(len(dev_preds)) if j != i]
            v = fit_threshold(train)
            loo_rows.append(eval_single_box(dev_preds[i][0], dev_preds[i][1], v))
        dev_pages = sum(r["pages"] for r in loo_rows)
        dev_flagged = sum(r["flagged"] for r in loo_rows)
        dev_c100 = 100.0 * dev_flagged / dev_pages
        dev_pass = sum(1 for r in loo_rows if r["after_exact"] >= E.BAR)
        # Pooled DEV AUROC
        dev_all_scores, dev_all_errs = [], []
        for c, preds in dev_preds:
            r = eval_single_box(c, preds, -1.0)
            ids = E.segment_ids(c.labels)
            unsure = {u - 1 for u in getattr(c.labels, "unsure", ())}
            for g in E.doc_gap_index(c.labels):
                dec, conf = preds[g]
                truth = "new" if ids[g] != ids[g + 1] else "continue"
                dev_all_scores.append(conf)
                dev_all_errs.append(int(dec != truth and g not in unsure))
        dev_auc = auroc(dev_all_scores, dev_all_errs)

        # Pooled DEV threshold -> TEST once
        frozen_v = fit_threshold(dev_preds)
        test_rows = [eval_single_box(c, preds, frozen_v) for c, preds in test_preds]
        test_pages = sum(r["pages"] for r in test_rows)
        test_flagged = sum(r["flagged"] for r in test_rows)
        test_c100 = 100.0 * test_flagged / test_pages
        test_pass = sum(1 for r in test_rows if r["after_exact"] >= E.BAR)
        test_all_scores, test_all_errs = [], []
        for c, preds in test_preds:
            ids = E.segment_ids(c.labels)
            unsure = {u - 1 for u in getattr(c.labels, "unsure", ())}
            for g in E.doc_gap_index(c.labels):
                dec, conf = preds[g]
                truth = "new" if ids[g] != ids[g + 1] else "continue"
                test_all_scores.append(conf)
                test_all_errs.append(int(dec != truth and g not in unsure))
        test_auc = auroc(test_all_scores, test_all_errs)

        summary["modes"][mode] = {
            "label": label,
            "dev_loo_checks_per_100": round(dev_c100, 2),
            "dev_loo_boxes_at_98": dev_pass,
            "dev_auroc": round(dev_auc, 4),
            "frozen_threshold": frozen_v,
            "test_checks_per_100": round(test_c100, 2),
            "test_boxes_at_98": test_pass,
            "test_auroc": round(test_auc, 4),
            "dev_loo": loo_rows,
            "test": test_rows,
        }
        t_ex = " / ".join(f"{100*r['after_exact']:.1f}%" for r in test_rows)
        lines.append(
            f"| {label} | {dev_c100:.1f} | {dev_pass}/{len(dev_cols)} | {dev_auc:.3f} | "
            f"{frozen_v:.6f} | {test_c100:.1f} | {test_pass}/{len(test_cols)} | {t_ex} | {test_auc:.3f} |"
        )

    RESULTS_DIR.mkdir(parents=True, exist_ok=True)
    REPORT_MD.write_text("\n".join(lines) + "\n")
    REPORT_JSON.write_text(json.dumps(summary, indent=2) + "\n")
    print("\n".join(lines))


def main() -> None:
    ap = argparse.ArgumentParser()
    sub = ap.add_subparsers(dest="cmd", required=True)
    c = sub.add_parser("collect")
    c.add_argument("boxes", nargs="*", default=list(data.DEV + data.TEST))
    c.add_argument("--limit", type=int, default=None)
    sub.add_parser("score")
    args = ap.parse_args()
    if args.cmd == "collect":
        collect(args.boxes, limit=args.limit)
    elif args.cmd == "score":
        score_all()


if __name__ == "__main__":
    main()
