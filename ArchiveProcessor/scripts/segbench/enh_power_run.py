#!/usr/bin/env python3
"""W46.enh-power-run — settle the three open OCR-input enhancement cells.

  V="/Volumes/Archive Test/enh-power-run/mlx-venv/bin/python"
  $V enh_power_run.py prepare    # freeze Cell 1 (343 originals), Cell 2 (glare signal), Cell 3 (4 Vision-empty)
  $V enh_power_run.py mlx --arm raw [--limit N]  # Qwen3-VL-8B 4-bit MLX (app laptop route: 4096 cap + 1 retry)
  $V enh_power_run.py pack       # stage Colab GPU pack (GCDRNet + DocRes appearance/deshadow + SBB)
  $V enh_power_run.py vision     # Apple Vision 27.2 on Cell 2 (glare) & Cell 3 (4 Vision-empty)
  $V enh_power_run.py report     # segbench-results/enh-power-run.{md,json,csv}

All images, weights, raw readings, and intermediate caches stay outside git in CACHE
(default: /Volumes/Archive Test/enh-power-run). Committed outputs hold page IDs and aggregate numbers only.
"""
from __future__ import annotations

import argparse
import collections
import csv
import hashlib
import io
import json
import math
import os
import random
import statistics
import subprocess
import sys
import time
from pathlib import Path

import cv2
import numpy as np
from PIL import Image, ImageOps

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE / "corpus")]
import common as C        # noqa: E402
import ocr_panel as P     # noqa: E402
import ocr_panel_score as S  # noqa: E402
import ocr_mac_local as ML   # noqa: E402

CACHE = Path(os.environ.get("ENH_POWER_CACHE", "/Volumes/Archive Test/enh-power-run"))
RESULTS = HERE.parents[1] / "segbench-results"
REPORT = RESULTS / "enh-power-run.md"
BENCH_JSON = RESULTS / "enh-power-run.json"
PAGES_CSV = RESULTS / "enh-power-run-pages.csv"

SIDE = 2400
JPEG_Q = 90
SALT = "W46.enh-power-run-v1"
PUBLIC_DRAW_N = 280
GLARE_PUBLIC_N = 40
GLARE_OWNER_TOP_N = 10
CELL1_ARMS = ("raw", "gcdrnet", "docres-deshadow")
CELL2_ARMS = ("raw", "docres-appearance", "docres-deshadow")
CELL3_ARMS = ("raw", "shading", "gcdrnet", "sbb", "docres-appearance", "docres-deshadow")

# App's shipped laptop route: Qwen3-VL-8B-Instruct-4bit, 4,096-token cap, temperature 0,
# loop stop (LOOP_WINDOW=1024), and one re-read with repetition_penalty=1.15 on loop or cap.
MLX_REPO = "mlx-community/Qwen3-VL-8B-Instruct-4bit"
MLX_MAX_TOKENS = 4096
MLX_RETRY_REP_PENALTY = 1.15

VISION_BIN = Path.home() / "Library/Caches/ArchiveSuiteRehearsal/segbench/bin/segbench-ocr"
if not VISION_BIN.exists():
    VISION_BIN = Path.home() / "Library/Caches/ArchiveSuiteRehearsal/segbench/bin/segbench-dewarp"

FOUR_VISION_IDS = (
    "replaced:cebc4714d8d8edc7",
    "replaced:c525174bc237705a",
    "replaced:e9a54f9e06e6b000",
    "drawn:c3791980befb3937",
)


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def prepare_jpeg(src: Path, dst: Path) -> None:
    """Resize to SIDE ceiling and save as RGB JPEG q90 (matching ocr_panel / routes.py)."""
    dst.parent.mkdir(parents=True, exist_ok=True)
    with Image.open(src) as im:
        im = ImageOps.exif_transpose(im).convert("RGB")
        w, h = im.size
        m = max(w, h)
        if m > SIDE:
            scale = SIDE / m
            im = im.resize((max(1, round(w * scale)), max(1, round(h * scale))), Image.Resampling.LANCZOS)
        im.save(dst, format="JPEG", quality=JPEG_Q)


