#!/usr/bin/env python3
"""W46.vision-27-rereads: Re-read the locally reproducible enhancement, dewarp, JPEG-upgrade,
and dating Vision arms on macOS 27.2.1 (26B131) under heavy-lock.

All dated macOS 26.6 caches are preserved untouched in sibling folders (*-26.6 or original txt/).
Outputs:
  ArchiveProcessor/segbench-results/vision-27-rereads.json
  ArchiveProcessor/segbench-results/vision-27-rereads.md
"""
from __future__ import annotations

import json
import os
import platform
import shutil
import statistics
import subprocess
import sys
import tempfile
import time
from pathlib import Path

import numpy as np
from PIL import Image, ImageFilter

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import ocr_panel as P  # noqa: E402
import ocr_panel_score as S  # noqa: E402
import ocr_truth as T  # noqa: E402

CACHE = Path.home() / "Library/Caches/ArchiveSuiteRehearsal"
BIN_DIR = CACHE / "segbench/bin"
OCR_BIN = BIN_DIR / "segbench-ocr"
DEWARP_BIN = BIN_DIR / "segbench-dewarp"
RESULTS = HERE.parents[1] / "segbench-results"

SIDE = P.SIDE  # 2400


def sw_vers_str() -> str:
    v = subprocess.check_output(["sw_vers", "-productVersion"], text=True).strip()
    b = subprocess.check_output(["sw_vers", "-buildVersion"], text=True).strip()
    return f"macOS {v} ({b}), {platform.machine()}"


def run_ocr_tsv(jobs: list[tuple[Path, Path]], binary: Path, mode: str | None = None) -> None:
    if not jobs:
        return
    with tempfile.NamedTemporaryFile("w", suffix=".tsv", delete=False) as tf:
        tsv = Path(tf.name)
        for src, dst in jobs:
            dst.parent.mkdir(parents=True, exist_ok=True)
            tf.write(f"{src}\t{dst}\n")
    try:
        cmd = [str(binary)]
        if mode:
            cmd.append(mode)
        cmd.append(str(tsv))
        subprocess.run(cmd, check=True)
    finally:
        tsv.unlink(missing_ok=True)


def lines_text(path: Path) -> str:
    if not path.exists():
        return ""
    data = json.loads(path.read_text(encoding="utf-8"))
    return "\n".join(l["text"] for l in data.get("lines", []))


def freeze_2400(rgb: np.ndarray, dst: Path) -> None:
    im = Image.fromarray(rgb)
    w, h = im.size
    if max(w, h) > SIDE:
        scale = SIDE / max(w, h)
        im = im.resize((max(1, int(round(w * scale))), max(1, int(round(h * scale)))), Image.LANCZOS)
    dst.parent.mkdir(parents=True, exist_ok=True)
    im.save(dst, "JPEG", quality=90)


def remap_from_grid(src_path: Path, grid_npz: Path, dst_path: Path) -> None:
    z = np.load(grid_npz)
    grid = z["grid"].astype(np.float32)  # (GH, GW, 2) in [0, 1]
    out_w = int(z["out_w"])
    out_h = int(z["out_h"])
    with Image.open(src_path) as im:
        src_rgb = np.asarray(im.convert("RGB"))
    src_h, src_w = src_rgb.shape[:2]
    # Resize target size to at most SIDE before dense remapping so memory stays tiny
    scale = min(1.0, SIDE / max(out_w, out_h))
    rw = max(1, int(round(out_w * scale)))
    rh = max(1, int(round(out_h * scale)))
    # Bilinearly upsample backward lattice (GH, GW) -> (rh, rw)
    gx_im = Image.fromarray(grid[:, :, 0], mode="F").resize((rw, rh), Image.BILINEAR)
    gy_im = Image.fromarray(grid[:, :, 1], mode="F").resize((rw, rh), Image.BILINEAR)
    mx = np.clip(np.asarray(gx_im, dtype=np.float32) * (src_w - 1), 0.0, src_w - 1.001)
    my = np.clip(np.asarray(gy_im, dtype=np.float32) * (src_h - 1), 0.0, src_h - 1.001)
    x0 = mx.astype(np.int32)
    y0 = my.astype(np.int32)
    x1 = np.minimum(x0 + 1, src_w - 1)
    y1 = np.minimum(y0 + 1, src_h - 1)
    wx = (mx - x0)[:, :, None]
    wy = (my - y0)[:, :, None]
    top = src_rgb[y0, x0] * (1.0 - wx) + src_rgb[y0, x1] * wx
    bot = src_rgb[y1, x0] * (1.0 - wx) + src_rgb[y1, x1] * wx
    warped_rgb = np.clip(top * (1.0 - wy) + bot * wy, 0, 255).astype(np.uint8)
    dst_path.parent.mkdir(parents=True, exist_ok=True)
    Image.fromarray(warped_rgb).save(dst_path, "JPEG", quality=90)


