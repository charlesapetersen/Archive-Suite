"""W52.colab-jan15-p2-surplus (2C-1 / 2B-1 remainder): stage and score Unlimited-OCR-2 and Surya OCR 2.5 on Colab L4.

Usage (from repository root):
  python3 ArchiveProcessor/scripts/segbench/colab/p2_surplus_2c1.py stage --out <PACK_DIR>
  python3 ArchiveProcessor/scripts/segbench/colab/p2_surplus_2c1.py score --results <RESULTS_DIR> --out <PREFIX>
"""
from __future__ import annotations

import argparse
from collections import Counter
import csv
from hashlib import sha256
import json
from pathlib import Path
import random
import re
import shutil
import sys
import time

HERE = Path(__file__).resolve().parent
SEGBENCH = HERE.parent
REPO_ROOT = SEGBENCH.parents[2]
RESULTS_CORPUS = REPO_ROOT / "ArchiveProcessor/segbench-results/bench-corpus"
PILOT_PATH = HERE / "model-sweep-pilot/pilot-public.json"
FROZEN_CORPUS = Path.home() / "Models/archive-suite/bench-corpus/bench-corpus-frozen"
PILOT_IMAGES = Path.home() / "Library/Caches/ArchiveSuiteRehearsal/W46.eval-new-models/ocria-1/images"
SCORERS_PAGES_CSV = REPO_ROOT / "ArchiveProcessor/segbench-results/ocr-scorers-pages.csv"
PADDLE18_RECEIPT = RESULTS_CORPUS / "paddleocr-vl18-screen-20261216.json"

STRATA = ("L1", "L3", "L4", "L8", "L9", "N6")
SCREEN_SEED = "W46.eval-new-models:2026-12-16:"
PACK_TYPE = "p2-surplus-2c1"
ITEM_TAG = "W52.colab-jan15-p2-surplus"

CANDIDATES = [
    {
        "slug": "surya-ocr-2.5",
        "name": "Surya OCR 2.5",
        "repo": "datalab-to/surya-ocr-2.5",
        "revision": "00c843e9cae45611dca0a6dc2c9bbbf2dadaaed3",
        "license": "modified OpenRAIL-M",
        "weights_gb": 1.38,
        "runtime": "vllm-surya25",
        "incumbent": "lightonocr3-0.8b",
        "max_new_tokens": 8192,
    },
    {
        "slug": "unlimited-ocr-2",
        "name": "Unlimited-OCR-2",
        "repo": "baidu/Unlimited-OCR-2",
        "revision": "cb16b920ec2249c4b280f3aa67942e00b5099122",
        "license": "MIT",
        "weights_gb": 6.69,
        "runtime": "transformers-uocr2",
        "incumbent": "lightonocr3-4b",
        "max_new_tokens": 8192,
    },
]


_UOCR2_BLOCK_RE = re.compile(r"<BLOCK>[^<]*<FORK>")


def strip_uocr2_markup(text: str) -> str:
    """Strip Unlimited-OCR-2 layout tags (<PAGE>, <BLOCK>type[bbox]<FORK>) before OCR scoring."""
    cleaned = (text or "").replace("<PAGE>", "")
    cleaned = _UOCR2_BLOCK_RE.sub("\n", cleaned)
    cleaned = re.sub(r"\n{3,}", "\n\n", cleaned)
    return cleaned.strip()


def file_sha256(path: Path) -> str:
    h = sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def read_jsonl(path: Path) -> list[dict]:
    return [json.loads(line) for line in path.read_text(encoding="utf-8").splitlines() if line.strip()]