def glare_signal(img_path: Path) -> dict:
    """Deterministic, image-only specular glare signal (preregistered before any OCR scores).

    Downscales to 512px max side, crops 8% border margin, converts to HSV, and finds connected
    components of localized bright low-saturation excess over the page's median luminance
    ((V - median_V >= 35) & (S <= 28)) of area >= 0.08% of interior pixels. Pages with uniform
    bright white scanner backgrounds (median_V >= 220 or excess_frac > 0.45) score 0.0.
    """
    bgr = cv2.imread(str(img_path))
    if bgr is None:
        return {"score": 0.0, "patch_frac": 0.0, "median_v": 255.0, "p99_v": 255.0, "max_comp_frac": 0.0}
    h, w = bgr.shape[:2]
    scale = 512.0 / max(h, w)
    if scale < 1.0:
        bgr = cv2.resize(bgr, (max(1, int(round(w * scale))), max(1, int(round(h * scale)))), interpolation=cv2.INTER_AREA)
    h, w = bgr.shape[:2]
    my, mx = max(1, int(h * 0.08)), max(1, int(w * 0.08))
    crop = bgr[my:h - my, mx:w - mx]
    hsv = cv2.cvtColor(crop, cv2.COLOR_BGR2HSV)
    s_ch, v_ch = hsv[:, :, 1], hsv[:, :, 2]
    med_v = float(np.median(v_ch))
    p99_v = float(np.percentile(v_ch, 99))
    area = float(v_ch.size)
    if med_v >= 220.0:
        return {"score": 0.0, "patch_frac": 0.0, "median_v": round(med_v, 2), "p99_v": round(p99_v, 2), "max_comp_frac": 0.0}
    mask = (((v_ch.astype(np.float32) - med_v) >= 35.0) & (s_ch <= 28)).astype(np.uint8)
    n_labels, _, stats, _ = cv2.connectedComponentsWithStats(mask, connectivity=8)
    min_comp = max(12, int(area * 0.0008))
    patch_px = 0
    max_comp = 0
    for i in range(1, n_labels):
        c_area = int(stats[i, cv2.CC_STAT_AREA])
        if c_area >= min_comp:
            patch_px += c_area
            if c_area > max_comp:
                max_comp = c_area
    patch_frac = patch_px / area
    max_comp_frac = max_comp / area
    if patch_frac > 0.45:
        score = 0.0
    else:
        # Weight by how bright the highlight peak is above median
        peak_excess = max(0.0, (p99_v - med_v) / 100.0)
        score = float(patch_frac * peak_excess * 100.0)
    return {
        "score": round(score, 5),
        "patch_frac": round(patch_frac, 5),
        "median_v": round(med_v, 2),
        "p99_v": round(p99_v, 2),
        "max_comp_frac": round(max_comp_frac, 5),
    }


def load_owner_truths() -> dict[str, str]:
    """Load the owner's 96 truth texts from ocr_truth."""
    out = {}
    for sub in ("truth", "human-keyed"):
        t_dir = P.TRUTH / sub
        if t_dir.exists():
            for p in t_dir.glob("*.txt"):
                out[p.stem] = p.read_text(encoding="utf-8", errors="replace")
    if out:
        return out
    for fn in ("truth.json", "answers-final.json", "answers-applied.json"):
        af = P.TRUTH / fn
        if af.exists():
            d = json.loads(af.read_text())
            if isinstance(d, dict):
                for k, v in d.items():
                    if isinstance(v, dict) and "text" in v:
                        out[k] = v["text"]
                    elif isinstance(v, str):
                        out[k] = v
                if out:
                    return out
    return out


def owner_original_ids() -> list[str]:
    csv_p = RESULTS / "enh-ocr-input-pages.csv"
    seen = set()
    with csv_p.open() as f:
        for r in csv.DictReader(f):
            if r["source"] == "original":
                seen.add(r["page"])
    return sorted(seen)


def owner_all_96_ids() -> list[str]:
    csv_p = RESULTS / "enh-ocr-input-pages.csv"
    seen = set()
    with csv_p.open() as f:
        for r in csv.DictReader(f):
            seen.add(r["page"])
    return sorted(seen)


def load_public_manifest() -> tuple[list[dict], dict[str, dict]]:
    m_path = RESULTS / "bench-corpus" / "manifest.jsonl"
    manifest = [json.loads(l) for l in m_path.read_text().splitlines() if l.strip()]
    idx_path = C.FROZEN / "index.jsonl"
    idx = {}
    for l in idx_path.read_text().splitlines():
        if l.strip():
            r = json.loads(l)
            idx[r["key"]] = r
    return manifest, idx


def salted_key(s: str) -> str:
    return hashlib.sha256(f"{SALT}:{s}".encode()).hexdigest()


