#!/usr/bin/env python3
"""W49.note-link-bottlenecks: Decompose missed printed note links across deterministic rules vs. perceptual failure
on the 5 development works from W49.proc-note-links-whole-books (all holdouts remain sealed).

    python3 note_link_bottlenecks.py dump    # dump lines + raw fast-pass candidates for sampled + backmatter pages
    python3 note_link_bottlenecks.py analyze # stage-by-stage ablation -> segbench-results/note-link-bottlenecks.{md,json}
"""
from __future__ import annotations

import argparse
import collections
import glob
import json
import re
import statistics
import subprocess
from pathlib import Path

HERE = Path(__file__).resolve().parent
RESULTS = HERE.parents[1] / "segbench-results"
WB_CACHE = Path.home() / "Library/Caches/ArchiveSuiteRehearsal/W49.proc-note-links-whole-books"
CACHE = Path.home() / "Library/Caches/ArchiveSuiteRehearsal/W49.note-link-bottlenecks"
ZOTERO = Path.home() / "Zotero/storage"
HEAVY_LOCK = Path("/Users/cp1/Claude/Agent Manager/bin/heavy-lock")


def pdf_for(key: str) -> Path:
    return Path(sorted(glob.glob(str(ZOTERO / key / "*.pdf")))[0])


def build_diag_bin() -> Path:
    CACHE.mkdir(parents=True, exist_ok=True)
    bp = CACHE / "note_link_diag"
    subprocess.run([
        "swiftc", "-O", "-parse-as-library", "-o", str(bp), str(HERE / "note_link_bottlenecks_driver.swift"),
        "-framework", "CoreGraphics", "-framework", "Foundation", "-framework", "Vision",
    ], check=True)
    return bp


def cmd_dump(a):
    bp = build_diag_bin()
    freeze = json.loads((WB_CACHE / "truth-freeze.json").read_text())
    diag_dir = CACHE / "diag"
    diag_dir.mkdir(parents=True, exist_ok=True)
    for fm in freeze["manifest"]:
        k = fm["key"]
        n = fm["total_pages"]
        # Dump all sampled pages + last 30 pages (to inspect backmatter endnotes openers/anchors)
        pages = sorted(set(fm["sampled_pages"]) | set(range(max(0, n - 30), n)))
        out_json = diag_dir / f"{k}.json"
        print(f"Dumping {k}: {len(pages)} pages...", flush=True)
        subprocess.run([
            str(HEAVY_LOCK), "run", "--label", f"notelink-diag-{k}", "--",
            str(bp), str(pdf_for(k)), str(out_json), *[str(p) for p in pages],
        ], check=True)


def anchor_match(text: str, allow_bare: bool = False) -> str | None:
    s = text.strip()
    m = re.match(r"^([1-9][0-9]{0,2})[.)]\s+\S|^([*†‡§])\s+\S", s)
    if m:
        return m.group(1) or m.group(2)
    if allow_bare:
        m2 = re.match(r"^([1-9][0-9]{0,2})\s+[A-Za-z\"'(]", s)
        if m2:
            return m2.group(1)
    return None


