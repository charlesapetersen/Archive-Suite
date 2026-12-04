#!/usr/bin/env python3
"""Score Colab Qwen2.5-VL-3B outputs (zero_shot, lora_100, lora_200) through shipped PrintedNoteLinks.find(in:)."""
from __future__ import annotations

import json
import subprocess
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[2]
BASE_CACHE = Path.home() / "Library/Caches/ArchiveSuiteRehearsal/W49.proc-note-links-whole-books"
DIAG_CACHE = Path.home() / "Library/Caches/ArchiveSuiteRehearsal/W49.note-link-bottlenecks/diag"
PILOT_CACHE = Path.home() / "Library/Caches/ArchiveSuiteRehearsal/W49.note-link-vlm-pilot"
COLAB_RES = Path.home() / "Library/Application Support/Archive Suite/ArchiveSuite-Colab/results/note-link-vlm-pilot"

WORKS = [
    ("54JDZGRD", "1-col footnotes"),
    ("SPCEX6ZG", "1-col endnotes"),
    ("4U98S3TL", "whole-book footnotes"),
    ("B78DWR9G", "2-up endnotes"),
    ("UBSMGH6J", "no-note control"),
]


def score_arm(arm: str, preds_file: Path, replay_bin: Path) -> dict:
    raw = json.loads(preds_file.read_text())
    preds = {(r["key"], r["page_index"]): r["markers"] for r in raw}
    freeze = json.loads((BASE_CACHE / "truth-freeze.json").read_text())
    sampled_by_work = {m["key"]: set(m["sampled_pages"]) for m in freeze["manifest"]}

    out = {"arm": arm, "works": {}}
    tot_gt = tot_rec = tot_corr = tot_wrong = 0
    end_gt = end_rec = end_corr = end_wrong = 0

    for key, layout in WORKS:
        diag_pages = {p["index"]: p for p in json.loads((DIAG_CACHE / f"{key}.json").read_text())}
        link_data = json.loads((BASE_CACHE / "linker_out" / f"{key}.json").read_text())
        link_pages = {p["index"]: p for p in link_data["pages"]}
        sampled_set = sampled_by_work[key]

        pages_in = []
        for idx in sorted(diag_pages.keys()):
            dp = diag_pages[idx]
            lp = link_pages.get(idx, {})
            if idx in sampled_set:
                vlm_ms = []
                for m in preds.get((key, idx), []):
                    lbl = str(m.get("label", "")).strip()
                    b = m.get("box_2d")
                    if not lbl or not isinstance(b, list) or len(b) != 4:
                        continue
                    try:
                        y0, x0, y1, x1 = [float(v) / 1000.0 for v in b]
                    except (ValueError, TypeError):
                        continue
                    if x1 <= x0 or y1 <= y0:
                        continue
                    vlm_ms.append({"label": lbl, "box": {"x": x0, "y": y0, "w": x1 - x0, "h": y1 - y0}})
                lines = dp["lines"]
                def row_key(m):
                    cx = m["box"]["x"] + m["box"]["w"] / 2
                    cy = m["box"]["y"] + m["box"]["h"] / 2
                    for ri, ln in enumerate(lines):
                        lb = ln["box"]
                        if lb["x"] - 0.045 <= cx <= lb["x"] + lb["w"] + 0.045 and lb["y"] - 0.015 <= cy <= lb["y"] + lb["h"] + 0.015:
                            return (ri, m["box"]["x"])
                    return (int(cy * 1000), m["box"]["x"])
                vlm_ms.sort(key=row_key)
                markers = vlm_ms
            else:
                markers = lp.get("markers", [])
            pages_in.append({
                "index": idx,
                "lines": dp["lines"],
                "markers": markers,
                "raised_labels": lp.get("raised_labels", []),
                "rules": dp.get("rules", []),
            })
        in_json = PILOT_CACHE / f"colab_{arm}_in_{key}.json"
        out_json = PILOT_CACHE / f"colab_{arm}_out_{key}.json"
        in_json.write_text(json.dumps(pages_in))
        subprocess.run([str(replay_bin), str(in_json), str(out_json)], check=True)
        rep = json.loads(out_json.read_text())

        gt_dir = BASE_CACHE / "truth" / key
        links_by_src = {}
        for lk in rep["links"]:
            links_by_src.setdefault(lk["source"], []).append(lk)

        gt_n = rec_n = corr_n = wrong_n = 0
        for idx in sorted(sampled_set):
            gt = json.loads((gt_dir / f"p{idx:04d}.json").read_text())
            gt = gt.get("truth", gt)
            gt_ms = gt.get("markers", [])
            pred_ms = [str(m.get("label", "")).strip() for m in preds.get((key, idx), [])]
            rem = list(pred_ms)
            for gm in gt_ms:
                gt_n += 1
                gl = str(gm["label"])
                if gl in rem:
                    rec_n += 1
                    rem.remove(gl)
            p_links = links_by_src.get(idx, [])
            if not gt_ms:
                wrong_n += len(p_links)
            else:
                used = set()
                for lk in p_links:
                    is_same = (lk["source"] == lk["target"])
                    matched_gt = False
                    for gi, gm in enumerate(gt_ms):
                        if gi in used:
                            continue
                        if bool(gm.get("has_same_page_note")) == is_same:
                            used.add(gi)
                            matched_gt = True
                            break
                    if matched_gt:
                        corr_n += 1
                    else:
                        wrong_n += 1
        tot_gt += gt_n; tot_rec += rec_n; tot_corr += corr_n; tot_wrong += wrong_n
        if key in ("SPCEX6ZG", "B78DWR9G"):
            end_gt += gt_n; end_rec += rec_n; end_corr += corr_n; end_wrong += wrong_n
        out["works"][key] = {"gt": gt_n, "rec": rec_n, "corr": corr_n, "wrong": wrong_n}
        print(f"  [{arm:9s}] {key:8s} ({layout:20s}): GT={gt_n:2d} rec={rec_n:2d}/{gt_n:2d} ({100*rec_n/max(1,gt_n):5.1f}%) links={corr_n:2d}/{gt_n:2d} ({100*corr_n/max(1,gt_n):5.1f}%) wrong={wrong_n}")
    out["pooled"] = {"gt": tot_gt, "rec": tot_rec, "corr": tot_corr, "wrong": tot_wrong}
    out["endnotes"] = {"gt": end_gt, "rec": end_rec, "corr": end_corr, "wrong": end_wrong}
    print(f"  [{arm:9s}] ENDNOTES: rec={end_rec}/{end_gt} ({100*end_rec/end_gt:.1f}%) links={end_corr}/{end_gt} ({100*end_corr/end_gt:.1f}%) wrong={end_wrong}")
    print(f"  [{arm:9s}] POOLED:   rec={tot_rec}/{tot_gt} ({100*tot_rec/tot_gt:.1f}%) links={tot_corr}/{tot_gt} ({100*tot_corr/tot_gt:.1f}%) wrong={tot_wrong}\n")
    return out


def main():
    replay_bin = PILOT_CACHE / "bin" / "note_link_vlm_replay"
    all_res = []
    for arm, pf in [
        ("zero_shot", COLAB_RES / "preds_zero_shot.json"),
        ("lora_100", COLAB_RES / "preds_lora_100.json"),
        ("lora_200", COLAB_RES / "preds_lora_200.json"),
        ("lora_400", COLAB_RES.parent / "note-link-vlm-400" / "preds_lora_400.json"),
    ]:
        if pf.exists():
            all_res.append(score_arm(arm, pf, replay_bin))
    (PILOT_CACHE / "colab_scores.json").write_text(json.dumps(all_res, indent=2) + "\n")


if __name__ == "__main__":
    main()
