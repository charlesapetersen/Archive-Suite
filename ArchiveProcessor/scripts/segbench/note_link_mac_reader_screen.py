#!/usr/bin/env python3
"""W52.note-link-diag-and-reader-screen: benchmark local Mac downloadable readers on the 44 diagnostic footnote crops.

Evaluates downloadable on-device MLX readers BEFORE target gating on the 44 cached lower-page footnote crops
(20 crops from fresh-sym-2 / U8TZZ53U, 24 crops from fresh-2up-1 / 3RWFMFUU; 95 same-page references total):
  - Box-mode VLMs (qwen3-vl-8b-4bit, qwen3.5-4b-4bit, gemma-3-12b-4bit): emit normalized [0..1000] first-line boxes
    and printed note labels, evaluated on note-start label recall, missing-line recovery, and downstream exact/wrong
    links via `note_link_exact_replay.replay(strict_box=True, reopen=True)`.
  - OCR-mode reader (lightonocr-3-4b): transcribes the footnote crop, extracts line-opening footnote numbers + opening
    words, and aligns them to lower-zone Vision lines by lexical overlap to test relabeling & downstream exact links.

Run under `python3 ./ops/autonomous/mac-heavy-lock.py run --label notelink-prep --project archive-suite -- ...`
using the local MLX venv (`~/.local/share/visionocr-ocrlab/venv/bin/python`).
"""
from __future__ import annotations

import argparse
import gc
import hashlib
import json
import os
import re
import resource
import shutil
import sys
import time
from pathlib import Path

os.environ.setdefault("HF_HUB_OFFLINE", "1")
os.environ.setdefault("TRANSFORMERS_OFFLINE", "1")

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import note_link_def_router_replay as harness  # noqa: E402
import note_link_exact_replay as exact_replay  # noqa: E402
import note_link_strip_compare as strip_compare  # noqa: E402
from note_link_vlm_pilot import build_replay_bin  # noqa: E402
from note_link_zone_reread import START, starts_with_label, to_norm  # noqa: E402

MLX_HUB = Path.home() / "Library/Caches/ArchiveSuiteRehearsal/mlx-hf/hub"
HF_HUB = Path.home() / ".cache/huggingface/hub"

MODELS = {
    "qwen3-vl-8b-4bit": {
        "mode": "box",
        "repo_dir": "models--mlx-community--Qwen3-VL-8B-Instruct-4bit",
        "coord_scale": 1000.0,
        "max_tokens": 512,
    },
    "qwen3-vl-8b-4bit-ocr": {
        "mode": "ocr",
        "repo_dir": "models--mlx-community--Qwen3-VL-8B-Instruct-4bit",
        "max_tokens": 1024,
    },
    "qwen3.5-4b-4bit": {
        "mode": "box",
        "repo_dir": "models--lmstudio-community--Qwen3.5-4B-MLX-4bit",
        "coord_scale": 1000.0,
        "max_tokens": 512,
    },
    "gemma-3-12b-4bit": {
        "mode": "box",
        "repo_dir": "models--mlx-community--gemma-3-12b-it-4bit",
        "coord_scale": 1000.0,
        "max_tokens": 512,
    },
    "lightonocr-3-4b": {
        "mode": "ocr",
        "repo_dir": "models--prithivMLmods--LightOnOCR-3-4B-MLX",
        "max_tokens": 1024,
    },
}

BOX_PROMPT = (
    "This image shows the lower part of a scanned printed book page where footnotes are printed "
    "(a 2-up scan shows two pages side by side). "
    "For EVERY footnote whose first line begins inside this image, return its printed note number or symbol "
    "(it may be a small raised digit, worn, or faint) and the bounding box [x0, y0, x1, y1] of that first line "
    "in normalized 0-1000 coordinates (origin top-left). "
    "Do not report continuation lines, body text above the footnotes, or page numbers. "
    'Reply ONLY with a JSON array: [{"label": "26", "bbox_2d": [x0, y0, x1, y1]}]. Use [] if none.'
)

OCR_PROMPT = "Transcribe all text in this image accurately, preserving line breaks and footnote numbers."

NOTE_OPEN_RE = re.compile(r"^\s*(?:[\^\[\(]?)(\d{1,3}|[*†‡§])(?:[\]\)\.]?)\s+(.{3,})")


