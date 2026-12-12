#!/usr/bin/env python3
"""W52.proc-note-link-def-and-router: the final check on fresh untouched books.

Arms, all on identical split PDFs and whole-book Apple Vision evidence, scored against the frozen references
(`note_link_exact_replay.score(strict_box=True)` after a scratch-PDF readback):
  pinned  — the matcher as it was before this item (`PrintedNoteLinks.swift` at 55edf6f25), Vision only;
  fixed   — this item's matcher, Vision only;
  all and targets — the fixed matcher with the frozen 4-bit Qwen3-VL-4B marker localizer over all readable
                    pages or pages with parsed unlinked targets.
Usage: note_link_def_router_fresh.py prepare KEY [--spread-plan PLAN] | bins | capture KEY | arms KEY | summary
Run `capture` and `arms` under the heavy lock (`ops/autonomous/heavy-run.py run -- …`); they load Vision or MLX.
Only aggregate counts are printed; evidence, PDFs and references stay in the private cache.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import math
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import time

from pypdf import PdfReader, PdfWriter
from pypdf.generic import RectangleObject

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[2]
sys.path.insert(0, str(HERE))
import note_link_exact_replay as exact_replay  # noqa: E402
import note_link_strip_compare as strip_compare  # noqa: E402
from note_link_fresh_ref_builder import (  # noqa: E402
    apply_affine_box,
    load_pdf_geometries,
    norm_to_pdf_matrix,
    pdf_box_reading_dims_pt,
    write_json_atomic,
)
from note_link_vlm_pilot import build_replay_bin  # noqa: E402
from note_link_vlm_common import select_stage1_pages  # noqa: E402
from note_link_vlm_replay_v2 import _extract_book_peak_footprint_bytes, normalize_evidence  # noqa: E402

CACHE = Path.home() / "Library/Caches/ArchiveSuiteRehearsal/W52.proc-note-link-def-and-router"
FINAL = CACHE / "numbered-endnotes"
PRIOR = Path.home() / "Library/Caches/ArchiveSuiteRehearsal/W52.proc-note-link-vlm-localize"
FROZEN_CFG = PRIOR / "frozen_eval_config.json"
FROZEN_CFG_SHA = "b0567d9c06f9c5476ad1357465d9cd2fc8995ca20b2f15c8c7ee7010b3e9643d"
MODEL = PRIOR / "mlx-4bit-local"
MLX_PY = Path.home() / ".local/share/visionocr-ocrlab/venv/bin/python"
ZOTERO_STORAGE = Path.home() / "Zotero/storage"
PINNED_CORE = "55edf6f25"     # the matcher before this item
PINNED_DRIVER = "f663ff6dd^"  # the replay driver before it learned unlinked_targets (it needs the new API)
ANON = {}  # filled from the panel: stratum-based names, so printed lines never carry a work key


def sha256(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def panel() -> list[dict]:
    doc = json.loads((FINAL / "panel.json").read_text())
    if doc["short_strata"]:
        raise ValueError("Fresh panel does not fill its required strata")
    works = doc["works"]
    seen: dict[str, int] = {}
    for w in works:
        seen[w["stratum"]] = seen.get(w["stratum"], 0) + 1
        ANON[w["work_key"]] = f"fresh-{w['stratum']}-{seen[w['stratum']]}"
    return works


def source_pdf_for(key: str) -> Path:
    pdfs = sorted((ZOTERO_STORAGE / key).glob("*.pdf"))
    if len(pdfs) != 1:
        raise FileNotFoundError(f"expected one PDF for {ANON.get(key, key)}")
    return pdfs[0]


def pdf_for(key: str) -> Path:
    return FINAL / "input" / key / "book.pdf"


def split_spreads(source: Path, dest: Path, plan: dict[int, float | None]) -> list[dict]:
    """Copy PDF graphics and text with displayed left/right crop boxes in reading order.

    The blind screening pass supplies a normalized gutter position for each spread. Every wide page must
    be reviewed, with null used for a wide single page. Portrait covers can pass through without an entry.
    """
    if dest.exists() or dest.is_symlink():
        raise FileExistsError("Split PDF requires a new scratch output")
    geoms = load_pdf_geometries(source)
    wide = {i for i, g in enumerate(geoms)
            if (dims := pdf_box_reading_dims_pt(g["bounds"], g["rotation"]))[0] > dims[1] * 1.15}
    if not wide <= plan.keys() or not plan.keys() <= set(range(len(geoms))):
        raise ValueError("Spread plan must cover each wide page and use existing zero-based page indices")
    reader, writer = PdfReader(source), PdfWriter()
    mapping = []
    for i, geom in enumerate(geoms):
        cut = plan.get(i)
        if cut is not None and not (type(cut) in (int, float) and math.isfinite(cut) and 0.33 <= cut <= 0.67):
            raise ValueError(f"Invalid gutter for source page {i}")
        ranges = [(0, cut, "left"), (cut, 1, "right")] if cut is not None else [(0, 1, "whole")]
        transform = norm_to_pdf_matrix(geom["bounds"], geom["rotation"])
        for lo, hi, side in ranges:
            # Scratch annotations would otherwise carry stale page indices or boxes from the full spread.
            page = writer.add_page(reader.pages[i], excluded_keys=["/Annots"])
            bounds = [round(value, 6) for value in apply_affine_box([lo, 0, hi, 1], transform)]
            page.mediabox = RectangleObject(bounds)
            page.cropbox = RectangleObject(bounds)
            mapping.append({"source_page": i, "side": side, "bounds": bounds})
    writer.write(dest)
    result = load_pdf_geometries(dest)
    if len(result) != len(mapping) or any(
        g["rotation"] != geoms[row["source_page"]]["rotation"]
        or not all(math.isclose(a, b, rel_tol=0, abs_tol=1e-4) for a, b in zip(g["bounds"], row["bounds"]))
        for g, row in zip(result, mapping)
    ):
        raise ValueError("Split PDF did not preserve the proposed page geometry")
    return mapping


def cmd_prepare(args) -> int:
    work = {w["work_key"]: w for w in panel()}[args.key]
    source = source_pdf_for(args.key)
    audit = json.loads((FINAL / "disjoint-report.json").read_text())
    source_sha = sha256(source)
    if audit["status"] != "DISJOINT_OK" or not any(
        row["work_key"] == args.key and row["pdf_sha256"] == source_sha for row in audit["fresh_works"]
    ):
        raise ValueError("Source PDF is missing from the successful disjointness audit")
    if (work["layout"] == "2up") != bool(args.spread_plan):
        raise ValueError("A reviewed spread plan is required for each 2-up book")
    dest = pdf_for(args.key)
    dest.parent.mkdir(parents=True, exist_ok=True)
    plan_sha = sha256(args.spread_plan) if args.spread_plan else None
    receipt = {"source_sha256": source_sha, "spread_plan_sha256": plan_sha}
    receipt_path = dest.with_name("input.json")
    if receipt_path.is_file():
        prior = json.loads(receipt_path.read_text())
        if all(prior[k] == v for k, v in receipt.items()) and prior["pdf_sha256"] == sha256(dest):
            print(f"{ANON[args.key]} prepared PDF cached")
            return 0
        raise ValueError("Prepared input changed. Use a fresh run directory before drafting references")
    started = time.monotonic()
    with tempfile.TemporaryDirectory(dir=dest.parent) as td:
        tmp = Path(td) / dest.name
        if args.spread_plan:
            plan = json.loads(args.spread_plan.read_text())
            if plan["source_sha256"] != source_sha or not any(v is not None for v in plan["wide_pages"].values()):
                raise ValueError("Spread plan must identify this source and contain at least one split")
            receipt["pages"] = split_spreads(source, tmp, {int(k): v for k, v in plan["wide_pages"].items()})
        else:
            shutil.copyfile(source, tmp)
        tmp.replace(dest)
    write_json_atomic(receipt_path, receipt | {"pdf_sha256": sha256(dest), "prepare_s": time.monotonic() - started})
    print(f"{ANON[args.key]} prepared")
    return 0


def frozen_reference(key: str) -> tuple[dict, str]:
    manifest = json.loads((FINAL / "frozen" / f"{key}_manifest.json").read_text())
    path = FINAL / "frozen" / manifest["reference_file"]
    raw = path.read_bytes()
    if hashlib.sha256(raw).hexdigest() != manifest["reference_sha256"]:
        raise RuntimeError(f"{ANON[key]}: frozen reference changed")
    if sha256(pdf_for(key)) != manifest["pdf_sha256"]:
        raise RuntimeError(f"{ANON[key]}: PDF changed since the reference was frozen")
    if sha256(FINAL / "disjoint-report.json") != manifest["disjoint_audit_sha256"]:
        raise RuntimeError(f"{ANON[key]}: disjointness audit changed since the reference was frozen")
    return json.loads(raw), manifest["reference_sha256"]


def build_pinned_bin(out_dir: Path) -> Path:
    """The pre-item matcher, compiled the way `build_replay_bin` compiles the current one."""
    src = out_dir / "src"
    src.mkdir(parents=True, exist_ok=True)
    core = "ArchiveProcessor/ProcessorCore/Sources/ProcessorCore"
    seg = "ArchiveProcessor/scripts/segbench"
    files = {f"{PINNED_CORE}:{core}/PrintedNoteLinks.swift": "PrintedNoteLinks.swift",
             f"{PINNED_CORE}:{core}/PageKindName.swift": "PageKindName.swift",
             f"{PINNED_DRIVER}:{seg}/note_link_vlm_replay_driver.swift": "note_link_vlm_replay_driver.swift",
             f"{PINNED_DRIVER}:{seg}/note_link_replay_geometry.swift": "note_link_replay_geometry.swift"}
    for spec, name in files.items():
        (src / name).write_bytes(subprocess.check_output(["git", "show", spec], cwd=REPO))
    mod = out_dir / "mod"
    mod.mkdir(exist_ok=True)
    cc = ["swiftc", "-module-cache-path", str(out_dir / "ModuleCache")]
    obj = out_dir / "ProcessorCore.o"
    subprocess.run([*cc, "-O", "-whole-module-optimization", "-emit-module", "-emit-object", "-parse-as-library",
                    "-module-name", "ProcessorCore", "-emit-module-path", str(mod / "ProcessorCore.swiftmodule"),
                    "-o", str(obj), str(src / "PrintedNoteLinks.swift"), str(src / "PageKindName.swift")],
                   check=True)
    binary = out_dir / "note_link_vlm_replay"
    subprocess.run([*cc, "-O", "-parse-as-library", "-I", str(mod), "-o", str(binary), str(obj),
                    str(src / "note_link_vlm_replay_driver.swift"), str(src / "note_link_replay_geometry.swift"),
                    "-framework", "CoreGraphics", "-framework", "Foundation"], check=True)
    return binary


def cmd_bins(_args) -> int:
    bins = FINAL / "bins"
    pinned = build_pinned_bin(bins / "pinned")
    fixed = build_replay_bin(bins / "fixed")
    strip = strip_compare.build_strip_bin(bins / "strip")
    (bins / "bins.json").write_text(json.dumps({"pinned": str(pinned), "fixed": str(fixed), "strip": str(strip),
                                                "worktree_head": subprocess.check_output(
                                                    ["git", "rev-parse", "HEAD"], cwd=REPO, text=True).strip()},
                                               indent=1) + "\n")
    print("bins ok")
    return 0


def bins() -> dict:
    return json.loads((FINAL / "bins" / "bins.json").read_text())


def cmd_capture(args) -> int:
    panel()
    pdf = pdf_for(args.key)
    strip = bins()["strip"]
    out = FINAL / "evidence" / f"{args.key}_evidence.json"
    receipt_path = out.with_suffix(".receipt.json")
    receipt = {"pdf_sha256": sha256(pdf), "strip_sha256": sha256(Path(strip))}
    if receipt_path.is_file():
        prior = json.loads(receipt_path.read_text())
        if all(prior[k] == v for k, v in receipt.items()) and prior["evidence_sha256"] == sha256(out):
            print(f"{ANON[args.key]} evidence cached")
            return 0
        raise ValueError("Cached Vision evidence belongs to different inputs")
    out.parent.mkdir(parents=True, exist_ok=True)
    started = time.monotonic()
    with tempfile.TemporaryDirectory(dir=out.parent) as td:
        raw = Path(td) / "raw.json"
        subprocess.run([strip, "capture", str(pdf), "-", str(raw)], check=True)
        write_json_atomic(out, normalize_evidence(json.loads(raw.read_text())))
    write_json_atomic(receipt_path, receipt | {"evidence_sha256": sha256(out),
                                               "capture_s": time.monotonic() - started})
    print(f"{ANON[args.key]} evidence captured")
    return 0


def score_arm(report: dict) -> dict:
    counts = report["counts"]
    return {**{k: counts.get(k, 0) for k in ("exact", "wrong", "duplicates", "scored_emitted", "whole_book_emitted")},
            "exact_refs": report["exact"]}


def run_v2(mode: str, manifest: Path, scratch: Path, b: dict, flags: dict) -> dict:
    report_path = scratch / "report.json"
    if not report_path.is_file():
        hf = str(Path.home() / "Library/Caches/ArchiveSuiteRehearsal/mlx-hf")
        env = os.environ | {"HF_HOME": hf, "ARCHIVE_MODEL_HF_HOME": hf, "HF_HUB_OFFLINE": "1"}
        subprocess.run([str(MLX_PY), str(HERE / "note_link_vlm_replay_v2.py"), "book", "--manifest", str(manifest),
                        "--model", str(MODEL), "--scratch", str(scratch / "replay"), "--out", str(report_path),
                        "--exact-bin", b["fixed"], "--strip-bin", b["strip"], "--route-mode", mode,
                        "--prune-tiles" if flags["prune_tiles"] else "--no-prune-tiles",
                        "--tile-overlap-lines", str(flags["tile_overlap_lines"]),
                        "--tile-min-height", str(flags["tile_min_height"]),
                        "--tile-h-thresh", str(flags["tile_h_thresh"])],
                       check=True, env=env, stdout=subprocess.DEVNULL)
    return json.loads(report_path.read_text())


def cmd_arms(args) -> int:
    works = {w["work_key"]: w for w in panel()}
    w = works[args.key]
    cfg_sha = sha256(FROZEN_CFG)
    if cfg_sha != FROZEN_CFG_SHA:
        raise RuntimeError("frozen_eval_config.json changed")
    cfg = json.loads(FROZEN_CFG.read_text())
    for name, want in cfg["mlx_model_file_sha256"].items():
        if sha256(MODEL / name) != want:
            raise RuntimeError(f"frozen MLX file {name} changed")
    reference, ref_sha = frozen_reference(args.key)
    ev_path = FINAL / "evidence" / f"{args.key}_evidence.json"
    ev_receipt = json.loads(ev_path.with_suffix(".receipt.json").read_text())
    ev_sha = sha256(ev_path)
    if ev_receipt["evidence_sha256"] != ev_sha or ev_receipt["pdf_sha256"] != sha256(pdf_for(args.key)):
        raise ValueError("Vision evidence, receipt and prepared PDF must match")
    evidence = json.loads(ev_path.read_text())
    b = bins()
    pdf = exact_replay.PDF(pdf_for(args.key))
    inputs = [ev_sha, ref_sha, cfg_sha, ev_receipt["pdf_sha256"]]
    inputs.extend(sha256(Path(b[k])) for k in ("fixed", "pinned", "strip"))
    inputs.extend(sha256(HERE / name) for name in (
        "note_link_def_router_fresh.py", "note_link_vlm_replay_v2.py", "note_link_vlm_common.py",
        "note_link_exact_replay.py",
    ))
    fingerprint = hashlib.sha256("".join(inputs).encode()).hexdigest()[:24]
    scratch = FINAL / "scratch" / args.key / fingerprint
    scratch.mkdir(parents=True, exist_ok=True)
    prep = json.loads(pdf.path.with_name("input.json").read_text())
    shared_s = prep["prepare_s"] + ev_receipt["capture_s"]
    row = {"book": ANON[args.key], "stratum": w["stratum"], "layout": w["layout"],
           "source_pages": w["pdf_pages"], "pages": len(pdf.pages), "unread": len(evidence["unread"]),
           "refs": len(reference["references"]), "scored_pages": len(reference["scored_pages"]),
           "prepare_s": prep["prepare_s"], "capture_s": ev_receipt["capture_s"]}
    for name in ("pinned", "fixed"):
        started = time.monotonic()
        rep = exact_replay.replay(Path(b[name]), evidence, scratch / name, pdf, reference,
                                  preserved=(), strict_box=True, reopen=True)
        row[name] = score_arm(rep) | {"whole_book_s": round(shared_s + time.monotonic() - started, 2)}

    man_path = scratch / "manifest.json"
    write_json_atomic(man_path, {"book_id": ANON[args.key], "strata": [w["stratum"]], "layout": "1col",
                                 "book_pdf": str(pdf.path), "scan_pdf": str(pdf.path), "evidence": str(ev_path),
                                 "reference": str(FINAL / "frozen" / f"{args.key}_reference.json"),
                                 "reference_sha256": ref_sha})
    for name in ("targets", "all"):
        mode = "endnote-targets" if name == "targets" else name
        report = run_v2(mode, man_path, scratch / name, b, cfg["replay_flags"])
        row[name] = score_arm(report["primary_single_pass"]) | {
            "routed_pages": len(report["routing"]["routed_page_indices"]),
            "tiles": len(report["tile_receipts"]),
            "inference_s": report["latency"]["vlm_infer_total_s"],
            "whole_book_s": round(shared_s + report["latency"]["whole_book_wall_s"], 2),
            "peak_footprint_bytes": _extract_book_peak_footprint_bytes(report["memory"]),
        }
        if set(report["baseline"]["exact"]) != set(row["fixed"]["exact_refs"]):
            raise ValueError("VLM and standalone replays disagree on their fixed Vision baseline")
    fixed_matches = json.loads((scratch / "fixed" / "matches.json").read_text())
    row["heuristic_routed_pages"] = len(select_stage1_pages(evidence, fixed_matches["links"]))
    row["backmatter_opener_page"] = fixed_matches.get("backmatter_opener_page")
    row["backmatter_mapped_definitions"] = fixed_matches["backmatter_mapped_definitions"]
    for name in ("fixed", "targets", "all"):
        found = set(row[name]["exact_refs"])
        row[name]["lost_vs_pinned"] = len(set(row["pinned"]["exact_refs"]) - found)
        row[name]["lost_vs_fixed"] = len(set(row["fixed"]["exact_refs"]) - found)
        row[name]["lost_vs_all"] = len(set(row["all"]["exact_refs"]) - found)
    for name in ("pinned", "fixed", "targets", "all"):
        row[name].pop("exact_refs")
        if w["stratum"] == "no_notes_control":
            row[name]["control_fp"] = row[name]["whole_book_emitted"]
    write_json_atomic(FINAL / "rows" / f"{args.key}.json", {"reference_sha256": ref_sha, "result": row})
    print(json.dumps(row))
    return 0


def cmd_summary(_args) -> int:
    works = panel()
    paths = [FINAL / "rows" / f"{w['work_key']}.json" for w in works]
    if not all(path.is_file() for path in paths):
        raise ValueError("A complete panel result requires a row for every shortlisted book")
    rows = []
    for work, path in zip(works, paths):
        key = work["work_key"]
        _, ref_sha = frozen_reference(key)
        receipt = json.loads(path.read_text())
        if receipt["reference_sha256"] != ref_sha or receipt["result"]["book"] != ANON[key]:
            raise ValueError("Saved result is stale for the current panel or reference")
        rows.append(receipt["result"])
    totals = {}
    for name in ("pinned", "fixed", "targets", "all"):
        totals[name] = {k: sum(r[name].get(k, 0) for r in rows) for k in
                        ("exact", "wrong", "duplicates", "scored_emitted", "control_fp", "lost_vs_pinned",
                         "lost_vs_fixed", "lost_vs_all", "routed_pages", "tiles", "whole_book_s")
                        if any(k in r[name] for r in rows)}
    summary = {"refs": sum(r["refs"] for r in rows), "pages": sum(r["pages"] for r in rows),
               "total": totals, "rows": rows}
    write_json_atomic(FINAL / "summary.json", summary)
    print(json.dumps(summary))
    return 0


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    sub = ap.add_subparsers(dest="cmd", required=True)
    prep = sub.add_parser("prepare")
    prep.add_argument("key")
    prep.add_argument("--spread-plan", type=Path)
    prep.set_defaults(func=cmd_prepare)
    sub.add_parser("bins").set_defaults(func=cmd_bins)
    for name, fn in (("capture", cmd_capture), ("arms", cmd_arms)):
        p = sub.add_parser(name)
        p.add_argument("key")
        p.set_defaults(func=fn)
    sub.add_parser("summary").set_defaults(func=cmd_summary)
    args = ap.parse_args(argv)
    return int(args.func(args))


if __name__ == "__main__":
    raise SystemExit(main())