def select_pages(
    split: str,
    manifest_path: Path = RESULTS_CORPUS / "manifest.jsonl",
    frozen_root: Path = FROZEN_CORPUS,
    pilot_path: Path = PILOT_PATH,
) -> list[dict]:
    """Select the exact frozen 6-page pilot or 30-page paired development screen (matching ocr_paddle_v18_screen.py)."""
    manifest = read_jsonl(manifest_path)
    index = {r["key"]: r for r in read_jsonl(frozen_root / "index.jsonl")}
    by_id: dict[str, dict] = {}
    for row in manifest:
        key = row["source"] + ":" + row["page_id"]
        files = index[key]
        item = dict(row)
        item.update(image=files["image"], truth=files["truth"], id=Path(files["image"]).stem)
        by_id[item["id"]] = item
    pilot = json.loads(pilot_path.read_text(encoding="utf-8"))
    if len(manifest) != 895 or len(by_id) != 895 or len(pilot) != 6:
        raise ValueError(f"Unexpected frozen corpus ({len(manifest)}) or pilot ({len(pilot)}) size")
    if split == "pilot":
        return [dict(by_id[row["id"]], pilot_sha256=row["sha256"], split="pilot") for row in pilot]
    if split != "screen":
        raise ValueError(f"Unknown split: {split}")
    held_out = {row["id"] for row in pilot}
    result: list[dict] = []
    for stratum in STRATA:
        eligible = [
            r for r in by_id.values()
            if r["stratum"] == stratum and r["id"] not in held_out and not r["over_cap"]
        ]
        eligible.sort(key=lambda r: sha256((SCREEN_SEED + r["image_sha256"]).encode()).hexdigest())
        unique: dict[str, dict] = {}
        for row in eligible:
            unique.setdefault(row["collection"], row)
        first = list(unique.values())[:5]
        keys = {r["image_sha256"] for r in first}
        first += [r for r in eligible if r["image_sha256"] not in keys][: 5 - len(first)]
        if len(first) != 5:
            raise ValueError(f"Too few eligible pages in {stratum}: {len(first)}")
        for r in first:
            result.append(dict(r, split="screen"))
    if len({r["image_sha256"] for r in result}) != 30:
        raise ValueError("Development screen contains duplicate images")
    return result


def stage_pack(
    out_dir: Path,
    candidates: list[dict] | None = None,
    manifest_path: Path = RESULTS_CORPUS / "manifest.jsonl",
    frozen_root: Path = FROZEN_CORPUS,
    pilot_path: Path = PILOT_PATH,
    pilot_images_root: Path = PILOT_IMAGES,
) -> dict:
    """Stage the 6+30 image-only Colab L4 pack (zero reference text inside the pack)."""
    cands = candidates or CANDIDATES
    if out_dir.exists():
        raise FileExistsError(f"Pack directory already exists: {out_dir}")
    tmp = out_dir.with_name(out_dir.name + ".tmp")
    if tmp.exists():
        raise FileExistsError(f"Temp directory already exists: {tmp}")

    pilot_rows = select_pages("pilot", manifest_path, frozen_root, pilot_path)
    screen_rows = select_pages("screen", manifest_path, frozen_root, pilot_path)
    all_rows = pilot_rows + screen_rows

    tmp.mkdir(parents=True, exist_ok=False)
    (tmp / "images").mkdir()
    staged_rows: list[dict] = []
    for row in all_rows:
        orig_path = frozen_root / row["image"]
        orig_sha = file_sha256(orig_path)
        if orig_sha != row["image_sha256"]:
            raise ValueError(f"Frozen image checksum mismatch for {row['id']}")
        # Verify truth exists locally and matches manifest, but NEVER copy truth into pack!
        truth_path = frozen_root / row["truth"]
        if file_sha256(truth_path) != row["truth_sha256"]:
            raise ValueError(f"Frozen truth checksum mismatch for {row['id']}")

        src_img = orig_path
        if row["split"] == "pilot":
            pimg = pilot_images_root / f"{row['id']}.jpg"
            if pimg.is_file() and file_sha256(pimg) == row["pilot_sha256"]:
                src_img = pimg

        rel_img = f"images/{row['split']}_{row['id']}{src_img.suffix.lower() or '.jpg'}"
        shutil.copy2(src_img, tmp / rel_img)
        staged_rows.append({
            "id": row["id"],
            "split": row["split"],
            "stratum": row["stratum"],
            "collection": row["collection"],
            "source": row["source"],
            "page_id": row["page_id"],
            "image_rel": rel_img,
            "image_sha256": row["image_sha256"],
            "staged_sha256": file_sha256(tmp / rel_img),
        })

    (tmp / "pages.jsonl").write_text(
        "\n".join(json.dumps(r, ensure_ascii=False) for r in staged_rows) + "\n",
        encoding="utf-8",
    )
    shutil.copy2(HERE / "p2_surplus_2c1_remote.py", tmp / "p2_surplus_2c1_remote.py")
    meta = {
        "pack_type": PACK_TYPE,
        "tag": ITEM_TAG,
        "created": time.strftime("%Y-%m-%dT%H:%M:%S"),
        "pilot_count": len(pilot_rows),
        "screen_count": len(screen_rows),
        "candidates": cands,
    }
    (tmp / "pack-type.json").write_text(json.dumps(meta, indent=2) + "\n", encoding="utf-8")

    files_sha = {}
    for p in sorted(tmp.rglob("*")):
        if p.is_file():
            files_sha[str(p.relative_to(tmp))] = file_sha256(p)
    freeze = {
        "pack_name": out_dir.name,
        "pack_type": PACK_TYPE,
        "tag": ITEM_TAG,
        "pilot_count": len(pilot_rows),
        "screen_count": len(screen_rows),
        "candidates": [c["slug"] for c in cands],
        "files": files_sha,
    }
    (tmp / "freeze.json").write_text(json.dumps(freeze, indent=2) + "\n", encoding="utf-8")
    tmp.rename(out_dir)
    return freeze