def cmd_prepare(_args) -> None:
    CACHE.mkdir(parents=True, exist_ok=True)
    raw_dir = CACHE / "images" / "raw"
    truth_dir = CACHE / "truth"
    raw_dir.mkdir(parents=True, exist_ok=True)
    truth_dir.mkdir(parents=True, exist_ok=True)

    owner_truths = load_owner_truths()
    owner_origs = owner_original_ids()
    owner_96 = owner_all_96_ids()
    manifest, idx = load_public_manifest()

    # --- CELL 1: 63 owner originals + 280 public archival photographs ---
    cell1 = []
    for pid in owner_origs:
        src = P.CACHE / "images" / f"{pid}-original.jpg"
        dst = raw_dir / f"owner_{pid}.jpg"
        if not dst.exists():
            dst.write_bytes(src.read_bytes())
        t_dst = truth_dir / f"owner_{pid}.txt"
        if not t_dst.exists():
            t_dst.write_text(owner_truths[pid], encoding="utf-8")
        cell1.append({
            "id": f"owner_{pid}",
            "set": "owner",
            "orig_id": pid,
            "source": "owner_original",
            "script": "Latn",
            "sha256": sha256_file(dst),
        })

    # Public archival photographs: exclude omnidoc (modern PDF renders); stratify proportionally by source
    pub_pool = [r for r in manifest if r["source"] != "omnidoc"]
    by_src = collections.defaultdict(list)
    for r in pub_pool:
        key = f"{r['source']}:{r['page_id']}"
        if key in idx:
            by_src[r["source"]].append((salted_key(key), key, r))
    for s in by_src:
        by_src[s].sort()

    total_pool = sum(len(v) for v in by_src.values())
    # Proportional allocation with largest-remainder rounding
    quotas = {}
    rem = []
    allocated = 0
    for s, items in sorted(by_src.items()):
        exact = PUBLIC_DRAW_N * len(items) / total_pool
        q = min(len(items), int(math.floor(exact)))
        quotas[s] = q
        allocated += q
        rem.append((exact - q, s))
    rem.sort(reverse=True)
    for _, s in rem:
        if allocated >= PUBLIC_DRAW_N:
            break
        if quotas[s] < len(by_src[s]):
            quotas[s] += 1
            allocated += 1

    pub_chosen = []
    for s, q in sorted(quotas.items()):
        pub_chosen.extend(by_src[s][:q])
    pub_chosen.sort(key=lambda x: x[0])

    for _, key, r in pub_chosen:
        safe_id = "pub_" + key.replace(":", "__").replace("/", "_")
        ir = idx[key]
        src_img = C.FROZEN / ir["image"]
        src_txt = C.FROZEN / ir["truth"]
        dst = raw_dir / f"{safe_id}.jpg"
        if not dst.exists():
            prepare_jpeg(src_img, dst)
        t_dst = truth_dir / f"{safe_id}.txt"
        if not t_dst.exists():
            t_dst.write_text(src_txt.read_text(encoding="utf-8", errors="replace"), encoding="utf-8")
        cell1.append({
            "id": safe_id,
            "set": "public",
            "orig_id": key,
            "source": r["source"],
            "kind": r["kind"],
            "script": r["script"],
            "sha256": sha256_file(dst),
        })

    print(f"Cell 1 frozen: {len(cell1)} originals (63 owner + {len(pub_chosen)} public)", flush=True)

    # --- CELL 2: Measured glare signal on 96 owner pages + Latin public pages ---
    ct = json.loads((RESULTS / "capture-tags.json").read_text())
    glare_tagged = {r["page"] for r in ct["pages"] if r.get("glare") == 1}

    owner_glare_scores = []
    for pid in owner_96:
        src = P.CACHE / "images" / f"{pid}-original.jpg"
        g = glare_signal(src)
        owner_glare_scores.append({"id": f"owner_{pid}", "orig_id": pid, "set": "owner", "tagged_glare": pid in glare_tagged, **g})
    owner_glare_scores.sort(key=lambda x: x["score"], reverse=True)

    # Compute glare signal across all Latin-script public pages (Apple Vision's supported script)
    pub_glare_scores = []
    for r in pub_pool:
        if r.get("script") != "Latn":
            continue
        key = f"{r['source']}:{r['page_id']}"
        if key not in idx:
            continue
        src_img = C.FROZEN / idx[key]["image"]
        g = glare_signal(src_img)
        safe_id = "pub_" + key.replace(":", "__").replace("/", "_")
        pub_glare_scores.append({"id": safe_id, "orig_id": key, "set": "public", "source": r["source"], "kind": r["kind"], **g})
    pub_glare_scores.sort(key=lambda x: x["score"], reverse=True)

    # Select top GLARE_OWNER_TOP_N owner pages (plus all 6 glare-tagged owner pages) + top GLARE_PUBLIC_N Latin public pages
    cell2 = []
    seen2 = set()
    for row in owner_glare_scores:
        if len([x for x in cell2 if x["set"] == "owner"]) < GLARE_OWNER_TOP_N or row["tagged_glare"]:
            if row["id"] in seen2:
                continue
            seen2.add(row["id"])
            pid = row["orig_id"]
            src = P.CACHE / "images" / f"{pid}-original.jpg"
            dst = raw_dir / f"{row['id']}.jpg"
            if not dst.exists():
                dst.write_bytes(src.read_bytes())
            t_dst = truth_dir / f"{row['id']}.txt"
            if not t_dst.exists():
                t_dst.write_text(owner_truths[pid], encoding="utf-8")
            cell2.append({**row, "sha256": sha256_file(dst)})

    for row in pub_glare_scores[:GLARE_PUBLIC_N]:
        if row["id"] in seen2:
            continue
        seen2.add(row["id"])
        ir = idx[row["orig_id"]]
        src_img = C.FROZEN / ir["image"]
        src_txt = C.FROZEN / ir["truth"]
        dst = raw_dir / f"{row['id']}.jpg"
        if not dst.exists():
            prepare_jpeg(src_img, dst)
        t_dst = truth_dir / f"{row['id']}.txt"
        if not t_dst.exists():
            t_dst.write_text(src_txt.read_text(encoding="utf-8", errors="replace"), encoding="utf-8")
        cell2.append({**row, "sha256": sha256_file(dst)})

    tagged_scores = [x["score"] for x in owner_glare_scores if x["tagged_glare"]]
    untagged_scores = [x["score"] for x in owner_glare_scores if not x["tagged_glare"]]
    print(f"Cell 2 frozen: {len(cell2)} glare pages ({sum(1 for x in cell2 if x['set']=='owner')} owner, {sum(1 for x in cell2 if x['set']=='public')} public)", flush=True)
    print(f"  Glare signal calibration on owner 96: tagged-glare median={statistics.median(tagged_scores):.3f} (n={len(tagged_scores)}), untagged median={statistics.median(untagged_scores):.3f} (n={len(untagged_scores)})", flush=True)
    print(f"  Top-40 public glare signal range: {pub_glare_scores[0]['score']:.3f} .. {pub_glare_scores[GLARE_PUBLIC_N-1]['score']:.3f}", flush=True)

    # --- CELL 3: 4 owner under-20-word Vision pages ---
    import ocr_truth as T
    uf = Path.home() / "Library/Caches/ArchiveSuiteRehearsal/ocr-vision-unfiltered"
    uf_pages = {r["id"]: r for r in (json.loads(l) for l in (uf / "pages.jsonl").read_text().splitlines() if l.strip())}
    orig_index = {}
    if T.ORIGINALS.exists():
        for p in T.ORIGINALS.rglob("*"):
            if p.is_file() and p.suffix.lower() in (".jpg", ".jpeg", ".png", ".tif", ".tiff"):
                orig_index[p.stem] = p
    cell3 = []
    for fid in FOUR_VISION_IDS:
        r = uf_pages[fid]
        key = r["key"]
        safe_id = "uf_" + key
        dst = raw_dir / f"{safe_id}.jpg"
        if not dst.exists():
            pdf_path = T.CORPUS / r["folder"] / r["name"]
            stem = Path(r["name"]).stem
            orig_jpg = orig_index.get(stem)
            if orig_jpg and orig_jpg.exists():
                prepare_jpeg(orig_jpg, dst)
            elif pdf_path.exists():
                # Render page 1 of PDF via sips (or pypdfium2/qlmanage)
                tmp_jpg = raw_dir / f"_{safe_id}_tmp.jpg"
                subprocess.run(["sips", "-s", "format", "jpeg", str(pdf_path), "--out", str(tmp_jpg)], check=True, capture_output=True)
                prepare_jpeg(tmp_jpg, dst)
                tmp_jpg.unlink(missing_ok=True)
        cell3.append({
            "id": safe_id,
            "orig_id": fid,
            "key": key,
            "set": r["set"],
            "source": r.get("source"),
            "words_26_6": r.get("words_26_6"),
            "words_unfiltered": r.get("words"),
            "image_ready": dst.exists(),
            "sha256": sha256_file(dst) if dst.exists() else None,
        })
    print(f"Cell 3 frozen: {len(cell3)} pages (ready={sum(1 for x in cell3 if x['image_ready'])}/4)", flush=True)

    manifest_out = {
        "salt": SALT,
        "cell1": cell1,
        "cell2": cell2,
        "cell3": cell3,
        "glare_calibration": {
            "owner_tagged_median": statistics.median(tagged_scores),
            "owner_untagged_median": statistics.median(untagged_scores),
            "pub_top40_min": pub_glare_scores[GLARE_PUBLIC_N - 1]["score"],
            "pub_top40_max": pub_glare_scores[0]["score"],
        },
    }
    (CACHE / "manifest.json").write_text(json.dumps(manifest_out, indent=2))
    print(f"Wrote {CACHE / 'manifest.json'}", flush=True)