def shading_enhance(rgb: np.ndarray, size: int = 1024, dilate: int = 7, median: int = 21) -> np.ndarray:
    h, w = rgb.shape[:2]
    small = Image.fromarray(rgb).resize((size, size), Image.BILINEAR)
    chans = [c.filter(ImageFilter.MaxFilter(dilate)).filter(ImageFilter.MedianFilter(median)) for c in small.split()]
    bg_full = np.asarray(Image.merge("RGB", chans).resize((w, h), Image.BILINEAR), dtype=np.float64)
    bg_f = np.maximum(bg_full, 1.0)
    return np.clip(rgb.astype(np.float64) / bg_f * 255.0, 0, 255).astype(np.uint8)


def paired_summary(base_vals: list[float], arm_vals: list[float]) -> dict:
    r = S.paired(arm_vals, base_vals)
    return {
        "base": round(statistics.fmean(base_vals) * 100.0, 2),
        "arm": round(statistics.fmean(arm_vals) * 100.0, 2),
        "delta": round(r["delta"] * 100.0, 2),
        "ci_lo": round(r["lo"] * 100.0, 2),
        "ci_hi": round(r["hi"] * 100.0, 2),
        "p": round(r["p"], 4),
    }


def run_jpeg_upgrade() -> dict:
    pack = CACHE / "ocr-panel-jpeg"
    old_v = pack / "vision"
    v26 = pack / "vision-26.6"
    v27 = pack / "vision-27.2"
    if old_v.exists() and not v26.exists():
        shutil.copytree(old_v, v26)
    v27.mkdir(parents=True, exist_ok=True)
    imgs = sorted((pack / "images").glob("*-original.jpg"))
    jobs = [(im, v27 / f"{im.stem}.txt") for im in imgs if not (v27 / f"{im.stem}.txt").exists()]
    if jobs:
        print(f"[jpeg-upgrade] Reading {len(jobs)} JPEG originals on {sw_vers_str()}...", flush=True)
        run_ocr_tsv(jobs, OCR_BIN)
    # Compare 27.2 JPEG vs 27.2 PDF (panel)
    scored = [r["page"] for r in P.rows() if r["page"] not in P.AGREEMENT]
    truth = {p: (T.CACHE / "truth" / f"{p}.txt").read_text(encoding="utf-8") for p in scored}
    rec = json.loads((T.CACHE / "jpeg-upgrade.json").read_text(encoding="utf-8"))["pages"]
    jpeg_pages = sorted(im.stem.replace("-original", "") for im in imgs if im.stem.replace("-original", "") in truth)
    old_27 = {p: S.score(truth[p], (CACHE / "ocr-panel-local/vision-27.2" / f"{p}-original.txt").read_text())["nes"] for p in scored}
    new_27 = {p: S.score(truth[p], (v27 / f"{p}-original.txt").read_text())["nes"] for p in jpeg_pages}
    old_26 = {p: S.score(truth[p], (CACHE / "ocr-panel-local/vision-26.6" / f"{p}-original.txt").read_text())["nes"] for p in scored}
    new_26 = {p: S.score(truth[p], (v26 / f"{p}-original.txt").read_text())["nes"] for p in jpeg_pages}
    sharper = [p for p in jpeg_pages if not rec[p]["upscaled_pdf"]]
    upscaled = [p for p in jpeg_pages if rec[p]["upscaled_pdf"]]
    mix_27 = {p: new_27.get(p, old_27[p]) for p in scored}
    return {
        "n": len(jpeg_pages),
        "vision_26_6": {
            "pdf_mean": round(statistics.fmean(old_26[p] for p in jpeg_pages), 4),
            "jpeg_mean": round(statistics.fmean(new_26[p] for p in jpeg_pages), 4),
            "delta": round(statistics.fmean(new_26[p] - old_26[p] for p in jpeg_pages), 4),
        },
        "vision_27_2": {
            "pdf_mean": round(statistics.fmean(old_27[p] for p in jpeg_pages), 4),
            "jpeg_mean": round(statistics.fmean(new_27[p] for p in jpeg_pages), 4),
            "delta": round(statistics.fmean(new_27[p] - old_27[p] for p in jpeg_pages), 4),
            "sharper_n": len(sharper),
            "sharper_pdf": round(statistics.fmean(old_27[p] for p in sharper), 4),
            "sharper_jpeg": round(statistics.fmean(new_27[p] for p in sharper), 4),
            "upscaled_n": len(upscaled),
            "upscaled_pdf": round(statistics.fmean(old_27[p] for p in upscaled), 4),
            "upscaled_jpeg": round(statistics.fmean(new_27[p] for p in upscaled), 4),
            "all96_pdf": round(statistics.fmean(old_27.values()), 4),
            "all96_jpeg": round(statistics.fmean(mix_27.values()), 4),
        },
    }