def footnote_start(page: dict, *, min_ruled: int = 2, y_floor: float = 0.55, allow_bare: bool = False) -> int | None:
    lines = page["lines"]
    mid_hs = sorted(l["box"]["h"] for l in lines if 0.1 < (l["box"]["y"] + l["box"]["h"] / 2) < 0.55 and len(l["text"]) > 14)
    if not mid_hs:
        return None
    h = mid_hs[len(mid_hs) // 2]
    # Check ruled
    ruled = []
    for y in page["rules"]:
        idx = next((i for i, l in enumerate(lines) if (l["box"]["y"] + l["box"]["h"] / 2) > y), None)
        if idx is None or idx == 0:
            continue
        if abs(lines[idx]["box"]["y"] - y) >= h * 1.6:
            continue
        labs = [anchor_match(l["text"], allow_bare=allow_bare) for l in lines[idx:] if l["box"]["y"] < 0.96]
        labs = [x for x in labs if x]
        if len(labs) >= min_ruled and len(set(labs)) == len(labs):
            ruled.append(idx)
    if ruled:
        return ruled[0] if len(set(ruled)) == 1 else None
    for i in range(1, len(lines)):
        l = lines[i]
        gap = l["box"]["y"] - (lines[i - 1]["box"]["y"] + lines[i - 1]["box"]["h"])
        if l["box"]["y"] >= y_floor and l["box"]["y"] < 0.95 and anchor_match(l["text"], allow_bare=allow_bare):
            if gap >= h * 0.45 and l["box"]["h"] <= h * 0.92:
                return i
            if allow_bare and gap >= h * 0.30:
                return i
    return None


def cmd_analyze(a):
    freeze = json.loads((WB_CACHE / "truth-freeze.json").read_text())
    truth_dir = WB_CACHE / "truth"
    lout_dir = WB_CACHE / "linker_out"
    diag_dir = CACHE / "diag"

    perceptual = collections.Counter()
    stage_losses = collections.Counter()
    work_summary = []

    # Counters for oracle-marker & relaxation ablations across the 144 GT markers
    total_gt = 0
    total_fn_gt = 0
    total_en_gt = 0
    shipped_links = 0

    # Incremental recovery counts (on the 144 GT markers)
    rec = collections.Counter()

    for fm in freeze["manifest"]:
        k = fm["key"]
        layout = fm["layout"]
        lk = json.loads((lout_dir / f"{k}.json").read_text())
        diag_pages = {p["index"]: p for p in json.loads((diag_dir / f"{k}.json").read_text())}
        links_by_src = collections.defaultdict(list)
        for l in lk["links"]:
            links_by_src[l["source"]].append(l)

        # Check backmatter endnote anchors in last 30 pages
        bm_anchors_strict = set()
        bm_anchors_bare = set()
        bm_openers = []
        for idx, dp in sorted(diag_pages.items()):
            if idx < fm["total_pages"] // 2:
                continue
            for l in dp["lines"]:
                tk = " ".join(re.findall(r"[a-z0-9]+", l["text"].lower()))
                if tk in ("notes", "endnotes") and 0.08 <= l["box"]["y"] <= 0.55:
                    bm_openers.append((idx, l["text"]))
                a_s = anchor_match(l["text"], allow_bare=False)
                a_b = anchor_match(l["text"], allow_bare=True)
                if a_s:
                    bm_anchors_strict.add(a_s)
                if a_b:
                    bm_anchors_bare.add(a_b)

        w_gt = 0
        w_shipped = 0
        w_det = 0
        for idx in fm["sampled_pages"]:
            trec = json.loads((truth_dir / k / f"p{idx:04d}.json").read_text())["truth"]
            gt_ms = trec.get("markers") or []
            if not gt_ms:
                continue
            dp = diag_pages[idx]
            page_links = links_by_src.get(idx, [])
            same_got = sum(1 for l in page_links if l["target"] == idx)
            cross_got = sum(1 for l in page_links if l["target"] != idx)
            same_gt = sum(1 for m in gt_ms if m.get("has_same_page_note"))
            cross_gt = len(gt_ms) - same_gt
            c_ship = min(same_gt, same_got) + min(cross_gt, cross_got)
            shipped_links += c_ship
            w_shipped += c_ship

            # Match each GT marker against raw fast-pass candidates by label
            cands_by_label = collections.defaultdict(list)
            for c in dp["candidates"]:
                cands_by_label[c["label"]].append(c)

            # Footnote start checks under strict vs relaxed rules
            fs_strict = footnote_start(dp, min_ruled=2, y_floor=0.55, allow_bare=False)
            fs_relaxed = footnote_start(dp, min_ruled=1, y_floor=0.30, allow_bare=True)
            fn_anchors_strict = set()
            if fs_strict is not None:
                fn_anchors_strict = {anchor_match(l["text"], allow_bare=False) for l in dp["lines"][fs_strict:] if l["box"]["y"] < 0.96} - {None}
            fn_anchors_relaxed = set()
            if fs_relaxed is not None:
                fn_anchors_relaxed = {anchor_match(l["text"], allow_bare=True) for l in dp["lines"][fs_relaxed:] if l["box"]["y"] < 0.96} - {None}

            for m in gt_ms:
                total_gt += 1
                w_gt += 1
                lab = str(m.get("label", "")).strip()
                is_fn = bool(m.get("has_same_page_note") or m.get("kind") == "footnote")
                if is_fn:
                    total_fn_gt += 1
                else:
                    total_en_gt += 1

                # Perceptual stage diagnosis
                cs = cands_by_label.get(lab, [])
                accepted = any(c["accepted"] for c in cs)
                if accepted:
                    perceptual["detected_by_shipped"] += 1
                    w_det += 1
                elif cs:
                    # Pick most informative drop reason
                    reasons = [c["drop_reason"] for c in cs]
                    for r in ("prefix_short", "prefix_digit", "height", "baseline", "gap", "no_row", "margin", "leading", "no_letter"):
                        if r in reasons:
                            perceptual[f"dropped_{r}"] += 1
                            break
                else:
                    perceptual["missed_by_vision_fast"] += 1

                # Downstream stage diagnosis (assuming marker is known = oracle markers)
                if not dp["is_single_column"]:
                    stage_losses["blocked_by_isSingleColumn"] += 1
                    rec["fix_2up_or_2col"] += 1
                if is_fn:
                    if lab in fn_anchors_strict:
                        rec["oracle_markers_fn_strict"] += 1
                    elif lab in fn_anchors_relaxed:
                        rec["fix_fn_start_and_bare_anchor"] += 1
                        stage_losses["fn_start_or_bare_anchor"] += 1
                    else:
                        stage_losses["fn_anchor_unrecovered_in_accurate_lines"] += 1
                else:
                    if not bm_openers:
                        stage_losses["en_no_isolated_notes_opener"] += 1
                        rec["fix_en_opener_and_no_chapter_lock"] += 1
                    else:
                        stage_losses["en_chapter_lock_or_50pct_gate"] += 1
                        if lab in bm_anchors_strict:
                            rec["fix_en_no_chapter_lock_article_or_flexible"] += 1
                        elif lab in bm_anchors_bare:
                            rec["fix_en_bare_or_raised_anchor"] += 1
                        else:
                            stage_losses["en_anchor_missing_in_backmatter"] += 1

        work_summary.append({
            "key": k, "layout": layout, "gt_markers": w_gt, "detected": w_det,
            "shipped_links": w_shipped, "bm_openers": len(bm_openers),
            "bm_anchors_strict": len(bm_anchors_strict), "bm_anchors_bare": len(bm_anchors_bare),
        })

    out = {
        "total_gt_markers": total_gt, "total_fn_gt": total_fn_gt, "total_en_gt": total_en_gt,
        "shipped_correct_links": shipped_links,
        "perceptual": dict(perceptual),
        "stage_losses": dict(stage_losses),
        "recovery_potential": dict(rec),
        "works": work_summary,
    }
    (RESULTS / "note-link-bottlenecks.json").write_text(json.dumps(out, indent=2) + "\n")

    lines = [
        "# W49.note-link-bottlenecks — Stage-by-Stage Bottleneck & Ablation Analysis",
        "",
        f"Decomposed all **{total_gt} ground-truth note markers** ({total_fn_gt} footnotes, {total_en_gt} endnotes) across the 5 whole-book development works (`81` blind frozen pages; shipped `PrintedNoteLinks` recovered **{shipped_links}/{total_gt} = {shipped_links/total_gt*100:.1f}%** links).",
        "",
        "## 1. Perceptual / Marker-Detection Breakdown (`PrintedNoteLinks.read`)",
        "",
        "| Outcome / Filter | Markers | Share of 144 GT | Actionable Fix |",
        "|---|---:|---:|---|",
        f"| Accepted by shipped `.fast` pass | {perceptual['detected_by_shipped']} | {perceptual['detected_by_shipped']/total_gt*100:.1f}% | Baseline |",
        f"| **Missed completely by Vision `.fast`** | **{perceptual['missed_by_vision_fast']}** | **{perceptual['missed_by_vision_fast']/total_gt*100:.1f}%** | Targeted superscript crop / connected-component pass (`W49.note-link-processing-cost`) |",
        f"| Dropped by `height <= 0.65 * line.height` | {perceptual['dropped_height']} | {perceptual['dropped_height']/total_gt*100:.1f}% | Relax height threshold / use relative glyph top vs. cap-height |",
        f"| Dropped by `baseline` (`maxY <= minY + 0.65 * h`) | {perceptual['dropped_baseline']} | {perceptual['dropped_baseline']/total_gt*100:.1f}% | Relax baseline gate for slightly lower superscripts |",
        f"| Dropped by `<4`-char prefix filter | {perceptual['dropped_prefix_short']} | {perceptual['dropped_prefix_short']/total_gt*100:.1f}% | Remove or relax `<4`-letter host-word rule (`W49.proc-footnote-links-recovery`) |",
        f"| Dropped by `!isNumber` prefix filter | {perceptual['dropped_prefix_digit']} | {perceptual['dropped_prefix_digit']/total_gt*100:.1f}% | Allow superscripts after years/numbers (`1914⁶`) |",
        f"| Dropped by `gap` / `no_row` / `margin` / `leading` | {perceptual['dropped_gap'] + perceptual['dropped_no_row'] + perceptual['dropped_margin'] + perceptual['dropped_leading'] + perceptual['dropped_no_letter']} | {(perceptual['dropped_gap'] + perceptual['dropped_no_row'] + perceptual['dropped_margin'] + perceptual['dropped_leading'] + perceptual['dropped_no_letter'])/total_gt*100:.1f}% | Minor geometry adjustments |",
        "",
        "## 2. Downstream Deterministic Rule Losses (Oracle-Marker Replay)",
        "",
        "| Bottleneck Stage | Affected GT Markers | Share | Primary Works | Target Item |",
        "|---|---:|---:|---|---|",
        f"| **Endnote chapter lock (`!chapters.isEmpty` / `Chapter 1..N`) & opener gate** | **{stage_losses['en_chapter_lock_or_50pct_gate'] + stage_losses['en_no_isolated_notes_opener']}** | **{(stage_losses['en_chapter_lock_or_50pct_gate'] + stage_losses['en_no_isolated_notes_opener'])/total_gt*100:.1f}%** | `SPCEX6ZG`, `B78DWR9G` | `W49.proc-endnote-links-recovery` |",
        f"| **`isSingleColumn` abort on 2-up / 2-column layouts** | **{stage_losses['blocked_by_isSingleColumn']}** | **{stage_losses['blocked_by_isSingleColumn']/total_gt*100:.1f}%** | `B78DWR9G`, `UBSMGH6J` | `W49.proc-footnote-links-recovery` / `W49.proc-endnote-links-recovery` |",
        f"| **Footnote start (`y >= 0.55`, `labels >= 2`) & bare-anchor rejection** | **{stage_losses['fn_start_or_bare_anchor']}** | **{stage_losses['fn_start_or_bare_anchor']/total_gt*100:.1f}%** | `4U98S3TL`, `54JDZGRD` | `W49.proc-footnote-links-recovery` |",
        f"| Footnote anchor absent/garbled in `.accurate` lines | {stage_losses['fn_anchor_unrecovered_in_accurate_lines']} | {stage_losses['fn_anchor_unrecovered_in_accurate_lines']/total_gt*100:.1f}% | `54JDZGRD`, `4U98S3TL` | Reuse primary OCR / layout boxes (`W49.note-link-processing-cost`) |",
        "",
        "## 3. Ranked Fix Priority for `W49.note-link-processing-cost` & Recovery",
        "",
        "1. **Architecture & Superscript Recall (`W49.note-link-processing-cost`):** Eliminate the redundant 300-DPI dual-Vision pass (>99.7% of wall time) by reusing existing OCR/Vision lines + page-kind gate, and replace the brittle `.fast` full-page pass with targeted superscript detection (recovers up to **" + f"{perceptual['missed_by_vision_fast'] + perceptual['dropped_height'] + perceptual['dropped_baseline'] + perceptual['dropped_prefix_short'] + perceptual['dropped_prefix_digit']}/{total_gt}" + "** lost markers).",
        "2. **Endnote Scoping & Opener Recovery (`W49.proc-endnote-links-recovery`):** Drop the all-or-nothing `Chapter 1..N` lock (allowing article-wide endnotes like `SPCEX6ZG` and page-range/title headings like `B78DWR9G`), allow bare `1 Text` and raised endnote anchors (`allowRaised: true`), and drop the contradictory 50% chapter-match gate.",
        "3. **2-Up / Multi-Column Splitting (`W49.proc-footnote-links-recovery` & `endnote`):** Split 2-up facing pages (`B78DWR9G`) and 2-column pages along the vertical gutter instead of aborting on `isSingleColumn == false`.",
        "4. **Footnote Block & Prefix Rules (`W49.proc-footnote-links-recovery`):** Allow single-footnote ruled pages (`labels >= 1`), relax `y >= 0.55` to `y >= 0.30` for tall footnote blocks, relax `<4`-char and `!isNumber` prefix filters, and allow bare `1 Text` footnote anchors.",
        "",
        "## Per-Work Diagnostic Table",
        "",
        "| Work | Layout | GT markers | Detected | Shipped links | Backmatter openers found | Backmatter anchors (strict / bare) |",
        "|---|---|---:|---:|---:|---:|---:|",
    ]
    for w in work_summary:
        lines.append(f"| `{w['key']}` | {w['layout']} | {w['gt_markers']} | {w['detected']} | {w['shipped_links']} | {w['bm_openers']} | {w['bm_anchors_strict']} / {w['bm_anchors_bare']} |")
    md = "\n".join(lines) + "\n"
    (RESULTS / "note-link-bottlenecks.md").write_text(md)
    print(md)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    sub.add_parser("dump")
    sub.add_parser("analyze")
    a = ap.parse_args()
    {"dump": cmd_dump, "analyze": cmd_analyze}[a.cmd](a)


if __name__ == "__main__":
    main()