def paired_bootstrap_ci(
    a_scores: list[float],
    b_scores: list[float],
    draws: int = 10000,
    seed: int = 20261217,
) -> tuple[float, float, float]:
    """Return (mean_diff, lo_95, hi_95) for a_scores - b_scores in percentage points."""
    if len(a_scores) != len(b_scores) or not a_scores:
        raise ValueError("Paired lists must be non-empty and equal length")
    diffs = [a - b for a, b in zip(a_scores, b_scores)]
    n = len(diffs)
    mean_d = sum(diffs) / n
    rng = random.Random(seed)
    boots = sorted(sum(diffs[rng.randrange(n)] for _ in range(n)) / n for _ in range(draws))
    lo = boots[int(0.025 * draws)]
    hi = boots[int(0.975 * draws)]
    return mean_d, lo, hi


def load_incumbent_scores(
    screen_rows: list[dict],
    csv_path: Path = SCORERS_PAGES_CSV,
    paddle18_path: Path = PADDLE18_RECEIPT,
) -> dict[str, dict[str, float]]:
    """Load exact per-page NES (0..100) for incumbent routes on the 30 screen pages."""
    wanted_pages = {f"{r['source']}__{r['page_id']}": r["id"] for r in screen_rows}
    routes = ("lightonocr3-4b", "lightonocr3-0.8b", "churro-3b", "paddleocr-vl1.6")
    out: dict[str, dict[str, float]] = {rt: {} for rt in routes}
    if csv_path.is_file():
        with csv_path.open(encoding="utf-8") as f:
            for row in csv.DictReader(f):
                if row.get("set") != "public895":
                    continue
                rt = row.get("route")
                if rt not in out:
                    continue
                pid = wanted_pages.get(row.get("page", ""))
                if pid:
                    out[rt][pid] = float(row["nes"]) * 100.0
    if paddle18_path.is_file():
        p18 = json.loads(paddle18_path.read_text(encoding="utf-8"))
        recs = p18.get("screen", {}).get("pages") or p18.get("pages") or []
        p18_map: dict[str, float] = {}
        for rec in recs:
            if rec.get("id") in {r["id"] for r in screen_rows} and "nes" in rec:
                val = float(rec["nes"])
                p18_map[rec["id"]] = val * 100.0 if val <= 1.0 else val
        if len(p18_map) == len(screen_rows):
            out["paddleocr-vl1.8-mlx8"] = p18_map
    return out