def run_dewarp_and_shading() -> tuple[dict, dict]:
    scored = [r["page"] for r in P.rows() if r["page"] not in P.AGREEMENT]
    truth = {p: (T.CACHE / "truth" / f"{p}.txt").read_text(encoding="utf-8") for p in scored}
    dewarp_cache = CACHE / "enh-dewarp"
    lines_27 = dewarp_cache / "lines-27.2"
    ocr_enh_lines_27 = CACHE / "enh-ocr-input/lines-27.2"

    raw_imgs = {p: CACHE / "ocr-panel-local/images" / f"{p}-original.jpg" for p in scored}
    # 1. Read raw with segbench-dewarp lines on 27.2.1
    raw_jobs = [(raw_imgs[p], lines_27 / "raw" / f"{p}.json") for p in scored if not (lines_27 / "raw" / f"{p}.json").exists()]
    if raw_jobs:
        print(f"[dewarp] Reading {len(raw_jobs)} raw pages with segbench-dewarp lines...", flush=True)
        run_ocr_tsv(raw_jobs, DEWARP_BIN, mode="lines")

    # 2. Reconstruct quad, uvdoc, docres from saved backward-map lattices in a temp dir & read with Vision
    tmp_root = Path(tempfile.mkdtemp(prefix="vision27_arms_"))
    try:
        for arm in ("quad", "uvdoc", "docres"):
            arm_jobs = []
            for p in scored:
                out_json = lines_27 / arm / f"{p}.json"
                if out_json.exists():
                    continue
                grid_npz = dewarp_cache / "grids" / arm / f"{p}.npz"
                src_full = T.CACHE / "pages" / f"{p}.jpg"
                tmp_jpg = tmp_root / arm / f"{p}.jpg"
                remap_from_grid(src_full, grid_npz, tmp_jpg)
                arm_jobs.append((tmp_jpg, out_json))
            if arm_jobs:
                print(f"[dewarp] Reading {len(arm_jobs)} {arm} pages with segbench-dewarp lines...", flush=True)
                run_ocr_tsv(arm_jobs, DEWARP_BIN, mode="lines")

        # 3. Shading arm for enh-ocr-input
        shading_jobs = []
        for p in scored:
            out_json = ocr_enh_lines_27 / "shading" / f"{p}.json"
            if out_json.exists():
                continue
            with Image.open(raw_imgs[p]) as im:
                rgb = np.asarray(im.convert("RGB"))
            enh = shading_enhance(rgb)
            tmp_jpg = tmp_root / "shading" / f"{p}.jpg"
            tmp_jpg.parent.mkdir(parents=True, exist_ok=True)
            Image.fromarray(enh).save(tmp_jpg, "JPEG", quality=90)
            shading_jobs.append((tmp_jpg, out_json))
        if shading_jobs:
            print(f"[enh-ocr-input] Reading {len(shading_jobs)} shading pages with segbench-dewarp lines...", flush=True)
            run_ocr_tsv(shading_jobs, DEWARP_BIN, mode="lines")
    finally:
        shutil.rmtree(tmp_root, ignore_errors=True)

    # Score raw + dewarp arms + shading
    def bow_f1(sc: dict) -> float:
        denom = sc["words"] + sc["hyp_words"]
        if denom <= 0:
            return 1.0
        matched = sc["words"] - sc["missed"]
        return 2.0 * matched / denom

    raw_scores = {p: S.score(truth[p], lines_text(lines_27 / "raw" / f"{p}.json")) for p in scored}
    dewarp_out = {"n": len(scored), "raw_nes": round(statistics.fmean(raw_scores[p]["nes"] for p in scored) * 100.0, 2), "arms": {}}
    for arm in ("quad", "uvdoc", "docres"):
        arm_scores = {p: S.score(truth[p], lines_text(lines_27 / arm / f"{p}.json")) for p in scored}
        dewarp_out["arms"][arm] = {
            "nes": paired_summary([raw_scores[p]["nes"] for p in scored], [arm_scores[p]["nes"] for p in scored]),
            "bow_f1": paired_summary([bow_f1(raw_scores[p]) for p in scored], [bow_f1(arm_scores[p]) for p in scored]),
        }

    sh_scores = {p: S.score(truth[p], lines_text(ocr_enh_lines_27 / "shading" / f"{p}.json")) for p in scored}
    enh_out = {
        "n": len(scored),
        "raw_nes": dewarp_out["raw_nes"],
        "arms": {
            "shading": {
                "nes": paired_summary([raw_scores[p]["nes"] for p in scored], [sh_scores[p]["nes"] for p in scored]),
                "bow_f1": paired_summary([bow_f1(raw_scores[p]) for p in scored], [bow_f1(sh_scores[p]) for p in scored]),
            }
        },
        "pruned_cluster_arms": ["gcdrnet", "sbb", "docres-appearance", "docres-deshadow", "resshift-s1", "resshift-s2", "nafdpm-s1", "nafdpm-s2"],
    }
    return dewarp_out, enh_out