def resolve_snapshot(repo_dir: str) -> Path:
    for base in (MLX_HUB, HF_HUB):
        snaps = base / repo_dir / "snapshots"
        if snaps.is_dir():
            dirs = sorted(p for p in snaps.iterdir() if p.is_dir())
            if dirs:
                return dirs[0]
    raise FileNotFoundError(f"Local snapshot not found for {repo_dir}")


def parse_box_reply(text: str) -> list[dict]:
    # Strip <think>...</think> if present
    cleaned = re.sub(r"<think>.*?</think>", "", text, flags=re.S).strip()
    m = re.search(r"\[.*\]", cleaned, re.S)
    if not m:
        return []
    try:
        rows = json.loads(m.group(0))
    except ValueError:
        return []
    out = []
    if not isinstance(rows, list):
        return []
    for r in rows:
        if not isinstance(r, dict):
            continue
        lbl = str(r.get("label", "")).strip().rstrip(".)]:").lstrip("([")
        bx = r.get("bbox_2d") or r.get("first_line_box") or r.get("box")
        if lbl and isinstance(bx, list) and len(bx) == 4:
            try:
                vals = [float(v) for v in bx]
            except (TypeError, ValueError):
                continue
            out.append({"label": lbl, "bbox_2d": vals})
    return out


def norm_tokens(s: str) -> set[str]:
    return {w for w in re.findall(r"[a-z0-9]{3,}", s.lower())}


