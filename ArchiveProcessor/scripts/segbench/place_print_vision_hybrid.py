"""Local paired PDFKit replay of cached Apple Vision lines and saved readings.

From the suite root, run under the shared heavy-work lock:
  python3 ops/autonomous/heavy-run.py run -- python3 \
    ArchiveProcessor/scripts/segbench/place_print_vision_hybrid.py /tmp/vision-gap-scores.json
Requires the W46 placement caches, the original-size local-panel Qwen responses, and the
same Python dependencies as place_print.py. Compiles the aligner, writer and PDFKit scorer
from this checkout. Only per-page counts and aggregate results go into the output JSON.
"""
import json
import shutil
import statistics
import subprocess
import sys
import tempfile
from pathlib import Path

import place_geom as G
import place_print as P
from place_print_pp_lines import paired_boot

ARMS = ("interpolated", "bracketed", "nearest")
MODES = ("folded", "unfolded")
METRICS = {
    "line_pass": ("lines_passed", "lines"),
    "find": ("found", "find_words"),
    "find_placed": ("placed", "find_words"),
}


def build_tools(work):
    sources = sorted((Path(__file__).resolve().parents[3] / "packages/VisionOCRKit/Sources/VisionOCRKit").glob("*.swift"))
    if not sources:
        raise FileNotFoundError("VisionOCRKit source files")
    flags = ["swiftc", "-O", "-j", "4", "-module-cache-path", str(work / "modules")]
    for stem, output in (("place_print_vision_hybrid", "ALIGN"), ("place_geom_writer", "WRITER"),
                         ("place_functional", "FUNCTIONAL")):
        directory = work / stem
        directory.mkdir()
        entry = directory / "main.swift"
        shutil.copyfile(P.HERE / f"{stem}.swift", entry)
        executable = directory / stem
        dependencies = [] if output == "FUNCTIONAL" else sources
        subprocess.run([*flags, "-o", executable, *dependencies, entry], check=True)
        setattr(P, output, executable)


def inputs():
    jobs, truth = [], {}
    rulings = P.rulings()
    qwen = P.REH / "ocr-panel-local/responses/qwen3.6-27b"
    for page in P.typed_pages():
        name = page["page"]
        folded, _ = G.fold_lines(page, rulings)
        unfolded, _ = G.fold_lines(page, {})
        transcription = "\n".join(
            " ".join(page["words"][i]["text"] for i in indices if page["words"][i]["status"] not in P.UNSCORED)
            for indices in folded.values()
        )
        response = json.loads((qwen / f"{name}-original.json").read_text())
        qwen_text = ((response.get("parsed") or {}).get("text") or "").strip()
        vision = P.layer_lines_vision(P.hyp("accurate", page))
        truth[name] = (page, {"folded": P.truth_lines(page, folded), "unfolded": P.truth_lines(page, unfolded)})
        for reader, text in (("truth", transcription), ("qwen3.6-27b", qwen_text)):
            jobs.append({"id": f"{name}:{reader}", "aspect": page["height"] / page["width"],
                         "reading": text, "lines": vision})
    assert len(truth) == 40 and sum(not job["reading"] for job in jobs) == 1
    return jobs, truth


def measure_page(sc, line_ids):
    return {"lines_passed": sum(line_ids), "lines": len(line_ids), "find_words": sc["find_words"],
            "found": sc["found"], "placed": sc["placed"], "unplaced_runs": sc["unplaced"]}


def measure(work, jobs, truth):
    source = work / "alignment-input.json"
    dest = work / "alignment-output.json"
    source.write_text(json.dumps(jobs))
    P.run_tool([P.ALIGN, source, dest])
    results = []
    for job, aligned in zip(jobs, json.loads(dest.read_text()), strict=True):
        assert job["id"] == aligned["id"]
        name, reader = job["id"].split(":")
        page, modes = truth[name]
        baseline = aligned["lines"]
        row = {"page": name, "reader": reader, "has_reading": bool(job["reading"]), "metrics": {}}
        for mode in MODES:
            base_score = P.score_layer(page, modes[mode], baseline, work, "baseline", score_word_boxes=False)
            base_drags = {line["id"]: line["pass"] for line in base_score["lines"]}
            variants = {"baseline": measure_page(base_score, base_drags.values())}
            for arm in ARMS:
                extra = aligned[arm]
                # Match the scorer's existing order for every line in the baseline. Insert extra runs
                # before the next lower Vision line, preserving Vision's relative order.
                scored = base_score
                if extra:
                    inserted = {}
                    for run in extra:
                        index = next((i for i, line in enumerate(baseline) if line["box"][1] > run["box"][1]),
                                     len(baseline))
                        inserted.setdefault(index, []).append(run)
                    lines = []
                    for index, line in enumerate(baseline):
                        lines.extend(inserted.get(index, ()))
                        lines.append(line)
                    lines.extend(inserted.get(len(baseline), ()))
                    scored = P.score_layer(page, modes[mode], lines, work, arm, score_word_boxes=False)
                drags = {line["id"]: line["pass"] for line in scored["lines"]}
                assert drags.keys() == base_drags.keys()
                variants[arm] = {
                    **measure_page(scored, drags.values()),
                    "extra_words": sum(len(line["text"].split()) for line in extra),
                    "new_passing_drags": sum(passed and not base_drags[line] for line, passed in drags.items()),
                    "lost_passing_drags": sum(base_drags[line] and not passed for line, passed in drags.items()),
                }
            row["metrics"][mode] = variants
        results.append(row)
        print(name, reader, "fallback" if not job["reading"] else "", flush=True)
    return results


def summary(results):
    summaries = []
    for reader, label, only_replies in (("truth", "Reference transcription", True),
                                       ("qwen3.6-27b", "Qwen3.6 27B", True),
                                       ("qwen3.6-27b", "Qwen3.6 27B with Vision fallback", False)):
        valid = [row for row in results if row["reader"] == reader and (row["has_reading"] or not only_replies)]
        for mode in MODES:
            for arm in ARMS:
                metrics = [row["metrics"][mode] for row in valid]
                rec = {"reading": label, "truth": mode, "candidate": arm, "pages": len(valid)}
                for name, (num, den) in METRICS.items():
                    candidate = [page[arm][num] / page[arm][den] for page in metrics]
                    baseline = [page["baseline"][num] / page["baseline"][den] for page in metrics]
                    rec[name] = {"baseline": round(100 * statistics.fmean(baseline), 2),
                                 "candidate": round(100 * statistics.fmean(candidate), 2),
                                 **paired_boot(candidate, baseline)}
                for count in ("extra_words", "new_passing_drags", "lost_passing_drags", "unplaced_runs"):
                    rec[count] = sum(page[arm][count] for page in metrics)
                rec["baseline_unplaced_runs"] = sum(page["baseline"]["unplaced_runs"] for page in metrics)
                summaries.append(rec)
    return summaries


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("usage: place_print_vision_hybrid.py <aggregate-and-counts.json>")
    jobs, truth = inputs()
    with tempfile.TemporaryDirectory(prefix="vision-hybrid-") as tmp:
        work = Path(tmp)
        build_tools(work)
        rows = measure(work, jobs, truth)
    result = {"draws": 2000, "seed": 46, "summary": summary(rows), "per_page": rows}
    Path(sys.argv[1]).write_text(json.dumps(result, indent=2) + "\n")
    for row in result["summary"]:
        print(row, flush=True)