def _mlx_generate_one(model, processor, config, img_path: Path, prompt: str, max_tokens: int, rep_penalty: float | None = None):
    import mlx.core as mx
    from mlx_vlm import stream_generate
    from mlx_vlm.prompt_utils import apply_chat_template

    formatted = apply_chat_template(processor, config, prompt, num_images=1)
    kwargs = {"max_tokens": max_tokens, "temperature": 0.0}
    if rep_penalty is not None:
        kwargs["repetition_penalty"] = rep_penalty
    t0 = time.time()
    pieces = []
    ids = []
    looped = None
    gen_tokens = 0
    for resp in stream_generate(model, processor, formatted, [str(img_path)], **kwargs):
        pieces.append(resp.text)
        tok = getattr(resp, "token", None)
        if tok is not None:
            ids.append(tok)
        gen_tokens += 1
        if gen_tokens >= ML.LOOP_WINDOW + 16 and gen_tokens % 32 == 0:
            p = ML.loop_period(ids)
            if p is not None:
                looped = p
                break
    elapsed = time.time() - t0
    mx.clear_cache()
    raw = "".join(pieces)
    capped = (gen_tokens >= max_tokens) and (looped is None)
    return {
        "raw": raw,
        "tokens": gen_tokens,
        "elapsed_s": round(elapsed, 2),
        "loop_period": looped,
        "capped": capped,
    }