def run_model_on_crops(model_name: str, books: list[str], out_dir: Path, max_image_side: int = 1280) -> dict:
    import mlx.core as mx
    from mlx_vlm import generate, load
    from mlx_vlm.prompt_utils import apply_chat_template
    from PIL import Image

    spec = MODELS[model_name]
    snap = resolve_snapshot(spec["repo_dir"])
    t_load0 = time.monotonic()
    mx.reset_peak_memory()
    model, processor = load(str(snap))
    config = model.config
    load_s = time.monotonic() - t_load0

    binary = build_replay_bin(harness.CACHE)
    panel = json.loads(harness.PANEL.read_text())
    book_results = []
    total_crops = 0
    total_infer_s = 0.0

    for w in panel["works"]:
        key = w["work_key"]
        bname = harness.ANON[key]
        if bname not in books:
            continue
        ref_raw = Path(w["reference_path"]).read_bytes()
        if hashlib.sha256(ref_raw).hexdigest() != w["reference_sha256"]:
            raise RuntimeError(f"{key}: frozen reference changed")
        reference = json.loads(ref_raw)
        pdf_path = harness.resolve_pdf(key, w["pdf_sha256"])
        evidence = json.loads((harness.EVAL / f"scratch/v2_{key}/v2_single_pass/evidence.json").read_text())
        pages = {p["index"]: p for p in evidence["pages"]}

        crop_dir = harness.CACHE / "zone-llm" / key
        strips = json.loads((crop_dir / "output.json").read_text())

        replies_cache = out_dir / f"{key}_{model_name}_replies.json"
        if replies_cache.is_file():
            raw_replies = json.loads(replies_cache.read_text())
            book_infer_s = sum(r.get("elapsed_s", 0.0) for r in raw_replies)
        else:
            raw_replies = []
            t_b0 = time.monotonic()
            for s in strips:
                png_path = crop_dir / f"strip-{s['id']}.png"
                im = Image.open(png_path).convert("RGB")
                if max(im.size) > max_image_side:
                    im.thumbnail((max_image_side, max_image_side))
                prompt_text = BOX_PROMPT if spec["mode"] == "box" else OCR_PROMPT
                try:
                    formatted = apply_chat_template(
                        processor, config, prompt_text, num_images=1, enable_thinking=False
                    )
                except TypeError:
                    formatted = apply_chat_template(processor, config, prompt_text, num_images=1)
                t0 = time.monotonic()
                res = generate(
                    model, processor, formatted, [im],
                    max_tokens=spec["max_tokens"], temperature=0.0, verbose=False
                )
                dt = time.monotonic() - t0
                text = res.text if hasattr(res, "text") else str(res)
                raw_replies.append({"id": s["id"], "page": s["page"], "text": text, "elapsed_s": round(dt, 3)})
            book_infer_s = time.monotonic() - t_b0
            replies_cache.write_text(json.dumps(raw_replies, indent=1) + "\n")

        total_crops += len(strips)
        total_infer_s += book_infer_s

        # Convert replies into starts (box mode) or lexical repairs (ocr mode)
        zone_top = 0.55
        starts: dict[int, list[tuple[str, list[float]]]] = {}
        ocr_labels_by_page: dict[int, list[tuple[str, str]]] = {}

        if spec["mode"] == "box":
            scale = spec["coord_scale"]
            for s, rep in zip(strips, raw_replies):
                parsed = parse_box_reply(rep["text"])
                found = []
                for item in parsed:
                    bx = item["bbox_2d"]
                    # If model returned pixel coords instead of 0..1000, normalize by strip dims
                    if max(bx) > 1005.0:
                        local = [bx[0] / s["width"], bx[1] / s["height"], bx[2] / s["width"], bx[3] / s["height"]]
                    else:
                        local = [v / scale for v in bx]
                    found.append((item["label"], strip_compare.strip_to_evidence(local, s, strip_compare.PAGE)))
                starts[s["page"]] = found
        else:
            for s, rep in zip(strips, raw_replies):
                entries = []
                for ln in rep["text"].splitlines():
                    m = NOTE_OPEN_RE.match(ln)
                    if m:
                        entries.append((m.group(1), m.group(2).strip()))
                ocr_labels_by_page[s["page"]] = entries

        # Apply repairs to Vision evidence (keeping Vision geometry, identical to note_link_zone_llm.py)
        repaired_pages, repairs = [], 0
        for p in evidence["pages"]:
            idx = p["index"]
            if spec["mode"] == "box" and idx in starts:
                lines = [dict(l) for l in p["lines"]]
                for label, (x0, y0, x1, y1) in starts[idx]:
                    best, gap = None, None
                    for line in lines:
                        b = line["box"]
                        if b["y"] + b["h"] / 2 < zone_top or abs(b["x"] - x0) > 0.05:
                            continue
                        d = abs(b["y"] - y0)
                        if d <= b["h"] * 0.6 and (gap is None or d < gap):
                            best, gap = line, d
                    if best is not None and not START.match(best["text"]):
                        best["text"] = f"{label} " + re.sub(r"^[^\w(\"'“‘\[]+", "", best["text"]).lstrip()
                        repairs += 1
                p = dict(p, lines=lines)
            elif spec["mode"] == "ocr" and idx in ocr_labels_by_page:
                lines = [dict(l) for l in p["lines"]]
                for label, snippet in ocr_labels_by_page[idx]:
                    stoks = norm_tokens(snippet)
                    if not stoks:
                        continue
                    best, best_score = None, 0.0
                    for line in lines:
                        b = line["box"]
                        if b["y"] + b["h"] / 2 < zone_top:
                            continue
                        ltoks = norm_tokens(line["text"])
                        if not ltoks:
                            continue
                        ov = len(stoks & ltoks) / max(1, min(len(stoks), len(ltoks)))
                        if ov >= 0.4 and ov > best_score:
                            best, best_score = line, ov
                    if best is not None and not START.match(best["text"]):
                        best["text"] = f"{label} " + re.sub(r"^[^\w(\"'“‘\[]+", "", best["text"]).lstrip()
                        repairs += 1
                p = dict(p, lines=lines)
            repaired_pages.append(p)
        repaired = {"pages": repaired_pages, "unread": evidence["unread"]}
        rep_pages_by_idx = {p["index"]: p for p in repaired_pages}

        # Score note-start recall AND missing-line recovery BEFORE target gating
        recall = {
            "vision": 0,
            "reader_raw": 0,
            "reader_repaired_vision": 0,
            "same_page_refs": 0,
            "missing_vision_line_refs": 0,
            "missing_vision_line_recovered_by_reader": 0,
        }
        for r in reference["references"]:
            pg = r["page"]
            if r["target"] != pg or pg not in (starts if spec["mode"] == "box" else ocr_labels_by_page):
                continue
            recall["same_page_refs"] += 1
            note = to_norm(r["note"], pages[pg]["transform"])
            vis_has_line = any(
                not (l["box"]["x"] + l["box"]["w"] < note[0] - 0.01 or note[2] + 0.01 < l["box"]["x"] or
                     l["box"]["y"] + l["box"]["h"] < note[1] - 0.005 or note[3] + 0.005 < l["box"]["y"])
                for l in pages[pg]["lines"]
            )
            if not vis_has_line:
                recall["missing_vision_line_refs"] += 1
            recall["vision"] += int(starts_with_label(pages[pg]["lines"], note, r["label"]))
            recall["reader_repaired_vision"] += int(starts_with_label(rep_pages_by_idx[pg]["lines"], note, r["label"]))
            if spec["mode"] == "box":
                h = max(note[3] - note[1], 0.006)
                hit = any(lbl == r["label"] and abs(y0 - note[1]) <= h * 1.5 and x0 <= note[0] + 0.05
                          for lbl, (x0, y0, x1, y1) in starts[pg])
            else:
                hit = any(lbl == r["label"] for lbl, _ in ocr_labels_by_page[pg])
            recall["reader_raw"] += int(hit)
            if not vis_has_line and hit:
                recall["missing_vision_line_recovered_by_reader"] += 1

        # Replay downstream exact links
        pdf = exact_replay.PDF(pdf_path)
        out = {}
        for arm, ev in (("v2", evidence), ("v2_reader", repaired)):
            scratch = out_dir / "replay" / f"{key}_{model_name}_{arm}"
            if scratch.exists():
                shutil.rmtree(scratch)
            rep = exact_replay.replay(binary, ev, scratch, pdf, reference, preserved=(), strict_box=True, reopen=True)
            out[arm] = {k: rep["counts"].get(k, 0) for k in ("exact", "wrong", "duplicates", "scored_emitted")}
            out[arm]["exact_refs"] = sorted(rep["exact"])
        lost = len(set(out["v2"]["exact_refs"]) - set(out["v2_reader"]["exact_refs"]))
        empty_replies = sum(1 for r in raw_replies if not (parse_box_reply(r["text"]) if spec["mode"] == "box" else r["text"].strip()))
        book_results.append({
            "book": bname,
            "crops": len(strips),
            "infer_s": round(book_infer_s, 1),
            "repairs": repairs,
            "empty_replies": empty_replies,
            "note_start_recall": recall,
            "v2": {k: v for k, v in out["v2"].items() if k != "exact_refs"},
            "v2_reader": {k: v for k, v in out["v2_reader"].items() if k != "exact_refs"},
            "lost": lost,
        })
        print(
            f"  [{model_name}] {bname}: recall vis={recall['vision']} -> raw={recall['reader_raw']} / rep={recall['reader_repaired_vision']} of {recall['same_page_refs']} "
            f"(missing_vis={recall['missing_vision_line_recovered_by_reader']}/{recall['missing_vision_line_refs']}) | "
            f"exact {out['v2']['exact']} -> {out['v2_reader']['exact']} (wrong={out['v2_reader']['wrong']}, lost={lost}) | {book_infer_s:.1f}s",
            flush=True,
        )

    peak_mlx_gib = mx.get_peak_memory() / (1024 ** 3)
    peak_rss_gib = resource.getrusage(resource.RUSAGE_SELF).ru_maxrss / (1024 ** 3)
    del model, processor
    gc.collect()
    mx.clear_cache()

    return {
        "model": model_name,
        "mode": spec["mode"],
        "snapshot": str(snap.name),
        "load_s": round(load_s, 2),
        "total_crops": total_crops,
        "total_infer_s": round(total_infer_s, 1),
        "s_per_crop": round(total_infer_s / max(1, total_crops), 2),
        "peak_mlx_gib": round(peak_mlx_gib, 3),
        "peak_rss_gib": round(peak_rss_gib, 3),
        "books": book_results,
    }


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--models", default="qwen3.5-4b-4bit,qwen3-vl-8b-4bit,lightonocr-3-4b")
    ap.add_argument("--books", default="fresh-sym-2,fresh-2up-1")
    ap.add_argument("--out-dir", type=Path, default=harness.CACHE / "mac-reader-screen")
    args = ap.parse_args(argv)
    args.out_dir.mkdir(parents=True, exist_ok=True)
    books = [b for b in args.books.split(",") if b]
    models = [m for m in args.models.split(",") if m]
    summary = {"models": []}
    for m in models:
        print(f"=== Benchmarking {m} on {books} ===", flush=True)
        res = run_model_on_crops(m, books, args.out_dir)
        summary["models"].append(res)
        (args.out_dir / f"{m}_summary.json").write_text(json.dumps(res, indent=2) + "\n")
    (args.out_dir / "mac_reader_screen_summary.json").write_text(json.dumps(summary, indent=2) + "\n")
    print("DONE ->", args.out_dir / "mac_reader_screen_summary.json")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