def score_results(
    results_dir: Path,
    out_prefix: Path,
    manifest_path: Path = RESULTS_CORPUS / "manifest.jsonl",
    frozen_root: Path = FROZEN_CORPUS,
    pilot_path: Path = PILOT_PATH,
) -> dict:
    """Score Colab 2C-1 results offline against frozen local truth and emit JSON + Markdown report."""
    if str(SEGBENCH) not in sys.path:
        sys.path.insert(0, str(SEGBENCH))
    from ocr_panel_score import score as panel_score  # noqa: PLC0415

    pilot_rows = select_pages("pilot", manifest_path, frozen_root, pilot_path)
    screen_rows = select_pages("screen", manifest_path, frozen_root, pilot_path)
    truth_by_id: dict[str, str] = {}
    meta_by_id: dict[str, dict] = {}
    for row in pilot_rows + screen_rows:
        tpath = frozen_root / row["truth"]
        if file_sha256(tpath) != row["truth_sha256"]:
            raise ValueError(f"Truth checksum mismatch for {row['id']}")
        truth_by_id[row["id"]] = tpath.read_text(encoding="utf-8")
        meta_by_id[row["id"]] = row

    incumbents = load_incumbent_scores(screen_rows)
    report: dict = {
        "tag": ITEM_TAG,
        "scored_at": time.strftime("%Y-%m-%dT%H:%M:%S"),
        "results_dir": str(results_dir),
        "candidates": {},
    }

    for cand in CANDIDATES:
        slug = cand["slug"]
        cdir = results_dir / slug
        status_path = cdir / "status.json"
        status_obj = json.loads(status_path.read_text(encoding="utf-8")) if status_path.is_file() else {}
        cand_rep: dict = {
            "candidate": cand,
            "remote_status": status_obj,
            "markup_stripped": slug == "unlimited-ocr-2",
            "splits": {},
        }
        for split_name, split_rows in (("pilot", pilot_rows), ("screen", screen_rows)):
            jpath = cdir / f"{split_name}.jsonl"
            if not jpath.is_file():
                cand_rep["splits"][split_name] = {"present": False, "attempted": 0}
                continue
            by_id = {r["id"]: r for r in read_jsonl(jpath)}
            scored_pages = []
            for row in split_rows:
                rec = by_id.get(row["id"])
                if not rec:
                    continue
                if rec.get("image_sha256") != row["image_sha256"]:
                    raise ValueError(f"{slug} {split_name} image_sha256 mismatch on {row['id']}")
                raw_text = rec.get("text", "")
                scored_text = strip_uocr2_markup(raw_text) if slug == "unlimited-ocr-2" else raw_text
                ok = rec.get("status") == "ok" and bool((scored_text or "").strip())
                sc = panel_score(truth_by_id[row["id"]], scored_text if ok else "", row["stratum"])
                nes_pct = (sc["nes"] * 100.0) if ok else 0.0
                scored_pages.append({
                    "id": row["id"],
                    "stratum": row["stratum"],
                    "collection": row["collection"],
                    "status": rec.get("status"),
                    "ok": ok,
                    "nes": round(nes_pct, 4),
                    "seconds": round(float(rec.get("seconds", 0.0)), 3),
                    "gen_tokens": rec.get("gen_tokens"),
                    "peak_gib": rec.get("peak_gib"),
                })
            n = len(split_rows)
            ok_pages = [p for p in scored_pages if p["ok"]]
            strict_nes = sum(p["nes"] for p in scored_pages) / n if n else 0.0
            ans_nes = sum(p["nes"] for p in ok_pages) / len(ok_pages) if ok_pages else 0.0
            secs = sorted(p["seconds"] for p in scored_pages if p["seconds"] > 0)
            med_s = secs[len(secs) // 2] if secs else 0.0
            by_stratum = {}
            for st in STRATA:
                st_p = [p for p in scored_pages if p["stratum"] == st]
                if st_p:
                    by_stratum[st] = {
                        "ok": sum(1 for p in st_p if p["ok"]),
                        "total": len(st_p),
                        "strict_nes": round(sum(p["nes"] for p in st_p) / len(st_p), 2),
                    }
            split_summary: dict = {
                "present": True,
                "attempted": len(scored_pages),
                "expected": n,
                "ok": len(ok_pages),
                "status_counts": dict(Counter(p["status"] for p in scored_pages)),
                "strict_nes": round(strict_nes, 2),
                "answered_nes": round(ans_nes, 2),
                "median_s": round(med_s, 2),
                "by_stratum": by_stratum,
                "pages": scored_pages,
            }
            if split_name == "screen" and len(scored_pages) == len(screen_rows):
                cand_map = {p["id"]: p["nes"] for p in scored_pages}
                paired = {}
                for inc_name, inc_map in incumbents.items():
                    if len(inc_map) == len(screen_rows):
                        a_vals = [cand_map[r["id"]] for r in screen_rows]
                        b_vals = [inc_map[r["id"]] for r in screen_rows]
                        diff, lo, hi = paired_bootstrap_ci(a_vals, b_vals)
                        paired[inc_name] = {
                            "incumbent_nes": round(sum(b_vals) / len(b_vals), 2),
                            "diff_pp": round(diff, 2),
                            "ci95": [round(lo, 2), round(hi, 2)],
                        }
                split_summary["paired_vs_incumbents"] = paired
                inc_key = cand["incumbent"]
                inc_diff = paired.get(inc_key, {}).get("diff_pp")
                cap_rate = 1.0 - (len(ok_pages) / len(screen_rows))
                promote = (inc_diff is not None and inc_diff >= -1.0 and cap_rate <= 0.15)
                split_summary["promotion_gate"] = {
                    "incumbent": inc_key,
                    "diff_pp": inc_diff,
                    "cap_or_fail_rate": round(cap_rate, 4),
                    "verdict": "PROMOTE" if promote else "STOP_AT_DEV_SCREEN",
                }
            cand_rep["splits"][split_name] = split_summary
        report["candidates"][slug] = cand_rep

    out_prefix.parent.mkdir(parents=True, exist_ok=True)
    json_path = out_prefix.with_suffix(".json")
    json_path.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    return report


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="cmd", required=True)
    p_stage = sub.add_parser("stage")
    p_stage.add_argument("--out", type=Path, required=True)
    p_stage.add_argument("--only", default="", help="Comma-separated candidate slugs to include")
    p_score = sub.add_parser("score")
    p_score.add_argument("--results", type=Path, required=True)
    p_score.add_argument("--out", type=Path, required=True)
    args = parser.parse_args()
    if args.cmd == "stage":
        cands = None
        if args.only.strip():
            wanted = {s.strip() for s in args.only.split(",") if s.strip()}
            cands = [c for c in CANDIDATES if c["slug"] in wanted]
            if not cands:
                raise SystemExit(f"No matching candidates for --only={args.only!r}")
        freeze = stage_pack(args.out, candidates=cands)
        print(json.dumps({k: freeze[k] for k in ("pack_name", "pilot_count", "screen_count", "candidates")}, indent=2))
        return 0
    rep = score_results(args.results, args.out)
    for key, crep in rep["candidates"].items():
        sc = crep["splits"].get("screen", {})
        print(f"{key}: pilot={crep['splits'].get('pilot', {}).get('strict_nes')} screen={sc.get('strict_nes')} gate={sc.get('promotion_gate')}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