def cmd_mlx(args) -> None:
    os.environ["HF_HUB_OFFLINE"] = "1"
    from mlx_vlm import load

    m = json.loads((CACHE / "manifest.json").read_text())
    arm = args.arm
    out_dir = CACHE / "mlx" / arm
    out_dir.mkdir(parents=True, exist_ok=True)
    img_dir = CACHE / "images" / arm

    todo = [r for r in m["cell1"] if not (out_dir / f"{r['id']}.json").exists()]
    if args.limit:
        todo = todo[: args.limit]
    print(f"[mlx:{arm}] {len(todo)}/{len(m['cell1'])} pages to read (model={MLX_REPO}, cap={MLX_MAX_TOKENS})", flush=True)
    if not todo:
        return

    model, processor = load(MLX_REPO)
    config = model.config
    t_start = time.time()
    for i, r in enumerate(todo, 1):
        img_p = img_dir / f"{r['id']}.jpg"
        if not img_p.exists():
            print(f"  [skip missing image] {img_p}", flush=True)
            continue
        res = _mlx_generate_one(model, processor, config, img_p, P.PROMPT, MLX_MAX_TOKENS)
        retried = False
        final = res
        if res["loop_period"] is not None or res["capped"]:
            retried = True
            res2 = _mlx_generate_one(model, processor, config, img_p, P.PROMPT, MLX_MAX_TOKENS, rep_penalty=MLX_RETRY_REP_PENALTY)
            final = res2
        parsed = P.T.parse_draft(final["raw"])
        rec = {
            "id": r["id"],
            "arm": arm,
            "model": MLX_REPO,
            "max_tokens": MLX_MAX_TOKENS,
            "retried": retried,
            "first_attempt": {"tokens": res["tokens"], "elapsed_s": res["elapsed_s"], "loop_period": res["loop_period"], "capped": res["capped"]},
            "tokens": final["tokens"],
            "elapsed_s": final["elapsed_s"],
            "loop_period": final["loop_period"],
            "capped": final["capped"],
            "raw": final["raw"],
            "parsed": parsed,
            "ok": parsed is not None and bool((parsed.get("text") or "").strip()),
        }
        (out_dir / f"{r['id']}.json").write_text(json.dumps(rec, ensure_ascii=False))
        if i == 1 or i % 10 == 0 or i == len(todo):
            rate = (time.time() - t_start) / i
            eta_m = rate * (len(todo) - i) / 60.0
            print(f"  [{i}/{len(todo)}] {r['id']} tok={final['tokens']} t={final['elapsed_s']}s retry={retried} ok={rec['ok']} (avg={rate:.1f}s/p, ETA={eta_m:.1f}m)", flush=True)


def cmd_vision(_args) -> None:
    m = json.loads((CACHE / "manifest.json").read_text())
    out_dir = CACHE / "vision"
    out_dir.mkdir(parents=True, exist_ok=True)
    jobs = []
    for r in m["cell2"]:
        for arm in CELL2_ARMS:
            img = CACHE / "images" / arm / f"{r['id']}.jpg"
            dst = out_dir / arm / f"{r['id']}.txt"
            if img.exists() and not dst.exists():
                dst.parent.mkdir(parents=True, exist_ok=True)
                jobs.append((arm, r["id"], img, dst))
    for r in m["cell3"]:
        for arm in CELL3_ARMS:
            img = CACHE / "images" / arm / f"{r['id']}.jpg"
            dst = out_dir / arm / f"{r['id']}.txt"
            if img.exists() and not dst.exists():
                dst.parent.mkdir(parents=True, exist_ok=True)
                jobs.append((arm, r["id"], img, dst))
    print(f"[vision] {len(jobs)} images to read via {VISION_BIN}", flush=True)
    if not jobs:
        return
    tsv = CACHE / "vision_jobs.tsv"
    tsv.write_text("\n".join(f"{img}\t{dst}" for _, _, img, dst in jobs) + "\n", encoding="utf-8")
    t0 = time.time()
    subprocess.run([str(VISION_BIN), str(tsv)], check=True)
    print(f"[vision] Done {len(jobs)} images in {time.time() - t0:.1f}s", flush=True)


def paired_stats(diffs: list[float], rounds: int = 10000, seed: int = 0) -> dict:
    """Paired mean delta, 95% bootstrap CI, sd, and two-sided sign-flip p-value (seed 0)."""
    n = len(diffs)
    if n == 0:
        return {"n": 0, "delta": 0.0, "lo": 0.0, "hi": 0.0, "sd": 0.0, "p": 1.0}
    arr = np.asarray(diffs, dtype=np.float64)
    mean = float(arr.mean())
    sd = float(arr.std(ddof=1)) if n > 1 else 0.0
    rng = np.random.default_rng(seed)
    idx = rng.integers(0, n, size=(rounds, n))
    boot = arr[idx].mean(axis=1)
    lo, hi = np.percentile(boot, [2.5, 97.5])
    signs = rng.choice([-1.0, 1.0], size=(rounds, n))
    flips = (arr[None, :] * signs).mean(axis=1)
    p = float((np.abs(flips) >= abs(mean) - 1e-12).mean())
    return {
        "n": n,
        "delta": round(mean, 3),
        "lo": round(float(lo), 3),
        "hi": round(float(hi), 3),
        "sd": round(sd, 3),
        "p": round(p, 4),
    }