def run_dating_vision() -> dict:
    base = CACHE / "date-tagging/traceable/vision"
    img_dir = base / "img"
    txt_26 = base / "txt"
    txt_27 = base / "txt-27.2"
    txt_27.mkdir(parents=True, exist_ok=True)
    imgs = sorted(img_dir.glob("*.jpg"))
    jobs = [(im, txt_27 / f"{im.stem}.txt") for im in imgs if not (txt_27 / f"{im.stem}.txt").exists()]
    if jobs:
        print(f"[dating] Reading {len(jobs)} traceable-vision pages on {sw_vers_str()}...", flush=True)
        run_ocr_tsv(jobs, OCR_BIN)

    identical = 0
    empty_26 = 0
    empty_27 = 0
    words_26 = []
    words_27 = []
    year_hits_26 = 0
    year_hits_27 = 0
    import re
    year_re = re.compile(r"\b(1[789]\d{2}|20[012]\d)\b")
    for im in imgs:
        stem = im.stem
        t26 = (txt_26 / f"{stem}.txt").read_text(encoding="utf-8", errors="ignore") if (txt_26 / f"{stem}.txt").exists() else ""
        t27 = (txt_27 / f"{stem}.txt").read_text(encoding="utf-8", errors="ignore") if (txt_27 / f"{stem}.txt").exists() else ""
        if t26 == t27:
            identical += 1
        if not t26.strip():
            empty_26 += 1
        if not t27.strip():
            empty_27 += 1
        words_26.append(len(t26.split()))
        words_27.append(len(t27.split()))
        if year_re.search(t26):
            year_hits_26 += 1
        if year_re.search(t27):
            year_hits_27 += 1

    return {
        "n_pages": len(imgs),
        "identical_texts": identical,
        "changed_texts": len(imgs) - identical,
        "empty_26_6": empty_26,
        "empty_27_2": empty_27,
        "mean_words_26_6": round(statistics.fmean(words_26), 1),
        "mean_words_27_2": round(statistics.fmean(words_27), 1),
        "pages_with_4digit_year_26_6": year_hits_26,
        "pages_with_4digit_year_27_2": year_hits_27,
    }