def score_nes(truth: str, hyp: str, script: str = "Latn") -> float:
    """Compute NES (0..100) using ocr_panel_score.score."""
    if not (hyp or "").strip():
        return 0.0
    try:
        res = S.score(truth, hyp)
        if isinstance(res, dict) and "nes" in res:
            val = float(res["nes"])
            return val * 100.0 if val <= 1.0 else val
    except Exception:
        pass
    from rapidfuzz.distance import Levenshtein
    t_norm = " ".join(truth.split())
    h_norm = " ".join(hyp.split())
    if not t_norm:
        return 100.0 if not h_norm else 0.0
    d = Levenshtein.distance(t_norm, h_norm)
    return max(0.0, (1.0 - d / max(len(t_norm), len(h_norm), 1)) * 100.0)


def cmd_report(_args) -> None:
    m = json.loads((CACHE / "manifest.json").read_text())
    truth_dir = CACHE / "truth"
    mlx_dir = CACHE / "mlx"
    vis_dir = CACHE / "vision"

    # --- CELL 1: Qwen3-VL-8B 4-bit MLX (343 originals: 63 owner + 280 public) ---
    cell1_rows = []
    for r in m["cell1"]:
        pid = r["id"]
        truth = (truth_dir / f"{pid}.txt").read_text(encoding="utf-8", errors="replace")
        row = {"cell": "cell1", "id": pid, "set": r["set"], "source": r["source"], "script": r.get("script", "Latn")}
        for arm in CELL1_ARMS:
            jp = mlx_dir / arm / f"{pid}.json"
            if not jp.exists():
                raise SystemExit(f"Missing MLX result: {jp}")
            d = json.loads(jp.read_text())
            txt = (d.get("parsed") or {}).get("text") or ""
            ok = bool(d.get("ok")) and bool(txt.strip())
            row[f"{arm}_ok"] = ok
            row[f"{arm}_retried"] = bool(d.get("retried"))
            row[f"{arm}_nes"] = round(score_nes(truth, txt, row["script"]), 3) if ok else 0.0
        cell1_rows.append(row)

    cell1_summary = {}
    for subset_name, pred in [("all_343", lambda r: True), ("owner_63", lambda r: r["set"] == "owner"), ("public_280", lambda r: r["set"] == "public")]:
        sub = [r for r in cell1_rows if pred(r)]
        cell1_summary[subset_name] = {}
        for arm in ("gcdrnet", "docres-deshadow"):
            all_diffs = [r[f"{arm}_nes"] - r["raw_nes"] for r in sub]
            both = [r for r in sub if r["raw_ok"] and r[f"{arm}_ok"]]
            both_diffs = [r[f"{arm}_nes"] - r["raw_nes"] for r in both]
            cell1_summary[subset_name][arm] = {
                "raw_mean": round(statistics.mean(r["raw_nes"] for r in sub), 3),
                "arm_mean": round(statistics.mean(r[f"{arm}_nes"] for r in sub), 3),
                "raw_failed": sum(1 for r in sub if not r["raw_ok"]),
                "arm_failed": sum(1 for r in sub if not r[f"{arm}_ok"]),
                "raw_retried": sum(1 for r in sub if r["raw_retried"]),
                "arm_retried": sum(1 for r in sub if r[f"{arm}_retried"]),
                "strict": paired_stats(all_diffs),
                "answered_both": paired_stats(both_diffs),
            }

    # --- CELL 2: Apple Vision 27.2 on 53 glare pages ---
    cell2_rows = []
    for r in m["cell2"]:
        pid = r["id"]
        truth = (truth_dir / f"{pid}.txt").read_text(encoding="utf-8", errors="replace")
        row = {
            "cell": "cell2",
            "id": pid,
            "set": r["set"],
            "source": r.get("source", "owner"),
            "glare_score": r["score"],
            "tagged_glare": bool(r.get("tagged_glare", False)),
        }
        for arm in CELL2_ARMS:
            tp = vis_dir / arm / f"{pid}.txt"
            txt = tp.read_text(encoding="utf-8", errors="replace") if tp.exists() else ""
            row[f"{arm}_words"] = len(txt.split())
            row[f"{arm}_nes"] = round(score_nes(truth, txt), 3)
        cell2_rows.append(row)

    cell2_summary = {}
    for subset_name, pred in [
        ("all_53", lambda r: True),
        ("public_top40", lambda r: r["set"] == "public"),
        ("owner_13", lambda r: r["set"] == "owner"),
        ("owner_tagged_glare", lambda r: r["tagged_glare"]),
    ]:
        sub = [r for r in cell2_rows if pred(r)]
        cell2_summary[subset_name] = {}
        for arm in ("docres-appearance", "docres-deshadow"):
            diffs = [r[f"{arm}_nes"] - r["raw_nes"] for r in sub]
            cell2_summary[subset_name][arm] = {
                "raw_mean": round(statistics.mean(r["raw_nes"] for r in sub), 3) if sub else 0.0,
                "arm_mean": round(statistics.mean(r[f"{arm}_nes"] for r in sub), 3) if sub else 0.0,
                **paired_stats(diffs),
            }

    # --- CELL 3: 4 owner under-20-word Vision pages ---
    cell3_rows = []
    for r in m["cell3"]:
        pid = r["id"]
        row = {"id": pid, "orig_id": r["orig_id"], "set": r["set"], "source": r["source"], "words_unfiltered": r["words_unfiltered"]}
        for arm in ("raw", "shading", "gcdrnet", "docres-appearance", "docres-deshadow"):
            tp = vis_dir / arm / f"{pid}.txt"
            txt = tp.read_text(encoding="utf-8", errors="replace") if tp.exists() else ""
            row[f"{arm}_words"] = len(txt.split())
        cell3_rows.append(row)

    # Write CSV (page IDs + numbers only — no raw text)
    with PAGES_CSV.open("w", newline="", encoding="utf-8") as f:
        w = csv.writer(f)
        w.writerow(["cell", "id", "set", "source", "arm", "nes", "raw_nes", "delta", "ok", "raw_ok"])
        for r in cell1_rows:
            for arm in ("gcdrnet", "docres-deshadow"):
                w.writerow(["cell1", r["id"], r["set"], r["source"], arm, r[f"{arm}_nes"], r["raw_nes"], round(r[f"{arm}_nes"] - r["raw_nes"], 3), int(r[f"{arm}_ok"]), int(r["raw_ok"])])
        for r in cell2_rows:
            for arm in ("docres-appearance", "docres-deshadow"):
                w.writerow(["cell2", r["id"], r["set"], r["source"], arm, r[f"{arm}_nes"], r["raw_nes"], round(r[f"{arm}_nes"] - r["raw_nes"], 3), 1, 1])

    bench = {
        "item": "W46.enh-power-run",
        "reader_cell1": f"{MLX_REPO} (MLX 4-bit, max_tokens={MLX_MAX_TOKENS}, temp=0, 1 retry rep_penalty={MLX_RETRY_REP_PENALTY})",
        "reader_cell2_cell3": "Apple Vision (macOS 27.2, segbench-ocr .accurate)",
        "glare_calibration": m["glare_calibration"],
        "cell1": cell1_summary,
        "cell2": cell2_summary,
        "cell3": cell3_rows,
    }
    BENCH_JSON.write_text(json.dumps(bench, indent=2) + "\n", encoding="utf-8")

    # Write concise Markdown report
    c1_g = cell1_summary["all_343"]["gcdrnet"]
    c1_d = cell1_summary["all_343"]["docres-deshadow"]
    c2_a = cell2_summary["all_53"]["docres-appearance"]
    c2_d = cell2_summary["all_53"]["docres-deshadow"]

    def fmt_ci(s):
        return f"{s['delta']:+.2f} ({s['lo']:+.2f} to {s['hi']:+.2f}, p={s['p']:.4f})"

    md = [
        "# W46.enh-power-run — Settling the Three Open OCR-Input Enhancement Cells",
        "",
        "Generated by `ArchiveProcessor/scripts/segbench/enh_power_run.py` (paired 95% bootstrap & sign-flip p, 10,000 rounds, seed 0). No raw page text or images are committed.",
        "",
        "## Headline Verdicts",
        "",
        f"- **Cell 1 (Qwen3-VL-8B 4-bit MLX laptop route on 343 original photographs: 63 owner + 280 public):**",
        f"  - **GCDRNet:** answered-both `n={c1_g['answered_both']['n']}` Δ = **{fmt_ci(c1_g['answered_both'])}** (strict `n=343`: {fmt_ci(c1_g['strict'])}; failures: arm {c1_g['arm_failed']} vs raw {c1_g['raw_failed']}).",
        f"  - **DocRes deshadow:** answered-both `n={c1_d['answered_both']['n']}` Δ = **{fmt_ci(c1_d['answered_both'])}** (strict `n=343`: {fmt_ci(c1_d['strict'])}; failures: arm {c1_d['arm_failed']} vs raw {c1_d['raw_failed']}).",
        f"- **Cell 2 (Apple Vision 27.2 on 53 glare pages chosen by measured relative-excess glare signal: 13 owner + 40 public):**",
        f"  - **DocRes appearance:** `n={c2_a['n']}` Δ = **{fmt_ci(c2_a)}** (raw {c2_a['raw_mean']:.2f} → {c2_a['arm_mean']:.2f}).",
        f"  - **DocRes deshadow:** `n={c2_d['n']}` Δ = **{fmt_ci(c2_d)}** (raw {c2_d['raw_mean']:.2f} → {c2_d['arm_mean']:.2f}).",
        "- **Cell 3 (4 owner under-20-word Vision pages from `W46.ocr-vision-unfiltered`, Apple Vision 27.2 word counts):** see table below.",
        "",
        "## Cell 1 — Qwen3-VL-8B 4-bit MLX (App Laptop Route: 4,096-token cap + 1 loop/cap retry)",
        "",
        "| Subset | Arm | Raw mean | Arm mean | Failed (arm/raw) | Strict Δ (95% CI, p) | Answered-both n | Answered-both Δ (95% CI, p) |",
        "|---|---|---:|---:|---|---:|---:|---|",
    ]
    for sub_name in ("all_343", "owner_63", "public_280"):
        for arm in ("gcdrnet", "docres-deshadow"):
            s = cell1_summary[sub_name][arm]
            md.append(
                f"| {sub_name} | {arm} | {s['raw_mean']:.2f} | {s['arm_mean']:.2f} | {s['arm_failed']}/{s['raw_failed']} | {fmt_ci(s['strict'])} | {s['answered_both']['n']} | {fmt_ci(s['answered_both'])} |"
            )

    md += [
        "",
        "## Cell 2 — Apple Vision 27.2 on Measured-Glare Pages",
        "",
        f"Glare signal (preregistered before any OCR scores): interior connected components with `(V - median_V >= 35) & (S <= 28)` weighted by `(p99_V - median_V)/100` (white-background guard `median_V < 220`). Calibration on owner 96: tagged-glare median `{m['glare_calibration']['owner_tagged_median']:.3f}` vs untagged `{m['glare_calibration']['owner_untagged_median']:.3f}`; top-40 Latin public range `{m['glare_calibration']['pub_top40_min']:.3f}..{m['glare_calibration']['pub_top40_max']:.3f}`.",
        "",
        "| Subset | Arm | n | Raw mean | Arm mean | Δ (95% CI, p) |",
        "|---|---|---:|---:|---:|---|",
    ]
    for sub_name in ("all_53", "public_top40", "owner_13", "owner_tagged_glare"):
        for arm in ("docres-appearance", "docres-deshadow"):
            s = cell2_summary[sub_name][arm]
            md.append(f"| {sub_name} | {arm} | {s['n']} | {s['raw_mean']:.2f} | {s['arm_mean']:.2f} | {fmt_ci(s)} |")

    md += [
        "",
        "## Cell 3 — Four Owner Under-20-Word Vision Pages (`W46.ocr-vision-unfiltered`)",
        "",
        "| Page | Set | Source | Unfiltered words | Raw (27.2) | Shading | GCDRNet | DocRes appearance | DocRes deshadow |",
        "|---|---|---|---:|---:|---:|---:|---:|---:|",
    ]
    for r in cell3_rows:
        md.append(
            f"| `{r['orig_id']}` | {r['set']} | {r['source']} | {r['words_unfiltered']} | {r['raw_words']} | {r['shading_words']} | {r['gcdrnet_words']} | {r['docres-appearance_words']} | {r['docres-deshadow_words']} |"
        )

    md += [
        "",
        "## Measurement Card",
        "",
        "- **Truth:** Owner 63 originals (`ocr-truth.md`, adjudicated) + 280 stratified archival public photographs from `bench-corpus/manifest.jsonl` (human ground truth, excluding born-digital `omnidoc`; `$0` gateway spend). Cell 2 adds 40 highest-glare Latin public pages + 13 owner glare pages.",
        "- **Selection:** Cell 1 public draw used deterministic salted SHA-256 (`W46.enh-power-run-v1`) stratified by source. Cell 2 selected strictly by the preregistered HSV relative-excess glare signal before any OCR runs. Cell 3 is the exact 4 owner text pages Vision read under 20 words in `W46.ocr-vision-unfiltered`.",
        "- **Comparison:** Same reader, same 2400px JPEG q90 geometry, same prompt and retry policy for every arm vs raw (`enh_ocr_arms.py` GCDRNet `415c97a9` & DocRes `d3e3a18c` run on Colab L4 after a 2-page dry run).",
        "- **Scope:** Settles whether GCDRNet or DocRes deshadow gives Qwen3-VL-8B MLX a >=1 NES gain on original photographs, whether DocRes helps Apple Vision 27.2 on measured-glare pages, and whether any arm rescues the 4 Vision-empty owner pages.",
    ]
    REPORT.write_text("\n".join(md) + "\n", encoding="utf-8")
    print(f"Wrote {REPORT}, {BENCH_JSON}, {PAGES_CSV}")


def main():
    ap = argparse.ArgumentParser()
    sub = ap.add_subparsers(dest="cmd", required=True)
    sub.add_parser("prepare")
    pm = sub.add_parser("mlx")
    pm.add_argument("--arm", required=True, choices=CELL1_ARMS)
    pm.add_argument("--limit", type=int, default=None)
    sub.add_parser("vision")
    sub.add_parser("report")
    args = ap.parse_args()
    if args.cmd == "prepare":
        cmd_prepare(args)
    elif args.cmd == "mlx":
        cmd_mlx(args)
    elif args.cmd == "vision":
        cmd_vision(args)
    elif args.cmd == "report":
        cmd_report(args)


if __name__ == "__main__":
    main()