def write_report(res: dict) -> None:
    os_str = res["os"]
    jq = res["truth_jpeg_upgrade"]
    dw = res["enh_dewarp"]
    eh = res["enh_ocr_input"]
    dt = res["dating_vision"]

    lines = [
        "# Apple Vision re-reads on macOS 27.2.1 — dewarp, enhancement, JPEG upgrade, and dating (`W46.vision-27-rereads`)",
        "",
        f"Re-read on **{os_str}** with the same Vision binaries and defaults (`segbench-ocr` and `segbench-dewarp lines`, `.accurate`, language correction on, `en-US`). Every dated macOS 26.6 cache (`*-26.6`, `date-tagging/traceable/vision/txt/`) is kept untouched beside the new `*-27.2` sibling folders so no cached paid or cluster model replies are invalidated.",
        "",
        "## 1. `truth-jpeg-upgrade` (15 JPEG originals vs. PDF images, both on macOS 27.2)",
        "",
        "| OS pairing | n | PDF image NES | JPEG original NES | Δ (JPEG − PDF) | sharper (n) | upscaled (n) | 96-page mean: PDF → JPEG |",
        "|---|---:|---:|---:|---:|---|---|---|",
        f"| macOS 26.6 (dated) | {jq['n']} | {jq['vision_26_6']['pdf_mean']:.3f} | {jq['vision_26_6']['jpeg_mean']:.3f} | {jq['vision_26_6']['delta']:+.3f} | — | — | — |",
        f"| **macOS 27.2 (re-read)** | {jq['n']} | **{jq['vision_27_2']['pdf_mean']:.3f}** | **{jq['vision_27_2']['jpeg_mean']:.3f}** | **{jq['vision_27_2']['delta']:+.3f}** | {jq['vision_27_2']['sharper_pdf']:.3f} → {jq['vision_27_2']['sharper_jpeg']:.3f} ({jq['vision_27_2']['sharper_n']}) | {jq['vision_27_2']['upscaled_pdf']:.3f} → {jq['vision_27_2']['upscaled_jpeg']:.3f} ({jq['vision_27_2']['upscaled_n']}) | {jq['vision_27_2']['all96_pdf']:.3f} → {jq['vision_27_2']['all96_jpeg']:.3f} |",
        "",
        "## 2. `enh-dewarp` (96 scored pages, reconstructed from saved 45×31 backward-map lattices)",
        "",
        f"Raw baseline on {os_str} (`segbench-dewarp lines`): **{dw['raw_nes']:.2f} NES**.",
        "",
        "| arm | raw → arm NES (27.2) | ΔNES (95% paired CI) | raw → arm bowF1 (27.2) | ΔbowF1 (95% paired CI) |",
        "|---|---|---|---|---|",
    ]
    for arm in ("quad", "uvdoc", "docres"):
        n_m = dw["arms"][arm]["nes"]
        b_m = dw["arms"][arm]["bow_f1"]
        lines.append(
            f"| `{arm}` | {n_m['base']:.2f} → {n_m['arm']:.2f} | {n_m['delta']:+.2f} ({n_m['ci_lo']:+.2f} to {n_m['ci_hi']:+.2f}) "
            f"| {b_m['base']:.2f} → {b_m['arm']:.2f} | {b_m['delta']:+.2f} ({b_m['ci_lo']:+.2f} to {b_m['ci_hi']:+.2f}) |"
        )

    sh_n = eh["arms"]["shading"]["nes"]
    sh_b = eh["arms"]["shading"]["bow_f1"]
    lines += [
        "",
        "## 3. `enh-ocr-input` (96 scored pages, locally reproducible classical arm)",
        "",
        "| arm | raw → arm NES (27.2) | ΔNES (95% paired CI) | raw → arm bowF1 (27.2) | ΔbowF1 (95% paired CI) |",
        "|---|---|---|---|---|",
        f"| `shading` | {sh_n['base']:.2f} → {sh_n['arm']:.2f} | {sh_n['delta']:+.2f} ({sh_n['ci_lo']:+.2f} to {sh_n['ci_hi']:+.2f}) "
        f"| {sh_b['base']:.2f} → {sh_b['arm']:.2f} | {sh_b['delta']:+.2f} ({sh_b['ci_lo']:+.2f} to {sh_b['ci_hi']:+.2f}) |",
        "",
        "Note: The learned enhancement arms (`gcdrnet`, `sbb`, `docres-appearance`, `docres-deshadow`, and the two-seed `resshift`/`nafdpm` probe) had their Sherlock/local rendered image caches (`sherlock-results/enh-ocr-input-20261022/images/`) previously pruned from local disk; their macOS 26.6 paired deltas in `enh-ocr-input.md` stand and remain labelled 26.6.",
        "",
        "## 4. Dating Vision text (`date-tagging/traceable/vision`, 464 cached document pages)",
        "",
        f"Re-read all **{dt['n_pages']}** rendered pages into sibling `txt-27.2/` (leaving `txt/` untouched so cached Sherlock/gateway LLM replies remain valid):",
        f"- Identical texts: **{dt['identical_texts']}/{dt['n_pages']}** ({dt['changed_texts']} changed)",
        f"- Empty readings: **{dt['empty_26_6']} → {dt['empty_27_2']}**",
        f"- Mean words/page: **{dt['mean_words_26_6']} → {dt['mean_words_27_2']}**",
        f"- Pages containing a 4-digit year token (`1700–2029`): **{dt['pages_with_4digit_year_26_6']} → {dt['pages_with_4digit_year_27_2']}** ({dt['pages_with_4digit_year_27_2'] - dt['pages_with_4digit_year_26_6']:+d})",
        "- Note: Downstream dating pipeline (`date-route-pipeline`) already ran natively on macOS 27.2 (2026-11-12).",
        "",
        "## Measurement card",
        "",
        "- **Truth.** Frozen owner 96-page truth (`ocr-truth/truth/*.txt`); no model drafted anything here.",
        "- **Selection.** All 15 JPEG-upgraded pages, all 96 scored owner pages for dewarp/shading, and all 464 rendered pages in `date-tagging/traceable/vision/img/`.",
        "- **Comparison.** Same binaries, settings, truth, and paired bootstrap (10,000 draws, seed 0) as `vision-27-reread.md`; every delta pairs 27.2 against 27.2 on the same OS build.",
        "- **Scope.** Mac-local, `$0`, no network calls, no paid API calls, and no mutation of 26.6 caches keyed to cached LLM replies.",
        "",
    ]
    (RESULTS / "vision-27-rereads.json").write_text(json.dumps(res, indent=2) + "\n", encoding="utf-8")
    (RESULTS / "vision-27-rereads.md").write_text("\n".join(lines), encoding="utf-8")
    print(f"Wrote {RESULTS / 'vision-27-rereads.md'}", flush=True)


def main() -> None:
    t0 = time.time()
    res = {
        "os": sw_vers_str(),
        "truth_jpeg_upgrade": run_jpeg_upgrade(),
    }
    dewarp_out, enh_out = run_dewarp_and_shading()
    res["enh_dewarp"] = dewarp_out
    res["enh_ocr_input"] = enh_out
    res["dating_vision"] = run_dating_vision()
    res["elapsed_s"] = round(time.time() - t0, 1)
    write_report(res)
    print(json.dumps(res, indent=2), flush=True)


if __name__ == "__main__":
    main()
