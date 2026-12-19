#!/usr/bin/env python3
"""Build ArchiveOCRBench's data file and chart page from the bench's committed results.

Reads, in ../ArchiveProcessor/segbench-results/, the W41 OCR panel's reports and per-attribute CSVs, the
routes run on our own hardware (ocr-mac-local.md, ocr-mac-local-hw.md and their groups CSV; farmshare/truth/<run>/summary.json and
pages.csv), the segmentation reports (options.md, cheap-models.md), the date-tagging score (date-tagging.json), plus the hand-entered figures in data/inputs.json and
the Vision OCR lab's handwriting figures in data/vision-ocr-handwriting.json, and the per-page tables
(ocr-pages.csv, ocr-pages-agree.csv) that difficulty.py turns into page difficulty and cascades, and writes:

  data/panel-data.json   every OCR route's score per chart, its answered pages and its price; every
                         segmentation approach's test-box figures; the handwriting readers
  site/index.html        the chart page (site/template.html with the data filled in)
  difficulty.md          page difficulty, failures apart from accuracy, cascades (W41.bench-difficulty)

Run from anywhere:  python3 ArchiveOCRBench/build.py
Add --check to fail instead of writing when either output is out of date.
"""
import copy
import csv
import hashlib
import inspect
import io
import json
import math
import os
import random
import re
import sys
import tempfile
from collections import Counter, defaultdict
from decimal import ROUND_HALF_UP, Decimal
from pathlib import Path

import difficulty
import public_export

HERE = Path(__file__).resolve().parent
sys.path.append(str(HERE.parent / "ArchiveProcessor" / "scripts" / "segbench" / "corpus"))
import extension_manifest  # noqa: E402
import gt_integrity  # noqa: E402

RESULTS = HERE.parent / "ArchiveProcessor" / "segbench-results"
CLOUD_MD = RESULTS / "ocr-panel-cloud.md"
LOCAL_MD = RESULTS / "ocr-panel-local.md"
CLOUD_CSV = RESULTS / "ocr-panel-cloud-groups.csv"
LOCAL_CSV = RESULTS / "ocr-panel-local-groups.csv"
GATEWAY_MD = RESULTS / "gemini37-vs-38.md"  # W46.fix-ocr-scorers-paid: gateway_gemini.py report, Gemini 3.7 Flash
GATEWAY_CSV = RESULTS / "gemini37-vs-38-groups.csv"
GATEWAY_ROUTES = {"gemini3.7-flash-gw"}
HYDROGEN_MD = RESULTS / "gemini4-hydrogen-96.md"  # W46.gemini4-hydrogen-96: ocr_hydrogen96.py report, the 96 only
HYDROGEN_PUBLIC = RESULTS / "ocr-hydrogen-complete.json"
HYDROGEN_CSV = RESULTS / "gemini4-hydrogen-96-groups.csv"
# W46.p22-hydrogen-shipped-routes: the app's own OCR request on Hydrogen, through the Google subscription
HYDROGEN_APP_MD = RESULTS / "hydrogen-app-request-96.md"
HYDROGEN_APP_CSV = RESULTS / "hydrogen-app-request-96-groups.csv"
HYDROGEN_ROUTES = {"gemini4-hydrogen", "gemini4-hydrogen-app"}  # read after the cascades were built, like the gateway's
# W46.ocr-new-open's Mac readers and W46.ocr-new-open-boxes's granite-docling, added after the difficulty fit was built:
# on the headline and speed tables, not in the fit.
LATE_MAC_ROUTES = {"xiaomi-ocr-0-bf16", "paddleocr-vl1.6-bf16", "granite-docling-258m-mlx", "apple-fm-27",
                   "hunyuanocr-1.5-bf16", "fastvlm-0.5b-bf16",  # these two: W46.licence-freed-sweep
                   "gemma3-12b-mlx4"}  # W46.ocr-gemma3-12b
MAC_MD = RESULTS / "ocr-mac-local.md"
MAC_CSV = RESULTS / "ocr-mac-local-groups.csv"
FOUNDATION = RESULTS / "r1-foundation.json"  # W46.r1-foundation: fm_foundation.py report, Apple's on-device model
FARMSHARE = RESULTS / "farmshare" / "truth"
PANEL_PY = HERE.parent / "ArchiveProcessor" / "scripts" / "segbench" / "ocr_panel.py"
OPTIONS_MD = RESULTS / "options.md"
CHEAP_MD = RESULTS / "cheap-models.md"
STUDENTS_MD = RESULTS / "seg-students.md"  # W41.seg-finetune: the fine-tuned 4B and 2B
TEACHER_MD = RESULTS / "seg-teacher.md"  # W41.seg-27b-test: the FarmShare teacher, scored as cheap-models.md scores
INPUTS = HERE / "data" / "inputs.json"
HANDWRITING = HERE / "data" / "vision-ocr-handwriting.json"
R6_SPOT = HERE / "data" / "r6-spot.json"
NOTE_LINK_RULES = HERE / "data" / "note-link-rules-20261204.json"  # W49.proc-note-link-rules-verify, hand-entered, sourced
NOTE_LINK_HOLDOUTS = RESULTS / "note-link-final-check.json"
NOTE_LINK_VLM_HOLDOUTS = RESULTS / "note-link-vlm-holdout-eval.json"
NOTE_LINK_CROPS = RESULTS / "note-link-vlm-localize.json"
KIND_CLASSIFIER = RESULTS / "kind-classifier.json"  # W41.bench-kind-classifier: kind_classifier.py report
KIND_ROUND6 = HERE / "data" / "kind-classifier-round6.json"
KIND_ATRIUM = RESULTS / "kind-atrium.json"  # W46.kind-mixed-support: covered estimates and full-call bounds
MIXED_SWITCH = RESULTS / "mixed-switch-score.json"
KIND_FLOOR = RESULTS / "kind-floor.json"  # W47.wh-kinds-floor: the routing floor at each cut, with a prior (kind_floor.py)
PAGE_KINDS = RESULTS / "page-kinds.json"  # W42.int-s3: the app's one list of kinds, per kind (page_kinds.py report)
NEWSPAPER_SHAPE = RESULTS / "newspaper-shape-false-positives.json"  # W46.p24-newspaper-shape-false-positives
DATING = RESULTS / "date-tagging.json"  # W41.date-tag-measure: date_tagging.py score
DATING_PUBLIC = RESULTS / "date-tagging-public.json"
DATING_TRACEABLE = RESULTS / "date-traceable.json"  # W46.date-traceable: date_traceable.py score
DATING_TRACEABLE_PAID = RESULTS / "date-traceable-paid.json"  # W46.date-traceable-paid: date_traceable_gateway.py score
DATING_ENCLOSURE = RESULTS / "date-enclosure.json"  # W46.date-enclosure: date_enclosure.py score
DATING_IMAGE = RESULTS / "date-image.json"  # W46.date-image: date_image.py score
MODEL_SWEEP_OWNER = RESULTS / "model-sweep-owner-gemini.json"  # W46.model-sweep-owner-gemini: 3.8 Flash, Ultra plan
MODEL_SWEEP_CHATGPT = RESULTS / "model-sweep-owner-chatgpt.json"  # W52: same owner requests via the ChatGPT plan
SWEEP_GPT_NAMES = {"gpt-6.2-astra": "GPT-6.2 Astra", "gpt-6.1-terra": "GPT-6.1 Terra"}
DATING_UNDATED = RESULTS / "date-undated.json"  # W46.date-undated: date_undated.py score
PUBLIC = RESULTS / "bench-corpus"  # W43.corpus-build: corpus/routes.py report, the public strata
PUBLIC_SAMPLE_CACHE = Path.home() / "Library" / "Caches" / "ArchiveSuiteRehearsal" / "bench-corpus"
WORLD_ERA_PROVENANCE = HERE / "data" / "world_era_provenance.json"
CHURRO_OVERLAP = PUBLIC / "churro-overlap.json"  # W46.ocr-churro-overlap: page-level image-hash overlap with CHURRO-DS test
OCR_SCORERS = RESULTS / "ocr-scorers.json"  # W46.fix-ocr-scorers: ocr_rescore.py, every cached reading re-scored
TRUTH_BIAS = RESULTS / "ocr-truth-bias.json"  # W46.fix-ocr-truth-bias: ocr_truth_bias.py, agreed v adjudicated words
HANDS_RESCORE = RESULTS / "ocr-hands-rescore.json"  # W46.ocr-hands-rescore: the hand pages on the owner's sheet
TRUTH_JPEG = RESULTS / "truth-jpeg-upgrade.json"  # W46.truth-jpeg-upgrade: truth_jpeg_upgrade.py score, PDF image v JPEG
TRUTH_BIAS_SCORE = RESULTS / "ocr-truth-bias-score.json"  # W46.fix-ocr-truth-bias-score: the owner's blind check
CHAOS = RESULTS / "chaos-probe.json"  # W46.fix-ocr-scorers: chaos_probe.py score, the altered-word probe
DEWARP = RESULTS / "enh-dewarp.json"  # W46.enh-dewarp: enh_dewarp.py report, crop or dewarp against raw, by reader
VISION_REREAD = RESULTS / "vision-27-reread.json"  # W46.vision-27-reread: Apple Vision on macOS 27.2 against 26.6
VISION_UNFILTERED = RESULTS / "ocr-vision-unfiltered.json"  # W46.ocr-vision-unfiltered: its failure rate on owner pages
ROTATION = RESULTS / "rotation-routes.json"  # W46.rotation-routes: every rotation route on the same turned pages
CAPTURE = RESULTS / "capture-ladder.json"  # W46.capture-ladder: capture_ladder.py report, capture defects by reader
ENH_OCR = RESULTS / "enh-ocr-input.json"  # W46.enh-ocr-input: enh_ocr_input.py report, content-removing enhancement
COLOUR_DROPOUT = RESULTS / "ocr-colour-dropout.json"  # W46.ocr-input-colour-dropout: ocr_colour_dropout.py report
ENH_MARKS = RESULTS / "enh-ocr-marks.json"  # W46.enh-ocr-input-marks: the mark-region ink check
POSTCORRECT = RESULTS / "ocr-postcorrect.json"  # W46.ocr-postcorrect: postcorrect.py score --results, the band corrector
LOGPROB = RESULTS / "ocr-logprob.json"  # W46.ocr-logprob: ocr_logprob.py report, log-probabilities as an error flag
POSTREAD = RESULTS / "post-read-flag.json"  # W46.post-read-quality-flag: post_read_flag.py report, the read-poorly flag
VISION_LANGUAGE_AUTO = RESULTS / "vision-language-auto.json"
PRINTED_PILOT = RESULTS / "bench-corpus/printed-panel-results.json"
SELECTIVE_RETRY = RESULTS / "ocr-selective-retry.json"
POSTREAD_NEWS = RESULTS / "post-read-flag-newspaper.json"  # W49.proc-read-flag-newspaper: post_read_flag_newspaper.py
POSTREAD_NEWS_WHOLE = RESULTS / "post-read-flag-newspaper-whole.json"  # W49.proc-read-flag-newspaper-whole
POSTREAD_NEWS_APP = RESULTS / "post-read-flag-newspaper-app.json"  # W49.proc-read-flag-newspaper-app: the app's plan images
POSTREAD_NEWS_WHOLE_APP = RESULTS / "post-read-flag-newspaper-whole-app.json"  # W49.proc-read-flag-newspaper-whole-app
POSTREAD_NEWS_WHOLE_27B = RESULTS / "post-read-flag-newspaper-whole-27b.json"  # W46.newspaper-whole-27b-tiles
LAYOUT_ORDER = RESULTS / "layout-order.json"  # W46.layout-order: layout_order.py run, ordering with detection fixed
LAYOUT_ORDER_MARKS = RESULTS / "layout-order-marks.json"  # W46.layout-order-marks: the 96 and the marks core
MARKS_DETECT = RESULTS / "marks-detect.json"  # W46.marks-detect: marks_detect.py report, trained marks detectors
MIXED_ROUTE = RESULTS / "mixed-route.json"    # W46.mixed-route: mixed_route.py report, marks read whole page or by box
MIXED_BANDS = RESULTS / "mixed-route-bands.json"   # W46.mixed-route-bands: mixed_route_bands.py report
LAYOUT_ORDER_PP = RESULTS / "layout-order-pp.json"  # W46.layout-order-newspapers-pp: orderers on PP-DocLayoutV3's L9 regions
LAYOUT_ORDER_LR = RESULTS / "licence-sweep-layoutreader.json"  # W46.licence-freed-sweep: LayoutReader on the same boxes
LAYOUT_ORDER_PAID = RESULTS / "layout-order-paid.json"  # W46.layout-order-paid: Gemini 3.7 Flash's blocks in its order
DEWARP_GUARD_REAL5 = RESULTS / "dewarp-guard-real5.json"  # W46.dewarp-guard: Apple Vision on Real5 Warping, raw/quad/UVDoc
LAYOUT_PHOTO = RESULTS / "layout-photo.json"  # W46.layout-photo: layout_photo.py score, four detectors feeding GLM-OCR
LICENCE_REST = RESULTS / "licence-freed-rest.json"
LAYOUT_PARTITION = RESULTS / "layout-partition-score.json"  # W46.layout-partition-score: the app's newspaper partition on L9
LAYOUT_PARTITION_FIX = RESULTS / "layout-partition-fix.json"  # W46.layout-partition-fix: the fixed partition, same reads
NEWSPAPER_OUTSIDE = RESULTS / "newspaper-outside-lines.json"  # W46.p22-newspaper-outside-lines: the outside lines, end to end
LAYOUT_PHOTO_NEWS = RESULTS / "layout-photo-newspapers.json"  # W46.layout-photo-newspapers: the app's plans on 19 photographed clippings
NEWSPAPER_QUAD_FALLBACK = RESULTS / "newspaper-quad-fallback.json"
RERUN_NOISE = RESULTS / "ocr-rerun-noise.json"  # W46.ocr-rerun-noise: ocr_rerun_noise.py report, the 96 read three times
LOOPS = PUBLIC / "loop-rerun-20261021.json"  # W46.ocr-loops: corpus/loop_rerun.py report, the capped pages read again
REGIONS = PUBLIC / "regions-20261021.json"  # W46.ocr-regions: whole page, detector regions and overlapping tiles
REGIONS_GW = PUBLIC / "regions-gateway-20261028.json"  # W46.ocr-regions-paid: corpus/regions_gateway.py score, Gemini 3.7
REGIONS_ORDERFREE = PUBLIC / "regions-orderfree-20261030.json"  # W46.ocr-rescore-offline: corpus/regions_orderfree.py
PPOCRV6_HANDS = RESULTS / "ocr-ppocrv6-hands.json"  # W46.ocr-ppocrv6-hands: ocr_ppocrv6_hands.py report, kraken PP-OCRv6
# The line routes that item measured; every other row of its tables is a cached comparator already on the page.
PPOCRV6_HANDS_ROUTES = ("ppocrv6-kraken-blla", "ppocrv6-kraken-vision", "apple-vision (lines)")
OCR_PAGES = RESULTS / "ocr-pages.csv"  # ocr_pages_export.py: every whole-page route's score on every page of the 96
OCR_SCORERS_PAGES = RESULTS / "ocr-scorers-pages.csv"
TIME_LFL = RESULTS / "ocr-time-like-for-like.json"    # W46.ocr-time-like-for-like: Mac seconds a page, like for like  # ocr_rescore.py's per-page rows, both sets
OPEN_SWEEP = HERE / "data" / "open-sweep-20261019.json"  # the open-model sweep's receipts (hand-entered, sourced)
FAMILY_RERUN = PUBLIC / "family-coverage-rerun-20261130.json"
GPT_SUBSCRIPTION_OCR = RESULTS / "gpt-subscription-ocr.json"
GPT_SUBSCRIPTION_OCR_FULL = RESULTS / "gpt-subscription-ocr-full.json"
GPT_LUNA_OCR = RESULTS / "gpt-6-luna-subscription-ocr.json"
GPT_OCR_ASTRA_TERRA = RESULTS / "gpt-ocr-astra-terra.json"
CLAUDE_GATEWAY_OCR = RESULTS / "gateway-gpt-claude.json"
FAMILY_RUNS = {
    "deepseek-ocr-2": ("DeepSeek-OCR-2 (Colab)", "Google Colab", "owner_s", 96),
    "mineru25-pro": ("MinerU2.5-Pro 1.2B (Sherlock)", "Stanford Sherlock", "owner99_s", 99),
}
# Later native routes: reports in PUBLIC, receipts in data/, with the same names.
OPEN_SWEEP_LATER = ("new-open-sherlock-20261024", "new-open-sherlock-20261031", "new-open-boxes-20261031",
                    "family-coverage-20261126")
TEMPLATE = HERE / "site" / "template.html"
OUT_DATA = HERE / "data" / "panel-data.json"
OUT_PAGE = HERE / "site" / "index.html"
OUT_DIFFICULTY = HERE / "difficulty.md"
OUT_PUBLIC_PAGE = HERE / "public" / "index.html"
PUBLIC_TEMPLATE = HERE / "public" / "template.html"
OUT_PUBLIC_GLOBAL = HERE / "public" / "global.html"
PUBLIC_GLOBAL_TEMPLATE = HERE / "public" / "global-template.html"
OUT_PUBLIC_COLLECTIONS = HERE / "public" / "collections.html"
PUBLIC_COLLECTIONS_TEMPLATE = HERE / "public" / "collections-template.html"
OUT_PUBLIC_APPENDIX = HERE / "public" / "appendix.html"
PUBLIC_APPENDIX_TEMPLATE = HERE / "public" / "appendix-template.html"

# The frozen manifest remains L1–L9 and N1–N6. These are presentation-only loci for
# the global breadth study; their page totals are audited against the two manifests.
WORLD_ERA_SPLIT_PARENTS = {
    "L2a": "L2", "L2b": "L2", "L3a": "L3",
    "L5a": "L5", "L5b": "L5",
    "E4a": "E4", "E4b": "E4",
}
WORLD_ERA_SPLIT_PAGES = {
    "L2a": 60, "L2b": 20, "L3a": 78,
    "L5a": 51, "L5b": 26,
}


def table_after(md, heading, nth=0):
    """Rows of the nth Markdown table (0 = the first) after a heading line, as lists of stripped cells."""
    lines = md.splitlines()
    start = next(i for i, l in enumerate(lines) if l.startswith(heading))
    tables, rows, seen = [], [], False
    for l in lines[start + 1:]:
        if l.startswith("|"):
            seen = True
            cells = [c.strip() for c in l.strip().strip("|").split("|")]
            if not set("".join(cells)) <= set("-: "):
                rows.append(cells)
        elif seen:
            tables.append(rows[1:])  # drop the header row
            if len(tables) > nth:
                break
            rows, seen = [], False
    if seen:
        tables.append(rows[1:])
    return tables[nth]


def route_id(cell):
    return cell.split("·")[0].strip().strip("`")


def dollars_per_1000(cell):
    """A report's per-page dollar cell as unrounded dollars per 1,000 pages; rounding waits for the batch halving."""
    m = re.search(r"\$([0-9.]+)", cell)
    return float(m.group(1)) * 1000 if m else None


def cents(v):
    """Round half up to the cent, so half of $5.55 shows as $2.78 rather than float rounding's $2.77."""
    return float(Decimal(str(v)).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP))


def kind_cents(rid, kind, usd, ratio=None):
    """A route's price on one kind chart, standard and batch per 1,000 pages, in cents (W49.bench-kind-price)."""
    if usd != 0 and not cents(usd):
        sys.exit(f"{rid}: {kind} pages cost under half a cent per 1,000")
    return {"std": cents(usd), "batch": cents(usd * ratio) if ratio else None}


def tokens_usd(op, preset, row):
    """A cluster arm's group row priced as its overall row is: OpenRouter's rate for its tokens over its pages."""
    if not row["n"] or row.get("prompt_tokens") is None:
        return None
    return openrouter_price(op, preset, row["prompt_tokens"] / row["n"], row["completion_tokens"] / row["n"])


def cost_usd(row):
    """A gateway arm's group row priced as its overall row is: its estimated token cost over its pages."""
    return 1000 * row["cost"] / row["n"] if row["n"] and row.get("cost") else None


def openrouter_price(op, preset, prompt, completion):
    """Dollars per 1,000 requests at OpenRouter's list price for the same open-weight model (inputs.json ->
    openrouter_open_weights), from a run's mean tokens a request. None for a model that fits on the Mac, which stays free."""
    m = op["models"].get(re.sub(r"-dyn$", "", preset))
    return None if m is None else (prompt * m["in"] + completion * m["out"]) / 1e3


def dating_traceable():
    """The staged dating pipeline's rows for the page: every one-shot and trace row, and every pipeline configuration
    on the owner's set at the two ends of the threshold (t=0, t=3), with its exact-year shares by class, evidence and
    GPU-seconds per 1,000 documents."""
    if not DATING_TRACEABLE.exists():
        return None
    d = json.loads(DATING_TRACEABLE.read_text())

    def cut(s):
        ev = s.get("evidence", {})
        return {"exact": {k: s["exact"].get(k) for k in ("all year-tagged", "in text", "A+A'+B", "C+D", "not in text")},
                "valid": ev.get("valid", 0), "unsupported": ev.get("unsupported", 0), "invalid": s["invalid"]}
    rows = [{"kind": "one shot", "name": k.split("|", 1)[1], **cut(s)} for k, s in d["one_shot"].items()
            if k.startswith("owner|")]
    rows += [{"kind": "one shot", "name": "qwen3.6-27b-nothink, trace prompt " + k.split("|", 1)[1], **cut(s)}
             for k, s in d["trace"].items() if k.startswith("owner|")]
    for k, s in d["pipeline"].items():
        setname, chooser, residue, t = k.split("|")
        if setname == "owner" and t in ("t=0", "t=3"):
            rows.append({"kind": "pipeline", "name": f"{chooser}, {residue}, {t}", **cut(s),
                         "gpu_s_1000": s["per_1000"]["gpu_s"], "mac_s_1000": s["per_1000"]["mac_s"]})
    if DATING_TRACEABLE_PAID.exists():
        # Gemini 3.7 Flash on the gateway: its one-shot rows were asked only for the 131 not in the text, so the
        # columns over all year-tagged and printed documents are left empty rather than read on a subset
        p = json.loads(DATING_TRACEABLE_PAID.read_text())
        for k, s in p["one_shot"].items():
            if k.startswith("Gemini 3.7"):
                c = cut(s)
                c["exact"].update({"all year-tagged": None, "in text": None})
                rows.append({"kind": "one shot", "name": k + ", on the 131 not in the text", **c})
        for k, s in p["pipeline"].items():
            chooser, residue, t = k.split("|")
            if residue.startswith("Gemini") and t in ("t=0", "t=3"):
                rows.append({"kind": "pipeline", "name": f"{chooser}, {residue}, {t}", **cut(s), "gpu_s_1000": None,
                             "usd_1000": round(1000 * p["usd_per_reply"] * s["residue_calls"] / s["n"], 2)})
    va = d.get("vision_arms") or {}
    reread = [{"name": k, "corpus": cut(c["corpus"]), "reread": cut(c["reread"]),
               "gpu_s_1000": (c.get("per_1000") or {}).get("gpu_s")} for k, c in (va.get("configs") or {}).items()]
    return {"rows": rows, "vision": {k: cut(v) for k, v in (d.get("vision") or {}).items() if isinstance(v, dict) and "exact" in v},
            "reread": reread, "classes": va.get("classes")}


def metadata_hydrogen_textonly():
    result = json.loads((RESULTS / "metadata-hydrogen-textonly.json").read_text())
    separate = result["vs_separate_path"]
    gateway = result["vs_gateway_combined"]
    rows = {}
    for key in ("exact year", "month", "exact year and month", "false explicit year", "Date Uncertain"):
        rows[key] = [arm["dates"]["pairs"][key] for arm in (separate, gateway)]
    for key in ("kind", "publication"):
        rows[key] = [arm["items"][key]["owner"] for arm in (separate, gateway)]
    return rows


def dating_enclosure():
    """The enclosure panel's rows: each arm's result on the owner's relation truth, its firing rate on the structural
    proxy (A, A' and the matched negatives) and its proposals' propagated years."""
    if not DATING_ENCLOSURE.exists():
        return None
    d = json.loads(DATING_ENCLOSURE.read_text())
    rows = [{"arm": k, "name": a["name"], "owner": a["owner"]["confusion"], "precision": a["owner"]["precision"],
             "recall": a["owner"]["recall"], "rate": {g: [a["rate"][g]["fired"], a["rate"][g]["of"]] for g in ("A", "A'", "neg")},
             "auc": a["auc_proxy"], "seconds": a["seconds_mean"], "propagation": a["propagation"]}
            for k, a in d["arms"].items()]
    return {"set": d["set"], "rows": rows}


IMAGE_ARMS = {"qwen3.6-27b": "Qwen3.6-27B (Sherlock, 2,400 px)",
              "mac:qwen3-vl-8b-mlx4-1400": "Qwen3-VL 8B, 4-bit MLX (this Mac, 1,400 px)",
              "gw:gemini3.7-flash-gw-2400": "Gemini 3.7 Flash (Stanford gateway, 2,400 px)"}


def dating_image():
    """The date-image panel: dates read off the page images of the unprinted-year documents, per arm and variant, and
    the look-alike retrieval against the positional baselines. Reads whatever arms the result file holds."""
    if not DATING_IMAGE.exists():
        return None
    d = json.loads(DATING_IMAGE.read_text())
    rows = []
    for key, v in d["summary"].items():
        arm, variant = key.rsplit("|", 1)
        rows.append({"arm": arm, "name": IMAGE_ARMS.get(arm, arm), "variant": variant, "n": v["n"], "exact": v["exact"],
                     "within1": v["within1"], "on_page": v["on_page"]})
    if MODEL_SWEEP_OWNER.exists():   # Gemini 3.8 Flash on the same requests, the 118 of the 122 the route can read
        ip = json.loads(MODEL_SWEEP_OWNER.read_text())["dating"]["image_panel"]["3.8"]
        rows.append({"arm": "colab:gemini-3.8-flash", "variant": "image", "n": ip["n"], "exact": ip["exact"],
                     "within1": ip["within1"], "on_page": ip["on_page"],
                     "name": f"Gemini 3.8 Flash (Ultra plan in Colab, 2,400 px; {ip['n']} of the 122)"})
    if MODEL_SWEEP_CHATGPT.exists():
        panel = json.loads(MODEL_SWEEP_CHATGPT.read_text())["dating"]["image_panel"]
        names = {"gemini-3.7-flash": "Gemini 3.7 Flash (gateway, matched subset)",
                 **{k: v + " (ChatGPT plan, low effort)" for k, v in SWEEP_GPT_NAMES.items()}}
        for arm, name in names.items():
            ip = panel[arm]
            rows.append({"arm": "w52:" + arm, "variant": "image", "name": f"{name}, {ip['n']} of the 122",
                         **{k: ip[k] for k in ("n", "exact", "within1", "on_page")}})
    ret = d["retrieval"]["summary"]
    retrieval = [{"cls": c, **{a: [ret[c][a]["exact"], ret[c][a]["within1"], ret[c][a]["n"]]
                               for a in ("prev", "near", "nn1", "knn")}}
                 for c in ("D", "C", "B", "A", "A'", "all") if c in ret]
    return {"rows": rows, "retrieval": retrieval,
            **({"chatgpt_report": MODEL_SWEEP_CHATGPT.with_suffix(".md").name}
               if MODEL_SWEEP_CHATGPT.exists() else {})}


def money_cells(cell):
    """'$16.93 / $8.47' or '$0.48' or 'none' -> (standard, batch) in dollars per 1,000 pages."""
    vals = [float(v) for v in re.findall(r"\$([0-9.]+)", cell)]
    return (vals[0] if vals else 0.0), (vals[1] if len(vals) > 1 else None)


def pct(cell):
    return None if cell in ("—", "") else float(cell.rstrip("%"))


def agreement_pages():
    """The three agreement-only letters the panel leaves out of its 96 accuracy pages, read from ocr_panel.py."""
    m = re.search(r"^AGREEMENT = \{([^}]*)\}", PANEL_PY.read_text(), re.M)
    return set(re.findall(r"'(p\d+)'", m.group(1)))


def mac_route(spec, kinds):
    """A Mac-local route: scores from the groups CSV, speed and memory from its report's table (ocr-mac-local.md unless
    the route names its own report and speed heading, as the W41.mac-local-hw models do in ocr-mac-local-hw.md). A route
    read outside ocr_mac_local.py names its own groups CSV and memory row too (W46.eval-new-models: OCRia-1 in llama.cpp,
    whose memory is the server's footprint plus its mapped weights, not an MLX peak)."""
    groups = RESULTS / spec.get("groups", MAC_CSV.name)
    if not groups.exists():
        return None
    with groups.open(newline="") as f:
        rows = {(r["attribute"], r["value"]): r for r in csv.DictReader(f) if r["model"] == spec["key"]}
    if not rows:
        return None  # registered before its results landed (W46.ocr-new-open-boxes's granite-docling): not drawn yet
    sc = lambda r: [round(100 * float(r["nes"]), 2), int(r["ok"]), int(r["n"])]
    md = RESULTS / spec.get("report", MAC_MD.name)
    speed = {c[0]: c for c in table_after(md.read_text(), spec.get("speed", "## Speed and memory"))}
    page_s = float(speed["seconds a page (prompt + generation)"][1])
    peak = speed[spec.get("peak_row", "MLX peak memory, GB")]
    return ({"overall": sc(rows[("all", "accuracy-96")]), **{k: sc(rows[("kind", k)]) for k in kinds}},
            {"seconds": page_s, "peak_gb": float(peak[1]), "peak_max_gb": float(peak[3])})


def farmshare_run(run, kinds, op, price=None):
    """One FarmShare run: per-kind scores from pages.csv over the 96 accuracy pages, checked against summary.json, and
    its price at OpenRouter's rate for the same model (or the route's own entered OpenRouter price); None when
    OpenRouter does not sell the model."""
    d = FARMSHARE / run
    summary = json.loads((d / "summary.json").read_text())
    agree = agreement_pages()
    with (d / "pages.csv").open(newline="") as f:
        every = list(csv.DictReader(f))
    pages = [r for r in every if r["page"] not in agree]
    acc = summary["accuracy_96"]

    def sc(rr):
        return [round(100 * sum(float(r["nes"]) for r in rr) / len(rr), 2), sum(r["ok"] == "True" for r in rr), len(rr)]
    overall = sc(pages)
    if overall[1:] != [acc["ok"], acc["n"]] or abs(overall[0] - round(100 * acc["nes"], 2)) > 1e-9:
        sys.exit(f"{run}: pages.csv over the 96 accuracy pages gives {overall}, summary.json says {acc}")
    tp = summary["throughput"]
    preset = summary["env"]["FS_PRESET"]

    by_kind_pages = {k: [r for r in pages if r["kind"] == k] for k in kinds}
    token_fields = ("prompt_tokens", "completion_tokens")
    usd = run_price(op, preset, tp, price)
    by_kind = {}
    if usd is not None:
        # Reproduce the collector's answered-only means over the full 99-page panel.
        answered = [r for r in every if r["ok"] == "True"]
        answered_means = {f"mean_{field}": sum(int(r[field] or 0) for r in answered) / len(answered)
                          for field in token_fields}
        if any(abs(v - (tp.get(k) or 0)) > 1e-6 for k, v in answered_means.items()):
            sys.exit(f"{run}: pages.csv's tokens over the answered pages give {answered_means}, summary.json says {tp}")

        # Price the same attempts as strict accuracy, including metered failures.
        for kind, attempts in by_kind_pages.items():
            missing = [f'{r["page"]} {field}' for r in attempts for field in token_fields if r.get(field) in (None, "")]
            if missing:
                sys.exit(f"{run}: missing token usage for {kind} attempts: {', '.join(missing)}")
            means = {f"mean_{field}": sum(int(r[field]) for r in attempts) / len(attempts) for field in token_fields}
            by_kind[kind] = run_price(op, preset, means, price)
    return ({"overall": overall, **{k: sc(rr) for k, rr in by_kind_pages.items()}},
            {"photos_per_hour": tp["pages_per_hour_per_gpu"], "gpus": tp["gpus"],
             "gpu_hours_per_100k": 100000 / tp["pages_per_hour_per_gpu"],
             "word_f1": acc.get("word_f1"),
             "usd_per_1000": usd, "usd_per_1000_by_kind": by_kind})


def run_price(op, preset, tp, price=None):
    """A FarmShare run's dollars per 1,000 pages at OpenRouter's rate: a route's own entered price first, else
    openrouter_open_weights; None for a model OpenRouter does not sell."""
    pt, ct = tp.get("mean_prompt_tokens", 0), tp.get("mean_completion_tokens", 0)
    if price:
        return (pt * price["in"] + ct * price["out"]) / 1e3
    return openrouter_price(op, preset, pt, ct)


def refit_c1(row_id):
    """W47.wh-seg-magazine-c3-refit: the c1 test figures a row refit on c3 replaced (options.json `replaces`), in the
    bench's units, or None for a row not refit. The older reports (cheap-models.md, seg-students.md,
    seg-adapt-curve-owner.json) are c1 runs and are checked against these, as Gemini's g1 reports are."""
    row = next(a for a in json.loads((RESULTS / "options.json").read_text())["approaches"] if a["id"] == row_id)
    r = row.get("replaces")
    if not r or r.get("prompt") != "c1":
        return None
    t = r["test"]
    return {"nocheck": round(100 * t["pages_exact_no_review"], 1), "after": round(100 * t["pages_exact_after_review"], 1),
            "checks": round(t["flagged_per_100_pages"], 1), "unflagged": t["unflagged_errors"]}


def segmentation(op):
    """Test-box figures (Stanton and RG 165, 363 pages) for every segmentation approach, each at the flag
    level frozen on the development boxes for the 98% bar: options.md's five, then cheap-models.md's finalists."""
    options = json.loads((RESULTS / "options.json").read_text())
    chatgpt = options.get("c3_refit", {}).get("chatgpt")
    glm_repeat_path = RESULTS / "seg-glm-c3-rerun.json"
    glm_repeat = json.loads(glm_repeat_path.read_text()) if glm_repeat_path.exists() else None
    seg = []
    for c in table_after(OPTIONS_MD.read_text(), "## The five figures"):
        std, batch = money_cells(c[5])
        row = {"name": c[0], "nocheck": pct(c[1]), "checks": float(c[2]), "after": pct(c[3]),
               "unflagged": int(re.search(r"\((\d+)\)", c[4]).group(1)), "std": std, "batch": batch,
               "source": "options.md"}
        # The corpus-trained 2B the app runs on the user's Mac (W41.app-local-seg): free, so in the table and off the
        # price chart, as the FarmShare rows are.
        if "on this Mac" in c[0]:
            # W47.wh-seg-magazine-c3-refit: refit on c3 with the shipped 8-bit build on this Mac.
            where = " (prompt c3, 8-bit on this Mac)" if refit_c1("local") else " (scored at full precision on FarmShare)"
            row.update(name=c[0] + where, std=None, batch=None, mac=True)
        if c[0].startswith("GLM") and refit_c1("glm"):
            row.update(name=c[0] + " (prompt c3)")
            if glm_repeat:
                no_check, after = glm_repeat["no_check"], glm_repeat["after_check"]
                photos = sum(box["photos"] for box in glm_repeat["by_box"].values())
                row["repeat"] = {
                    "nocheck": round(100 * no_check["exact_a"] / no_check["pages"], 1),
                    "checks": round(100 * sum(box["checks"][1] for box in glm_repeat["by_box"].values()) / photos, 1),
                    "after": round(100 * after["exact_a"] / after["pages"], 1),
                    "unflagged": sum(box["unflagged_errors"][1] for box in glm_repeat["by_box"].values()),
                }
                # W46.p22-glm-settings-figure: every matched run; the repeat figures become the repeats' means.
                repeats_path = RESULTS / "seg-glm-c3-repeats.json"
                if repeats_path.exists():
                    reps = json.loads(repeats_path.read_text())
                    later = [r for k, r in reps["runs"].items() if k != "first"]
                    row["repeat"] = {
                        "nocheck": round(sum(r["pct"] for r in later) / len(later), 1),
                        "checks": round(sum(100 * r["checks"] / r["photos"] for r in later) / len(later), 1),
                        "after": round(sum(r["after_check_pct"] for r in later) / len(later), 1),
                        "unflagged": int(u) if (u := round(sum(r["unflagged"] for r in later) / len(later), 1)) % 1 == 0 else u,
                        "runs": [round(r["pct"], 1) for r in reps["runs"].values()],
                        "mean": round(reps["mean_pct"], 1), "spread": round(reps["spread_points"], 1),
                    }
        if chatgpt and c[0] in ("ChatGPT only", "Claude and ChatGPT together"):
            row.update(name=f"{c[0]} ({chatgpt['model']}, prompt c3)", source=chatgpt["result"])
        # W46.seg-text-tier-app: the app's text-only Gemini 3.8 tier, its level and figures Gemini 3.7 Flash's (gateway).
        if c[0].startswith("Gemini only, text alone"):
            row.update(name=c[0] + " (3.8 sends it; figures are Gemini 3.7 Flash's, gateway)")
        seg.append(row)
    shipped_mac = next((a for a in seg if a.get("mac")), None)
    cheap = CHEAP_MD.read_text()
    costs = {c[0]: c for c in table_after(cheap, "### The level fitted per model", 1)}
    gemini = next(a for a in seg if a["name"] == "Gemini only")
    # W46.seg-magazine-rule-app: the app's Gemini voter sends g2, and options.md's row is Gemini 3.7 Flash's g2 answers
    # through the gateway at a level fitted on them. The other reports' "Gemini 3.8 Flash" rows are 3.8 on g1, which
    # options.json keeps as the row it replaced; they are checked against that.
    gem_row = next(a for a in options["approaches"] if a["id"] == "gemini")
    replaced = gem_row.get("replaces")
    # W46.seg-g2-offsets: the shown figure is one offset; the point carries its range over three window offsets.
    if gem_row.get("offsets"):
        gemini["range"] = [round(100 * v, 1) for v in gem_row["offsets"]["range"]["pages_exact_no_review"]]
    if replaced:
        gemini["name"] = "Gemini only (3.8 sends g2; figures are Gemini 3.7 Flash's g2, gateway)"
        t = replaced["test"]
        gemini = {"nocheck": round(100 * t["pages_exact_no_review"], 1), "after": round(100 * t["pages_exact_after_review"], 1),
                  "checks": round(t["flagged_per_100_pages"], 1), "unflagged": t["unflagged_errors"]}
    for c in table_after(cheap, "### The level fitted per model"):
        if c[1] != "98%":
            continue
        row = {"nocheck": pct(c[5]), "after": pct(c[6]), "checks": float(c[7]), "unflagged": int(c[8])}
        if c[0].startswith("Gemini 3.8 Flash"):
            # cheap-models.md says its Gemini row reproduces options.md at this bar; fail if they ever part
            if any(row[k] != gemini[k] for k in row):
                sys.exit(f"cheap-models.md's Gemini row at 98% no longer matches options.md: {row}")
            continue
        # A finalist the app offers is an approach in options.md (GLM-5.3 Flash, W41.app-openrouter): shown once,
        # from there, and the two files must agree.
        shipped = next((a for a in seg if a["name"].startswith(c[0] + " only")), None)
        if shipped:
            c1 = refit_c1("glm") if c[0].startswith("GLM") else None
            if any(row[k] != (c1 or shipped)[k] for k in row):
                sys.exit(f"cheap-models.md's {c[0]} row at 98% no longer matches options.md: {row}")
            # options.json has no batch price for it (the app has no OpenRouter batch route); the bench measured one
            if shipped["batch"] is None:
                shipped["batch"] = money_cells(costs[c[0]][4] + " " + costs[c[0]][5])[1]
            continue
        std, batch = money_cells(costs[c[0]][4] + " " + costs[c[0]][5])
        seg.append({"name": c[0], **row, "std": std, "batch": batch, "source": "cheap-models.md"})
    # Open weights on FarmShare's GPUs, scored the same way: the teacher (W41.seg-27b-test), too large for the Mac, at
    # OpenRouter's rate for its measured tokens a window, its one FarmShare run's windows over pages; and the
    # fine-tuned Mac segmenters it taught (W41.seg-finetune), free because they fit on the Mac, so off the price chart.
    t = json.loads((FARMSHARE_ROOT / "seg" / "qwen3.5-27b" / "summary.json").read_text())
    pages = t["pages_per_hour_per_gpu"] * t["wall_s"] / 3600
    teacher_usd = cents(openrouter_price(op, t["label"], t["mean_prompt_tokens"], t["mean_gen_tokens"]) * t["windows"] / pages)
    for md, suffix in ((TEACHER_MD, " on FarmShare (the corpus teacher)"),
                       (STUDENTS_MD, " (trained on the corpus; FarmShare figures)")):
        if not md.exists():
            continue
        for c in table_after(md.read_text(), "### The level fitted per model"):
            if c[1] != "98%":
                continue
            row = {"nocheck": pct(c[5]), "after": pct(c[6]), "checks": float(c[7]), "unflagged": int(c[8])}
            if c[0].startswith("Gemini 3.8 Flash"):
                if any(row[k] != gemini[k] for k in row):
                    sys.exit(f"{md.name}'s Gemini row at 98% no longer matches options.md: {row}")
                continue
            # The 2B the app offers is options.md's on-this-Mac approach: shown once, from there, and the two agree.
            if md == STUDENTS_MD and shipped_mac and c[0] == "Qwen3.5 2B, fine-tuned":
                if any(row[k] != (refit_c1("local") or shipped_mac)[k] for k in row):
                    sys.exit(f"{md.name}'s 2B row at 98% no longer matches options.md: {row}")
                continue
            seg.append({"name": c[0] + suffix, **row, "std": teacher_usd if md == TEACHER_MD else None, "batch": None,
                        "farmshare": True, "source": md.name})
    # W46.seg-adapt-curve: doc-split-v1 (open ONNX, the Mac's CPU), scored the same way; its 2B row must reproduce
    # options.md's, which checks the reimplemented level fit.
    adapt = RESULTS / "seg-adapt-curve-owner.json"
    if adapt.exists():
        fz = json.loads(adapt.read_text())["frozen"]
        r2 = fz["2B"]
        mac_c1 = refit_c1("local") or shipped_mac
        if shipped_mac and (round(r2["nocheck"], 1), round(r2["checks"], 1)) != (mac_c1["nocheck"], mac_c1["checks"]):
            sys.exit(f"seg-adapt-curve-owner.json's 2B row no longer matches options.md: {r2}")
        for k, label in (("doc-split-v1, zero-shot", "doc-split-v1 zero-shot (open, Mac CPU; not in the app)"),
                         ("doc-split-v1, dev refit", "doc-split-v1 refit on the development boxes (open, Mac CPU; not in the app)")):
            r = fz[k]
            seg.append({"name": label, "nocheck": round(r["nocheck"], 1), "checks": round(r["checks"], 1),
                        "after": round(r["after"], 1), "unflagged": r["unflagged"], "std": None, "batch": None,
                        "mac": True, "source": adapt.name})
    # W46.seg-text-tier-test: Gemini 3.7 Flash's g2 window with the images dropped, at the shipped Gemini level, its
    # price from its own tokens on the test boxes (batch at half list, as options.md's Gemini row). Its image arm must
    # reproduce options.md's Gemini only row, which checks it was scored the same way.
    tier = RESULTS / "seg-text-tier-test.json"
    if tier.exists():
        d = json.loads(tier.read_text())
        f = lambda x: {"nocheck": round(100 * x["pages_exact_no_review"], 1), "checks": round(x["flagged_per_100_pages"], 1),
                       "after": round(100 * x["pages_exact_after_review"], 1), "unflagged": x["unflagged_errors"]}
        shipped = next(a for a in seg if a["name"].startswith("Gemini only"))
        if any(f(d["arms"]["image"]["figures"])[k] != shipped[k] for k in ("nocheck", "checks", "after", "unflagged")):
            sys.exit(f"seg-text-tier-test.json's image arm no longer matches options.md: {d['arms']['image']['figures']}")
        c = d["per_1000_pages"]["text"]
        seg.append({"name": "Gemini only, text alone at the image level, <= 0.965 (3.7 Flash, gateway)",
                    **f(d["arms"]["text"]["figures"]), "std": cents(c["list"]), "batch": cents(c["batch"]),
                    "source": tier.name})
    return seg


def seg_context():
    """W46.seg-context: each window with and without a COLLECTION FACTS block, beside a rerun's vote flips."""
    path = RESULTS / "seg-context.json"
    if not path.exists():
        return None
    d = json.loads(path.read_text())
    if d["incomplete"]:
        sys.exit(f"seg-context.json has incomplete cells: {d['incomplete'][:1]}")
    return {"rows": [{k: r[k] for k in ("model", "box", "arm", "pages_exact", "boundary_f1", "false_splits",
                                        "false_merges")} for r in d["rows"] if "arm" in r],
            "vote_flips": d["vote_flips"]}


def seg_adapt_lora():
    """W46.seg-adapt-lora: the corpus 2B against its LoRA continuations on a user's corrected gaps of one Lincoln box,
    scored on box 1's gaps after the training ones and on a second box no training row saw."""
    path = RESULTS / "seg-adapt-lora.json"
    if not path.exists():
        return None
    d = json.loads(path.read_text())
    if any(d["failed_windows"].values()):
        sys.exit(f"seg-adapt-lora.json has failed windows: {d['failed_windows']}")
    rows = []
    for box, b in d["boxes"].items():
        for label, s in b["sets"].items():
            for arm, t in s["arms"].items():
                rows.append({"box": box, "set": label, "arm": arm, "gaps": t["gaps"], "errors": t["errors"],
                             "err_per_100": t["err_per_100"], "false_splits": t["fs"], "false_merges": t["fm"],
                             "starts": [t["catalogue"][0] + t["internal"][0], t["catalogue"][1] + t["internal"][1]],
                             "paired": s["paired"].get(arm), "rerun": s.get("rerun", {}).get("paired") if arm == "base" else None})
    # W46.kit-continuation-replay: the k = 200 continuation without the corpus replay set, on the same scoring windows.
    replay = RESULTS / "seg-adapt-replay.json"
    if replay.exists():
        r = json.loads(replay.read_text())
        if any(r["failed_windows"].values()):
            sys.exit(f"seg-adapt-replay.json has failed windows: {r['failed_windows']}")
        for box, b in r["boxes"].items():
            for arm in ("none", "public"):
                t = b["arms"][arm]
                rows.append({"box": box, "set": b["gaps"], "arm": arm, "gaps": t["gaps"], "errors": t["errors"],
                             "err_per_100": t["err_per_100"], "false_splits": t["fs"], "false_merges": t["fm"],
                             "starts": [t["catalogue"][0] + t["internal"][0], t["catalogue"][1] + t["internal"][1]],
                             "paired": b["against_base"][arm], "rerun": None})
    return {"rows": rows}


def seg_window_modality():
    """W46.seg-window-modality: the 2B's window sizes with and without images, and the three models' six-run vote,
    pooled over the development and test boxes, with Lincoln on its own."""
    path = RESULTS / "seg-window-modality.json"
    if not path.exists():
        return None
    d = json.loads(path.read_text())
    # The one kind of cell allowed to be missing: a whole folder the 2B never answered parseably (the report says so).
    if any(not x.startswith("2b-folder folder-") for x in d["incomplete"]):
        sys.exit(f"seg-window-modality.json has incomplete cells: {d['incomplete'][:1]}")
    keep = ("model", "arm", "pages_exact", "boundary_f1")
    out = {"pooled": [{"pool": r["pool"], **{k: r[k] for k in keep}} for r in d["pooled"]] +
                     [{"pool": "lincoln", **{k: r[k] for k in keep}} for r in d["rows"] if r["box"] == "Lincoln"],
           "incomplete": d["incomplete"]}
    # W46.seg-window-modality-paid: Gemini 3.7 Flash through the gateway, K = 7 on the three boxes, sizes on Deaver.
    gw = RESULTS / "seg-window-gateway.json"
    if gw.exists():
        g = json.loads(gw.read_text())
        if g["incomplete"]:
            sys.exit(f"seg-window-gateway.json has incomplete cells: {g['incomplete'][:1]}")
        out["gateway"] = {"pooled": [{k: r[k] for k in ("arm", "boxes", "pages", "pages_exact", "boundary_f1",
                                                        "false_splits", "false_merges")} for r in g["pooled"]],
                          "paired": g["paired"], "spent": g["spent"],
                          "loss_difference": g.get("loss_difference")}
    return out


def seg_tabme():
    """W46.seg-tabme: the students and the teacher over TABME++'s test split (clean scans, public), with the published
    references the report compares them to."""
    path = RESULTS / "seg-tabme.json"
    if not path.exists():
        return None
    d = json.loads(path.read_text())
    if d["incomplete"]:
        sys.exit(f"seg-tabme.json has incomplete arms: {d['incomplete'][:1]}")
    rows = [{**{k: r[k] for k in ("arm", "boundary_f1", "pages_exact", "doc_f1", "false_splits", "false_merges")},
             "interval": d["intervals"][r["arm"]]["boundary_f1"]} for r in d["rows"] if r["arm"] != "no-boundaries"]
    # Hand-entered from the papers (execution-plans/processing-review/A-segmentation.md), different protocols.
    refs = [["Mistral-7B LoRA, fine-tuned on TABME++ (A05)", 0.987], ["Phi-3-mini LoRA, fine-tuned (A05)", 0.973],
            ["Best encoder or XGBoost, trained on TABME++ (A05)", 0.831], ["Gemini 3.1 Flash-Lite, zero-shot text, K = 7 (A04)", 0.863],
            ["Claude Haiku 4.5, zero-shot text, K = 7 (A04)", 0.782], ["GPT-5.4-mini, zero-shot text, K = 7 (A04)", 0.739],
            ["doc-split-v1, zero-shot (A20)", 0.704]]
    out = {"rows": rows, "refs": refs, "pages": d["stream"]["pages"], "documents": d["stream"]["documents"],
           "gaps": d["stream"]["gaps"]}
    gw = RESULTS / "seg-tabme-gateway.json"   # W46.seg-tabme-paid: Gemini 3.7 Flash on the stream's first documents
    if gw.exists():
        g = json.loads(gw.read_text())
        out["gateway"] = {"subset": g["subset"], "cost": g["ledger"]["charged_usd"],
                          "rows": [{**{k: r[k] for k in ("arm", "boundary_f1", "pages_exact", "doc_f1", "false_splits",
                                                         "false_merges")},
                                    "interval": g["intervals"].get(r["arm"], {}).get("boundary_f1")}
                                   for r in g["rows"] if r["arm"] != "no-boundaries"]}
    a04 = RESULTS / "seg-tabme-a04.json"   # W46.model-sweep: A04's own cell, Gemini 3.1 Flash-Lite over the whole stream
    if a04.exists():
        f = json.loads(a04.read_text())
        if f["stream_sha256"] != d["stream"]["stream_sha256"] or f["answered"] != f["windows"]:
            sys.exit("seg-tabme-a04.json is incomplete or scored on another stream")
        lite = next(r for r in f["rows"] if r["arm"] == "flash-lite-t")
        out["rows"].insert(0, {**{k: lite[k] for k in ("arm", "boundary_f1", "pages_exact", "doc_f1", "false_splits",
                                                       "false_merges")},
                               "interval": f["intervals"]["flash-lite-t"]["boundary_f1"]})
        out["a04_cost"] = f["ledger"]["charged_usd"]
        cut = next(r for r in f["cut"]["rows"] if r["arm"] == "flash-lite-t")
        if "gateway" in out and f["cut"]["pages"] == out["gateway"]["subset"]["pages"]:
            out["gateway"]["rows"].insert(0, {**{k: cut[k] for k in ("arm", "boundary_f1", "pages_exact", "doc_f1",
                                                                     "false_splits", "false_merges")},
                                              "interval": f["cut"]["intervals"]["flash-lite-t"]["boundary_f1"]})
    return out


def seg_kit_gate_sherlock():
    """W46.kit-gate-sherlock: the teacher and the two students on owner-ruled gaps, the checkpack and the three locked
    boxes, from one Sherlock job."""
    path = RESULTS / "seg-kit-gate-sherlock.json"
    if not path.exists():
        return None
    d = json.loads(path.read_text())
    if any(r["missing"] for r in d["runs"].values()):
        sys.exit(f"seg-kit-gate-sherlock.json has unanswered windows: {d['runs']}")
    # Enforce the writer's provenance/source contract on every build, including after a local rescore.
    sys.path.insert(0, str(HERE.parent / "ArchiveProcessor/scripts/segbench"))
    from kit_gate_sherlock import qualify_boxes
    from copy import deepcopy
    qualified = qualify_boxes(deepcopy(d["boxes"]), RESULTS / "seg-boxes-score-local.json")
    if qualified != d["boxes"]:
        sys.exit("seg-kit-gate-sherlock.json has stale provenance; run kit_gate_sherlock.py refresh")
    return {"sc0122_owner": qualified["sc0122_owner"], "checkpack": [{k: r[k] for k in ("model", "split", "gaps", "right", "false_splits", "false_merges",
                                              "tag_right")} for r in d["checkpack"]["rows"]],
            "boxes": [{k: r[k] for k in ("model", "box", "split", "known gaps", "gap accuracy", "false splits",
                                          "false merges", "pages exact", "truth", "interpretation")} for r in d["boxes"]["observed"]],
            "failed": {k: r["failed"] for k, r in d["runs"].items()}}


def seg_boxes_score():
    """W46.seg-boxes-score: every segmentation route on the three locked boxes, SC0122 on its owner-ruled gaps, and
    Gemini 3.7 at the shipped cloud route's rule and level, three window offsets."""
    path = RESULTS / "seg-boxes-score.json"
    if not path.exists():
        path = RESULTS / "seg-boxes-score-local.json"
        if not path.exists():
            return None
    d = json.loads(path.read_text())
    labels = {"gemini": "Gemini 3.7 Flash (gateway)", "mac-2b": "Shipped 2B, 8-bit, on the Mac",
              "teacher": "Qwen3.5 27B teacher", "fs-2b": "Trained 2B, bf16", "fs-4b": "Trained 4B, bf16"}
    return {"labels": labels, "status": d["status"], "source": path.with_suffix(".md").name,
            "boxes": [{k: r[k] for k in ("route", "box", "split", "known gaps", "gap accuracy", "false splits",
                                          "false merges", "pages exact", "resolved pages", "unsure")} for r in d["observed"]],
            "sc0122": d["sc0122_owner"], "offsets": d["offsets"], "note": d["note"]}


def seg_general_train():
    """W46.seg-general-train: matched 8-bit Mac screen from completed, aggregate-only replies."""
    path = RESULTS / "seg-general-train.json"
    if not path.exists():
        return None
    report = json.loads(path.read_text())
    models = {
        "shipped": "Shipped 2B",
        "strict-old": "Whole agreement, original collections",
        "strict-all": "Whole agreement, expanded collections",
        "masked-all": "Agreed gaps, expanded collections",
        "permissive-all": "Start-trust, expanded collections",
    }
    boxes = report["inputs"]
    rows = []
    for key, label in models.items():
        scores = report["models"][key]["boxes"]
        if set(scores) != set(boxes):
            raise ValueError(f"general Mac screen: incomplete boxes for {key}")
        for box, row in scores.items():
            rows.append({"model": label, "box": box, **{
                k: row[k] for k in ("known_gaps", "answered_gaps", "false_splits", "missed_starts",
                                    "failed_windows", "pages_in_exact_doc_resolved")}})
    pairs = []
    for pair in report["pairs"]:
        if set(pair["boxes"]) != set(boxes):
            raise ValueError("general Mac screen: incomplete paired boxes")
        scores = list(pair["boxes"].values())
        pairs.append({
            "first": models[pair["first"]], "second": models[pair["second"]],
            "common_gaps": sum(row["common_gaps"] for row in scores),
            "known_gaps": sum(row["known_gaps"] for row in scores),
            "false_splits": [sum(row[arm]["false_splits"] for row in scores) for arm in ("first", "second")],
            "missed_starts": [sum(row[arm]["missed_starts"] for row in scores) for arm in ("first", "second")],
        })
    overlap_path = RESULTS / "seg-general-scale.json"
    overlap = json.loads(overlap_path.read_text())["boxes"] if overlap_path.exists() else []
    return {"pages": sum(box["pages"] for box in boxes.values()), "rows": rows, "pairs": pairs,
            "error_overlap": overlap}


def seg_general_eval_ship():
    """W46.seg-general-eval-ship: sealed five-box subscription-reference replay and Mac challenger decision."""
    path = RESULTS / "seg-general-eval-ship.json"
    if not path.exists():
        return None
    return json.loads(path.read_text())


def seg_kit_c3_teacher(source):
    path = RESULTS / source
    if not path.exists():
        return None
    report = json.loads(path.read_text())
    return {key: report[key] for key in ("models", "observed", "summary", "target", "windows", "spent_usd")}


def seg_magazine_rule():
    """W46.seg-magazine-rule-redo: Gemini 3.7's window prompt on the article-within-issue rule (g2) against g1."""
    path = RESULTS / "seg-magazine-rule.json"
    if not path.exists():
        return None
    d = json.loads(path.read_text())
    return {"source": path.with_suffix(".md").name, "review": d["review"], "review_paired": d["review_paired"],
            "test": {v: d["test"]["prompts"][v]["figures"] for v in ("g1", "g2")},
            "test_paired": d["test"]["paired"], "verdict": d["verdict"],
            "usd_per_1000_pages": d["gateway_g2"]["usd_per_1000_pages"]}


def seg_magazine_c1():
    """W47.wh-seg-magazine: c1 (the ChatGPT, GLM and 2B voters' window prompt) against c3 (rule 10 on the
    article-within-issue rule) on the magazine box, through the gateway; models it could not serve are named."""
    path = RESULTS / "seg-magazine-c1.json"
    if not path.exists():
        return None
    d = json.loads(path.read_text())
    return {"source": path.with_suffix(".md").name, "review": d["review"], "paired": d["paired"],
            "unserved": d.get("unserved", {}), "spent_usd": d["gateway"]["spent_usd"]}


def public_segmentation():
    """Separate public/easier boxes; their labels and scores never enter owner-box fitting."""
    root = RESULTS / "public-segmentation"
    boxes = []
    for name in ("crest", "lincoln"):
        path = root / f"{name}-scores.json"
        if not path.exists():
            continue
        truth = json.loads((root / f"{name}.json").read_text())
        result = json.loads(path.read_text())
        import hashlib
        digest = hashlib.sha256(json.dumps(truth, sort_keys=True).encode()).hexdigest()
        if result["truth_sha256"] != digest or result["pages"] != len(truth["pages"]):
            sys.exit(f"{path.name}: scores do not match the frozen public truth")
        boxes.append(result)
    # W46.fix-seg-scorers: the field's scorers on the same answers (rescore.py), joined by source name; the two
    # files must agree on the figure they share.
    field = RESULTS / "seg-scorers-public.json"
    if field.exists():
        rescored = json.loads(field.read_text())["boxes"]
        for b in boxes:
            sources = next(v for k, v in rescored.items() if k.lower() == b["box"].lower())["sources"]
            for k, r in b["models"].items():
                f = sources.get(k) or sources.get(f"window-or-{k}")
                if f is None:
                    continue
                if f["counts"]["pages_exact"] != r["counts"]["pages_exact"]:
                    sys.exit(f"seg-scorers-public.json disagrees with {b['box']}-scores.json on {k}")
                r["field"] = {m: f["metrics"][m] for m in ("pq", "kappa", "mndd", "mndd_per_100_pages")}
    gateway = RESULTS / "seg-lincoln-gateway.json"
    if gateway.exists():
        gateway_data = json.loads(gateway.read_text())
        scored = gateway_data["boxes"]
        for b in boxes:
            box_result = next(v for k, v in scored.items() if k.lower() == b["box"].lower())
            b["failed"] = box_result.get("failed", {})
            for key, failure in b["failed"].items():
                if key in b["models"]:
                    sys.exit(f"failed gateway arm {b['box']}/{key} has a numeric score")
                calls = [c for c in gateway_data["calls"] if c["box"].lower() == b["box"].lower()
                         and c["route"] == "glm" and not c["whole"]]
                timed = [c["wall_s"] for c in calls if "wall_s" in c]
                failure["gateway"] = {"calls": len(calls), "cost_estimate": sum(c["charge"] for c in calls),
                                      "mean_s": sum(timed) / len(timed) if timed else None}
            sources = box_result["sources"]
            for k, f in sources.items():
                r = b["models"].get(k)
                if r is None or {a: v for a, v in r["counts"].items() if a != "collections"} != {
                        a: v for a, v in f["counts"].items() if a != "collections"}:
                    sys.exit(f"seg-lincoln-gateway.json disagrees with {b['box']}-scores.json on {k}")
                r["field"] = {m: f["metrics"][m] for m in ("pq", "kappa", "mndd", "mndd_per_100_pages")}
                route = {"gateway-gemini": "gemini", "gateway-glm": "glm",
                         "gateway-gemini-whole": "gemini", "window-cues-claude-cue": "claude-cue"}[k]
                calls = [c for c in gateway_data["calls"] if c["box"].lower() == b["box"].lower()
                         and c["route"] == route and c["whole"] == k.endswith("-whole")]
                if calls:
                    timed = [c["wall_s"] for c in calls if "wall_s" in c]
                    r["gateway"] = {"calls": len(calls), "cost_estimate": sum(c["charge"] for c in calls),
                                    "mean_s": sum(timed) / len(timed) if timed else None}
    subscription = RESULTS / "seg-public-c3-chatgpt.json"
    if subscription.exists():
        run = json.loads(subscription.read_text())
        if set(run["boxes"]) != {b["box"] for b in boxes}:
            sys.exit(f"{subscription.name}: boxes do not match the frozen public panel")
        for b in boxes:
            row = run["boxes"][b["box"]]
            if row["truth_sha256"] != b["truth_sha256"] or row["pages"] != b["pages"]:
                sys.exit(f"{subscription.name}: {b['box']} scores do not match the frozen public truth")
            score = row["score"]
            b["models"][run["route_id"]] = {
                "counts": score["counts"],
                "metrics": score["metrics"],
                "field": {m: score["metrics"][m] for m in ("pq", "kappa", "mndd", "mndd_per_100_pages")},
                "subscription": {"returned_replies": row["returned_replies"],
                                 "median_s": row["median_valid_seconds"], "spent_usd": run["spent_usd"]},
            }
    # W46.seg-adapt-curve-paid: the same Gemini windows with a box's k checked gaps as text examples. Scored with the
    # k gaps set to the truth in both arms, so its rows sit in their own table, not beside the unchecked ones.
    fewshot = RESULTS / "seg-adapt-fewshot.json"
    if fewshot.exists():
        fs = json.loads(fewshot.read_text())
        for b in boxes:
            b["fewshot"] = [s for s in fs["settings"] if s["box"].lower() == b["box"].lower()]
            for s in b["fewshot"]:
                g = b["models"].get("gateway-gemini")
                if g and s["zero_shot"]["held_errors"] > g["counts"]["false_splits"] + g["counts"]["false_merges"]:
                    sys.exit(f"seg-adapt-fewshot.json's zero-shot arm on {b['box']} is not the gateway-gemini row")
                s["cost_estimate"] = fs["calls_by_box"].get(b["box"], {}).get("cost")
    return boxes


# The headline ranking of the 96 (W46.ocr-rescore-offline; the measurement audit's OCR-2, OCR-4 and OCR-9).
UNCORRECTABLE = "p081"  # the owner cannot correct its truth (ocr-truth-bias.md), so it is reported apart
BASELINE = "qwen3.6-27b"  # the paired intervals are against Qwen3.6 27B, the local panel's hosted reading
MIN_COMPLETION = 0.90  # W52.bench-refusal-answered-scoring: page completion needed to be a stratum's best reader
MODEL_FAILURES = ("cap", "refusal", "empty")
# A chart route's own reading of the 895 public pages, as ocr-scorers-pages.csv names it (route, family). A route not
# here has read only the 96; the same model run elsewhere (a hosted route's FarmShare twin) does not count.
PUBLIC_TWIN = {
    "apple-vision": ("apple-vision", "Mac"), "gemini3.8-flash": ("gemini3.8-flash", "reference"),
    "qwen3-vl-235b": ("qwen3-vl-235b", "reference"), "churro-3b-farmshare": ("churro-3b", "Sherlock+FarmShare joined"),  # W46.ocr-family-coverage: the 455 joined to the 440
    "glm-ocr-farmshare": ("glm-ocr", "FarmShare native"), "lightonocr3-4b-farmshare": ("lightonocr3-4b", "FarmShare native"),
    "lightonocr3-0.8b-farmshare": ("lightonocr3-0.8b", "FarmShare native"),
    "paddleocr-vl1.5-farmshare": ("paddleocr-vl1.5", "FarmShare native"),
    "ppocrv6-medium-farmshare": ("ppocrv6-medium", "FarmShare pipeline"),
    "ling3-flash-vl-farmshare": ("ling3-flash-vl-fp8", "FarmShare panel"),
    "qwen3-vl-8b-farmshare": ("qwen3-vl-8b", "FarmShare panel"), "qwen3.5-27b-farmshare": ("qwen3.5-27b", "FarmShare panel"),
    "qwen3.5-4b-farmshare": ("qwen3.5-4b", "FarmShare panel"), "qwen3.6-27b-farmshare": ("qwen3.6-27b", "FarmShare panel"),
    "qwen3.6-35b-a3b-farmshare": ("qwen3.6-35b-a3b", "FarmShare panel"),
    "paddleocr-vl1.6-sherlock": ("paddleocr-vl1.6", "Sherlock native"), "qwen3.8-27b-sherlock": ("qwen3.8-27b", "Sherlock panel"),
    "xiaomi-ocr-0-sherlock": ("xiaomi-ocr-0", "Sherlock native"),
    "unlimited-ocr-sherlock": ("unlimited-ocr", "Sherlock native"),
    "nemotron-parse-2-sherlock": ("nemotron-parse-2", "Sherlock native"),
    "infinity-parser2-pro-sherlock": ("infinity-parser2-pro", "Sherlock native"),  # W46.ocr-new-open-sherlock
    "olmocr-2-7b-sherlock": ("olmocr-2-7b", "Sherlock native"),  # W46.ocr-family-coverage, vLLM in process
    "chandra-ocr-2-sherlock": ("chandra-ocr-2", "Sherlock native"),
    "dots-ocr-sherlock": ("dots-ocr", "Sherlock native"),
    "qwen3.5-9b-sherlock": ("qwen3.5-9b", "Sherlock logprob"),  # W46.ocr-logprob's run read both sets
    "gemini3.7-flash-gw": ("gemini3.7-flash-gw", "gateway"),  # W46.ocr-gemini37-895-paid
    "gemma3-12b-mlx4": ("gemma3-12b-mlx4", "Mac local"),  # W46.ocr-gemma3-12b, the same Mac build on both sets
}
LOGPROB_PAGES = RESULTS / "ocr-logprob-pages.csv"
DEFAULT_BASELINE_CACHE = Path.home() / "Library" / "Caches" / "ArchiveSuiteRehearsal" / "archiveocrbench-baseline-cache.json"
BASELINE_CACHE_VERSION = 1
_BOOTSTRAP_SOURCE_HASH = None


def baseline_cache_path():
    """Return the disk cache path, or None when ARCHIVE_OCRBENCH_CACHE disables caching."""
    raw = os.environ.get("ARCHIVE_OCRBENCH_CACHE")
    if raw is None or not raw.strip():
        return DEFAULT_BASELINE_CACHE
    if raw.strip().lower() in ("0", "false", "off", "no"):
        return None
    return Path(raw.strip()).expanduser()


class _BaselineCache:
    """Input-hash-keyed JSON cache for expensive frozen-baseline computations."""

    def __init__(self, path):
        self.path = Path(path) if path is not None else None
        self._data = {"version": BASELINE_CACHE_VERSION, "difficulty_analyse": {}, "bootstrap": {}}
        self._dirty = False
        if self.path is not None and self.path.exists():
            try:
                loaded = json.loads(self.path.read_text(encoding="utf-8"))
                if (isinstance(loaded, dict)
                        and loaded.get("version") == BASELINE_CACHE_VERSION
                        and isinstance(loaded.get("difficulty_analyse"), dict)
                        and isinstance(loaded.get("bootstrap"), dict)):
                    self._data = loaded
            except (OSError, ValueError, TypeError):
                pass

    def get(self, section, key):
        if self.path is None:
            return None
        val = self._data.get(section, {}).get(key)
        return copy.deepcopy(val) if val is not None else None

    def set(self, section, key, value):
        if self.path is None:
            return
        self._data.setdefault(section, {})[key] = copy.deepcopy(value)
        self._dirty = True

    def save(self):
        if self.path is None or not self._dirty:
            return
        tmp_path = None
        try:
            self.path.parent.mkdir(parents=True, exist_ok=True)
            with tempfile.NamedTemporaryFile(
                "w",
                dir=self.path.parent,
                prefix=".archiveocrbench-cache-",
                suffix=".tmp",
                delete=False,
                encoding="utf-8",
            ) as tmp:
                tmp_path = Path(tmp.name)
                json.dump(self._data, tmp, separators=(",", ":"))
            os.replace(tmp_path, self.path)
            self._dirty = False
        except OSError:
            if tmp_path is not None:
                try:
                    tmp_path.unlink(missing_ok=True)
                except OSError:
                    pass


def _hash_file(path):
    p = Path(path)
    if not p.exists():
        return None
    return hashlib.sha256(p.read_bytes()).hexdigest()


def _bootstrap_compute(d, rounds=10000, seed=0):
    rng, n = random.Random(seed), len(d)
    boots = sorted(sum(rng.choices(d, k=n)) / n for _ in range(rounds))
    return {"n": n, "delta": round(100 * sum(d) / n, 2), "lo": round(100 * boots[int(.025 * rounds)], 2),
            "hi": round(100 * boots[int(.975 * rounds) - 1], 2)}


def _bootstrap_source_hash():
    global _BOOTSTRAP_SOURCE_HASH
    if _BOOTSTRAP_SOURCE_HASH is None:
        _BOOTSTRAP_SOURCE_HASH = hashlib.sha256(inspect.getsource(_bootstrap_compute).encode("utf-8")).hexdigest()
    return _BOOTSTRAP_SOURCE_HASH


def _bootstrap_cache_key(d, rounds, seed):
    payload = {
        "v": BASELINE_CACHE_VERSION,
        "py": [sys.version_info.major, sys.version_info.minor],
        "code": _bootstrap_source_hash(),
        "d": [float(x).hex() for x in d],
        "rounds": rounds,
        "seed": seed,
    }
    return hashlib.sha256(json.dumps(payload, sort_keys=True, separators=(",", ":")).encode("utf-8")).hexdigest()


def _difficulty_cache_key(prices, names, app_routes, fitted):
    payload = {
        "v": BASELINE_CACHE_VERSION,
        "py": [sys.version_info.major, sys.version_info.minor],
        "difficulty_py": _hash_file(Path(difficulty.__file__).resolve()),
        "files": {
            "pages_csv": _hash_file(difficulty.PAGES_CSV),
            "agree_csv": _hash_file(difficulty.AGREE_CSV),
            "bulk": _hash_file(difficulty.BULK),
            "bulk_pages": _hash_file(difficulty.BULK_PAGES),
            "bulk_vision": _hash_file(difficulty.BULK_VISION),
        },
        "prices": [[k, None if v is None else float(v).hex()] for k, v in sorted(prices.items())],
        "names": sorted(names.items()),
        "app_routes": list(app_routes),
        "fitted": sorted(fitted) if fitted is not None else None,
    }
    return hashlib.sha256(json.dumps(payload, sort_keys=True, separators=(",", ":")).encode("utf-8")).hexdigest()


def cached_difficulty_analyse(prices, names, app_routes, fitted=None, cache=None):
    own_cache = cache is None
    if own_cache:
        cache = _BaselineCache(baseline_cache_path())
    if cache.path is None:
        return difficulty.analyse(prices, names, app_routes, fitted=fitted)
    key = _difficulty_cache_key(prices, names, app_routes, fitted)
    hit = cache.get("difficulty_analyse", key)
    if hit is not None:
        return hit
    result = difficulty.analyse(prices, names, app_routes, fitted=fitted)
    cache.set("difficulty_analyse", key, result)
    if own_cache:
        cache.save()
    return result


def bootstrap(d, rounds=10000, seed=0, cache=None):
    """Mean of paired per-page differences and its 95% bootstrap interval, the interval ocr_panel_score.paired
    computes (seeded alike but drawn differently, so an end can differ from its figure in the second decimal)."""
    if cache is not None and cache.path is not None:
        key = _bootstrap_cache_key(d, rounds, seed)
        hit = cache.get("bootstrap", key)
        if hit is not None:
            return hit
        result = _bootstrap_compute(d, rounds=rounds, seed=seed)
        cache.set("bootstrap", key, result)
        return result
    return _bootstrap_compute(d, rounds=rounds, seed=seed)


def headline(routes, family_rerun, printed_pilot=None, cache=None):
    """Every whole-page route on the 96: NES on the pages it answered as the headline, its failures beside it, split
    into the provider's (transport) and the model's own (caps, refusals, empty answers); strict NES with failures as 0;
    the paired difference from Qwen3.6 27B on pages both answered; p081 apart; and whether it read the 895."""
    with OCR_PAGES.open(newline="") as f:
        by = {}
        for r in csv.DictReader(f):
            word_f1 = r.get("word_f1")
            by.setdefault(r["route"], {})[r["page"]] = (
                r["ok"] == "True", float(r["nes"]), r["failure"], float(word_f1) if word_f1 else None)
    if printed_pilot:
        for rid, route in printed_pilot["owner_tesseract"].items():
            by[rid] = {p["page"]: (p["ok"], p["nes"], p["failure"], p.get("word_f1")) for p in route["pages"]}
    with OCR_SCORERS_PAGES.open(newline="") as f:
        public = Counter((r["route"], r["family"]) for r in csv.DictReader(f) if r["set"] == "public895")
    with LOGPROB_PAGES.open(newline="") as f:
        public.update((r["route"], "Sherlock logprob") for r in csv.DictReader(f) if r["set"] in ("440", "455"))
    base = by[BASELINE]
    out = []
    for r in routes:
        if r["id"] not in by:
            continue
        pp = by[r["id"]]
        pages = sorted(p for p in pp if p != UNCORRECTABLE)
        if len(pages) != 95 or UNCORRECTABLE not in pp:
            sys.exit(f"{r['id']}: ocr-pages.csv holds {len(pp)} of the 96 pages")
        ans = [p for p in pages if pp[p][0]]
        fails = Counter(pp[p][2] for p in pages if not pp[p][0])
        if set(fails) - {"transport", *MODEL_FAILURES}:
            sys.exit(f"{r['id']}: unclassified failures {dict(fails)}")
        both = [p for p in ans if base[p][0]]
        twin = PUBLIC_TWIN.get(r["id"])
        rescored = all(pp[p][3] is not None for p in pp)
        if not rescored and any(pp[p][3] is not None for p in pp):
            sys.exit(f"{r['id']}: only some of its 96 pages have word F1")
        out.append({"id": r["id"], "name": r["name"], "pages": len(pages), "answered": len(ans),
                    "nes_answered": round(100 * sum(pp[p][1] for p in ans) / len(ans), 2),
                    "strict": round(100 * sum(pp[p][1] for p in pages) / len(pages), 2),
                    "word_f1": round(100 * sum(pp[p][3] for p in pages) / len(pages), 2) if rescored else None,
                    "word_f1_answered": round(100 * sum(pp[p][3] for p in ans) / len(ans), 2) if rescored else None,
                    "transport": fails["transport"], "model": sum(fails[k] for k in MODEL_FAILURES),
                    **{k: fails[k] for k in MODEL_FAILURES},
                    "vs_baseline": bootstrap([pp[p][1] - base[p][1] for p in both], cache=cache)
                    if r["id"] != BASELINE and rescored == (base[UNCORRECTABLE][3] is not None) else None,
                    "p081": [pp[UNCORRECTABLE][0], round(100 * pp[UNCORRECTABLE][1], 2)],
                    "public_pages": public.get(twin, 0) if twin else 0})
    for rid, model in family_rerun["models"].items():
        out.append({"id": rid, "name": FAMILY_RUNS[rid][0], **model["headline"]})
    out.sort(key=lambda h: (h.get("word_f1") is None, -h["nes_answered"]))
    return {"baseline": BASELINE, "uncorrectable": UNCORRECTABLE, "rows": out}


def regions_orderfree():
    return json.loads(REGIONS_ORDERFREE.read_text()) if REGIONS_ORDERFREE.exists() else None


def handwriting():
    hw = json.loads(HANDWRITING.read_text())
    bar = hw["bar"]
    for r in hw["readers"]:
        r["passes"] = r["missed"] <= bar["missed"] and r["added"] <= bar["added"]
    return {k: hw[k] for k in ("pages", "words", "bar", "source", "readers", "reference")}


FARMSHARE_ROOT = RESULTS / "farmshare"
PRESET_NAMES = {"qwen3.5-27b": "Qwen3.5 27B", "qwen3.6-27b": "Qwen3.6 27B", "qwen3.6-27b-dyn": "Qwen3.6 27B, fp8 at load time",
                "qwen3.6-35b-a3b": "Qwen3.6 35B-A3B", "qwen3.8-27b": "Qwen3.8 27B", "glm-ocr": "GLM-OCR",
                "qwen3.5-122b-a10b": "Qwen3.5 122B-A10B",
                # truth96 runs of the 895-page open sweep's models (farmshare_truth96.py): native and pipeline routes
                # keep their own prompt, so the name says so, as on the 895
                "glm-ocr-native": "GLM-OCR (native prompt)", "lightonocr3-0.8b-native": "LightOnOCR-3 0.8B (native, image only)",
                "lightonocr3-4b-native": "LightOnOCR-3 4B (native, image only)",
                "paddleocr-vl1.5-native": "PaddleOCR-VL 1.5 (native prompt)", "qwen3.5-4b": "Qwen3.5 4B",
                "qwen3-vl-8b": "Qwen3-VL 8B", "ppocrv6-medium-pipeline": "PP-OCRv6 medium (pipeline, not a VLM)",
                "ling3-flash-vl-fp8": "Ling 3 Flash VL (publisher fp8, 4 GPUs)",
                # W46.ocr-new-open's Sherlock runs, same harness and settings (farmshare_truth96.py)
                "paddleocr-vl1.6-native": "PaddleOCR-VL 1.6 (native prompt)",
                "xiaomi-ocr-0-native": "Xiaomi-OCR-0 (native Markdown prompt)",
                "qwen3.8-27b-sherlock": "Qwen3.8 27B (Sherlock, open sweep settings)",
                "infinity-parser2-pro-native": "Infinity-Parser2-Pro (doc2md prompt, two cards)",
                "unlimited-ocr-native": "Unlimited-OCR (card prompt, boxes)",
                "nemotron-parse-2-native": "Nemotron-Parse 2.0 (card prompt, boxes)",
                # W46.ocr-family-coverage: one reader per unmeasured family, vLLM in process (family_run.py)
                "olmocr-2-7b-native": "olmOCR-2 7B (its pipeline prompt, fp8)",
                "chandra-ocr-2-native": "Chandra-2 (its OCR prompt)",
                "dots-ocr-native": "dots.ocr (layout prompt, texts in order)"}


def newsbench_table():
    """NewsBench's own score.py table as the run left it: {label: (overall, broadsheet, page)}."""
    out = {}
    for line in (FARMSHARE_ROOT / "news" / "newsbench-score.txt").read_text().splitlines():
        f = line.split()
        if len(f) == 8 and f[-1] == "15":
            out[f[0]] = tuple(float(x) for x in f[1:4])
    return out


def farmshare(op, own_routes):
    """The FarmShare runs (W41.farmshare-run and after): one L40S each unless noted, no money spent, but priced at
    OpenRouter's rate for the same model where it is too large for the Mac. Truth runs from their summary.json;
    newspaper runs from NewsBench's own scores of what each run wrote."""
    def usd(preset, tp):
        v = openrouter_price(op, preset, tp.get("mean_prompt_tokens", 0), tp.get("mean_completion_tokens", 0))
        return None if v is None else cents(v)
    entered = {spec["run"]: spec["price"] for spec in own_routes.values() if spec.get("price")}
    truth = []
    for f in sorted((FARMSHARE_ROOT / "truth").glob("*/summary.json")):
        s = json.loads(f.read_text())
        env, t = s["env"], s["throughput"]
        kv = re.search(r"--kv-cache-dtype (\S+)", env.get("FS_VLLM_ARGS", ""))
        a = s["accuracy_96"]
        truth.append({"label": s["label"], "name": PRESET_NAMES.get(env["FS_PRESET"], env["FS_PRESET"]),
                      "kv": env.get("FS_KV") or ("bf16" if kv and kv.group(1) == "auto" else (kv.group(1) if kv else "?")),
                      "gpus": t["gpus"], "nes": round(100 * a["nes"], 2), "ok": a["ok"], "n": a["n"],
                      "prior_ocr_truth": "word_f1" not in a,
                      "clippings": round(100 * s["clippings"]["nes"], 2), "per_hour": t["pages_per_hour_per_gpu"],
                      "gpu_hours_100k": round(100000 / t["pages_per_hour_per_gpu"]),  # already per GPU
                      "usd_1000": cents(run_price(op, env["FS_PRESET"], t, entered[f.parent.name]))
                                  if f.parent.name in entered else usd(env["FS_PRESET"], t)})
    truth.sort(key=lambda r: (r["prior_ocr_truth"], -r["nes"]))
    nb = newsbench_table()
    news = []
    for f in sorted((FARMSHARE_ROOT / "news").glob("*/summary.json")):
        s = json.loads(f.read_text())
        how = "DocLayout-YOLO 1280 regions, the kit's glm-ocr route" if s.get("layout") else "whole page"
        news.append({"label": s["label"], "how": how, "per_hour": s["throughput"]["pages_per_hour_per_gpu"],
                     "answered": f"{s['throughput']['ok']}/{s['throughput']['pages']}",
                     "usd_1000": usd(s["env"]["FS_PRESET"], s["throughput"])})
    for f in sorted((FARMSHARE_ROOT / "news-layout").glob("*/timing.json")):
        s = json.loads(f.read_text())
        news.append({"label": s["label"], "how": {"doclayout_yolo": "DocLayout-YOLO regions",
                                                   "paddlex": "PP-DocLayout regions"}[s["detector"]] + " (fs_news_layout.py)",
                     "per_hour": s["pages_per_hour_per_gpu"], "answered": f"{s['ok']}/{s['pages']}",
                     "usd_1000": None})  # timing.json records no tokens
    for r in news:
        preset = re.sub(r"-\d+(-(doclayout_yolo|paddlex))?$", "", r["label"])
        r["name"] = PRESET_NAMES.get(preset, preset)
        r["fits_mac"] = re.sub(r"-dyn$", "", preset) not in op["models"]
        if r["label"] not in nb:
            sys.exit(f"no NewsBench score for {r['label']}: rerun score.py into newsbench-score.txt")
        r["overall"], r["broadsheet"], r["page"] = nb[r["label"]]
    news.sort(key=lambda r: -r["overall"])
    refs = [{"label": k, "overall": nb[k][0], "broadsheet": nb[k][1], "page": nb[k][2]}
            for k in ("ll-doclayout-pvl", "glm-ocr-doclayout", "ll-doclayout-glm", "gpt-5.6-luna-paddlex",
                      "gpt-5.6-luna-wholepage") if k in nb]
    bulk_f = FARMSHARE_ROOT / "bulk" / "summary.json"
    bulk = json.loads(bulk_f.read_text()) if bulk_f.exists() else None
    if bulk:  # the Qwen3.6 27B pilot; its tokens are per page in pages.csv
        with (FARMSHARE_ROOT / "bulk" / "pages.csv").open(newline="") as f:
            bp = list(csv.DictReader(f))
        mean = lambda k: sum(int(r[k] or 0) for r in bp) / len(bp)
        per = openrouter_price(op, "qwen3.6-27b", mean("prompt_tokens"), mean("completion_tokens"))
        bulk.update(usd_1000=cents(per), usd_total=cents(per * len(bp) / 1000))
    return {"truth": truth, "news": news, "news_reference": refs, "bulk": bulk}


def public(family_rerun):
    """The reference routes on the frozen public strata, by stratum: corpus/routes.py's routes.csv and the paired
    comparison. None until the routes have run."""
    f = PUBLIC / "routes.csv"
    if not f.exists():
        return None
    num = lambda v: None if v in ("", None) else float(v)
    with f.open(newline="") as fh:
        rows = [{k: (v if k in ("route", "stratum") else num(v)) for k, v in r.items()} for r in csv.DictReader(fh)]
    manifest = [json.loads(l) for l in (PUBLIC / "manifest.jsonl").read_text().splitlines()]
    reference = [json.loads(l) for l in (PUBLIC / "manifest-reference-440.jsonl").read_text().splitlines()]
    reference_keys = {(m["source"], m["page_id"]) for m in reference}
    strata = {}
    for m in manifest:
        s = strata.setdefault(m["stratum"], {"pages": 0, "reference_pages": 0, "sources": set(), "script": m["script"]})
        s["pages"] += 1
        s["reference_pages"] += (m["source"], m["page_id"]) in reference_keys
        s["sources"].add(m["source"])
    spec = PUBLIC / "specialists.csv"   # W43.script-specialists: corpus/specialists.py report
    specialists = None
    if spec.exists():
        with spec.open(newline="") as fh:
            specialists = [{k: (v if k in ("route", "stratum", "contaminated") else num(v)) for k, v in r.items()}
                           for r in csv.DictReader(fh)]
    fs = PUBLIC / "farmshare.csv"
    farmshare_rows = []
    if fs.exists():
        with fs.open(newline="") as fh:
            farmshare_rows = [{k: (v if k in ("route", "stratum") else num(v)) for k, v in r.items()}
                              for r in csv.DictReader(fh)]
    churro_ov = None
    if CHURRO_OVERLAP.exists():
        co = json.loads(CHURRO_OVERLAP.read_text())
        churro_ov = {
            "churro_test_pages": co["churro_test_pages"],
            "bench_pages": co["bench_pages"],
            "overlap_895": co["overlap_unique_bench_pages"],
            "overlap_440": co["overlap_in_440"],
            "overlap_455": co["overlap_in_455"],
            "exact_bytes": co["overlap_by_match_kind"]["exact_bytes"],
            "perceptual": co["overlap_by_match_kind"]["perceptual"],
            "by_stratum": {st: row["overlap_pages"] for st, row in co["by_stratum"].items() if row["overlap_pages"]},
            "report": "bench-corpus/churro-overlap.md",
        }
    inkling = PUBLIC / "inkling-2-hosted-pilot.json"
    colab = PUBLIC / "colab-model-sweep-pilot.json"
    reading_followups = json.loads((PUBLIC / "colab-benchmark-gaps-20261129.json").read_text())
    newspaper_crop = PUBLIC / "paddleocr-newspaper-crop-pilot.json"
    extension = extension_manifest.read(PUBLIC / extension_manifest.NAME, manifest, complete=True)
    counts = Counter(row["stratum"] for row in extension)
    scores = []
    for path in sorted(PUBLIC.glob("ext-*.json")):
        for row in json.loads(path.read_text())["rows"]:
            if row.get("eligibility") == "recall-diagnostic":
                continue
            sid = row["stratum"]
            if sid not in counts or row["pages"] != counts[sid]:
                raise ValueError(f"{path.name}: score outside active extension draw {sid}")
            scores.append(row)
    return {"rows": rows, "farmshare": farmshare_rows,
            "paired": json.loads((PUBLIC / "routes-paired.json").read_text()),
            "strata": {k: {**v, "sources": sorted(v["sources"])} for k, v in sorted(strata.items())},
            "extension_coverage": extension_manifest.coverage(extension),
            "extension_scores": scores,
            "specialists": specialists, "open_sweep": open_sweep(num, family_rerun), "churro_overlap": churro_ov,
            "inkling_pilot": json.loads(inkling.read_text())["summary"] if inkling.exists() else None,
            "colab_model_sweep_pilot": json.loads(colab.read_text())["summary"] if colab.exists() else None,
            "reading_followups": reading_followups,
            "newspaper_crop_pilot": json.loads(newspaper_crop.read_text()) if newspaper_crop.exists() else None}


def open_sweep(num, family_rerun):
    """The FarmShare open-model sweep on all 895 frozen pages (corpus/farmshare_expanded_report.py --name
    open-sweep-20261019), with its receipts from data/open-sweep-20261019.json. A review baseline, nothing adopted."""
    f = PUBLIC / "open-sweep-20261019.csv"
    if not f.exists():
        return None
    with f.open(newline="") as fh:
        rows = [{k: (v if k in ("route", "mode", "subset", "stratum") else num(v)) for k, v in r.items()}
                for r in csv.DictReader(fh)]
    meta = json.loads((PUBLIC / "open-sweep-20261019.json").read_text())
    receipts = json.loads(OPEN_SWEEP.read_text())
    if set(receipts["routes"]) != {r["route"] for r in rows}:
        sys.exit("open-sweep receipts and scores name different routes")
    routes, not_scored, later = dict(receipts["routes"]), list(receipts["not_scored"]), []
    for name in OPEN_SWEEP_LATER:  # later runs of new readers through the same harness, on the same manifests
        with (PUBLIC / f"{name}.csv").open(newline="") as fh:
            more = [{k: (v if k in ("route", "mode", "subset", "stratum") else num(v)) for k, v in r.items()}
                    for r in csv.DictReader(fh)]
        m = json.loads((PUBLIC / f"{name}.json").read_text())
        rc = json.loads((HERE / "data" / f"{name}.json").read_text())
        if name == "family-coverage-20261126":
            for key in ("manifest_sha256", "base_sha256"):
                if family_rerun[key] != m[key]:
                    sys.exit("MinerU rerun was scored on other manifests than the family sweep")
            more += family_rerun["mineru_sweep"]
        if m["manifest_sha256"] != meta["manifest_sha256"] or m["base_sha256"] != meta["base_sha256"]:
            sys.exit(f"{name} was scored on other manifests than the open sweep")
        if set(rc["routes"]) != {r["route"] for r in more} or set(rc["routes"]) & set(routes):
            sys.exit(f"{name}: receipts and scores name different routes, or reuse an open-sweep route")
        rows += more
        routes.update(rc["routes"])
        not_scored += rc["not_scored"]
        later.append(rc["hardware"])
    return {"rows": rows, "coverage": meta["coverage"], "manifest_sha256": meta["manifest_sha256"],
            "routes": routes, "not_scored": not_scored, "status": receipts["status"],
            "hardware": " ".join([receipts["hardware"], *("Rows marked Sherlock: " + h for h in later)])}


SCORER_FIELDS = ("route", "family", "n", "ok", "nes", "nes_answered", "added_rate", "rewritten_rate", "cmer",
                 "nb_overall", "nb_bowF1", "nb_gap", "suspect_rate", "suspect_precision", "suspect_recall",
                 "order_edit", "order_pages", "markup_pages", "markup_mean_lift")


# A route whose public run stopped short of the 895 by an owner call: its row there is a partial sample.
PARTIAL_PUBLIC = {"gemma3-12b-mlx4": "a partial sample: 280 of the 895, every stratum and source; collection stopped "
                                     "by the owner on 2026-11-26 (segbench-results/ocr-gemma3-12b.md)"}


def ocr_scorers():
    """The review's scorer additions per route on the 96 and on the 895 (whole sets only; the strata stay in the
    report), and the altered-word probe. None until ocr_rescore.py has run."""
    if not OCR_SCORERS.exists():
        return None
    d = json.loads(OCR_SCORERS.read_text())
    out = {s: sorted(({k: r.get(k) for k in SCORER_FIELDS} for r in d["summary"]
                      if r["set"] == s and r["stratum"] == "all" and r["ok"]), key=lambda r: -r["nes"])
           for s in ("owner96", "public895")}
    churro_ov = json.loads(CHURRO_OVERLAP.read_text()) if CHURRO_OVERLAP.exists() else None
    for r in out["public895"]:
        notes = []
        if PARTIAL_PUBLIC.get(r["route"]):
            notes.append(PARTIAL_PUBLIC[r["route"]])
        if churro_ov and (r["route"].startswith("gemini") or "churro" in r["route"]):
            if r["n"] == churro_ov["bench_pages"]:
                cnt, tot = churro_ov["overlap_unique_bench_pages"], churro_ov["bench_pages"]
            elif r["n"] == churro_ov["bench_440_pages"]:
                cnt, tot = churro_ov["overlap_in_440"], churro_ov["bench_440_pages"]
            else:
                cnt, tot = None, None
            if cnt is not None:
                why = "; CHURRO-DS truths cleaned with Gemini 2.5 Pro" if r["route"].startswith("gemini") else ""
                notes.append(f"CHURRO-DS test image overlap: {cnt}/{tot} pages{why} (churro-overlap.md)")
        r["note"] = "; ".join(notes) if notes else None
    if HYDROGEN_PUBLIC.exists():
        public_run = json.loads(HYDROGEN_PUBLIC.read_text())["public_895"]
        out["hydrogen_public"] = public_run
        out["public895"].append(dict.fromkeys(SCORER_FIELDS) | {
            "route": "Gemini 4 Hydrogen (Low)", "family": "Antigravity subscription",
            "n": public_run["pages"], "ok": public_run["read"],
            "nes": public_run["strict_nes"], "nes_answered": public_run["answered_nes"],
            "note": "Strict NES. See the measurement card below.",
        })
    if GPT_SUBSCRIPTION_OCR_FULL.exists():
        full = json.loads(GPT_SUBSCRIPTION_OCR_FULL.read_text())["public"]
        sol = full["routes"]["gpt"]
        out["public895"].append(dict.fromkeys(SCORER_FIELDS) | {
            "route": "GPT-6.2 Sol (low)", "family": "ChatGPT subscription",
            "n": sol["attempted"], "ok": sol["answered"],
            "nes": sol["strict_nes"], "nes_answered": sol["answered_nes"],
            "note": "Strict NES. See the full public comparison and measurement card.",
        })
    if GPT_LUNA_OCR.exists():
        luna = json.loads(GPT_LUNA_OCR.read_text())["sets"]["895"]["routes"]["gpt"]
        out["public895"].append(dict.fromkeys(SCORER_FIELDS) | {
            "route": "GPT-6 Luna (low)", "family": "ChatGPT subscription",
            "n": luna["attempted"], "ok": luna["answered"],
            "nes": luna["strict_nes"], "nes_answered": luna["answered_nes"],
            "note": "See the matched Luna comparison and measurement card.",
        })
    out["public895"].sort(key=lambda row: -row["nes"])
    out["chaos"] = json.loads(CHAOS.read_text()) if CHAOS.exists() else None
    if TRUTH_BIAS.exists():
        tb = json.loads(TRUTH_BIAS.read_text())
        keep = ("route", "family", "pages", "agreed_acc", "agreed_acc_joined", "adjudicated_acc")
        out["truth_bias"] = {"truth": tb["truth"], "reference": tb["reference"], "sheet": tb["sheet"],
                             "routes": [{**{k: r[k] for k in keep},
                                         "lead_agreed_joined": (r.get("lead") or {}).get("lead_agreed_joined")}
                                        for r in tb["split"]]}
        if TRUTH_BIAS_SCORE.exists():
            out["truth_bias"]["score"] = json.loads(TRUTH_BIAS_SCORE.read_text())["summary"]
    if HANDS_RESCORE.exists():
        hr = json.loads(HANDS_RESCORE.read_text())
        out["hands_rescore"] = {"lead": hr["lead"], "sheet": hr["sheet"], "controls": hr["controls"],
                                "changed": len(hr["changed_pages"]), "routes": hr["routes"],
                                "paired": {k: v["after"] for k, v in hr["paired"].items()},
                                # W46.ocr-audit-report-fix: the "either / can't tell" places and the leads they hold
                                "unresolved": {"places": sum(len(v) for v in hr["unresolved"]["places"].values()),
                                               "pages": len(hr["unresolved"]["pages"]),
                                               **hr["unresolved"]["summary"]}}
    if TRUTH_JPEG.exists():
        tj = json.loads(TRUTH_JPEG.read_text())
        out["truth_jpeg"] = {"pages": tj["pages"], "routes": {k: {f: v for f, v in r.items() if f != "per_page"}
                                                              for k, r in tj["routes"].items()}}
    return out


def rerun_noise():
    """Each rerun route's three readings of the 96: the run means, their spread, the run-to-run paired differences and
    the tie threshold. The per-page scores stay in the report. None until ocr_rerun_noise.py report has run."""
    if not RERUN_NOISE.exists():
        return None
    d = json.loads(RERUN_NOISE.read_text())
    return {"routes": {k: {f: v for f, v in r.items() if f != "pages_detail"} for k, r in d["routes"].items()},
            "gateway_cost_estimate": d["gateway_cost_estimate"]}


def logprob():
    """W46.ocr-logprob: per route and page set, AUC of each signal against an answered page under 90 NES (part 5's
    poor reading), and on the 455 the NES with the riskiest 20% sent to the escalation route. None until it has run."""
    if not LOGPROB.exists():
        return None
    d = json.loads(LOGPROB.read_text())
    names = {"lightonocr-3-4b-mlx8": "LightOnOCR-3 4B, Mac 8-bit", "qwen3.5-9b-mlx4": "Qwen3.5-9B, Mac 4-bit",
             "lightonocr3-4b": "LightOnOCR-3 4B, Sherlock", "qwen3.5-9b": "Qwen3.5-9B, Sherlock"}
    sigs = ("first", "mean", "min_k", "low_share", "length", "disagreement")
    rows, budget = [], []
    for k, r in d["routes"].items():
        if "auc_answered" not in r:
            continue
        for s in ("96", "455", "440"):
            a = r["auc_answered"].get(s, {}).get("nes<90")
            if a:
                rows.append({"route": names.get(k, k), "set": s, "poor": a["poor"], "answered": a["answered"],
                             **{g: a[g] for g in sigs}})
        c = r.get("cascade")
        if c:
            t = c["mean"]["test_455"]
            budget.append({"route": names.get(k, k), "first": t["first_nes"], "all": t["all_nes"],
                           "oracle": t["oracle_at_20pct"],
                           **{g: c[g]["test_455"]["nes_at_20pct"]
                              for g in ("mean", "fail+mean", "length", "disagreement", "failure")}})
    return {"escalation_route": d["escalation_route"], "rows": rows, "budget": budget}


def postread():
    """W46.post-read-quality-flag: per reader, image set and signal, the cross-validated share of poor readings caught
    and of good readings flagged at a 5% false-alarm ceiling, and the app's Vision rule. None until it has run."""
    if not POSTREAD.exists():
        return None
    d = json.loads(POSTREAD.read_text())
    names = {"lightonocr-3-4b-mlx8": "LightOnOCR-3 4B, Mac 8-bit", "qwen3.5-9b-mlx4": "Qwen3.5-9B, Mac 4-bit",
             "gemini3.7-flash": "Gemini 3.7 Flash, gateway", "vision": "Apple Vision"}
    shown = {"conf": "own confidence", "vs vision, typed": "against Vision, handwriting skipped"}
    sets = {"96": "the 96, plain", "ladder": "ladder, 528"}
    rows = []
    for s, readers in d["sets"].items():
        if s not in sets:
            continue
        for k, sigs in readers.items():
            for g, e in sigs.items():
                if g in shown:
                    cv = e["crossval"]
                    rows.append({"reader": names[k], "set": sets[s], "signal": shown[g], "auc": e["auc"],
                                 "poor": e["in_sample"]["poor"], "good": e["in_sample"]["good"],
                                 "failed": e["in_sample"]["failed"], "hit_rate": cv["hit_rate"], "fa_rate": cv["fa_rate"]})
    a = d["app_rule"]
    rule = {"flag_below": a["flag_below"], "hits_96": a["96"]["hits"], "poor_96": a["96"]["poor"],
            "fa_96": a["96"]["false_alarms"], "good_96": a["96"]["good"], "hits_lad": a["ladder_defects"]["hits"],
            "poor_lad": a["ladder_defects"]["poor"], "fa_lad": a["ladder_defects"]["false_alarms"],
            "good_lad": a["ladder_defects"]["good"]}
    app_readers = list(d["app_readers"].values())
    for e in app_readers:
        cv = e["crossval"]
        status = "the app's cut" if e["in_app"] else "candidate cut"
        rows.append({"reader": e["label"] + (", Mac" if e["route"][0] == "local" else ", OpenRouter"
                                             if e["route"][0] == "openrouter" else ""),
                     "set": "the 96 + ladder defects" if "damaged" in e["measured_on"] else "the 96, plain",
                     "signal": "against Vision, " + status, "auc": e["auc"],
                     "poor": e["in_sample"]["poor"], "good": e["in_sample"]["good"],
                     "failed": e["in_sample"]["failed"], "hit_rate": cv["hit_rate"], "fa_rate": cv["fa_rate"]})
    newspapers = {}
    # W49.proc-read-flag-newspaper: newspaper pages read in regions, every region reader pooled
    if POSTREAD_NEWS.exists():
        n = json.loads(POSTREAD_NEWS.read_text())
        pooled = n["pooled"]["region"]
        newspapers["region"] = {"coverage": n["app_baseline"]["region"]["coverage"],
                                "cut": n["recommended"]["cut"],
                                "strict": n["recommended"]["strict label"]["in_sample"]}
        for g, label in (("strict", "against Vision's whole page"), ("crops", "against Vision on the same regions")):
            e = pooled[g]
            rows.append({"reader": f"{n['counts']['region']['systems']} region readers, pooled",
                         "set": "15 L9 scans, region answers", "signal": label + " (refitted)", "auc": e["auc"],
                         "poor": e["in_sample"]["poor"], "hit_rate": e["crossval"]["hit_rate"],
                         "fa_rate": e["crossval"]["fa_rate"]})
    # W49.proc-read-flag-newspaper-app: the shipped region cut, unchanged, on the app's own masked plan images
    if POSTREAD_NEWS_APP.exists():
        n = json.loads(POSTREAD_NEWS_APP.read_text())
        rows.append({"reader": "PaddleOCR-VL 1.6, Mac partition", "set": "15 L9 scans, the app's plan images",
                     "signal": f"against Vision on the same plan images (cut {n['cut']}, not refitted)", "auc": None,
                     "poor": n["poor"], "good": n["good"], "hit_rate": n["caught"] / n["poor"] if n["poor"] else None,
                     "fa_rate": n["false_alarm_rate"]})
    # W49.proc-read-flag-newspaper-whole: newspaper scans read whole, every whole-page reader pooled
    if POSTREAD_NEWS_WHOLE.exists():
        n = json.loads(POSTREAD_NEWS_WHOLE.read_text())
        baseline = n["app_baseline"]
        newspapers["whole"] = {"baseline": baseline["baseline"], "coverage": baseline["coverage"],
                               "good_flagged": sum(r["false_alarms"] for r in baseline["by_reader"].values()),
                               "cut": n["recommended"]["cut"], "strict": n["recommended"]["poor"]["in_sample"],
                               "content": n["recommended"]["poor_orderfree"]["in_sample"]}
        for g, label in (("whole nes", "against Vision's whole page"),
                         ("tiles 3x3 bow", "against Vision on 3 x 3 tiles, order-free")):
            e = n["pooled"]["poor"][g]
            rows.append({"reader": f"{n['counts']['systems']} whole-page readers, pooled",
                         "set": "15 L9 scans, whole-page answers", "signal": label + " (refitted)", "auc": e["auc"],
                         "poor": e["in_sample"]["poor"], "hit_rate": e["crossval"]["hit_rate"],
                         "fa_rate": e["crossval"]["fa_rate"]})
    # W49.proc-read-flag-newspaper-whole-app: the shipped whole-page cut, unchanged, on the app's own tiles
    if POSTREAD_NEWS_WHOLE_APP.exists():
        n = json.loads(POSTREAD_NEWS_WHOLE_APP.read_text())
        p = n["pooled"]
        rows.append({"reader": f"{len(n['by_system'])} whole-page readers, pooled", "set": "15 L9 scans, the app's tiles",
                     "signal": f"against Vision on the app's 3 x 3 tiles, order-free (cut {n['cut']}, not refitted)",
                     "auc": None, "poor": p["poor"], "good": p["good"], "hit_rate": p["hit_rate"], "fa_rate": p["fa_rate"]})
    # W46.newspaper-whole-27b-tiles: the same cut on Qwen3.6 27B's own readings, read on the app's deployed route
    if POSTREAD_NEWS_WHOLE_27B.exists():
        n = json.loads(POSTREAD_NEWS_WHOLE_27B.read_text())
        p = n["pooled"]
        rows.append({"reader": "Qwen3.6 27B (OpenRouter chutes/fp8, the app's route)", "set": "15 L9 scans, the app's tiles",
                     "signal": f"against Vision on the app's 3 x 3 tiles, order-free (cut {n['cut']}, not refitted)",
                     "auc": None, "poor": p["poor"], "good": p["good"], "hit_rate": p["hit_rate"], "fa_rate": p["fa_rate"]})
    rule["readers_shipped"] = sum(e["in_app"] for e in app_readers)
    rule["readers_qualifying"] = sum(e["ships"] for e in app_readers)
    rule["readers_fitted"] = len(app_readers)
    return {"rows": rows, "app_rule": rule, "newspapers": newspapers}


def ppocrv6_hands(sweep):
    """W46.ocr-ppocrv6-hands: kraken's PP-OCRv6 medium on kraken blla lines and on Apple Vision's line boxes (and
    Vision's own text of those lines), on the public L1-L3 and the owner's hand and mixed pages, and its fine-tunes on
    one hand. Only the item's own routes are kept; the comparators are on the page already. Their L1-L3 figures in the
    result must equal the open sweep's, which is what lets the line routes join that table's stratum rows."""
    if not PPOCRV6_HANDS.exists():
        return None
    d = json.loads(PPOCRV6_HANDS.read_text())
    if sweep:
        at = {(r["route"], r["stratum"]): r["nes"] for r in sweep["rows"] if r["subset"] == "full895"}
        for r in d["public"]:
            for s, v in r["strata"].items():
                if (r["route"], s) in at and abs(v / 100 - at[(r["route"], s)]) > 1e-6:
                    sys.exit(f"ocr-ppocrv6-hands.json's {r['route']} {s} ({v:.2f}) is not the open sweep's")
    ours = lambda rows: [r for r in rows if r["route"] in PPOCRV6_HANDS_ROUTES]
    public_rows = [{"route": r["route"], "n": r["n"], "nes": r["nes"], "strata": r["strata"], "empty": r["empty"]}
                   for r in ours(d["public"])]
    owner_rows = [{"route": r["route"], "n": r["n"], "nes": r["nes"], "hand": d["owner_hand"][r["route"]],
                   "mixed": d["owner_mixed"][r["route"]], "empty": r["empty"]} for r in ours(d["owner"])]
    pairs = []
    for setname, pp in (("public", d["public_pairs"]), ("owner", d["owner_pairs"])):
        seen = set()
        for k, v in pp.items():
            a, b = k.split(" vs ")
            if (b, a) in seen:  # the same pair the other way round
                continue
            seen.add((a, b))
            pairs.append({"set": setname, "a": a, "b": b, **{f: v[f] for f in ("n", "delta", "lo", "hi", "p")}})
    return {"public": public_rows, "owner": owner_rows, "pairs": pairs, "tunes": d["tunes"],
            "tune_pairs": d.get("tune_pairs", []), "kit_recommendation": d.get("kit_recommendation", ""), "sets": d["sets"],
            "line_pairs": d["pairs"],  # the per-page guard lists stay in the report
            "timing": {g: {k: v for k, v in t.items() if isinstance(v, dict)} for g, t in d["timing"].items()}}


def postcorrect():
    """W46.ocr-postcorrect: Qwen3.6-27B correcting cheap readings in the NES 70-90 band, with the image and text only,
    beside the same model's own reading; the easy pages are the abstention check. None until it has run."""
    if not POSTCORRECT.exists():
        return None
    d = json.loads(POSTCORRECT.read_text())
    names = {"apple-vision": "Apple Vision", "lightonocr-3-4b-mlx8": "LightOnOCR-3 4B, Mac", "qwen3-vl-8b": "Qwen3-VL 8B",
             "gemini3.5-flash-lite": "Gemini 3.5 Flash-Lite", "glm-ocr": "GLM-OCR", "lightonocr3-4b": "LightOnOCR-3 4B",
             "all": "All readers"}
    by = {(g["set"], g["kind"], g["route"], g["arm"]): g for g in d["summary"]}
    rows = []
    for (s, k, route, arm), g in by.items():
        if arm != "image":
            continue
        t = by[(s, k, route, "text")]
        rows.append({"set": "the 96" if s == "owner96" else "public 895", "kind": k, "route": names.get(route, route),
                     "n": g["n"], "before": g["nes_before"], "image": g["nes_guard"], "trim": g["nes_trim"],
                     "text": t["nes_after"], "worse": g["worse_guard"], "worse_text": t["worse"],
                     "direct": g["nes_direct"]})
    return {"corrector": d["corrector"], "rows": rows,
            "intervals": {k: {a: [v["mean"], v["lo"], v["hi"]] for a, v in iv.items()}
                          for k, iv in d["intervals"].items() if k.count("/") == 1}}


def layout_order():
    """W46.layout-order's summaries (the per-page rows stay in the result file). None until it has run."""
    if not LAYOUT_ORDER.exists():
        return None
    d = json.loads(LAYOUT_ORDER.read_text())
    lo = {"guard": d["guard"], "sources": d["sources"], **{k: d[k]["summary"] for k in ("bench_lines", "bench_regions", "l9")},
          **layout_order_marks(), **layout_order_pp()}
    if LAYOUT_ORDER_LR.exists():  # one more orderer, rerun beside the others on the same boxes (W46.licence-freed-sweep)
        lr = json.loads(LAYOUT_ORDER_LR.read_text())
        for k in ("bench_lines", "bench_regions", "l9"):
            lo[k]["layoutreader"] = lr[k]["summary"]["layoutreader"]
    return layout_order_paid(lo)


def layout_order_pp():
    """W46.layout-order-newspapers-pp: every orderer on PP-DocLayoutV3's own L9 regions, over the Vision lines inside
    them, with each arm's paired tau difference from the native order."""
    if not LAYOUT_ORDER_PP.exists():
        return {}
    return {"l9_pp": json.loads(LAYOUT_ORDER_PP.read_text())["summary"]["own"]}


def layout_order_paid(lo):
    """W46.layout-order-paid: Gemini's own blocks in its own order, one more row in each ordering table, with its
    cost and rerun floor for the notes. ``lo`` unchanged until it has run."""
    if not LAYOUT_ORDER_PAID.exists():
        return lo
    d = json.loads(LAYOUT_ORDER_PAID.read_text())
    native = lambda s: {g: {k: v for k, v in c.items() if k != "paired"} for g, c in d[s]["summary"]["gemini/native"].items()}
    lo["bench_regions"]["gemini_native"] = native("bench")
    lo["l9"]["gemini_native"] = native("l9")
    if "owner96" in lo:
        base = "yolo/app_regions"
        lo["owner96"]["summary"]["gemini/native"] = {
            g: {**{k: v for k, v in c.items() if k != "paired"},
                "paired_vs_default": c["paired"][base] and {"tau_diff": c["paired"][base]["diff"], "ci": c["paired"][base]["ci"]}}
            for g, c in d["owner"]["summary"]["gemini/native"].items()}
    r = d["rerun"]
    lo["gemini"] = {"cost": round(d["usage"]["all"]["charged"], 2),
                    "rerun": {k: {"tau": r[k].get("tau"), "abs": r[k]["mean_abs_page_diff"],
                                  "diff": r[k]["first_minus_rerun"]["diff"], "ci": r[k]["first_minus_rerun"]["ci"]}
                              for k in ("owner", "l9", "bench_multi")}}
    return lo


def layout_order_marks():
    """W46.layout-order-marks: ordering on the 96 owner pages, and the share of owner-core marks each stream keeps."""
    if not LAYOUT_ORDER_MARKS.exists():
        return {}
    d = json.loads(LAYOUT_ORDER_MARKS.read_text())
    m = d["marks"]["summary"]
    share = lambda arm: f'{m[arm]["all"]["reached"]} ({100 * m[arm]["all"]["share"]:.0f}%)'
    return {"owner96": {"summary": d["owner96"]["summary"]},
            "marks": {"of": m["vision-lines"]["all"]["of"], "vision": share("vision-lines"),
                      "yolo_filter": share("yolo-app-filter"), "yolo_pics": share("yolo-pictures-kept"), "pp": share("pp-any"),
                      **marks_detect()}}


def marks_detect():
    """W46.marks-detect & W46.marks-detect-own: public and own-page fine-tuned YOLO11m recall on the core."""
    if not MARKS_DETECT.exists():
        return {}
    raw = json.loads(MARKS_DETECT.read_text())
    d = raw.get("yolo")
    if not d:
        return {}
    cell = lambda r, p: f'{r["found"]} ({100 * r["rate"]:.0f}%, interval {100 * r["ci"][0]:.0f}-{100 * r["ci"][1]:.0f}) at {100 * p:.0f}% precision'
    a = d["score"]["hit"]["all"]
    low = d["sweep"][0]["hit"]
    out = {"detector": cell(a["recall"], a["precision"]), "detector_low": cell(low["recall"], low["precision"])}
    own = raw.get("yolo-own")
    if own:
        oa = own["score"]["hit"]["all"]
        olow = own["sweep"][0]["hit"]
        out["detector_own"] = cell(oa["recall"], oa["precision"])
        out["detector_own_low"] = cell(olow["recall"], olow["precision"])
    return {**out, **mixed_route()}


MIXED_READERS = {"lighton": "LightOnOCR-3 4B", "vision": "Apple Vision", "glm": "GLM-OCR", "qwen27": "Qwen3.6-27B"}
MIXED_PREFLAGGED = {"qwen27"}   # mixed_route.PREFLAGGED


def mixed_route():
    """W46.mixed-route: each reader's marks read (NES >= 0.8) given the whole page and given the owner's box."""
    if not MIXED_ROUTE.exists():
        return {}
    d = json.loads(MIXED_ROUTE.read_text())
    rows = []
    for key, name in MIXED_READERS.items():
        w, b = d["whole"].get(key, {}), d["region"].get(f"{key}/oracle")
        if "read" not in w or b is None:
            continue
        row = f'{name} {w["read"]} of {w["n"]} given the whole page, {b["read"]} from the owner\'s box'
        u = d.get("two_pass", {}).get(f"{key}/oracle")   # W46.marks-two-pass: either reading, the two-pass ceiling
        if u:
            row += f', {u["union"]} from either reading'
        if key in MIXED_PREFLAGGED and "by_core" in w:   # MRK-1: it chose the B-core, so not ranked on all 35
            wa, ba = w["by_core"]["A-core"], b["by_core"]["A-core"]
            row += (f' (not ranked: it pre-flagged the pages of {w["by_core"]["B-core"]["n"]} of them; on the other '
                    f'{wa["n"]}, {wa["read"]} and {ba["read"]}, too few to rank)')
        rows.append(row)
    out = {"mixed_read": "; ".join(rows)} if rows else {}
    if MIXED_BANDS.exists():
        out.update(mixed_bands(json.loads(MIXED_BANDS.read_text())))
    return out


def mixed_bands(d):
    """W46.mixed-route-bands: the mixed share by handwriting band, and what a handwriting reader does to typed text."""
    share = lambda h: f'{100 * d["share"][h]["share"]:.0f}% ({100 * d["share"][h]["ci"][0]:.0f}-{100 * d["share"][h]["ci"][1]:.0f}%)'
    body = d["body"]["routes"]
    typed = lambda r: body[r]["typed"]
    diff = lambda r: (f'{100 * typed(r)["minus_vision"]:+.1f} ({100 * typed(r)["minus_vision_ci"][0]:+.1f} to '
                      f'{100 * typed(r)["minus_vision_ci"][1]:+.1f})')
    return {"mixed_bands": (f'Mixed pages are an estimated {share("signature")} of the bulk-pilot draw, '
                            f'{share("few")} with more than a signature, initials or a date; on the 96\'s '
                            f'{typed("apple-vision")["pages"]} typed and printed pages, body NES against Apple Vision is '
                            f'LightOnOCR-3 4B {diff("lightonocr-3-4b-mlx8")}, GLM-OCR {diff("glm-ocr")}, '
                            f'Qwen3.6-27B {diff("qwen3.6-27b")} points')}


LAYOUT_PHOTO_ARMS = {"yolo_appsort": "DocLayout-YOLO regions, the app's sort", "heron": "docling-layout-heron regions",
                     "vision_doc": "Apple Vision document regions"}  # the rest of its bench arms are W46.ocr-regions' rows


def layout_photo_chart_routes(data, kinds, op):
    """W46.layout-photo's new GLM-OCR crop arms on the 96, priced as region_chart_routes prices GLM-OCR's."""
    if data is None:
        return []
    out = []
    for arm, label in LAYOUT_PHOTO_ARMS.items():
        groups = [("overall", "the 96"), *((k, "kind:" + k) for k in kinds)]
        overall = data["bench"]["the 96"][arm]
        price = openrouter_price(op, "glm-ocr", overall["prompt_tokens"] / overall["n"],
                                 overall["completion_tokens"] / overall["n"])
        out.append({"id": f"layout-photo-glm-ocr-{arm}", "name": "GLM-OCR · " + label, "panel": "farmshare",
                    "cluster": "Sherlock", "std": cents(price) if price is not None else 0.0, "batch": None,
                    "free_cluster": price is None, "machine": "one NVIDIA L40S per job",
                    "hw": {"photos_per_hour": None, "gpu_hours_per_100k": None},
                    "scores": {key: [round(100 * data["bench"][g][arm]["nes"], 2), data["bench"][g][arm]["ok"],
                                     data["bench"][g][arm]["n"]] for key, g in groups}})
    return out


def layout_photo(data):
    """W46.layout-photo's table: each detector's GLM-OCR NES by photographed condition and on the bench groups."""
    if data is None:
        return None
    cell = lambda e, k=None: {"nes": e["nes"], "ok": e["ok"], "n": e["n"],
                              **({"d": [e[k]["delta"], e[k]["lo"], e[k]["hi"]]} if k and k in e else {})}
    return {"real5": {c: {a: cell(e, "vs_scan") for a, e in arms.items()} for c, arms in data["real5"].items()},
            "staged": {c: {a: cell(e, "vs_raw") for a, e in arms.items()} for c, arms in data["staged"].items()},
            "bench": {g: {a: cell(e, "vs_whole") for a, e in data["bench"][g].items()}
                      for g in ("L9", "L4", "the 96", "handwritten")},
            "gpu_hours": data["meta"]["gpu_hours_reading"], "caps": data["meta"]["caps"]}


def layout_photo_news():
    """W46.layout-photo-newspapers: the app's newspaper plans on 19 photographed clippings, provisional model-agreed truth."""
    if not LAYOUT_PHOTO_NEWS.exists():
        return None
    d = json.loads(LAYOUT_PHOTO_NEWS.read_text())
    keep = ("n", "nes", "recall", "precision", "fallbacks", "capped", "requests", "seconds")
    vs = {k.split("|")[0]: [100 * d["paired"][k]["nes"][x] for x in ("delta", "lo", "hi")]
          for k in ("pp|whole", "yolo|whole", "routed|whole")}
    out = {"arms": {a: {k: e[k] for k in keep} for a, e in d["arms"].items()}, "vs_whole": vs,
            "pp_vs_yolo": [100 * d["paired"]["pp|yolo"]["nes"][x] for x in ("delta", "lo", "hi")]
            if "pp|yolo" in d["paired"] else None,
            "pages": d["pages"], "kind_newspapers": d["plans"]["pp"]["kind_newspapers"]}
    if NEWSPAPER_QUAD_FALLBACK.exists():
        fallback = json.loads(NEWSPAPER_QUAD_FALLBACK.read_text())["clippings"]
        if fallback.get("confidence_decode") == "app upright thumbnail":
            out["quad_fallbacks"] = fallback["app_fallbacks"]
            out["quad_fallbacks_below_confidence"] = sum(not row["passes_confidence"] for row in fallback["fails"])
    return out


def newspaper_shape():
    """W46.p24-newspaper-shape-false-positives: the pages wrongly called newspapers, read whole and in regions with Vision."""
    if not NEWSPAPER_SHAPE.exists():
        return None
    from statistics import median
    rows = json.loads(NEWSPAPER_SHAPE.read_text())["pages"]
    read = [r for r in rows if "similarity" in r]
    return {"pages": len(rows), "regions": len(read), "whole": [r["id"] for r in rows if "similarity" not in r],
            "similarity": median(r["similarity"] for r in read), "word_f1": median(r["word_f1_between"] for r in read),
            "out_of_order": sum(r["lines_out_of_order"] for r in read), "matched": sum(r["lines_matched"] for r in read),
            "truth": [[r["id"], r["cer_whole"], r["cer_regions"]] for r in read if "cer_whole" in r],
            "seconds_whole": median(r["whole_seconds"] for r in read),
            "seconds_regions": median(r["regions_seconds"] + r["prepare_seconds"] for r in read)}


def layout_partition():
    """W46.layout-partition-score: the app's newspaper partition against whole page and raw regions on L9, one Mac reader."""
    if not LAYOUT_PARTITION.exists():
        return None
    d = json.loads(LAYOUT_PARTITION.read_text())
    keep = ("nes", "bowf1", "missed", "added", "requests", "pages_capped", "seconds")
    c = lambda m, k: [d["comparisons"][m][k][x] for x in ("delta", "lo", "hi")]
    vs = {a: {m: c(m, f"{a} − raw") for m in ("nes", "bowf1")} for a in ("partition", "app")}
    # whole − raw is raw − whole negated: the delta's sign flips and the interval's ends swap
    vs["whole"] = {m: [-c(m, "raw − whole")[0], -c(m, "raw − whole")[2], -c(m, "raw − whole")[1]] for m in ("nes", "bowf1")}
    out = {"arms": {a: {k: d["arms"][a][k] for k in keep} for a in ("whole", "raw", "partition", "app")},
           "vs_raw": vs, "plan": {k: d["plan"][k] for k in ("fill_lines", "vision_lines", "filled", "pages")}}
    if LAYOUT_PARTITION_FIX.exists():
        f = json.loads(LAYOUT_PARTITION_FIX.read_text())
        out["arms"]["fixed"] = {k: f["arms"]["partition"][k] for k in keep}
        out["vs_raw"]["fixed"] = {m: [f["comparisons"][m]["partition − raw"][x] for x in ("delta", "lo", "hi")]
                                  for m in ("nes", "bowf1")}
        out["fix_plan"] = {k: f["plan"][k] for k in ("split_lines", "fill_lines", "vision_lines", "outside_crops")}
    if NEWSPAPER_OUTSIDE.exists():
        o = json.loads(NEWSPAPER_OUTSIDE.read_text())["sets"]
        out["outside"] = {st: {a: [o[st]["comparisons"]["nes"][f"{a} − shipped"][x] for x in ("delta", "lo", "hi")]
                               for a in ("vision", "vision-near", "merged")} for st in ("l9", "clippings")}
    return out


def licence_freed_rest():
    if not LICENCE_REST.exists():
        return None
    layout = json.loads(LICENCE_REST.read_text())["layout"]
    return {key: layout[key] for key in ("coverage", "l9_vision", "owner_vision")}


def dewarp_real5():
    """W46.dewarp-guard's Real5 table: Apple Vision on the Warping folder's raw photograph, quad crop and UVDoc image,
    and the own-sheet guard's pass count and guarded figure (an arm where the guard passes, raw where it does not)."""
    if not DEWARP_GUARD_REAL5.exists():
        return None
    s = json.loads(DEWARP_GUARD_REAL5.read_text())["summary"]
    o = s["ocr_warp_vision"]
    return {"pages": o["pages"], "raw": o["raw_nes"],
            "arms": {a: {k: o[a][k] for k in ("nes", "gain", "chrf_gain", "better", "worse", "guarded", "passing_n")}
                     | {"lost_own": s["warp"][a]["lost_own"], "images_lost_own": s["warp"][a]["images_lost_own"]}
                     for a in ("quad", "uvdoc")}}


def region_chart_routes(data, kinds, op):
    """Crop routes on the exact panel-kind subsets, priced from all attempted crops of the 96 accuracy pages.
    Concurrent job spans combine all arms and sets, so no per-arm throughput is inferred from them.
    """
    if data is None:
        return []
    by = {(r["route"], r["arm"], r["group"]): r for r in data["rows"]}
    names = {"glm-ocr": "GLM-OCR", "paddleocr-vl1.5": "PaddleOCR-VL 1.5",
             "lightonocr3-4b": "LightOnOCR-3 4B", "qwen3.6-27b": "Qwen3.6 27B"}
    arms = {"doclayout_yolo": "DocLayout-YOLO", "pp-doclayoutv3": "PP-DocLayoutV3", "tiles": "overlapping tiles"}
    out = []
    for route in data["readers"]:
        for arm in data["arms"]:
            overall = by[(route, arm, "the 96")]
            price = openrouter_price(op, route, overall["prompt_tokens"] / overall["n"],
                                     overall["completion_tokens"] / overall["n"])
            scores = {}
            for key, group in [("overall", "the 96"), *((k, "kind:" + k) for k in kinds)]:
                r = by[(route, arm, group)]
                scores[key] = [round(100 * r["nes"], 2), r["ok"], r["n"]]
            out.append({"id": f"regions-{route}-{arm}", "name": names[route] + " · " + arms[arm],
                        "panel": "farmshare", "cluster": "Sherlock" + (" (38 pilot crops on FarmShare)" if route == "glm-ocr" else ""),
                        "std": cents(price) if price is not None else 0.0, "batch": None,
                        "free_cluster": price is None, "machine": "one NVIDIA L40S per job",
                        "hw": {"photos_per_hour": None, "gpu_hours_per_100k": None}, "scores": scores,
                        "kind_usd": {k: tokens_usd(op, route, by[(route, arm, "kind:" + k)]) for k in kinds}
                                    if price is not None else {}})
    return out


def gateway_region_routes(data, kinds):
    """Gemini 3.7 Flash's crop arms on the 96 (W46.ocr-regions-paid), priced from their own estimated token cost
    (the gateway returns no bill). Only exact 96-page groups reach the charts; the public pilot rows stay in the table."""
    if data is None:
        return []
    by = {(r["arm"], r["group"]): r for r in data["rows"]}
    arms = {"pp-doclayoutv3": "PP-DocLayoutV3 regions", "tiles": "overlapping tiles"}
    out = []
    for arm, label in arms.items():
        if arm not in data["arms_on_the_96"]:
            continue  # read on the pilot pages only: stays in the table, off the charts
        overall = by[(arm, "the 96")]
        if overall["n"] != 96:
            sys.exit(f"gateway {arm} covers {overall['n']} of the 96")
        scores = {key: [round(100 * by[(arm, g)]["nes"], 2), by[(arm, g)]["ok"], by[(arm, g)]["n"]]
                  for key, g in [("overall", "the 96"), *((k, "kind:" + k) for k in kinds)]}
        out.append({"id": f"gw-regions-{arm}", "name": "Gemini 3.7 Flash (Stanford gateway, price estimated) · " + label,
                    "panel": "cloud", "std": cents(1000 * overall["cost"] / overall["n"]), "batch": None, "scores": scores,
                    "kind_usd": {k: cost_usd(by[(arm, "kind:" + k)]) for k in kinds}})
    return out


def dewarp_chart_routes(data, kinds, op):
    """Crop, dewarp and encoder arms on the 96 (W46.enh-dewarp): Apple Vision's at no cost, like its plain route, and
    the Sherlock readers' priced like the crop routes above, Gemini 3.7 Flash (W46.enh-dewarp-paid) from its own
    estimated token cost like the gateway's region arms. The plain photograph is left off: each reader's own
    route already draws it. The hand crops and the ladder are small subsets and stay in the table."""
    if data is None or data["readers_pending"]:
        return []
    by = {(r["route"], r["arm"], r["group"]): r for r in data["chart_rows"]}
    names = {"apple-vision": "Apple Vision", "lightonocr3-4b": "LightOnOCR-3 4B", "qwen3.6-27b": "Qwen3.6 27B",
             "ppocrv6": "PP-OCRv6", "gemini3.7-flash-gw": "Gemini 3.7 Flash (Stanford gateway, price estimated)"}
    arms = {"quad": "Apple quad crop", "uvdoc": "UVDoc dewarp", "docres": "DocRes dewarp",
            "enc-2048-q85": "app encoder 2048 px q0.85", "enc-2400-q90": "app encoder 2400 px q0.90",
            "enc-1600-q90": "app encoder 1600 px q0.90"}
    out = []
    for route, arm in dict.fromkeys((r["route"], r["arm"]) for r in data["chart_rows"]):
        if arm == "raw":
            continue
        overall = by[(route, arm, "the 96")]
        scores = {key: [round(100 * by[(route, arm, g)]["nes"], 2), by[(route, arm, g)]["ok"], by[(route, arm, g)]["n"]]
                  for key, g in [("overall", "the 96"), *((k, "kind:" + k) for k in kinds)]}
        label = names[route] + (" (macOS 26.6)" if route == "apple-vision" else "")   # W46.vision-27-swap: not re-read on 27.2
        common = {"id": f"dewarp-{route}-{arm}", "name": label + " · " + arms[arm], "batch": None, "scores": scores}
        if route == "apple-vision":
            out.append({**common, "panel": "local", "std": 0.0})
            continue
        kind_rows = {k: by[(route, arm, "kind:" + k)] for k in kinds}
        if route in GATEWAY_ROUTES:
            out.append({**common, "panel": "cloud", "std": cents(1000 * overall["cost"] / overall["n"]),
                        "kind_usd": {k: cost_usd(r) for k, r in kind_rows.items()}})
            continue
        price = openrouter_price(op, route, overall["prompt_tokens"] / overall["n"],
                                 overall["completion_tokens"] / overall["n"])
        out.append({**common, "panel": "farmshare", "cluster": "Sherlock", "std": cents(price) if price is not None else 0.0,
                    "free_cluster": price is None, "machine": "one NVIDIA L40S per job",
                    "hw": {"photos_per_hour": None, "gpu_hours_per_100k": None},
                    "kind_usd": {k: tokens_usd(op, route, r) for k, r in kind_rows.items()} if price is not None else {}})
    return out


def enh_ocr_chart_routes(data, kinds, op):
    """Content-removing enhancement arms on the 96 (W46.enh-ocr-input): Apple Vision's free, the Sherlock readers'
    priced like the crop routes (GLM-OCR from its region crops' tokens, PP-OCRv6 free on a cluster), Gemini 3.7 Flash
    (W46.enh-ocr-input-paid) from its own estimated token cost like the gateway's region arms. Raw is each
    reader's own route on the charts already; the two-seed probe's 30 pages are too few for a chart."""
    if data is None or data["readers_pending"]:
        return []
    by = {(r["route"], r["arm"], r["group"]): r for r in data["chart_rows"]}
    names = {"apple-vision": "Apple Vision", "ppocrv6": "PP-OCRv6", "qwen3-vl-8b": "Qwen3-VL 8B",
             "glm-ocr": "GLM-OCR · PP-DocLayoutV3 regions",
             "gemini3.7-flash-gw": "Gemini 3.7 Flash (Stanford gateway, price estimated)"}
    arms = {"shading": "shading division", "gcdrnet": "GCDRNet", "sbb": "SBB binarisation",
            "docres-appearance": "DocRes appearance", "docres-deshadow": "DocRes deshadow"}
    out = []
    for route, arm in dict.fromkeys((r["route"], r["arm"]) for r in data["chart_rows"]):
        overall = by[(route, arm, "the 96")]
        scores = {key: [round(100 * by[(route, arm, g)]["nes"], 2), by[(route, arm, g)]["ok"], by[(route, arm, g)]["n"]]
                  for key, g in [("overall", "the 96"), *((k, "kind:" + k) for k in kinds)]}
        label = names[route] + (" (macOS 26.6)" if route == "apple-vision" else "")   # W46.vision-27-swap: not re-read on 27.2
        common = {"id": f"enh-{route}-{arm}", "name": label + " · " + arms[arm], "batch": None, "scores": scores}
        if route == "apple-vision":
            out.append({**common, "panel": "local", "std": 0.0})
            continue
        kind_rows = {k: by[(route, arm, "kind:" + k)] for k in kinds}
        if route in GATEWAY_ROUTES:
            out.append({**common, "panel": "cloud", "std": cents(1000 * overall["cost"] / overall["n"]),
                        "kind_usd": {k: cost_usd(r) for k, r in kind_rows.items()}})
            continue
        price = openrouter_price(op, route, overall["prompt_tokens"] / overall["n"],
                                 overall["completion_tokens"] / overall["n"])
        out.append({**common, "panel": "farmshare", "cluster": "Sherlock", "std": cents(price) if price is not None else 0.0,
                    "free_cluster": price is None, "machine": "one NVIDIA L40S per job",
                    "hw": {"photos_per_hour": None, "gpu_hours_per_100k": None},
                    "kind_usd": {k: tokens_usd(op, route, r) for k, r in kind_rows.items()} if price is not None else {}})
    return out


def colour_dropout_chart_routes(data, kinds):
    """Colour dropout as the OCR input on the 96 (W46.ocr-input-colour-dropout): Apple Vision with dropout on every page
    that has a coloured mark at all, and with the gate (dropout only where a stamp lies over dark text, 1 of the 96);
    Gemini 3.7 Flash with the gate, from its own estimated token cost. Raw is each reader's own route already."""
    if data is None:
        return []
    by = {(r["route"], r["arm"], r["group"]): r for r in data["chart_rows"]}
    names = {"apple-vision": "Apple Vision (macOS 27.2)",
             "gemini3.7-flash-gw": "Gemini 3.7 Flash (Stanford gateway, price estimated)"}
    arms = {"ungated": "colour dropout on every marked page", "gated": "colour dropout, stamp gate"}
    out = []
    for route, arm in dict.fromkeys((r["route"], r["arm"]) for r in data["chart_rows"]):
        overall = by[(route, arm, "the 96")]
        scores = {key: [round(100 * by[(route, arm, g)]["nes"], 2), by[(route, arm, g)]["ok"], by[(route, arm, g)]["n"]]
                  for key, g in [("overall", "the 96"), *((k, "kind:" + k) for k in kinds)]}
        common = {"id": f"colour-{route}-{arm}", "name": names[route] + " · " + arms[arm], "batch": None, "scores": scores}
        if route == "apple-vision":
            out.append({**common, "panel": "local", "std": 0.0})
        else:
            out.append({**common, "panel": "cloud", "std": cents(1000 * overall["cost"] / overall["n"]),
                        "kind_usd": {k: cost_usd(by[(route, arm, "kind:" + k)]) for k in kinds}})
    return out


def enh_marks():
    """W46.enh-ocr-input-marks: per arm and ink threshold, the share of the mark boxes' ink each method keeps on the
    marks set's 40-page owner core, the boxes it loses and the print kept outside them (enh_ocr_marks.py report)."""
    if not ENH_MARKS.exists():
        return None
    d = json.loads(ENH_MARKS.read_text())
    rows = []
    for key, groups in d["summary"].items():
        arm, t = key.split("@")
        s = groups["all 40 pages"]
        rows.append({"arm": arm, "t": float(t), **{k: round(100 * s["kept"][k], 1) for k in ("mean", "lo", "hi")},
                     "lost": s["lost"], "boxes": s["boxes"], "lost_pages": len(s["lost_pages"]),
                     "print": round(100 * s["print_kept"]["mean"], 1)})
    return {"pages": d["pages"], "rows": rows, "report": "enh-ocr-marks.md"}


def rotation():
    """W46.rotation-routes: every rotation route on the same turned pages (rotation_routes.py report), per page set;
    W46.rotation-heldout's held-out owner pages for the routes that ran on them (the rest have no figure there)."""
    if not ROTATION.exists():
        return None
    d = json.loads(ROTATION.read_text())
    groups = {"all": "all pages", "owner96": "the owner's 96", "public": "the six public strata", "L1": "L1 English handwriting",
              "L4": "L4 ledgers and tables", "L7": "L7 charters", "N1": "N1 Arabic", "N4": "N4 Hebrew", "N5": "N5 Chinese print",
              # W46.rotation-heldout: owner pages the shipped detector was not tuned on (local routes and their rules)
              "heldout": "held out: 119 owner pages", "heldout_replaced": "held out: the 19 the 96's draw replaced",
              "heldout_boxes": "held out: 100 locked-box pages"}
    rows = [{"id": k, "name": v["name"], **{g: v.get(g) for g in groups}} for k, v in d["routes"].items()]
    if MODEL_SWEEP_OWNER.exists():   # the held-out cloud rule with Gemini 3.8 Flash's answers in place of 3.7's
        b = json.loads(MODEL_SWEEP_OWNER.read_text())["rotation"]["routes"]["3.8"]["bench"]
        rows.append({"id": "vision=paddle>llm1-38", "name": "Vision and PP-LCNet agree, else Gemini 3.8 Flash (Ultra plan "
                     "in Colab; held-out pages only)", **{g: b.get(g) for g in groups}})
    if MODEL_SWEEP_CHATGPT.exists():
        replay = json.loads(MODEL_SWEEP_CHATGPT.read_text())["rotation"]["routes"]
        for model, name in SWEEP_GPT_NAMES.items():
            bench = replay[model]["bench"]
            rows.append({"id": "vision=paddle>" + model,
                         "name": f"Vision and PP-LCNet agree, else {name} (ChatGPT plan, low effort)",
                         **{g: bench.get(g) for g in groups}})
    return {"groups": groups, "rows": rows, "meta": d["bench_meta"], "note": d["bench_note"],
            **({"chatgpt_report": MODEL_SWEEP_CHATGPT.with_suffix(".md").name}
               if MODEL_SWEEP_CHATGPT.exists() else {})}


def vision_reread():
    """W46.vision-27-reread and W46.vision-27-swap: the page's Apple Vision route is its macOS 27.2 reading; the paired
    re-read says how far the update moved it from the 26.6 one (the 96's scored originals, the 440's Latin pages), and
    the note names the panels that still show 26.6 arms."""
    if not VISION_REREAD.exists():
        return None
    d = json.loads(VISION_REREAD.read_text())
    cell = lambda c: {"n": c["n"], "changed": c["n"] - c["identical"], "old": round(c["old_nes"], 1),
                      "answered_old": c["answered_old"], "answered_new": c["answered_new"], "lost": c["lost"],
                      "new": round(c["new_nes"], 1), **{k: round(c["d_nes"][k], 1) for k in ("delta", "lo", "hi")}}
    return {"os": d["os_now"].get("ProductVersion"), "build": d["os_now"].get("BuildVersion"),
            "panel": cell(d["panel"]["original · scored"]), "public": cell(d["bench"]["all"])}


def vision_unfiltered():
    """W46.ocr-vision-unfiltered: Apple Vision's failure rate on owner pages drawn without the 96's 20-word filter, one
    page per document, against the owner's answer to "does this page have text?"."""
    if not VISION_UNFILTERED.exists():
        return None
    d = json.loads(VISION_UNFILTERED.read_text())
    t = d["tally"]["drawn"]
    if "fail_on_text_page" not in t:
        return None
    return {"os": d["meta"]["os"], "pages": t["pages"], "answers": t["answers"], "fail": t["fail_on_text_page"],
            "empty": t["empty_on_has_text"], "under_min": t["vision_under_min"]}


def tag_subset_pages():
    """Canonical page sets for clippings (13), tables (12) and table_form (4) among the 96 accuracy pages,
    read from a complete FarmShare pages.csv and cross-checked against ocr-panel-cloud-groups.csv."""
    agree = agreement_pages()
    sample_csv = None
    for p in sorted(FARMSHARE.glob("*/pages.csv")):
        with p.open(newline="") as f:
            cols = next(csv.reader(f))
        if {"page", "clippings", "tables", "table_form"} <= set(cols):
            sample_csv = p
            break
    if sample_csv is None:
        sys.exit("no FarmShare pages.csv has clippings, tables and table_form columns")
    with sample_csv.open(newline="") as f:
        rows = [r for r in csv.DictReader(f) if r["page"] not in agree]
    subsets = {
        "clippings": {r["page"] for r in rows if r.get("clippings") == "yes"},
        "tables": {r["page"] for r in rows if r.get("tables") == "yes"},
        "table_form": {r["page"] for r in rows if r.get("table_form") == "yes"},
    }
    expected_attr = {"clippings": "clippings_tag", "tables": "tables_tag", "table_form": "table_form"}
    with CLOUD_CSV.open(newline="") as f:
        cloud_n = {r["attribute"]: int(r["n"]) for r in csv.DictReader(f)
                   if r["value"] == "yes" and r["attribute"] in expected_attr.values()}
    for key, attr in expected_attr.items():
        if len(subsets[key]) != cloud_n.get(attr):
            sys.exit(f"tag subset {key} has {len(subsets[key])} pages in {sample_csv.parent.name}, "
                     f"but {CLOUD_CSV.name} says {cloud_n.get(attr)}")
    return subsets


def tag_subset_charts(routes, extra, inputs, op, regions, regions_gw, layout_photo_data):
    """W49.bench-more-kinds: charts for clippings (13), tables (12) and table forms (4) from held scores ($0).
    Mixed pages (2 of 96) remain too few to chart. Whole-page routes are scored from ocr-pages.csv (cross-checked
    against the cloud groups CSV); OpenRouter-priced cluster runs are priced from their pages.csv tokens on each
    subset's pages; crop routes join clippings and tables where their committed JSONs carry those exact groups."""
    subsets = tag_subset_pages()
    specs = [
        ("clippings", "Clippings", "clippings_tag",
         "Whole-page routes and crop arms with measured clippings scores; Apple on-device model (macOS 27) and "
         "dewarp, enhancement and colour-dropout arms have no per-tag breakdown."),
        ("tables", "Tables", "tables_tag",
         "Whole-page routes and crop arms with measured tables scores; Apple on-device model (macOS 27) and "
         "dewarp, enhancement and colour-dropout arms have no per-tag breakdown."),
        ("table_form", "Table forms", "table_form",
         "Whole-page routes with measured table-form scores; Apple on-device model (macOS 27), crop arms and "
         "dewarp, enhancement and colour-dropout arms have no table-form breakdown. Small set (4 pages): "
         "differences are indicative only."),
    ]
    ratio = inputs["batch"]["ratio"]
    own_routes = inputs["own_hardware"]["routes"]
    route_ids = {r["id"] for r in routes}

    with OCR_PAGES.open(newline="") as f:
        by_route = {}
        for row in csv.DictReader(f):
            by_route.setdefault(row["route"], []).append(row)

    # Cross-check cloud groups CSV against ocr-pages.csv so any future drift fails the build.
    with CLOUD_CSV.open(newline="") as f:
        cloud_g = {(r["route"], r["attribute"], r["value"]): r for r in csv.DictReader(f)}

    # Preload OpenRouter-priced FarmShare/Sherlock token usage per subset from pages.csv.
    fs_subset_usd = {k: {} for k in subsets}
    agree = agreement_pages()
    token_fields = ("prompt_tokens", "completion_tokens")
    for rid, spec in own_routes.items():
        if spec["where"] != "farmshare":
            continue
        d = FARMSHARE / spec["run"]
        summary = json.loads((d / "summary.json").read_text())
        preset = summary["env"]["FS_PRESET"]
        if run_price(op, preset, summary["throughput"], spec.get("price")) is None:
            continue
        with (d / "pages.csv").open(newline="") as f:
            pages = [r for r in csv.DictReader(f) if r["page"] not in agree]
        for key, pset in subsets.items():
            attempts = [r for r in pages if r["page"] in pset]
            if len(attempts) != len(pset):
                sys.exit(f"{spec['run']}: {key} has {len(attempts)} pages, expected {len(pset)}")
            means = {f"mean_{fld}": sum(int(r[fld]) for r in attempts) / len(attempts) for fld in token_fields}
            fs_subset_usd[key][rid] = run_price(op, preset, means, spec.get("price"))

    # Also attach clippings/tables/table_form scores and prices to table_only FarmShare runs.
    for e, spec in zip(extra, inputs["own_hardware"]["table_only"]):
        d = FARMSHARE / spec["run"]
        summary = json.loads((d / "summary.json").read_text())
        preset = summary["env"]["FS_PRESET"]
        with (d / "pages.csv").open(newline="") as f:
            pages = [r for r in csv.DictReader(f) if r["page"] not in agree]
        for key, pset in subsets.items():
            attempts = [r for r in pages if r["page"] in pset]
            e["scores"][key] = [round(100 * sum(float(r["nes"]) for r in attempts) / len(attempts), 2),
                                sum(r["ok"] == "True" for r in attempts), len(attempts)]
            means = {f"mean_{fld}": sum(int(r[fld]) for r in attempts) / len(attempts) for fld in token_fields}
            usd = run_price(op, preset, means)
            if usd is not None:
                e["prices"][key] = kind_cents(spec["name"], key, usd)

    reg_by = {(r["route"], r["arm"], r["group"]): r for r in regions["rows"]} if regions else {}
    rgw_by = {(r["arm"], r["group"]): r for r in regions_gw["rows"]} if regions_gw else {}

    out = []
    for key, title, cloud_attr, note in specs:
        pset = subsets[key]
        scores = {}
        prices = {}
        words = None
        for rid, prows in by_route.items():
            if rid not in route_ids:
                continue
            sub = [r for r in prows if r["page"] in pset]
            if len(sub) != len(pset):
                sys.exit(f"ocr-pages.csv: {rid} has {len(sub)} pages for {key}, expected {len(pset)}")
            nes = round(100 * sum(float(r["nes"]) for r in sub) / len(sub), 2)
            ok = sum(r["ok"] == "True" for r in sub)
            w = sum(int(r["words"]) for r in sub)
            if words is None:
                words = w
            scores[rid] = [nes, ok, len(sub)]
            if (rid, cloud_attr, "yes") in cloud_g:
                cg = cloud_g[(rid, cloud_attr, "yes")]
                if abs(nes - round(100 * float(cg["nes"]), 2)) > 0.02 or ok != int(cg["ok"]):
                    sys.exit(f"{rid} {key}: ocr-pages.csv gives {(nes, ok)} vs {CLOUD_CSV.name} "
                             f"{(round(100 * float(cg['nes']), 2), int(cg['ok']))}")
            if rid in inputs["routes"]:
                usd = sum(float(r.get("cost") or 0) for r in sub) / len(sub) * 1000
                if usd:
                    prices[rid] = kind_cents(rid, key, usd, ratio.get(rid))
            elif rid in fs_subset_usd[key]:
                prices[rid] = kind_cents(rid, key, fs_subset_usd[key][rid])

        if key in ("clippings", "tables"):
            if regions:
                for rname in regions["readers"]:
                    for arm in regions["arms"]:
                        rid = f"regions-{rname}-{arm}"
                        if rid in route_ids and (rname, arm, key) in reg_by:
                            row = reg_by[(rname, arm, key)]
                            if row["n"] != len(pset):
                                sys.exit(f"{rid} {key}: n={row['n']} != {len(pset)}")
                            scores[rid] = [round(100 * row["nes"], 2), row["ok"], row["n"]]
                            usd = tokens_usd(op, rname, row)
                            if usd:
                                prices[rid] = kind_cents(rid, key, usd)
            if regions_gw:
                for arm in ("pp-doclayoutv3", "tiles"):
                    if arm not in regions_gw["arms_on_the_96"]:
                        continue
                    rid = f"gw-regions-{arm}"
                    if rid in route_ids and (arm, key) in rgw_by:
                        row = rgw_by[(arm, key)]
                        if row["n"] != len(pset):
                            sys.exit(f"{rid} {key}: n={row['n']} != {len(pset)}")
                        scores[rid] = [round(100 * row["nes"], 2), row["ok"], row["n"]]
                        usd = cost_usd(row)
                        if usd:
                            prices[rid] = kind_cents(rid, key, usd)
            if layout_photo_data and key in layout_photo_data.get("bench", {}):
                for arm in LAYOUT_PHOTO_ARMS:
                    rid = f"layout-photo-glm-ocr-{arm}"
                    if rid in route_ids and arm in layout_photo_data["bench"][key]:
                        row = layout_photo_data["bench"][key][arm]
                        if row["n"] != len(pset):
                            sys.exit(f"{rid} {key}: n={row['n']} != {len(pset)}")
                        scores[rid] = [round(100 * row["nes"], 2), row["ok"], row["n"]]

        out.append({"key": key, "title": title, "n": len(pset), "words": words,
                    "scores": scores, "prices": prices, "note": note})
    return out


WORLD_SOURCE_FIELDS = ("item_url", "dataset_url", "catalogue_url", "reference_url")


def world_era_split_id(row):
    """Map a public manifest row to the map stratum that displays it."""
    parent = row.get("stratum")
    source = row.get("source")
    if parent == "L2":
        return "L2a" if source == "btp" else "L2b" if source == "bentham" else None
    if parent == "L3":
        return "L3a" if source == "btp" else None
    if parent == "L5":
        return {"castilian": "L5a", "iforal": "L5b"}.get(source)
    if parent == "E4":
        return {"fr-wikisource-verified-print": "E4a", "it-wikisource-verified-print": "E4b"}.get(source)
    return parent


def world_era_source_metadata():
    """Return public, deduplicated archive links and licences for each displayed stratum."""
    grouped = defaultdict(lambda: {"links": [], "licences": []})
    for manifest_name in ("manifest.jsonl", "manifest-ext-v1.jsonl"):
        path = PUBLIC / manifest_name
        if not path.exists():
            continue
        for line in path.read_text().splitlines():
            if not line.strip():
                continue
            row = json.loads(line)
            sid = world_era_split_id(row)
            if not sid:
                continue
            entry = grouped[sid]
            for field in WORLD_SOURCE_FIELDS:
                url = str(row.get(field) or "").strip()
                if url and not any(link["url"] == url for link in entry["links"]):
                    entry["links"].append({"label": {
                        "item_url": "Original archive / source ↗",
                        "dataset_url": "Dataset ↗",
                        "catalogue_url": "Catalogue ↗",
                        "reference_url": "Reference transcription ↗",
                    }[field], "url": url})
            for field in ("licence", "license", "attribution"):
                value = str(row.get(field) or "").strip()
                if value and value not in entry["licences"]:
                    entry["licences"].append(value)
    return grouped


def build_world_era_samples(world_era):
    """Build one small, public-benchmark-only comparison payload per eligible locus."""
    cache = PUBLIC_SAMPLE_CACHE
    manifest_paths = (PUBLIC / "manifest.jsonl", PUBLIC / "manifest-ext-v1.jsonl")
    manifest_rows = {}
    for path in manifest_paths:
        if not path.exists():
            continue
        for line in path.read_text().splitlines():
            if line.strip():
                row = json.loads(line)
                manifest_rows[f"{row.get('source')}__{str(row.get('page_id') or '').replace('/', '_')}"] = row
    route_manifest = cache / "routes" / "manifest.json"
    score_path = cache / "routes" / "scores.json"
    if not (route_manifest.exists() and score_path.exists()):
        return {}, set()
    jobs = json.loads(route_manifest.read_text()).get("jobs", [])
    scores = json.loads(score_path.read_text())
    by_page = defaultdict(list)
    for score in scores:
        by_page[score.get("page")].append(score)
    model_names = {
        "gemini3.8-flash": "Gemini 3.8 Flash",
        "qwen3-vl-235b": "Qwen3-VL 235B",
        "apple-vision": "Apple Vision",
    }
    outputs = {}
    image_outputs = {}
    used = set()
    source_by_stratum = world_era_source_metadata()
    for job in jobs:
        page = job.get("page")
        sid = job.get("stratum")
        if not page or sid in used or not (cache / "sample" / "truth" / f"{page}.txt").exists():
            continue
        row = manifest_rows.get(page)
        if not row:
            continue
        displayed_sid = world_era_split_id(row)
        if not displayed_sid or displayed_sid in used:
            continue
        response_rows = []
        response_dir = cache / "routes" / "responses"
        for score in sorted(by_page.get(page, []), key=lambda item: -(item.get("nes") or 0)):
            response_path = response_dir / str(score.get("key")) / f"{page}.json"
            if not response_path.exists() or score.get("key") not in model_names:
                continue
            try:
                parsed = json.loads(response_path.read_text()).get("parsed") or {}
            except (OSError, json.JSONDecodeError):
                continue
            text_value = parsed.get("text")
            if not isinstance(text_value, str) or not text_value.strip():
                continue
            response_rows.append({
                "id": score["key"], "name": model_names[score["key"]],
                "nes": round(100 * float(score.get("nes") or 0), 2),
                "text": text_value,
            })
            if len(response_rows) == 3:
                break
        if not response_rows:
            continue
        source_metadata = source_by_stratum.get(displayed_sid, {})
        licence = str(row.get("licence") or "").strip()
        image_url = None
        image_path = cache / "routes" / "images" / f"{page}.jpg"
        if row.get("licence_permits_images") and image_path.exists():
            try:
                from PIL import Image
                with Image.open(image_path) as image:
                    image = image.convert("RGB")
                    if image.width > 840 or image.height > 840:
                        image.thumbnail((840, 840), Image.Resampling.LANCZOS)
                    quality = 58
                    buffer = io.BytesIO()
                    image.save(buffer, format="JPEG", quality=quality, optimize=True)
                    while len(buffer.getvalue()) > 90_000 and quality > 35:
                        quality -= 5
                        buffer = io.BytesIO()
                        image.save(buffer, format="JPEG", quality=quality, optimize=True)
                    image_outputs[f"{displayed_sid}.jpg"] = buffer.getvalue()
                    image_url = f"samples/img/{displayed_sid}.jpg"
            except (OSError, ValueError):
                image_url = None
        payload = {
            "schema_version": 1,
            "stratum": displayed_sid,
            "page_id": row.get("page_id"),
            "title": row.get("collection") or page,
            "original": {
                "image": image_url,
                "source_url": (source_metadata.get("links") or [{}])[0].get("url"),
                "licence": licence,
                "attribution": row.get("attribution") or licence,
            },
            "reference": {"text": (cache / "sample" / "truth" / f"{page}.txt").read_text()},
            "models": response_rows,
            "page_nes": response_rows[0]["nes"],
            "source_links": source_metadata.get("links", []),
        }
        outputs[f"{displayed_sid}.json"] = json.dumps(payload, ensure_ascii=False, indent=1) + "\n"
        used.add(displayed_sid)
    return outputs, image_outputs


def build_world_era(built: dict) -> dict:
    """W52.bench-world-era-pane: organize the frozen 895 and captured extension strata
    by world region/script and historical era, pairing best cloud/frontier vs. best local/open-weight
    performance from the same panel-data sources."""
    pub = built.get("public") or {}
    source_metadata = world_era_source_metadata()
    regions = [
        {"id": "west_europe_americas", "label": "Western Europe & Americas"},
        {"id": "mesoamerica", "label": "Mesoamerica"},
        {"id": "caribbean", "label": "Caribbean"},
        {"id": "south_america", "label": "South America"},
        {"id": "northern_europe", "label": "Northern Europe"},
        {"id": "central_eastern_europe", "label": "Central & Eastern Europe"},
        {"id": "mena", "label": "Middle East & North Africa"},
        {"id": "west_africa", "label": "West Africa"},
        {"id": "central_africa", "label": "Central Africa"},
        {"id": "east_africa", "label": "East Africa"},
        {"id": "southern_africa", "label": "Southern Africa"},
        {"id": "east_asia", "label": "East Asia"},
        {"id": "himalayas_tibetan_plateau", "label": "Himalayas & Tibetan Plateau"},
        {"id": "south_asia", "label": "South Asia"},
        {"id": "se_asia_other", "label": "Southeast Asia & Other"},
        {"id": "oceania", "label": "Oceania"},
    ]
    eras = [
        {"id": "pre0", "label": "Pre-0 BCE (Antiquity)"},
        {"id": "0_1000", "label": "0–1000 CE (1st Millennium)"},
        {"id": "1000_1500", "label": "1000–1500 CE (High & Late Medieval)"},
        {"id": "1500_1750", "label": "1500–1750 (Early Modern)"},
        {"id": "1750_1900", "label": "1750–1900 (18th–19th c.)"},
        {"id": "1900_present", "label": "1900–Present (20th–21st c.)"},
    ]
    region_labels = {r["id"]: r["label"] for r in regions}
    era_labels = {e["id"]: e["label"] for e in eras}

    # The catalogue also retains metadata for retired strata awaiting replacement.
    # Only strata with pages in the active corpus are mapped.
    catalogue = {
        "L1": ("west_europe_americas", "1750_1900", "1800–1950", "Latin", "English", "Handwritten letters & diaries", "frozen_895", ""),
        "L2a": ("west_europe_americas", "1750_1900", "1776–1798", "Latin", "English", "English handwriting", "frozen_895", "Washington Papers pages from Mount Vernon / Virginia; score inherited from parent stratum L2 unless an exact page-level route is available."),
        "L2b": ("west_europe_americas", "1750_1900", "1760–1832", "Latin", "English", "English handwriting", "frozen_895", "Bentham manuscript pages from London; score inherited from parent stratum L2 unless an exact page-level route is available."),
        "L3a": ("west_europe_americas", "1900_present", "1900–1960", "Latin", "English", "English typescripts", "frozen_895", "United States English typescript pages; score inherited from parent stratum L3 unless an exact page-level route is available. Two French pages from the frozen 895-page baseline are omitted because the split is too small for a standalone map stratum."),
        "L4": ("west_europe_americas", "1750_1900", "1800–1950", "Latin", "English / European", "Ledgers, forms & tables", "frozen_895", "Flat-text NES does not score table cell alignment."),
        "L5a": ("west_europe_americas", "1000_1500", "1217–1500", "Latin", "Spanish / Castilian", "Castilian handwriting", "frozen_895", "Castilian archival-hand pages from Castile, Spain; score inherited from parent stratum L5 unless an exact page-level route is available. Three Dutch pages from the frozen 895-page baseline are omitted because the split is too small for a standalone map stratum."),
        "L5b": ("west_europe_americas", "1000_1500", "1217–1500", "Latin", "Portuguese", "Portuguese handwriting", "frozen_895", "iForal pages from Portugal; score inherited from parent stratum L5 unless an exact page-level route is available. Three Dutch pages from the frozen 895-page baseline are omitted because the split is too small for a standalone map stratum."),
        "L6": ("west_europe_americas", "1500_1750", "1500–1900", "Latin (Kurrent)", "German", "Kurrent & secretary hands", "frozen_895", ""),
        "L7": ("west_europe_americas", "1000_1500", "Pre-1600", "Latin", "Latin & vernaculars", "Medieval charters", "frozen_895", ""),
        "L8": ("west_europe_americas", "1500_1750", "1500–1900", "Latin (Fraktur)", "German / European", "Early print & Fraktur", "frozen_895", ""),
        "L9": ("west_europe_americas", "1750_1900", "1850–1920", "Latin", "English", "Microfilm newspapers", "frozen_895", "Whole-page reading order diverges from word accuracy on multi-column layouts."),
        "N1": ("mena", "1750_1900", "Historical", "Arabic", "Arabic", "Handwritten manuscripts", "frozen_895", ""),
        "N2": ("central_eastern_europe", "1500_1750", "Early 1700s", "Cyrillic", "Russian", "Handwritten manuscripts", "frozen_895", ""),
        "N3": ("central_eastern_europe", "1500_1750", "c. 1500", "Greek", "Greek", "Minuscule handwriting", "frozen_895", ""),
        "N4": ("mena", "1000_1500", "1207–1482", "Hebrew", "Hebrew", "Medieval book hands", "frozen_895", "Reference omits marginalia and vowel points; second score without marks is fairer."),
        "N5": ("east_asia", "1900_present", "Modern (36/40)", "Chinese", "Chinese", "Printed books & pages", "frozen_895", ""),
        "N6": ("south_asia", "1750_1900", "1890–1955", "Devanagari", "Hindi / Sanskrit", "Printed books", "frozen_895", ""),
        "E1": ("west_europe_americas", "1500_1750", "1651–1698", "Latin", "English", "Early Modern letterpress (long s)", "extension", "Forty pages from four trade pamphlets and a municipal broadside. Independently keyed references retain long s."),
        "E2": ("west_europe_americas", "1750_1900", "1790–1820", "Latin", "English", "English letterpress ephemera", "extension", "American trade notices, public circulars and other single-sheet prints from the Library of Congress. American Memory provides the corresponding XML transcriptions."),
        "E3": ("west_europe_americas", "1900_present", "1934–1979", "Latin", "English", "Degraded archival and government typescripts", "extension", "Includes negative-image copies, annotated pages, and government tables and indexes. Reviewed Library of Congress transcriptions are publicly available."),
        "E4a": ("west_europe_americas", "1750_1900", "1789 / 1904", "Latin", "French", "French print", "extension", "Eight pages each from Sieyès and Alhaiza, printed in Paris. The scores shown cover the full French and Italian draw."),
        "E4b": ("west_europe_americas", "1750_1900", "1881", "Latin", "Italian", "Italian print", "extension", "Nineteen pages from Vigoni’s travel journal, printed in Milan. The scores shown cover the full French and Italian draw."),
        "E5": ("west_europe_americas", "1750_1900", "1878–1929", "Latin", "German", "Antiqua book print", "extension", "Liebig and Wegener in two German editions. The validated Wikisource body omits folios and running heads. Readers that include them can lose points."),
        "E6": ("mena", "1900_present", "1915–1926", "Arabic", "Arabic", "Printed books", "extension", "Two Arabic editions from 1915 and 1926. The published transcriptions retain page numbers and tables."),
        "E7": ("central_eastern_europe", "1750_1900", "1893–1908", "Cyrillic", "Russian", "Pre-reform printed books & pamphlets", "extension", "Solovyov and Sedov in pre-reform spelling. The reference follows the historical text without folios and printer signatures."),
        "E8": ("central_eastern_europe", "1750_1900", "1899–1927", "Greek", "Greek", "Polytonic printed books", "extension", "Stories by Axiotis and poetry by Karyotakis. The transcriptions preserve polytonic accents and verse lines."),
        "E9": ("mena", "1750_1900", "1820–1926", "Hebrew", "Hebrew", "Printed books (1–2 columns)", "extension", "Eight volumes include seven bilingual leaves with separate Hebrew and German transcriptions. The reference omits running heads and folios."),
        "E10": ("east_asia", "1750_1900", "Historical", "Traditional Han", "Classical Chinese", "Vertical woodblock print", "extension", "Replacement pending. All 40 pages of the retired Qing draw contribute lines to the public CHI-KNOW-PO training split."),
        "E11": ("west_europe_americas", "1500_1750", "1737", "Hebrew (Vaybertaytsh)", "Western Yiddish", "Printed community regulations", "extension", "Forty pages of the Amsterdam Ashkenazi community’s regulations. The YidTakNL reference retains running titles, folio numbers, enlarged section markers and catchwords."),
        "E12": ("east_asia", "1900_present", "1912", "Traditional Han", "Chinese", "Republican government gazette", "extension", "Four Nanjing issues contain vertical prose and eight tables. The reference follows the published body without added running titles or archive numbers. Tier 2 reference (mixed 9 validated and 23 proofread Chinese Wikisource leaves)."),
        "E13": ("east_asia", "1750_1900", "1855 or later", "Japanese", "Japanese", "Kuzushiji earthquake reports", "extension", "One handwritten chronicle. Each scan shows a full opening. References follow the Minna de Honkoku transcription, with ruby readings omitted."),
        "E15": ("west_europe_americas", "1900_present", "1969", "Latin", "English", "Declassified government typescript", "extension", "Forty pages of the Pentagon Papers. Sol scored 81.70% sequence similarity on nine pages with tables and 99.56% on the other 31. Word overlap stayed near 98% in both groups."),
        "E16": ("se_asia_other", "1900_present", "1960–1965", "Latin", "Indonesian", "Post-independence newspapers", "extension", "Forty full scans from three newspapers. The manual references cover articles and omit ads and captions. Word overlap is the main measure because reference article order can differ from the printed layout."),
        "E17": ("west_europe_americas", "1750_1900", "1870", "Latin", "Swahili", "Printed book", "extension", "Forty Swahili leaves from Bell & Daldy’s 1870 London edition of Swahili Tales. Zanzibari storytellers supplied the tales. The London pin marks the city of publication. Tier 2 reference (single-proofreader level-3 Swahili Wikisource pages)."),
        "E18": ("west_europe_americas", "1900_present", "1912 (1914 edition)", "Japanese (kanji and kana)", "Japanese", "Printed newspaper dispatches", "extension", "Forty pages of Yosano Hiroshi’s Japanese newspaper dispatches written in Paris in 1912 and collected in the 1914 Tokyo edition of Pari yori. The pin marks the city of composition."),
        "E19": ("west_europe_americas", "1900_present", "1898–1918", "Latin (French cursive)", "French", "Handwritten WWI soldiers’ wills", "extension", "Forty full pages (forty distinct writers) of handwritten French WWI soldiers’ wills (1898–1918) from batch-2 of the Archives nationales Testaments de Poilus project (CREMMA-AN-TestamentDePoilus, Zenodo DOI 10.5281/zenodo.10177106, CC BY 4.0). Track 2 depth stratum. CHURRO-DS draws on cremma-testament, so CHURRO-trained and CREMMA-Testaments-trained models are excluded here."),
        "E20": ("west_europe_americas", "1900_present", "1938–1946", "Latin", "German", "Archival WWII & postwar typescripts", "extension", "Forty full single-page German archival typescripts (1938–1946: 5 BeGrenzte Flucht security/border reports, 5 Die Nisko-Deportationen reports, 4 Jewish Museum in Prague protocols, and 26 Wiener Holocaust Library eyewitness testimonies) from the EHRI Multilingual Dataset (FloChiff/ehri-dataset, CC BY 4.0). Track 2 depth stratum; Tier 1 reference from EHRI Online Editions ALTO v4 XML. Not in CHURRO-DS; EHRI Kraken models (german_nfd_9791.mlmodel, ehri_nfd_9720.mlmodel) are excluded."),
        "E21": ("west_europe_americas", "1000_1500", "14th–16th c.", "Latin", "Italian", "Medieval & Renaissance manuscripts", "extension", "Thirty full single-page scans from five non-canonical 14th–16th century Italian/Venetian BnF manuscripts (it. 912 merchant price lists, it. 783 Dandolo Cronica, it. 594 El Sinibaldo, it. 820 Vita di Cola di Rienzo, it. 1534 G.B. Strozzi Rime) from HTRomance (CC BY 4.0), excluding Dante/Boccaccio/Marco Polo/Virgil. Track 2 depth stratum; Tier 1 SegmOnto ALTO v4 truth. In CHURRO-DS as medieval-it (30/30 pages: 26 train, 2 dev, 2 test); CHURRO-3B, CHURRO-DS-trained, and HTRomance-trained models are excluded."),
        "E22": ("west_europe_americas", "1750_1900", "18th–19th c.", "Latin", "Catalan", "Two-column chapbooks (pliegos de cordel)", "extension", "Twenty-four full single-page scans from six distinct non-canonical 18th–19th century Catalan two-column chapbooks (BCN_023, BCN_024, BCN_054, BCN_056, BCN_057, BCN_058) printed in Barcelona from FoNDUE / Desenrollando El Cordel (CORDEL-CA-PRINT-19 data/Barcelona/, CC BY-SA 4.0), excluding duplicate copies (BCN_055, BCN_059), scripture-adjacent items (BCN_060, BCN_065), and OCR-noisy data/Varios/. Track 2 depth stratum; Tier 1 SegmOnto ALTO v4 truth (MainZone column order, NFC). 0 CHURRO-DS image/passage/heldout hits; FoNDUE/CORDEL-CA-PRINT-19-trained Kraken models are excluded."),
        "E23": ("south_america", "1750_1900", "1816–1879", "Latin", "Spanish", "19th-century books and periodical print", "extension", "Thirty-one full single-page scans across four non-canonical 19th-century Spanish/Latin American printed works (Valdés 1816 La Prensa Argentina, Buenos Aires; Sioen 1879 Buenos Aires en el año 2080, Buenos Aires; Egaña 1829 Ocios filosóficos y poéticos, London; Portillo 1843 Lima de aquí a cien años, Lima) from FoNDUE-HTR/FONDUE-ES-PRINT-19 (CC BY 4.0), excluding canonical authors. Track 2 depth stratum; Tier 1 SegmOnto ALTO v4 truth. In CHURRO-DS; CHURRO-3B, CHURRO-DS-trained, and FoNDUE/FONDUE-ES-PRINT-19-trained Kraken models are excluded."),
        "E24": ("west_europe_americas", "1900_present", "1896–1984", "Latin", "French", "Archival typescripts", "extension", "Twenty-eight full single-page scans of 20th-century French archival typescripts across seven Paris-held works/dossiers (BnF Gallica, Archives nationales, BLJD Sorbonne) from HTR-United/tapuscorpus (CC BY 4.0). Track 2 depth stratum; Tier 1 SegmOnto ALTO v4 truth. In CHURRO-DS as tapus; CHURRO-3B, CHURRO-DS-trained, and Tapuscorpus-trained Kraken models are excluded."),
        "E25": ("west_europe_americas", "1900_present", "1940s", "Latin", "Italian", "Archival typescripts", "extension", "Twenty body pages across four 1940s Italian archival typewritten memoirs by Bishop Camillo Vittorino Facchinetti, O.F.M. (Archivio Storico provinciale dei Frati Minori di Lombardia, Milan), paired with diplomatic ALTO v4 XML transcriptions from FoNDUE-HTR/FONDUE-IT-PRINT-20 (CC BY). Track 2 depth stratum."),
        "E26": ("south_america", "1900_present", "1903–1928", "Latin", "Portuguese", "Printed books", "extension", "Forty double-validated (ProofreadPage level 4) pages across two public-domain pre-1930 Brazilian Portuguese printed books (Manuel Querino 1928, Salvador; Eduardo Prado 1903, São Paulo) from Portuguese Wikisource (CC BY-SA 4.0). Track 2 depth stratum. Not in CHURRO-DS."),
        "E27": ("west_europe_americas", "1750_1900", "1848–1853", "Latin", "Dutch", "Printed periodical and lecture", "extension", "Forty validated pages, twenty from each of two Dutch imprints."),
        "L10": ("central_eastern_europe", "1750_1900", "1891–1908", "Latin", "Polish", "Printed memoirs & fiction", "extension", "Memoirs and fiction printed in Warsaw. The memoir reference omits running heads and folios."),
        "L12": ("south_america", "1750_1900", "1849–1879", "Latin", "Spanish", "Handwritten private letters", "extension", "Forty handwritten pages from 36 private letters of the Ospina family, written in Bogotá, Medellín and other Colombian places, 1849–1879. The references are CorColombia’s scholarly paleographic edition, rendered diplomatically with the editors’ expansions omitted."),
        "L13": ("south_america", "1750_1900", "1893", "Latin", "Spanish", "Printed scientific periodical", "extension", "Four Buenos Aires issues contain scientific prose, chemical analyses and zoological inventory tables. The references follow validated Spanish Wikisource revisions."),
        "L14": ("oceania", "1900_present", "1916–1917", "Latin", "Hawaiian", "Printed prose", "extension", "Hawaiian prose from the first series of the Fornander Collection, printed in Honolulu. The references follow the page divisions published by Distributed Proofreaders."),
        "L15": ("northern_europe", "1500_1750", "1692–1720", "Latin", "Danish", "Handwritten parish register", "extension", "Forty full openings from the Ål parish register in western Jutland, with volunteer transcriptions from the Danish National Archives."),
        "L16": ("mesoamerica", "1500_1750", "Colonial era", "Latin", "Classical Nahuatl", "Handwritten census and land records", "extension", "Forty sides from the Ocotelolco census and a Teotihuacan land and lordship record. The references use the Amoxcalli transcriptions."),
        "L17": ("southern_africa", "1750_1900", "1884–1885", "Latin", "isiXhosa", "Newspaper", "extension", "Forty isiXhosa-led pages of Imvo Zabantsundu, published in Qonce. The reference follows the IsiXhosa Intellectual Traditions Digital Archive edition."),
        "L19": ("central_africa", "1750_1900", "1870", "Latin", "English", "Handwritten field diary", "extension", "Forty pages of David Livingstone’s field diary, written in Bambarre, now Kabambare. The Livingstone Online reference covers handwriting written over printed paper."),
        "L20": ("east_africa", "1750_1900", "1888", "Latin", "Mauritian Creole / French", "Printed folklore with editorial footnotes", "extension", "Twenty validated Mauritian Creole recto pages from Charles Baissac’s Le Folk-lore de l’Île-Maurice (preface signed Port-Louis, October 1887; published Paris, 1888). Tier 1 reference (two-contributor level-4 French Wikisource revisions, retaining 1888 orthography and printed-form {{corr}} readings; fifteen end-of-tale pages also include a continued French editorial footnote below the rule, 22.1% of characters)."),
        "L21": ("oceania", "1750_1900", "1827–1832", "Latin", "English", "Handwritten correspondence", "extension", "Forty leaf sides from James Hassall’s letterbook, written in colonial New South Wales. The references use the State Library of New South Wales volunteer transcriptions."),
        "L22": ("oceania", "1900_present", "Historical", "Latin", "Pacific Indigenous languages", "Local print and manuscripts", "extension", "Replacement pending. The previous Chamorro scripture draw was retired because its wording is widely available as searchable text."),
        "L23": ("south_america", "1750_1900", "1809–1889", "Latin", "Portuguese", "Handwritten letters", "extension", "Forty handwritten pages from 40 letters written in Rio de Janeiro, Bahia and other Brazilian places, 1809–1889, to Bahian statesmen and kin. The references are the semi-diplomatic edition of Cartas Brasileiras (UEFS Editora, 2011), with the editors’ expansions of abbreviations omitted. The facsimiles are small (500–650 px)."),
        "L24": ("caribbean", "1750_1900", "1885", "Latin", "French Guianese Creole", "Printed novel", "extension", "Forty French Guianese Creole prose pages from Alfred Parépou’s Atipa (roman guyanais), the first novel written in French Guianese Creole (1885). Tier 2 reference (single-proofreader level-3 French Wikisource page revisions with 1885 orthography retained)."),
        "L26": ("west_europe_americas", "1750_1900", "1893", "Latin", "Dakota", "Printed book", "extension", "Twenty-one pages of Abraham Lincoln toni kin, qa Aesop tawoyake kin, printed in Dakota (Riggs orthography) by students at the Santee Normal Training School, Santee Agency, Nebraska, in 1893. Tier 2 reference (single-proofreader level-3 multilingual Wikisource page revisions)."),
        "L33": ("caribbean", "1500_1750", "1688", "Latin", "Spanish", "Handwritten colonial correspondence and register", "extension", "Thirty-three pages from Trinidad: the governor’s letters, the auto freeing some 300 enslaved Indigenous people and the register of their names, with Native Bound Unbound’s transcriptions of the Archivo General de Indias file."),
        "L34": ("oceania", "1750_1900", "1837–1840", "Latin", "Wiradjuri / English", "Handwritten vocabulary tables", "extension", "Forty pages of James Günther’s Wiradjuri vocabulary from Wellington Valley, with English glosses and State Library of New South Wales volunteer transcriptions."),
        "L35": ("south_america", "1900_present", "1914", "Latin", "Mapudungun / Spanish", "Printed bilingual ethnography", "extension", "Forty parallel-column Mapudungun and Spanish pages from Manuel Manquilef’s Comentarios del Pueblo Araucano II: La Jimnasia Nacional, printed in Santiago de Chile in 1914 (Memoria Chilena 8193). Tier 2 reference (single-proofreader level-3 Spanish Wikisource page revisions with diplomatic 1914 orthography preserved)."),
        "L36": ("mena", "1900_present", "1938", "Latin", "Turkish", "Printed party yearbook", "extension", "Twenty-four pages of the Republican People’s Party yearbook for the Turkish Republic’s fifteenth anniversary, in 1930s Latin-script Turkish with circumflexes. The references are Turkish Wikisource pages validated by a second contributor. The map pin anchors the party’s seat in Ankara."),
        "L37": ("east_africa", "1900_present", "1925–1928", "Latin", "Malagasy", "Archival typescripts and handwritten manuscript", "extension", "Twenty complete single-page archival Malagasy leaves (19 faded 1925–1928 typescripts and 1 cursive handwritten manuscript leaf) from Jean-Joseph Rabearivelo’s Poèmes épars en malgache (Antananarivo, Madagascar). Tier 1 reference (scholarly TEI-XML edition by Claire Riffard and Clément Plancq, ITEM CNRS–ENS, CC BY-SA 4.0, paired with full-resolution EMAN scans)."),
        "L38": ("central_eastern_europe", "1900_present", "1938–1946", "Latin", "Czech", "Archival WWII & postwar typescripts", "extension", "Forty full single-page Czech archival typescripts (17 March 1938 BeGrenzte Flucht border/police reports and 23 1945–1946 Jewish Museum in Prague Early Holocaust Testimony protocols) from the EHRI Multilingual Dataset (FloChiff/ehri-dataset, CC BY 4.0). Track 2 depth stratum; Tier 1 reference from EHRI Online Editions ALTO v4 XML. Not in CHURRO-DS; EHRI Kraken models trained on this repo are excluded."),
        "L39": ("central_eastern_europe", "1900_present", "1945–1946", "Latin", "Hungarian", "Archival postwar typescripts", "extension", "Thirty full single-page Hungarian typewritten survivor-testimony protocols (DEGOB, 1945–1946, Hungarian Jewish Archives, Budapest) from the EHRI Multilingual Dataset (FloChiff/ehri-dataset, CC BY 4.0). Track 2 depth stratum; Tier 1 reference from EHRI Online Editions ALTO v4 XML. Not in CHURRO-DS; EHRI Kraken models trained on this repo are excluded."),
        "L40": ("northern_europe", "1900_present", "1941–1944", "Latin", "Danish", "Archival WWII diplomatic typescripts", "extension", "Thirty-two full single-page Danish typewritten diplomatic reports and despatches (1941–1944, Danish National Archives / Rigsarkivet, Copenhagen) from the EHRI Multilingual Dataset (FloChiff/ehri-dataset, CC BY 4.0). Track 2 depth stratum; Tier 1 reference from EHRI Online Editions ALTO v4 XML. Not in CHURRO-DS; EHRI Kraken models (danish_nfd_9783.mlmodel, ehri_nfd_9720.mlmodel) are excluded."),
        "L41": ("oceania", "1900_present", "ca. 1908", "Latin", "NSW Aboriginal dialects / English", "Handwritten vocabulary slips", "extension", "Forty handwritten vocabulary leaves from Vocabulary of New South Wales Aboriginal Dialects, Box 01 Volume 1 (A–CH, ca. 1908, Mitchell Library MLMSS 5677, State Library of New South Wales), compiling NSW Aboriginal dialect headwords with English glosses. Tier 1 multi-contributor FromThePage transcriptions marked Status: Complete."),
        "L42": ("caribbean", "1750_1900", "1755–1845", "Latin", "Dutch", "Handwritten colonial archival manuscripts", "extension", "Thirty-two Dutch Caribbean archival pages from Curaçao, Bonaire, Aruba (1.05.12.02, 15 pages) and St. Eustatius, St. Maarten, and Saba (1.05.13.01–03, 17 pages), 1755–1845, using Nationaal Archief human-transcribed PAGE XML ground truth (Zenodo 19450810, CC BY 4.0). Nationaal Archief/Loghi/Transkribus Dutch models trained on this release are excluded."),
        "L43": ("west_europe_americas", "1500_1750", "1632 / 1865", "Latin", "Wendat (Huron) / French", "Printed bilingual dictionary", "extension", "Forty two-column bilingual French–Wendat (Huron) dictionary and phrasebook pages from Gabriel Sagard’s Dictionaire de la langue huronne (1632 text; Librairie Tross reprint, Paris, 1865; leaves 322–338 [12 q4, 5 q3] and 400–422 [23 q3] on French Wikisource, CC BY-SA 4.0). Tier 2 (mixed q3/q4 Wikisource revisions). Preserves historical long s (ſ), u/v, i/j, and 17th-century Wendat orthography verbatim. Not in CHURRO-DS."),
        "L44": ("oceania", "1750_1900", "1836–1850", "Latin", "Hawaiian", "Handwritten royal correspondence", "extension", "Twenty-one 19th-century handwritten Hawaiian letters by aliʻi (King Kamehameha III / Kauikeaouli, Governor M. Kekūanaōʻa, and Queen Kalama, 1836–1850) from the Hawaiian Mission Houses Historic Site and Archives Aliʻi Letters collection via the held-out test and validation splits of Jaxson123/Hawaiian-Alii-Letters-HTR (pinned revision 4b1e58b0). Tier 1 institutional human transcriptions (eScriptorium PAGE-XML, zero editorial brackets, original 19th-century orthography and handwritten insertion carets preserved verbatim). Not in CHURRO-DS."),
        "L45": ("west_europe_americas", "1500_1750", "1514–1537", "Latin", "Latin", "16th-century humanist letterpress print", "extension", "Forty full single-page scans of 16th-century Neo-Latin humanist letterpress prints by Johann Sapidus (1514–1537, Strasbourg, Sélestat, Basel) from FoNDUE-HTR/FONDUE-LA-PRINT-16 (CC BY 4.0). Track 2 depth stratum."),
        "L46": ("west_europe_americas", "1500_1750", "18th c.", "Latin (German Kurrent)", "German", "Handwritten archival manuscript", "extension", "Forty full single-page camera scans of the first-half 18th-century German Kurrent manuscript Ausführlich Musicalisches Protocoll (Luzerner Bibliothek) from FoNDUE-HTR/FONDUE-DE-MSS-18 (CC BY 2.0). Track 2 depth stratum."),
        "L47": ("oceania", "1750_1900", "ca. 1864–1868", "Latin", "Ngarla / Italian", "Handwritten bilingual vocabulary", "extension", "Twenty-three manuscript vocabulary pages (NewNorcia38c-4004..4043, ca. 1864–1868) from Pietro Ferrara’s Italian–Ngarla manuscript held in the New Norcia Benedictine Mission Archives (Pilbara WA, AIATSIS W40) via the Nyingarn Repository. NFC-normalized diplomatic transcription; modern English glosses excluded. Not in CHURRO-DS."),
        "L27": ("northern_europe", "1900_present", "1923", "Latin", "Swedish", "Printed literary essays", "extension", "Forty pages of Carl David Marcus’s Nordiska essayer, published in Helsinki. Tier 2 reference (single-proofreader level-3 Swedish Wikisource transcriptions)."),
        "L31": ("west_africa", "1750_1900", "1702–1865", "Latin", "Dutch", "Handwritten colonial archival manuscripts", "extension", "Forty manuscript pages from the Dutch Gold Coast (Elmina, Accra, Axim, Shama, Butre, Sekondi, Kumasi, and Cape Coast, present-day Ghana) across Nationaal Archief inventories 1.05.14, 1.05.01.02, and 2.10.01. Nationaal Archief’s human-transcribed PAGE XML supplies the diplomatic references; Dutch HTR models trained on those Zenodo releases are excluded from scoring."),
        "N7": ("east_asia", "1900_present", "1905", "Japanese (kanji and kana)", "Japanese", "Printed vertical book text", "extension", "Twenty-three pages of Endō Ryūkichi’s Kokkaron, a 1905 Tokyo treatise on the state. Tier 2 reference (mixed 10 validated and 13 proofread Japanese Wikisource page revisions)."),
        "N8": ("mena", "1750_1900", "1831–1907 (Qajar)", "Arabic (Perso-Arabic)", "Persian", "Periodicals, pamphlet and royal decree", "extension", "Thirty-seven pages from four Qajar sources. The validated Persian Wikisource references retain headings present in the published editions."),
        "N9": ("east_asia", "1750_1900", "c. 1897–1923", "Hangul / Hanja", "Korean", "Historical print and woodblock spreads", "extension", "Forty pages from four editions. The validated Korean Wikisource references preserve the published body, historical Hangul and Hanja."),
        "N10": ("south_asia", "1750_1900", "1860s–1880s", "Arabic (Nastaliq)", "Urdu", "Periodical, legal and other local print", "extension", "Forty pages of Urdu Nastaliq print, including the Hyderabad journal Funun, a Lahore local history, and legal, land-survey and farming manuals. The Center for Language Engineering supplies page-matched human transcriptions."),
        "N11": ("south_asia", "1750_1900", "1887 and 1894", "Bengali", "Bengali", "Printed verse & short stories", "extension", "Two Calcutta editions with validated Bengali Wikisource references."),
        "N12": ("se_asia_other", "1900_present", "1924", "Latin (Quốc ngữ)", "Vietnamese", "Printed administrative survey", "extension", "Forty pages on public health, infrastructure, trade and local administration from a Hanoi imprint. Validated Vietnamese Wikisource references. The VietAge-OCR check found zero matches."),
        "N13": ("mena", "1500_1750", "Historical", "Syriac (Serto)", "Classical Syriac", "Handwritten manuscripts", "extension", "Replacement pending. The retired Vienna Gospel draw came from the source dataset used to train a public Transkribus Serto reader."),
        "N14": ("east_africa", "1750_1900", "1837–1839", "Ethiopic", "Ge’ez", "The Acts of Lālibalā (handwritten)", "extension", "Forty folio sides of British Library Or 718, a two-column parchment manuscript copied in Gondar. References follow the Beta maṣāḥǝft scholarly edition."),
        "N15": ("west_africa", "1900_present", "20th century (copy undated)", "Arabic (Ajami)", "Hausa", "Handwritten poetry", "extension", "Forty pages of Aliyu Namangi’s Infiraji 4, photographed in full. The manual reference preserves Hausa Ajami letters, vowel marks and Arabic phrases."),
        "N16": ("central_eastern_europe", "1900_present", "1907", "Armenian", "Armenian", "Printed poetry (The Bells of Dawn)", "extension", "Forty pages from Shushanik Kurghinian’s first fascicle, with published Armenian Wikisource references for the poetry and headings. Tier 2 reference (mixed 5 validated and 35 proofread Armenian Wikisource leaves)."),
        "N20": ("south_asia", "1750_1900", "1840", "Tamil and Latin", "Tamil and English", "Printed vocabulary and dialogues", "extension", "Thirty-six pages with published Tamil Wikisource references that read English and Tamil entries together. Tier 2 reference (mixed proofread/validated Tamil Wikisource leaves)."),
        "N21": ("himalayas_tibetan_plateau", "1900_present", "Historical", "Tibetan (Uchen)", "Tibetan", "Woodblock facsimiles", "extension", "Replacement pending. All 40 pages of the retired Old Zhol draw are in the public ALL-BDRC training split."),
        "N22": ("south_asia", "1900_present", "1923 and 1929", "Gujarati", "Gujarati", "Printed histories of labour and tax resistance", "extension", "Twenty pages each from Mahadevbhai Desai’s accounts of the Ahmedabad mill strike and Bardoli Satyagraha. Validated Gujarati Wikisource body text omits running heads and folios."),
        "N23": ("se_asia_other", "1900_present", "1923", "Thai", "Thai", "Printed diplomatic records", "extension", "A Bangkok edition of records of the 1850–1851 U.S. mission to Siam. Tier 2 reference (single-proofreader level-3 Thai Wikisource text preserving historical spelling, folios and numbered lists)."),
        "N24": ("se_asia_other", "1900_present", "c. 1961", "Myanmar", "Burmese", "Printed classical verse with footnotes", "extension", "Forty phone photographs of a Rangoon-era edition of Letwe Thondara’s 1769 military verse narrative, the Nandisena pyo, with the editor’s variant-reading footnotes. Tier 2 reference (Burmese Wikisource pages proofread by one contributor, level 3). The map pin anchors Yangon."),
        "N25": ("se_asia_other", "1900_present", "1922 and 1927", "Javanese (Aksara Jawa)", "Javanese", "Printed books", "extension", "Two colonial-era editions with validated Wikisumber references. GPT-6.2 Sol returned Javanese letters on 7 of 40 pages and marked text illegible on every page."),
        "N26": ("mena", "1900_present", "1919", "Coptic", "Sahidic Coptic", "Printed martyrdom account", "extension", "Forty pages of Georgy Sobhy’s Cairo edition of The Martyrdom of Saint Helias. Coptic Scriptorium’s page references preserve column reading order, abbreviations and supralinear marks."),
        "N27": ("mesoamerica", "1500_1750", "1642–1744", "Latin", "Colonial Valley Zapotec", "Handwritten bills of sale and testaments", "extension", "Twenty-three handwritten pages of Zapotec bills of sale, testaments, a receipt and a petition written by town scribes in the Valley of Oaxaca, 1642–1744. The references are Ticha’s checked transcriptions, rendered diplomatically. They replace the retired Popol Wuj draw."),
        "N28": ("mena", "1000_1500", "Medieval", "Syriac (Estrangelo)", "Classical Syriac", "Handwritten manuscript openings", "extension", "Replacement pending. The retired Jerusalem New Testament draw came from the manuscript used to train a public Transkribus Estrangelo reader."),
        "N29": ("south_asia", "1750_1900", "1868", "Malayalam", "Malayalam", "Printed chronicle", "extension", "Forty pages of the second edition of Keralolpatti, printed in Mangalore. Validated Malayalam Wikisource references cover the body, section headings and printed footnotes."),
        "N30": ("south_asia", "1900_present", "1927", "Odia", "Odia", "Printed folk tales", "extension", "Forty pages of the sixth edition of Kathalahari, printed at the Dutta Press in Cuttack. Validated Odia Wikisource references cover body text, verse and printed footnotes."),
        "N31": ("south_asia", "1900_present", "1920", "Kannada", "Kannada", "Printed history", "extension", "Forty pages of V. B. Alur’s Karnataka Gatavaibhava, published in Dharwad. Validated Kannada Wikisource references preserve historical spelling and quotations in the printed language."),
        "N32": ("south_asia", "1900_present", "1916", "Telugu", "Telugu", "Printed textbook", "extension", "Forty pages of V. Sreenivasa Rao’s Vruksha Sastramu, a Telugu botany textbook published in Madras. Validated Telugu Wikisource references preserve historical spelling and in-body headings."),
        "N33": ("south_asia", "1750_1900", "1896", "Gurmukhi", "Hindustani", "Printed tale", "extension", "Forty pages from the Lahore edition of Sabha Shingar, a telling of Hatim Tai’s adventures in Gurmukhi. Validated Punjabi Wikisource references preserve the historical text."),
        "N34": ("west_europe_americas", "1750_1900", "Late 19th century", "Latin", "Welsh", "Printed religious history", "extension", "Forty pages from the Caernarfon reprint of Robert Jones’s Drych yr Amseroedd, a history of religious dissent in Wales. Validated Welsh Wikisource references retain historical spelling and diacritics."),
        "N35": ("central_eastern_europe", "1000_1500", "Late 10th–early 11th century", "Old Cyrillic", "Old Church Slavonic", "Handwritten saints’ lives and liturgical readings", "extension", "Forty sides from the Ljubljana portion of the Codex Suprasliensis. The folio-aligned reference preserves historical letters and abbreviations. The pin anchors the Preslav literary tradition."),
        "N36": ("west_europe_americas", "0_1000", "Late Antiquity", "Gothic alphabet", "Gothic", "Handwritten documents", "extension", "Replacement pending. The retired Codex Argenteus draw is Gospel text. The surviving Gothic legal records contain only short passages."),
        "N37": ("se_asia_other", "1900_present", "Late 20th century (c. 1991)", "Balinese (Aksara Bali)", "Balinese", "Handwritten palm-leaf poem", "extension", "Forty photographs from Gaguritan Balangtamak, each showing two palm-leaf sides. Tier 2 reference (Balinese Wikisource proofread revisions, not restricted to level-4 Validated). GPT-6.2 Sol Low marked text illegible on every photograph and returned zero Balinese letters. The map pin anchors the Buleleng region at Singaraja."),
        "N38": ("south_asia", "1900_present", "1981–1989", "Sinhala", "Sinhala", "Scanned legislative acts", "extension", "Forty pages from forty Sri Lankan acts, paired with manually corrected Sinhala transcriptions. The map pin anchors Sri Lanka at Colombo."),
        "N39": ("se_asia_other", "1900_present", "1908", "Latin (historical Tagalog orthography)", "Tagalog", "Printed civic history", "extension", "Forty pages of historical Tagalog prose on geography, voyages, and early encounters in the Philippines from Sofronio G. Calderón’s Pagkatuklas sa ating lupain, printed in Manila. Tier 2 reference (mixed 35 proofread level-3 and 5 validated level-4 Tagalog Wikisource revisions keeping historical spelling and diacritics)."),
        "N44": ("mena", "1900_present", "1962", "Arabic (naskh print)", "Arabic", "Printed poetry book", "extension", "Forty pages of the 1962 Benghazi edition of Aḥmad Rafīq al-Mahdawī’s poems from his years in Turkey, 1925–1946, with their printed footnotes. The references are Arabic Wikisource pages validated by a second contributor."),
        "N49": ("mena", "1900_present", "1931", "Arabic (Tunisian letterpress)", "Arabic", "Printed lecture monograph", "extension", "Twenty-two body pages of Shaykh Aḥmad Bayram’s 1931 Tunis lecture on the Arabic language, printed by al-Maṭbaʿa al-Tūnisiyya. The references are Arabic Wikisource pages validated by a second contributor in December 2026."),
        "N50": ("mena", "1000_1500", "1002–1003", "Coptic", "Sahidic Coptic", "Handwritten parchment codex", "extension", "Twenty-three two-column pages from the Vatican leaves of CLM 359, a White Monastery codex of canonical and conciliar texts dated by its colophon. Tier 1 reference (peer-reviewed SCAM dataset paper, ICDAR 2026, expert Coptologist diplomatic transcriptions cross-checked letter-for-letter against the separately published page RTF; SCAM is a public HTR training set)."),
        "N51": ("mena", "1000_1500", "11th–15th c.", "Hebrew (Judaeo-Arabic)", "Judaeo-Arabic", "Handwritten documentary manuscript", "extension", "Twenty-two handwritten Judaeo-Arabic documentary pages (letters, legal deeds, queries and a merchant list) from the Cairo Geniza deposit in Fustat, preserved at Cambridge University Library. The references are published scholarly transcriptions mirrored in the Princeton Geniza Project with explicit IIIF canvas alignment."),
        "N52": ("east_africa", "1900_present", "20th c. (undated copybook, pre-1980)", "Arabic (Swahili Ajami)", "Swahili", "Handwritten Ajami poetry", "extension", "Forty handwritten Swahili Ajami pages of Utendi wa Jaʿfar (Manuscript R), a narrative religious ballad in a red copybook edited by Kevin Donnelly and Sh. Yahya Ali Omar (2015). Reference text is verbatim from the published CSV; page starts follow Jan Knappert’s red marginal stanza numerals."),
        "N53": ("mena", "1750_1900", "1864–1890", "Arabic (Maghrebi hand)", "Arabic", "Handwritten historical manuscripts", "extension", "Twenty full pages from five nineteenth-century Maghrebi Arabic historical manuscripts at BULAC: a Wazzan hagiography, Tunisian and Libyan chronicles, a history of Ṣāliḥ Bey of Constantine and the autobiography of Abū Raʾs al-Nāṣirī. References are the TariMa project’s published PAGE XML (RASAM 2 guidelines). CHURRO-DS draws on TariMa, so CHURRO-trained models are excluded here."),
        "N54": ("se_asia_other", "1750_1900", "1837", "Arabic (Jawi)", "Malay (Jawi)", "Jawi book in a calligraphic hand", "extension", "Forty pages of a Jawi volume on the customs of the Malay kings, credited on Commons to Abdullah bin Abdul Kadir and dated 1837, from a Google/HathiTrust scan. The references are Validated Malay Wikisource pages. The map pin anchors Singapore."),
        "N55": ("west_europe_americas", "1500_1750", "1640–1675", "Hebrew (Ashkenazi cursive)", "Hebrew", "Handwritten communal minute book (pinkas)", "extension", "Twenty-two full pages from the seventeenth-century Frankfurt am Main Jewish community minute book (pinkas) in Ashkenazi cursive Hebrew script (with early modern Western Yiddish legal/communal terms), from The Pinkas Dataset (Kurar Barakat, Rabaev & El-Sana, ICDAR 2019; Zenodo 3569694, CC BY 4.0). Track 2 depth stratum. CHURRO-DS draws on Pinkas, so CHURRO-trained and Pinkas-trained models are excluded here."),
        "N56": ("west_europe_americas", "1750_1900", "1830–1940", "Latin (Norwegian cursive)", "Norwegian", "Handwritten letters & diaries", "extension", "Forty full pages of handwritten Norwegian letters and diary entries (1830–1940, forty different writers) from the National Library of Norway’s Digimanus collection, in the official NorHand v3 test split (Beyer & Solberg, National Library of Norway; curated by Teklia; CC BY 4.0). Track 2 depth stratum. CHURRO-DS draws on NorHand, so CHURRO-trained and NorHand-trained models are excluded here."),
        "N57": ("mena", "pre0", "3rd c. BCE (c. 260–240 BCE)", "Greek (Ptolemaic documentary)", "Ancient Greek", "Documentary Greek papyri", "extension", "Twenty-one 3rd-century BCE Ptolemaic Greek documentary papyri (letters, accounts, memoranda) from the Zenon archive at Philadelphia in the Fayum, Egypt, from the D-Scribes Ground-Truthed Data Set of Zenon Papyri (Marthot-Santaniello & Hodel; Zenodo 6565706, CC BY 4.0). First Pre-0 BCE stratum; diplomatic original-script Greek Unicode without editorial restorations. CHURRO-DS draws on Zenon papyri, so CHURRO-trained and D-Scribes Zenon-trained models are excluded here."),
        "N58": ("west_europe_americas", "0_1000", "9th–10th c. CE", "Latin (Caroline Minuscule)", "Latin", "Non-scriptural parchment manuscripts (grammar, logic, history, encyclopedia)", "extension", "Forty single-page 9th–10th century CE Latin Caroline Minuscule manuscript pages across four non-scriptural works from BSB Munich and Stiftsbibliothek St. Gallen (Eutyches Ars de Verbo, Alcuin Dialogus de dialectica, Ratpert Casus Sancti Galli, and Isidore Etymologiae), from the Caroline Minuscule Model (CMM) dataset (Geelhaar & Pürstinger; Zenodo 16613534, CC BY 4.0) paired with institutional IIIF scans. First 0–1000 CE stratum. Transkribus CMM, CHURRO-3B, and CHURRO-DS-/CMM-trained models are excluded here."),
        "N59": ("mena", "1000_1500", "1012–1259 (11th–13th c.)", "Arabic (documentary chancery & mercantile hands)", "Arabic", "Handwritten state documents, legal deeds & letters", "extension", "Twenty-one medieval Egyptian Arabic-script documentary leaves (12 Fatimid/Ayyubid state documents, 3 legal deeds, and 6 letters) from the Cairo Geniza at Cambridge University Library (CUDL), paired with pinned scholarly diplomatic editions in the Princeton Geniza Project (Khan, Aodeh, Zinger, Umrethwala & Elbaum). All 21 are disjoint from N51 (Judaeo-Arabic)."),
        "N60": ("central_eastern_europe", "1900_present", "1919–1935", "Cyrillic (Ukrainian archival cursive & print)", "Ukrainian", "Archival pen-and-ink letters & mixed documents (ЦДАВО)", "extension", "Twenty-one clean archival Ukrainian pages (1919–1935) from the Central State Archive of Supreme Bodies of Power and Government of Ukraine (ЦДАВО, including Ukrainian émigré correspondence in Prague and Berlin): ten pure pen-and-ink handwritten pages, nine mixed typed/printed and handwritten documents, and two archival print/typescript pages, from the twice-human-verified RUKOPYS v3.0 test split (Ukrainian Catholic University, CC BY 4.0). First Ukrainian stratum. RUKOPYS-trained models are excluded here."),
        "N61": ("mena", "1500_1750", "Undated codices (copies of 7th c. Armenian Book of Canons)", "Armenian (two-column minuscule/cursive)", "Classical Armenian", "Handwritten canon law manuscripts", "extension", "Twenty-one clean two-column handwritten Classical Armenian canon law manuscript pages (6 from BnF Arménien 172, ff. 215v–223v; 15 from UCLA Armenian MS 72, ff. 64v–73v; 1,034 lines, 16,110 chars) from nomikos-project/armenian-manuscript-htr (NOMOS project, LMU Munich; transcriptions by Dr. Federico Alpi, CC BY 4.0; images under BnF/Gallica and UCLA Library Special Collections terms, private/non-redistributed). First handwritten Classical Armenian stratum. NOMIKOS-trained models are excluded here."),
        "N62": ("west_europe_americas", "0_1000", "9th c. CE (c. 869 CE)", "Latin (Caroline Minuscule)", "Latin", "Non-scriptural historical chronicle (Liber Pontificalis)", "extension", "Forty single-page 9th-century CE (c. 869 CE) Latin Caroline Minuscule folios of the Liber Pontificalis from Vienna, Österreichische Nationalbibliothek, Cod. 473 (Abbey of Saint-Amand historical compendium), from HTR Winter School 2023/2024 - Carolingian Latin (Grifoni, Pürstinger, Stein et al., IMAFO / ÖAW; Zenodo 10610704, CC BY 4.0). Transkribus CMM, CHURRO-3B, and CHURRO-DS-/CMM-trained models are excluded here."),
        "N63": ("west_europe_americas", "1000_1500", "1208–1499 CE", "Latin (medieval notarial chancery hands)", "Medieval Latin / Medieval Catalan", "Handwritten parchment notarial charters (AMSMB)", "extension", "Twenty-eight clean medieval parchment notarial charters (1208–1499 CE; 16 test + 12 validation splits, 938 lines, 179,975 chars; testaments, sales, emphyteuses, donations, marriage contracts) from the Arxiu dels Marquesos de Santa Maria de Barberà (Catalonia, Spain), published in AMSMB HTR (Coll Ardanuy, Berganzo-Besga, Sarobe & Cuadrada, ICDAR 2025; BSC Dataverse perma:BSC/0VB0MC, CC BY-SA 4.0). Primarily Medieval Latin with Medieval Catalan vernacular clauses and names. 0 CHURRO-DS image/metadata hits; AMSMB-trained models are excluded here."),
        "N64": ("mena", "1000_1500", "1007–1184 (11th–12th c.)", "Hebrew (medieval documentary & square hands)", "Hebrew / Aramaic", "Handwritten legal deeds, letters, poems & lists", "extension", "Twenty medieval Egyptian Hebrew- and Aramaic-language documentary and occasional leaves (7 legal deeds, 5 letters, 3 praise poems, 3 memorial/genealogical lists, 1 colophon, 1 legal responsum; 346 lines, 12,226 chars) from the Cairo Geniza (17 CUL/Mosseri via CUDL, 2 Bodleian, 1 JTS), paired with pinned scholarly diplomatic editions in the Princeton Geniza Project (Gil, Mann, Friedman, Goitein, Goitein-Friedman, Ashur & Weiss). All 20 are disjoint from N51 (Judaeo-Arabic) and N59 (Arabic-script)."),
        "N65": ("se_asia_other", "1750_1900", "19th–early 20th c. (1901, 1905, 1923 dated colophons; VNPF range 1667–1957)", "Han / Chữ Nôm (vertical woodblock)", "Vietnamese (Chữ Nôm) / Literary Chinese", "Historical Hán-Nôm woodblock imprints", "extension", "Twenty-one clean, high-resolution, watermark-free, standard-Unicode Vietnamese Hán-Nôm woodblock pages (3,757 chars incl. newlines) across five works from Aerbote88/nom-ocr-data (Digitizing Vietnam, Columbia × Fulbright; CC-BY-4.0 annotations over VNPF/NLV/Columbia scans, publish_image=false): Bảo xích tiện ngâm (7 pp.), Chiêu Quân tân truyện (1 p., 1923), Cổ Châu Phật bản hạnh (7 pp.), Hương Sơn Quan Thế Âm chân kinh tân dịch (3 pp.), and Lạc thiện quốc âm chân kinh (3 pp., 1905). Excludes Vatican-watermarked low-res scans, PUA/IDS/uncertain chars, and heavy interlinear commentary. First Chữ Nôm stratum. Kandianguji, Nôm Na Việt, and nom-ocr-data-trained models are excluded here."),
        "N66": ("central_eastern_europe", "1900_present", "1891–1945", "Latin (Romanian historical print)", "Romanian", "Historical printed books (ro.wikisource Validat)", "extension", "Thirty-eight double-validated (ProofreadPage quality level 4 / Category:Validat) pages across fifteen distinct pre-1950 public-domain Romanian printed books (1891–1945; 65,599 chars, 960–1280 px wide; literary criticism, essays, history, philosophy, travel, ethnography, lectures, and novel) from Romanian Wikisource and Wikimedia Commons. First Romanian stratum; preserves historical orthography (incl. 1891 breve-i/u ĭ, ŭ, ĕ and 1925 Megleno-Romanian phonetic glyphs) with canonical comma-below diacritics (ș, ț)."),
        "N67": ("east_africa", "1000_1500", "1431–1434 & 1746–1755", "Ethiopic (bichromatic manuscript hands)", "Classical Ethiopic (Geʾez)", "Handwritten hagiographical parchment manuscripts", "extension", "Twenty two-column Classical Ethiopic (Geʾez) parchment manuscript folio sides from the British Library via geezorg/emufi-training-set (pinned commit 205878a7): 11 folios of BL Or 719 (1431–1434, Gadla Qeddus Lālibalā, ff. 7r–12r) and 9 folios of BL Or 699 (1746–1755, History of Baralam and Yewasef, ff. 4r–8r; 787 lines, 12,827 chars). EMUFI private-use bichromatic punctuation and rubricated numerals are mapped deterministically to standard Unicode Ethiopic (።, ፣, ፩–፲); ornamental borders omitted. Disjoint from N14 and N41 (Amharic). Exclude Ethiopic models fine-tuned on BL Or 719/699 or EMUFI."),
        "N68": ("west_europe_americas", "0_1000", "Late 10th c. CE (c. 970–999 CE)", "Latin (Insular & Caroline Minuscule)", "Old English / Latin", "Non-scriptural bilingual monastic rule (Rule of St. Benedict)", "extension", "Forty single-page late-10th-century CE (c. 970–999 CE) Old English and Latin parchment folios of Oxford, Corpus Christi College, MS 197 (oldest surviving witness of Æthelwold's Old English translation of the Regula Sancti Benedicti, interleaved with Latin chapters; 10 bilingual, 10 Latin-only, 20 Old English-only; 944 lines, 37,499 chars), from the bilingual Rule of St. Benedict dataset (Vlachou Efstathiou, Faulkner & Magnanti; Zenodo 21242748, CC BY 4.0, published 2026-07-07). Excludes mid-11th c. witnesses (CCCC178, BL-CTAiv), partial folios (<15 lines), and 27 folios with MUFI PUA glyphs. Third 0–1000 CE stratum and first Old English stratum. Exclude models fine-tuned on Zenodo 21242748."),
        "N69": ("mena", "1500_1750", "1626 CE (17th c.)", "Arabic (Christian Arabic Naskh)", "Arabic (Christian Arabic)", "Handwritten hagiographical manuscript (Menologion)", "extension", "Twenty two-page right-to-left microfilm openings (893 lines, 59,630 chars) of the 17th-century (A.D. 1626) Christian Arabic Menologion of Antioch manuscript Sinai Arabic 423 (St. Catherine's Monastery, Mount Sinai, Egypt), drawn from the Agapet Christian Arabic HTR Model Training Datasets (Ibrahim & DiRusso, Zenodo 15473122, CC BY 4.0). Spotless zero-bracket expert-corrected PAGE XML transcriptions in original-script Arabic Unicode. First medieval/early-modern Christian Arabic Sinai stratum. Exclude Agapet and models trained on Sinai Arabic 423."),
        "N71": ("west_europe_americas", "1750_1900", "1854", "Cherokee syllabary (letterpress print)", "Cherokee", "Printed syllabary reading primer", "extension", "Twenty secular printed pages (leaves 1–20; 7,043 chars; leaves 21–24 Catechism excluded) of Cherokee Primer (Park Hill: Mission Press, Edwin Archer, Printer, 1854; Yale Beinecke Zc15 C5b 854ch), paired with pinned q3/q4 ProofreadPage revisions on multilingual Wikisource (wikisource.org). Tier 2 (mixed q3/q4 Wikisource revisions: 4 q4, 16 q3). Covers title page, full Cherokee syllabary chart, illustrated vocabulary tables, short reading lessons, punctuation guide, and Cherokee numerals 1–1000. First printed Cherokee syllabary stratum (complementary to N42 handwritten Cherokee manuscripts)."),
        "N70": ("mena", "1500_1750", "1545 CE (16th c.)", "Syriac (Serto / Western Syriac)", "Classical Syriac", "Handwritten biblical manuscript (Gospels)", "extension", "Twenty-nine clean single-page folio sides (527 MainZone lines, 25,565 chars) of ÖNB Cod. Syr. 1 (Syriac Gospels in Serto script, copied in 1545 AD by Moses of Mardin in Vienna), paired with manually corrected PAGE XML transcriptions from HTR Winter School 2024 (Aboud Ishac, Roughan et al.; Zenodo 14714089, CC BY 4.0). MainZone lines only in original-script Syriac Unicode (no vowel dots or qushoyo/rukokho). First Classical Syriac stratum. Exclude Vienna Syriac Gospels and models trained on ÖNB Cod. Syr. 1."),
        "N72": ("central_eastern_europe", "1750_1900", "1889–1908", "Latin (Croatian historical print)", "Croatian", "Historical printed books (hr.wikisource Provjereno)", "extension", "Thirty-nine double-validated (ProofreadPage quality level 4 / Kategorija:Provjereno) pages across five pre-1950 public-domain Croatian printed books published in Zagreb (1889–1908; 74,967 chars, 1280 px wide; literary criticism, orthography manual, literary preface, history, and historical ethnography) from Croatian Wikisource and Wikimedia Commons / hr.wikisource.org. First Croatian (and South Slavic Latin) stratum; preserves historical orthography (incl. pre-1892 etymological spellings) and all Croatian diacritics (č, ć, đ, š, ž)."),
        "N73": ("central_eastern_europe", "0_1000", "10th c. CE (c. 900–1000 CE)", "Greek (Byzantine round minuscule)", "Ancient Greek", "Non-scriptural classical Greek epigrams & poetry (Anthologia Palatina)", "extension", "Forty single-page 10th-century CE (c. 900–1000 CE, Constantinople) Byzantine round minuscule parchment folios of Codex Heidelbergensis Palatinus graecus 23 (Anthologia Palatina / Greek Anthology; DOI 10.11588/diglit.3449; 1,716 MainZone lines, 60,760 chars; 3242×5052 / 3269×5080 px), from htr_cpgr23 (Guénette, Verstraete, Chagué & Vitali-Rosati; CC BY 4.0). Selects the 40 MainZone-bearing folios with the fewest MarginTextZone lines (0–8 excluded margin lines). First 0–1000 CE Greek manuscript stratum. CHURRO-DS cbeaba69 contains 40/40 images (31 train, 4 dev, 5 test), so CHURRO-3B, CHURRO-DS-trained models, Meleagre HTR models, and any model trained on htr_cpgr23 / CPgr23 are excluded here."),
        "N74": ("west_africa", "1750_1900", "19th c. (composed c. 1842; undated Sokoto offset edition)", "Arabic (Hausa Ajami)", "Hausa", "Handwritten/offset Ajami poetry", "extension", "Twenty-one portrait manuscript pages (pp. 2–22; 349 lines, 23,991 chars, 2149×2665 px) of 19th-century Sokoto Caliphate Hausa Ajami poetry by Nana Asmāʾu bint al-Shaykh ʿUthmān ibn Fūdī (Godaben Gaskiya 9 pp., Tabbat Haqiqan 1 10 pp., Wa’azi 2 pp.; decorative cover excluded) from the undated Sokoto History Bureau offset edition (P.M.B. 2180), paired with manually transcribed diplomatic ALTO XML from Yousuf et al., Ajami Handwritten Text Recognition Dataset v2 (Zenodo 20392539, CC BY 4.0). Completely disjoint from N15 (Aliyu Namangi, Infiraji 4, 20th c.). Exclude Hausa/Ajami HTR models trained on Zenodo 20392539 or 15691686."),
        "N75": ("south_asia", "1500_1750", "1675 CE (17th c.)", "Pracalit / Newa", "Newar (Nepal Bhasa)", "Handwritten pothi manuscript (Vetālapañcaviṃśati)", "extension", "Forty single-page landscape pothi folio sides (240 lines, 13,780 chars, 998–999×320–324 px) of Staatsbibliothek zu Berlin MS HS. Or. 6414 (Vetālapañcaviṃśati, Newar, dated 1675 CE), drawn from Dr Alexander O'Neill's Transkribus GT PAGE XML (Zenodo 6967421, DOI 10.5281/zenodo.6967421, CC BY 4.0; scriptio continua in pure Pracalit / Newa Unicode U+11400–U+1147F; single TextRegion, 6 lines/folio, marginal folio numerals excluded). First Newar (new) and first Pracalit / Newa (Newa) script stratum. CHURRO-DS cbeaba69 contains 13/40 exact image SHA-256 hits (10 train, 1 dev, 2 test), so CHURRO-3B, CHURRO-DS-trained models, Alexander O'Neill's Transkribus model_id=41561, and any model trained on Zenodo 6967421 / HS. Or. 6414 are excluded here."),
        "N40": ("mena", "1500_1750", "1734", "Arabic (Maghrebi hand)", "Arabic", "Handwritten treatise", "extension", "Forty folio sides from a commentary on al-Akhḍarī’s poem about arithmetic and inheritance. The reviewed references cover the main column. The Biskra pin anchors the author’s regional tradition."),
        "N41": ("east_africa", "1900_present", "1932", "Ethiopic", "Amharic", "The History of the Land of Gondar (handwritten)", "extension", "Forty folio sides of BnF Éthiopien 616 (Griaule 308), a single-column parchment Amharic chronicle copied in Gondar in 1932. References follow the Beta maṣāḥǝft scholarly TEI edition."),
        "N42": ("west_europe_americas", "1900_present", "1903–1964", "Cherokee syllabary", "Cherokee", "Handwritten letters, civic records & story notebooks", "extension", "Forty handwritten Cherokee syllabary manuscript pages from the Jack and Anna Kilpatrick Collection at Yale’s Beinecke Library (letters, Keetoowah Society and Cherokee Republican constitutional records, and Willie Jumper’s 1964 story notebooks), with scholarly transcriptions from DAILP’s Cherokees Writing the Keetoowah Way."),
        "N45": ("west_africa", "1900_present", "Texts dated 1903–1907", "Arabic (Wolof Ajami)", "Wolof", "Handwritten poetry", "extension", "Forty pages of verse by Serigne Mor Kayre, preserved by his family in Touba, Senegal. The reviewed transcripts retain Wolof Ajami letters, vowel marks, numerals and Arabic phrases."),
        "N48": ("west_africa", "1900_present", "20th century", "Arabic (Wolof Ajami)", "Wolof", "Handwritten poetry and printed speeches", "extension", "Forty pages from Touba, Senegal, including accounts of the mosque construction and 1980s public works, and speeches from 1971–72. Specialists transcribed and independently reviewed the references."),
    }

    # Pre-index frozen 895 cloud and local/open scores by stratum.
    cloud_by_stratum: dict[str, list[tuple[float, str]]] = {}
    local_by_stratum: dict[str, list[tuple[float, str]]] = {}

    hydrogen = (built.get("ocr_scorers") or {}).get("hydrogen_public") or {}
    for sid, row in (hydrogen.get("by_stratum") or {}).items():
        if row.get("strict_h2") is not None:
            cloud_by_stratum.setdefault(sid, []).append((round(100 * row["strict_h2"], 2), "Gemini 4 Hydrogen (low)"))
        if row.get("strict_37") is not None:
            cloud_by_stratum.setdefault(sid, []).append((round(100 * row["strict_37"], 2), "Gemini 3.7 Flash"))

    sol_strata = ((built.get("gpt_subscription_ocr_full") or {}).get("public") or {}).get("strata") or {}
    for sid, row in sol_strata.items():
        val = ((row.get("routes") or {}).get("gpt") or {}).get("strict_nes")
        if val is not None:
            cloud_by_stratum.setdefault(sid, []).append((round(100 * val, 2), "GPT-6.2 Sol (low)"))

    luna_groups = (((built.get("gpt_luna_ocr") or {}).get("sets") or {}).get("895") or {}).get("groups") or {}
    for sid, row in luna_groups.items():
        val = ((row.get("routes") or {}).get("gpt") or {}).get("strict_nes")
        if val is not None:
            cloud_by_stratum.setdefault(sid, []).append((round(100 * val, 2), "GPT-6 Luna (low)"))

    for row in pub.get("rows") or []:
        sid = row.get("stratum")
        if not sid or sid == "all" or row.get("nes") is None:
            continue
        score = round(100 * row["nes"], 2)
        if row.get("route") == "gemini":
            cloud_by_stratum.setdefault(sid, []).append((score, "Gemini 3.8 Flash"))
        elif row.get("route") == "vision":
            local_by_stratum.setdefault(sid, []).append((score, "Apple Vision"))

    open_sweep_routes = (pub.get("open_sweep") or {}).get("routes") or {}
    for row in (pub.get("open_sweep") or {}).get("rows") or []:
        if row.get("subset") != "full895" or row.get("stratum") == "all" or row.get("nes") is None:
            continue
        sid = row["stratum"]
        rid = row["route"]
        label = (open_sweep_routes.get(rid) or {}).get("name") or rid
        local_by_stratum.setdefault(sid, []).append((round(100 * row["nes"], 2), label))

    # Aggregate extension coverage and scores dynamically.
    ext_cov_by_stratum: dict[str, list[dict]] = {}
    for row in pub.get("extension_coverage") or []:
        ext_cov_by_stratum.setdefault(row["stratum"], []).append(row)

    local_tokens = ("apple vision", "mac", "mlx", "local", "paddleocr", "qwen3-vl", "qwen3.5", "lighton", "ovis", "churro", "xiaomi", "qari", "indic-ocr", "emem-indic")
    # Deduplicate ext-wave* Hydrogen rows against redundant per-stratum ext-*-hydrogen-*.json re-runs
    # (same stratum + reader). Non-wave pairs with distinct settings (e.g. E9) are preserved verbatim.
    def _ext_row_entry(row: dict):
        sid = row.get("stratum")
        if not sid or row.get("nes") is None:
            return None, None, None
        reader = row.get("reader") or ""
        meta = None
        if row.get("nes_answered") is not None:
            # Option A (owner, 2026-12-17): a copyright refusal is not a 0% read. Headline = Answered Accuracy,
            # paired with the refusal/completion counts; blended strict NES stays as secondary detail.
            counts = row.get("status_counts") or {}
            pages_n = int(row.get("pages") or 0)
            answered = int(counts.get("ok", row.get("with_text") or 0))
            refused = int(counts.get("copyright_refusal", 0))
            score = round(100 * row["nes_answered"], 2)
            meta = {"nes_strict": round(100 * row["nes"], 2), "answered_pages": answered,
                    "refused_pages": refused, "pages_scored": pages_n,
                    "completion": round(answered / pages_n, 4) if pages_n else None,
                    "metric": "answered"}
        else:
            score = round(100 * row["nes"], 2)
        entry = (score, reader, meta) if meta else (score, reader)
        return sid, reader, entry

    wave_hydrogen_keys: set[tuple[str, str]] = set()
    wave_hydrogen_best: dict[tuple[str, str], tuple[int, int, tuple]] = {}
    ext_file_rows: list[tuple[Path, dict]] = []
    for path in sorted(PUBLIC.glob("ext-*.json")):
        for row in json.loads(path.read_text()).get("rows") or []:
            if row.get("eligibility") == "recall-diagnostic":
                continue
            ext_file_rows.append((path, row))
            sid = row.get("stratum")
            reader = row.get("reader") or ""
            if sid and path.name.startswith("ext-wave") and "hydrogen" in reader.lower():
                wave_hydrogen_keys.add((sid, reader))
    for path, row in ext_file_rows:
        sid, reader, entry = _ext_row_entry(row)
        if not sid or (sid, reader) not in wave_hydrogen_keys:
            continue
        is_wave = path.name.startswith("ext-wave")
        if not (is_wave or ("-hydrogen-" in path.name and "hydrogen" in reader.lower())):
            continue
        rank = (1 if is_wave else 0, int(row.get("with_text") or 0))
        key = (sid, reader)
        if key not in wave_hydrogen_best or rank > wave_hydrogen_best[key][:2]:
            wave_hydrogen_best[key] = (rank[0], rank[1], entry)

    emitted_wave_hydrogen: set[tuple[str, str]] = set()
    for path, row in ext_file_rows:
        sid, reader, entry = _ext_row_entry(row)
        if not sid or entry is None:
            continue
        key = (sid, reader)
        is_wave = path.name.startswith("ext-wave")
        if key in wave_hydrogen_keys and (is_wave or ("-hydrogen-" in path.name and "hydrogen" in reader.lower())):
            if key in emitted_wave_hydrogen:
                continue
            emitted_wave_hydrogen.add(key)
            entry = wave_hydrogen_best[key][2]
        if any(tok in reader.lower() for tok in local_tokens):
            local_by_stratum.setdefault(sid, []).append(entry)
        else:
            cloud_by_stratum.setdefault(sid, []).append(entry)

    # Some committed page-level CSVs contain all pages for a split parent. Use an
    # exact mean for a sub-locus only when every page in that locus is present;
    # otherwise the parent aggregate remains the honest score.
    manifest_pages = {}
    for manifest_path in (PUBLIC / "manifest.jsonl", PUBLIC / "manifest-ext-v1.jsonl"):
        if not manifest_path.exists():
            continue
        for line in manifest_path.read_text().splitlines():
            if not line.strip():
                continue
            row = json.loads(line)
            sid = row.get("stratum")
            if sid in WORLD_ERA_SPLIT_PARENTS.values():
                page_id = str(row.get("page_id") or "").replace("/", "_")
                key = f"{row.get('source')}__{page_id}"
                manifest_pages[key] = row

    split_page_scores = {}
    score_files = (
        (PUBLIC / "routes-pages.csv", "cloud"),
        (PUBLIC / "open-sweep-20261019-pages.csv", "local"),
        (PUBLIC / "farmshare-pages.csv", "local"),
    )
    for score_path, panel_kind in score_files:
        if not score_path.exists():
            continue
        with score_path.open(newline="") as fh:
            for row in csv.DictReader(fh):
                parent = row.get("stratum")
                if parent not in set(WORLD_ERA_SPLIT_PARENTS.values()):
                    continue
                page = row.get("page") or ""
                manifest_row = manifest_pages.get(page)
                if not manifest_row:
                    continue
                split_id = world_era_split_id(manifest_row)
                try:
                    score = float(row.get("nes"))
                except (TypeError, ValueError):
                    continue
                if split_id:
                    route = row.get("route") or "unknown"
                    row_kind = "local" if route == "apple-vision" else panel_kind
                    split_page_scores.setdefault((split_id, row_kind, route), []).append(score)

    exact_scores = {}
    open_routes = (pub.get("open_sweep") or {}).get("routes") or {}
    route_names = {
        "gemini3.8-flash": "Gemini 3.8 Flash",
        "qwen3-vl-235b": "Qwen3-VL 235B",
        "apple-vision": "Apple Vision",
    }
    for (sid, panel_kind, route), scores in split_page_scores.items():
        if len(scores) != WORLD_ERA_SPLIT_PAGES.get(sid):
            continue
        if route in open_routes:
            reader = open_routes[route].get("name") or route
        else:
            reader = route_names.get(route, route)
        exact_scores.setdefault(sid, {"cloud": [], "local": []})[panel_kind].append({
            "nes": round(100 * sum(scores) / len(scores), 2), "reader": reader,
            "scope": "page_level",
        })

    # Country ISO-2 mapping for each stratum's primary historical geography (drives the interactive world map).
    stratum_countries = {
        "L1": ["GB", "IE", "US", "CA"],
        "L2a": ["US"], "L2b": ["GB"],
        "L3a": ["US"],
        "L4": ["US", "GB", "CA", "DE", "FR"],
        "L5a": ["ES"], "L5b": ["PT"],
        "L6": ["DE", "AT", "CH"],
        "L7": ["GB", "FR", "DE", "AT", "CH", "NL", "BE", "IT", "ES", "PT"],
        "L8": ["DE", "AT", "CH", "GB", "FR", "NL"],
        "L9": ["US", "GB", "CA"],
        "N1": ["EG", "SY", "LB", "IQ", "JO", "SA", "MA", "TN", "DZ"],
        "N2": ["RU", "UA", "BY"],
        "N3": ["GR", "CY"],
        "N4": ["IL", "PS"],
        "N5": ["CN", "TW"],
        "N6": ["IN", "NP"],
        "E1": ["GB"],
        "E2": ["US"],
        "E3": ["US"],
        "E4a": ["FR"],
        "E4b": ["IT"],
        "E5": ["DE"],
        "E6": ["EG", "LB", "SY", "IQ", "MA", "TN"],
        "E7": ["RU", "UA", "BY"],
        "E8": ["GR", "CY"],
        "E9": ["IL", "PS", "PL", "DE"],
        "E10": ["CN"],
        "E11": ["NL"],
        "E12": ["CN"],
        "E13": ["JP"],
        "E15": ["US"],
        "E16": ["ID"],
        "E17": ["GB"],
        "E18": ["FR"],
        "E19": ["FR"],
        "E20": ["AT", "CZ", "GB"],
        "E21": ["IT"],
        "E22": ["ES"],
        "E23": ["AR", "PE", "GB"],
        "E24": ["FR"],
        "E25": ["IT"],
        "E26": ["BR"],
        "E27": ["NL"],
        "L10": ["PL"],
        "L12": ["CO"],
        "L13": ["AR"],
        "L14": ["US"],
        "L15": ["DK"],
        "L16": ["MX"],
        "L17": ["ZA"],
        "L19": ["CD"],
        "L20": ["MU"],
        "L21": ["AU"],
        "L22": ["GU"],
        "L23": ["BR"],
        "L24": ["GF"],
        "L26": ["US"],
        "L27": ["FI"],
        "L31": ["GH"],
        "L33": ["TT"],
        "L34": ["AU"],
        "L35": ["CL"],
        "L36": ["TR"],
        "L37": ["MG"],
        "L38": ["CZ"],
        "L39": ["HU"],
        "L40": ["DK"],
        "L41": ["AU"],
        "L42": ["CW"],
        "L43": ["CA"],
        "L44": ["US"],
        "L45": ["FR", "CH"],
        "L46": ["CH"],
        "L47": ["AU"],
        "N7": ["JP"],
        "N8": ["IR"],
        "N9": ["KR", "KP"],
        "N10": ["PK", "IN"],
        "N11": ["BD", "IN", "LK"],
        "N12": ["VN"],
        "N13": ["SY", "IQ", "TR", "LB"],
        "N14": ["ET"],
        "N15": ["NG"],
        "N16": ["RU"],
        "N20": ["IN"],
        "N21": ["CN", "IN"],
        "N22": ["IN"],
        "N23": ["TH"],
        "N24": ["MM"],
        "N25": ["ID"],
        "N26": ["EG"],
        "N27": ["MX"],
        "N28": ["IL", "PS"],
        "N29": ["IN"],
        "N30": ["IN"],
        "N31": ["IN"],
        "N32": ["IN"],
        "N33": ["PK"],
        "N34": ["GB"],
        "N35": ["BG"],
        "N36": ["IT"],
        "N37": ["ID"],
        "N38": ["LK"],
        "N39": ["PH"],
        "N40": ["DZ"],
        "N41": ["ET"],
        "N42": ["US"],
        "N44": ["LY"],
        "N45": ["SN"],
        "N48": ["SN"],
        "N49": ["TN"],
        "N50": ["EG"],
        "N51": ["EG"],
        "N52": ["KE"],
        "N53": ["MA", "DZ", "TN", "LY"],
        "N54": ["SG"],
        "N55": ["DE"],
        "N56": ["NO"],
        "N57": ["EG"],
        "N58": ["DE", "CH"],
        "N59": ["EG"],
        "N60": ["UA"],
        "N61": ["AM"],
        "N62": ["FR"],
        "N63": ["ES"],
        "N64": ["EG"],
        "N65": ["VN"],
        "N66": ["RO"],
        "N67": ["ET"],
        "N68": ["GB"],
        "N69": ["EG"],
        "N71": ["US"],
        "N70": ["AT"],
        "N72": ["HR"],
        "N73": ["TR", "GR"],
        "N74": ["NG"],
        "N75": ["NP"],
    }

    def proj_ne(lon: float, lat: float) -> tuple[float, float]:
        """Natural Earth projection onto the 960x440 world-map.svg viewBox (Antarctica omitted)."""
        phi = math.radians(lat)
        lam = math.radians(lon)
        phi2 = phi * phi
        phi4 = phi2 * phi2
        px = lam * (0.8707 - 0.131979 * phi2 - 0.013791 * phi4 + 0.003971 * phi4 * phi2 - 0.001529 * phi4 * phi4)
        py = phi * (1.007226 + 0.015085 * phi2 - 0.044475 * phi4 + 0.028874 * phi4 * phi2 - 0.005916 * phi4 * phi4)
        return round(480.0 + px * 172.0, 2), round(248.0 - py * 172.0, 2)

    try:
        provenance_doc = json.loads(WORLD_ERA_PROVENANCE.read_text())
    except (OSError, json.JSONDecodeError) as exc:
        raise SystemExit(f"cannot load world-era provenance registry {WORLD_ERA_PROVENANCE}: {exc}") from exc
    provenance = provenance_doc.get("strata")
    if not isinstance(provenance, dict):
        raise SystemExit("world_era_provenance.json must contain a 'strata' object")
    catalogue_ids = set(catalogue)
    registry_ids = set(provenance)
    missing = sorted(catalogue_ids - registry_ids)
    unknown = sorted(registry_ids - catalogue_ids)
    if missing:
        raise SystemExit("world_era provenance missing strata: " + ", ".join(missing))
    if unknown:
        raise SystemExit("world_era provenance has unknown strata: " + ", ".join(unknown))

    # Document medium taxonomy so every map view and table distinguishes handwriting, print, newspapers, typescripts, and ledgers.
    media = [
        {"id": "handwriting", "label": "Handwriting"},
        {"id": "print", "label": "Print"},
        {"id": "newspaper", "label": "Newspapers"},
        {"id": "typescript", "label": "Typescripts"},
        {"id": "ledger_form", "label": "Ledgers & Forms"},
    ]
    medium_labels = {m["id"]: m["label"] for m in media}
    stratum_medium = {
        "L1": "handwriting", "L2a": "handwriting", "L2b": "handwriting", "L3a": "typescript", "L4": "ledger_form",
        "L5a": "handwriting", "L5b": "handwriting", "L6": "handwriting", "L7": "handwriting", "L8": "print", "L9": "newspaper",
        "N1": "handwriting", "N2": "handwriting", "N3": "handwriting", "N4": "handwriting",
        "N5": "print", "N6": "print",
        "E1": "print", "E2": "print", "E3": "typescript", "E4a": "print", "E4b": "print", "E5": "print",
        "E6": "print", "E7": "print", "E8": "print", "E9": "print", "E10": "print", "E11": "print",
        "E12": "newspaper", "E13": "handwriting", "E15": "typescript", "E16": "newspaper", "E17": "print",
        "E18": "print",
        "E19": "handwriting", "E20": "typescript", "E21": "handwriting", "E24": "typescript", "E25": "typescript", "E26": "print", "E27": "print",
        "L10": "print", "L12": "handwriting", "L13": "print", "L14": "print", "L15": "handwriting", "L16": "handwriting",
        "L17": "newspaper", "L19": "handwriting", "L20": "print", "L21": "handwriting", "L22": "print",
        "L23": "handwriting", "L24": "print", "L26": "print", "L27": "print", "L31": "handwriting", "L33": "handwriting", "L34": "handwriting", "L35": "print", "L36": "print", "L37": "typescript", "L38": "typescript", "L39": "typescript", "L40": "typescript", "L41": "handwriting", "L42": "handwriting", "L43": "print", "L44": "handwriting", "L45": "print", "L46": "handwriting", "L47": "handwriting",
        "N7": "print", "N8": "newspaper", "N9": "print",
        "N10": "print", "N11": "print", "N12": "print", "N13": "handwriting", "N14": "handwriting", "N15": "handwriting",
        "N16": "print", "N20": "print", "N21": "print", "N22": "print", "N23": "print", "N24": "print", "N25": "print", "N26": "print",
        "N27": "handwriting", "N28": "handwriting", "N29": "print", "N30": "print", "N31": "print", "N32": "print",
        "N33": "print", "N34": "print", "N35": "handwriting", "N36": "handwriting", "N37": "handwriting",
        "N38": "print", "N39": "print", "N40": "handwriting", "N41": "handwriting", "N42": "handwriting", "N44": "print", "N45": "handwriting", "N48": "handwriting", "N49": "print", "N50": "handwriting", "N51": "handwriting", "N52": "handwriting", "N53": "handwriting", "N54": "handwriting", "N55": "handwriting", "N56": "handwriting", "N57": "handwriting", "N58": "handwriting", "N59": "handwriting", "N60": "handwriting", "N61": "handwriting", "N62": "handwriting", "N63": "handwriting", "N64": "handwriting", "N65": "print", "N66": "print", "N67": "handwriting", "N68": "handwriting", "N69": "handwriting", "N71": "print", "N70": "handwriting", "N72": "print", "N73": "handwriting", "N74": "handwriting", "N75": "handwriting",
    }

    frozen_strata = pub.get("strata") or {}
    split_counts = Counter(world_era_split_id(row) for row in manifest_pages.values())
    items = []
    gt_strata = gt_integrity.review_record().get("strata", {})
    for sid, (region, era, period_detail, script, languages, kind, corpus, note) in catalogue.items():
        if sid in WORLD_ERA_SPLIT_PAGES:
            pages = WORLD_ERA_SPLIT_PAGES[sid]
        elif sid in WORLD_ERA_SPLIT_PARENTS:
            pages = split_counts[sid]
        elif sid in frozen_strata:
            pages = int(frozen_strata[sid].get("pages") or 0)
        elif sid in ext_cov_by_stratum:
            cov_rows = ext_cov_by_stratum[sid]
            pages = sum(int(r.get("pages") or 0) for r in cov_rows)
        else:
            continue
        if pages == 0:
            continue

        parent = WORLD_ERA_SPLIT_PARENTS.get(sid)
        inherited_scope = "parent_stratum" if parent else "stratum"
        cloud_details = [
            {"nes": e[0], "reader": e[1], "scope": inherited_scope, "parent_stratum": parent,
              **(e[2] if len(e) > 2 else {})}
            for e in cloud_by_stratum.get(parent or sid, [])
        ]
        local_details = [
            {"nes": e[0], "reader": e[1], "scope": inherited_scope, "parent_stratum": parent,
              **(e[2] if len(e) > 2 else {})}
            for e in local_by_stratum.get(parent or sid, [])
        ]
        if sid in exact_scores:
            cloud_details.extend(exact_scores[sid]["cloud"])
            local_details.extend(exact_scores[sid]["local"])
        # A pick must have completed >= 90% of its pages (an answered-only score hides a model that refused most
        # of the stratum); readers below that stay listed in score_details but cannot be the stratum's best.
        # For split sub-strata, prefer exact page_level scores over inherited parent_stratum aggregates.
        eligible = lambda x: (x.get("completion") is None or x["completion"] >= MIN_COMPLETION)

        def _pick_best(details: list[dict], predicate=lambda _x: True) -> dict | None:
            cands = [x for x in details if eligible(x) and predicate(x)]
            if not cands:
                return None
            page_level = [x for x in cands if x.get("scope") == "page_level"]
            return max(page_level if page_level else cands, key=lambda x: x["nes"])

        best_cloud = _pick_best(cloud_details)
        best_local = _pick_best(local_details)
        # Archive Processor offers built-in Apple Vision plus its managed local OCR picks
        # (Qwen3.5 9B, Qwen3-VL 8B, LightOnOCR-3 4B, OvisOCR3). Other open-weight readers
        # (e.g. PaddleOCR-VL 1.6, CHURRO-3B, Xiaomi-OCR-0, Indic-OCR-0.9B, MinerU2.5-Pro,
        # Infinity-Parser2-Pro, Qwen3.6-27B) are benchmarked open-weight models not in the app.
        def _is_app_local(reader_name: str) -> bool:
            r = reader_name.lower()
            return (
                "apple vision" in r
                or "qwen3.5-9b" in r or "qwen3.5 9b" in r
                or "qwen3-vl-8b" in r or "qwen3-vl 8b" in r
                or "lightonocr-3-4b" in r or "lightonocr-3 4b" in r or "lightonocr3-4b" in r
                or "ovisocr3" in r
            )

        best_app_local = _pick_best(local_details, lambda x: _is_app_local(x["reader"]))
        gap = round(best_cloud["nes"] - best_local["nes"], 2) if (best_cloud and best_local) else None

        def _meets_ready(pick: dict | None, cloud: dict | None) -> bool:
            if not pick:
                return False
            if pick["nes"] >= 85:
                return True
            if cloud is not None and pick["nes"] >= 75 and (cloud["nes"] - pick["nes"]) <= 5:
                return True
            return False

        if best_cloud and best_local:
            status = "scored"
            if max(best_cloud["nes"], best_local["nes"]) < 75:
                verdict = "both_struggle"
            elif _meets_ready(best_app_local, best_cloud):
                verdict = "local_ready"
            elif _meets_ready(best_local, best_cloud):
                verdict = "open_ready"
            else:
                verdict = "cloud_leads"
        elif best_cloud:
            status = "scored"
            verdict = "both_struggle" if best_cloud["nes"] < 75 else "awaiting_local"
        elif best_local:
            status = "scored"
            if best_local["nes"] < 75:
                verdict = "both_struggle"
            elif _meets_ready(best_app_local, None):
                verdict = "local_ready"
            elif _meets_ready(best_local, None):
                verdict = "open_ready"
            else:
                verdict = "awaiting_cloud"
        else:
            status, verdict = "frozen_unscored", "frozen_unscored"

        locus = provenance[sid]
        precision = locus.get("precision")
        if precision == "planned_anchor":
            raise SystemExit(f"world_era stratum {sid} has {pages} pages but is marked planned_anchor")
        lon, lat, place = locus["lon"], locus["lat"], locus["place"]
        mx, my = proj_ne(lon, lat)
        gt_origin = gt_strata.get(parent or sid, {}).get("gt_origin") if corpus == "extension" else None
        gt_tier = (
            "Tier 2" if gt_origin == "external-human-unreviewed"
            else ("Tier 1" if gt_origin == "external-human-verified" else None)
        )
        items.append({
            "id": sid,
            "corpus": corpus,
            "gt_origin": gt_origin,
            "gt_tier": gt_tier,
            "status": status,
            "region": region,
            "region_label": region_labels[region],
            "era": era,
            "era_label": era_labels[era],
            "period_detail": period_detail,
            "script": script,
            "languages": languages,
            "kind": kind,
            "medium": stratum_medium.get(sid, "print"),
            "medium_label": medium_labels[stratum_medium.get(sid, "print")],
            "pages": pages,
            "countries": stratum_countries.get(sid, []),
            "place": place,
            "place_precision": precision,
            "place_basis": locus["basis"],
            "lon": lon,
            "lat": lat,
            "x": mx,
            "y": my,
            "best_cloud": best_cloud,
            "best_local": best_local,
            "best_app_local": best_app_local,
            "score_scope": "page_level" if sid in exact_scores else inherited_scope,
            "score_details": {"cloud": cloud_details, "local": local_details},
            "parent_stratum": parent,
            "cloud_local_gap": gap,
            "verdict": verdict,
            "note": note,
            "source_links": source_metadata.get(sid, {}).get("links", []),
            "licences": source_metadata.get(sid, {}).get("licences", []),
        })

    # The inventory includes the five frozen pages without standalone map strata.
    frozen_pages = sum(row["pages"] for row in pub.get("strata", {}).values())
    extension_pages = sum(row["pages"] for row in pub.get("extension_coverage", []))
    return {
        "regions": regions,
        "eras": eras,
        "media": media,
        "items": items,
        "summary": {
            "captured_strata": len(items),
            "captured_pages": sum(i["pages"] for i in items),
            "frozen_pages": frozen_pages,
            "extension_pages": extension_pages,
            "total_pages": frozen_pages + extension_pages,
            "local_ready": sum(1 for i in items if i["verdict"] == "local_ready"),
            "open_ready": sum(1 for i in items if i["verdict"] == "open_ready"),
            "cloud_leads": sum(1 for i in items if i["verdict"] == "cloud_leads"),
            "both_struggle": sum(1 for i in items if i["verdict"] == "both_struggle"),
            "awaiting_local": sum(1 for i in items if i["verdict"] == "awaiting_local"),
            "awaiting_cloud": sum(1 for i in items if i["verdict"] == "awaiting_cloud"),
        },
    }


def main():
    check = "--check" in sys.argv[1:]
    inputs = json.loads(INPUTS.read_text())
    names = inputs["routes"]
    cloud_md, local_md = CLOUD_MD.read_text(), LOCAL_MD.read_text()

    overall, std, panel = {}, {}, {}
    for cells in table_after(cloud_md, "## Original pages"):
        rid = route_id(cells[0])
        done, _, total = cells[1].split("/")
        overall[rid] = [float(cells[2]), int(done), int(total)]
        std[rid] = dollars_per_1000(cells[-1])
        panel[rid] = "cloud"
    for cells in table_after(GATEWAY_MD.read_text(), "## Original pages"):
        rid = route_id(cells[0])
        done, _, total = cells[1].split("/")
        overall[rid] = [float(cells[2]), int(done), int(total)]
        std[rid] = dollars_per_1000(cells[-1])  # an estimate: the gateway returns no cost (the route's name says so)
        panel[rid] = "cloud"
    for cells in table_after(HYDROGEN_MD.read_text(), "## Original pages"):
        rid = route_id(cells[0])
        done, _, total = cells[1].split("/")
        overall[rid] = [float(cells[2]), int(done), int(total)]
        std[rid] = dollars_per_1000(cells[-1])  # the billed tokens at Google's list price: AI Studio returns no cost
        panel[rid] = "cloud"
    for cells in table_after(HYDROGEN_APP_MD.read_text(), "## Original pages"):
        rid = route_id(cells[0])
        done, _, total = cells[1].split("/")
        overall[rid] = [float(cells[2]), int(done), int(total)]
        std[rid] = dollars_per_1000(cells[-1])  # an estimate: the subscription bills nothing (the report's cell says so)
        panel[rid] = "cloud"
    for cells in table_after(local_md, "## Original pages"):
        rid = route_id(cells[0])
        done, _, total = cells[1].split("/")
        overall[rid] = [float(cells[2]), int(done), int(total)]
        std[rid] = dollars_per_1000(cells[-1])
        panel[rid] = "local"

    sp = inputs["sonnet_api_price"]  # input tokens counted by count_tokens; output tokens the claude -p mean
    std[sp["route"]] = ((sp["input_tokens"] * sp["input_usd_per_mtok"]
                         + sp["output_tokens"] * sp["output_usd_per_mtok"]) / 1e6 * 1000)

    missing = sorted(set(names) ^ set(overall))
    if missing:
        sys.exit(f"routes in inputs.json and the reports differ: {missing}")
    if any(v is None for v in std.values()):
        sys.exit(f"no price for: {[k for k, v in std.items() if v is None]}")

    ratio = inputs["batch"]["ratio"]
    kinds, kind_price = {}, {}
    for path, key in ((CLOUD_CSV, "route"), (LOCAL_CSV, "model"), (GATEWAY_CSV, "route"), (HYDROGEN_CSV, "route"),
                      (HYDROGEN_APP_CSV, "route")):
        with path.open(newline="") as f:
            for row in csv.DictReader(f):
                if row["attribute"] == "kind" and row[key] in names:
                    rid = row[key]
                    kinds.setdefault(row["value"], {})[rid] = (
                        round(100 * float(row["nes"]), 2), int(row["ok"]), int(row["n"]), int(row["words"]))
                    # W49.bench-kind-price: a kind chart draws a route at what that kind's pages cost it, where its
                    # groups CSV measured it (the gateway's and Hydrogen's: their list-price estimates, page by page,
                    # W49.bench-kind-price-rest). A subscription route (cost 0) keeps its overall estimate.
                    usd = float(row.get("cost") or 0) / int(row["n"]) * 1000
                    if usd:
                        kind_price.setdefault(row["value"], {})[rid] = kind_cents(rid, row["value"], usd, ratio.get(rid))

    routes = [{"id": rid, "name": names[rid]["name"], "panel": panel[rid], "std": cents(std[rid]),
               "batch": cents(std[rid] * ratio[rid]) if rid in ratio else None} for rid in names]
    charts = [{"key": "overall", "title": "All page kinds", "n": 96, "words": None, "scores": overall}]
    for kind in inputs["kinds"]:
        d = kinds[kind]
        first = d[next(iter(names))]
        charts.append({"key": kind, "title": kind.capitalize(), "n": first[2], "words": first[3],
                       "scores": {rid: list(d[rid][:3]) for rid in names}, "prices": kind_price.get(kind, {})})

    # Routes on our own hardware: free in money, so drawn in the free column with their own marker.
    own = inputs["own_hardware"]
    op = inputs["openrouter_open_weights"]
    regions = json.loads(REGIONS.read_text()) if REGIONS.exists() else None
    extra = []
    for rid, spec in own["routes"].items():
        if spec["where"] == "mac":
            got = mac_route(spec, inputs["kinds"])
            if got is None:
                print(f"{rid}: no Mac results yet, not drawn")
                continue
            scores, hw = got
        else:
            scores, hw = farmshare_run(spec["run"], inputs["kinds"], op, spec.get("price"))
        # Mac routes are free; a FarmShare run of a model OpenRouter sells is priced at OpenRouter's rate; one it
        # does not sell has no hosted price and is drawn free, marked as free on a university cluster.
        free_cluster = spec["where"] == "farmshare" and hw["usd_per_1000"] is None
        routes.append({"id": rid, "name": spec["name"], "panel": spec["where"], "pair": spec["pair"],
                       "std": cents(hw["usd_per_1000"]) if spec["where"] == "farmshare" and not free_cluster else 0.0,
                       "batch": None, "free_cluster": free_cluster, "machine": spec["machine"], "hw": hw})
        for c in charts:
            c["scores"][rid] = scores[c["key"]]
            # A cluster run OpenRouter sells is priced on a kind chart from that kind's own tokens.
            if c["key"] in hw.get("usd_per_1000_by_kind", {}):
                c["prices"][rid] = kind_cents(rid, c["key"], hw["usd_per_1000_by_kind"][c["key"]])
        hw.pop("usd_per_1000_by_kind", None)
    for spec in own["table_only"]:
        scores, hw = farmshare_run(spec["run"], inputs["kinds"], op)
        by_kind = hw.pop("usd_per_1000_by_kind")
        extra.append({"name": spec["name"], "panel": "farmshare", "under": spec["under"], "std": cents(hw["usd_per_1000"]), "machine": spec["machine"],
                      "hw": hw, "scores": scores,
                      "prices": {k: kind_cents(spec["name"], k, v) for k, v in by_kind.items()}})
    # W46.r1-foundation: Apple's macOS 27 on-device model, free on this Mac, on the 96 charts only. Its public figures
    # are 100 Latin pages of the 440 reference set (L5-L8), not the 895, so they stay off the public tables (README).
    fm96 = json.loads(FOUNDATION.read_text())["ocr"].get("96") if FOUNDATION.exists() else None
    if fm96:
        if fm96["n"] != 96 or fm96["attempted"] != 96 or any(k not in fm96["groups"] for k in inputs["kinds"]):
            sys.exit(f"{FOUNDATION.name}: the 96 must be read in full, with every kind")
        sc = lambda g: [round(100 * g["fm_nes"], 2), int(g["ok"]), int(g["n"])]
        routes.append({"id": "apple-fm-27", "name": "Apple on-device model (macOS 27)", "panel": "mac", "pair": None,
                       "std": 0.0, "batch": None, "free_cluster": False,
                       "machine": f"Apple M3 Pro, 18 GB; the OS's own model; median shown, mean {fm96['seconds']['mean']:.0f} s "
                                  "(the pages that loop to the cap take about 80 s); not in the ranking table (no per-page row)",
                       "hw": {"seconds": fm96["seconds"]["median"], "peak_gb": None, "peak_max_gb": None}})
        for c in charts:
            c["scores"]["apple-fm-27"] = sc(fm96) if c["key"] == "overall" else sc(fm96["groups"][c["key"]])
    # W46.ocr-time-like-for-like: Vision and every Mac reader timed on the same 16 owner pages in one session, model
    # load apart; shown beside each Mac route's own report figure, and as Vision's only seconds a page.
    lfl = json.loads(TIME_LFL.read_text())["mac"] if TIME_LFL.exists() else {}
    for r in routes:
        t = lfl.get(r["id"])
        if t and r["panel"] in ("mac", "local"):
            r["lfl"] = {"seconds": t["per_unit_s"], "pages": t["n"], "earlier": t.get("earlier")}
    layout_photo_data = json.loads(LAYOUT_PHOTO.read_text()) if LAYOUT_PHOTO.exists() else None
    for route in [*region_chart_routes(regions, inputs["kinds"], op),
                  *layout_photo_chart_routes(layout_photo_data, inputs["kinds"], op)]:
        scores, kind_usd = route.pop("scores"), route.pop("kind_usd", {})
        routes.append(route)
        for c in charts:
            c["scores"][route["id"]] = scores[c["key"]]
            if kind_usd.get(c["key"]):  # W49.bench-kind-price-rest: the arm's own price for that kind's pages
                c["prices"][route["id"]] = kind_cents(route["id"], c["key"], kind_usd[c["key"]])
    dewarp = json.loads(DEWARP.read_text()) if DEWARP.exists() else None
    for route in dewarp_chart_routes(dewarp, inputs["kinds"], op):
        scores, kind_usd = route.pop("scores"), route.pop("kind_usd", {})
        routes.append(route)
        for c in charts:
            c["scores"][route["id"]] = scores[c["key"]]
            if kind_usd.get(c["key"]):  # W49.bench-kind-price-rest: the arm's own price for that kind's pages
                c["prices"][route["id"]] = kind_cents(route["id"], c["key"], kind_usd[c["key"]])
    enh_ocr = json.loads(ENH_OCR.read_text()) if ENH_OCR.exists() else None
    for route in enh_ocr_chart_routes(enh_ocr, inputs["kinds"], op):
        scores, kind_usd = route.pop("scores"), route.pop("kind_usd", {})
        routes.append(route)
        for c in charts:
            c["scores"][route["id"]] = scores[c["key"]]
            if kind_usd.get(c["key"]):  # W49.bench-kind-price-rest: the arm's own price for that kind's pages
                c["prices"][route["id"]] = kind_cents(route["id"], c["key"], kind_usd[c["key"]])
    colour = json.loads(COLOUR_DROPOUT.read_text()) if COLOUR_DROPOUT.exists() else None
    for route in colour_dropout_chart_routes(colour, inputs["kinds"]):
        scores, kind_usd = route.pop("scores"), route.pop("kind_usd", {})
        routes.append(route)
        for c in charts:
            c["scores"][route["id"]] = scores[c["key"]]
            if kind_usd.get(c["key"]):  # W49.bench-kind-price-rest: the arm's own price for that kind's pages
                c["prices"][route["id"]] = kind_cents(route["id"], c["key"], kind_usd[c["key"]])
    regions_gw = json.loads(REGIONS_GW.read_text()) if REGIONS_GW.exists() else None
    for route in gateway_region_routes(regions_gw, inputs["kinds"]):
        scores, kind_usd = route.pop("scores"), route.pop("kind_usd", {})
        routes.append(route)
        for c in charts:
            c["scores"][route["id"]] = scores[c["key"]]
            if kind_usd.get(c["key"]):  # W49.bench-kind-price-rest: the arm's own price for that kind's pages
                c["prices"][route["id"]] = kind_cents(route["id"], c["key"], kind_usd[c["key"]])
            if scores[c["key"]][2] != c["n"]:
                sys.exit(f"{route['id']}'s {c['key']} page count differs from the panel's {c['n']}")
    if regions and regions_gw:  # the open readers' table gains Gemini's rows; its public rows are a labelled sample of pages
        regions = {**regions, "rows": regions["rows"] + regions_gw["rows"], "gateway": {
            k: regions_gw[k] for k in ("report", "arms_on_the_96", "owner_pilot_pages", "public_pages", "public_per_stratum",
                                       "item_spend_estimate", "calls_new", "table_markup")}}
    for c in charts:
        if any(c["scores"][r["id"]][2] != c["n"] for r in routes if r["panel"] == "farmshare") \
                or any(e["scores"][c["key"]][2] != c["n"] for e in extra):
            sys.exit(f"a FarmShare run's {c['key']} page count differs from the panel's {c['n']}")

    # The difficulty and cascade analysis reads ocr-pages.csv's per-page rows. Its cascades are built from the routes
    # an app user could run; the later gateway reading of Gemini 3.7 Flash and the late Mac readers are left out of them.
    app_routes = [r["id"] for r in routes if r["panel"] != "farmshare" and r["id"] not in GATEWAY_ROUTES | HYDROGEN_ROUTES | LATE_MAC_ROUTES
                  and not r["id"].startswith(("gw-regions-", "dewarp-", "enh-", "colour-"))]
    # ocr-pages.csv now holds every whole-page route (W46.ocr-rescore-offline); the difficulty fit keeps the 28 routes
    # and the FarmShare Qwen run it was built on, so its figures do not move with the headline table's additions.
    # A historical cluster score cannot set the difficulty of a corrected reference.
    fitted = {*app_routes, "qwen3.6-27b-farmshare"}
    with OCR_PAGES.open(newline="") as source:
        reader = csv.DictReader(source)
        prior_truth = {r["route"] for r in reader if "word_f1" in r and not r["word_f1"]}
    cache = _BaselineCache(baseline_cache_path())
    diff = cached_difficulty_analyse({r["id"]: r["std"] for r in routes}, {r["id"]: r["name"] for r in routes},
                                     app_routes, fitted=fitted - prior_truth, cache=cache)
    dating = json.loads(DATING.read_text()) if DATING.exists() else None
    if dating:  # FarmShare dating runs too large for the Mac, at OpenRouter's rate for their cached token means
        for k, m in dating.get("open_models", {}).items():
            tok = op["dating_tokens"]["models"].get(k)
            if tok:
                m["usd_per_1000"] = cents(openrouter_price(op, k.removesuffix("-nothink"), tok["prompt"], tok["completion"]))
            elif k.removesuffix("-nothink") in op["models"]:
                sys.exit(f"dating model {k} has an OpenRouter price but no token means in inputs.json")
    family_rerun = json.loads(FAMILY_RERUN.read_text())
    pub = public(family_rerun)
    photo_pilot = json.loads((PUBLIC / "ovisocr3-owner-photo-pilot.json").read_text())["groups"]
    ovis_results = json.loads((PUBLIC / "ovisocr3-full-20261129.json").read_text())
    ovis_full = ovis_results["groups"]
    ovis_mac = ovis_results.get("mac", {}).get("owner_photographs", {})
    ovis_rows = [
        ("Owner photographs", "owner96", "vision-lighton-by-verified-kind"),
        ("Print", "printed", "apple-vision"),
        ("Typescript", "typewritten", "apple-vision"),
        ("Handwriting", "handwritten", "lightonocr-3-4b-mlx8"),
        ("Mixed", "mixed", "lightonocr-3-4b-mlx8"),
        ("Forms and tables", "forms/tables", "apple-vision"),
        ("Public pages", "public895", "lightonocr3-4b"),
        ("Public newspapers", "L9", "paddle-app-crops-bf16"),
    ]
    ovis_comparison = [
        [label, ovis_full[key]["complete"], ovis_full[key]["pages"], ovis_full[key]["strict_nes"],
         ovis_mac.get(key, {}).get("strict_nes"),
         ovis_full[key]["paired"][baseline]["baseline_nes"]]
        for label, key, baseline in ovis_rows
    ]
    ovis_mac_summary = None
    if ovis_mac:
        timing = ovis_mac["timing_panel"]
        ovis_mac_summary = {"pages": timing["processor"]["pages"], "median_s": timing["processor"]["median_s"],
                            "peak_worker_gib": timing["processor_worker"]["peak_worker_gib"]}
    label_report = RESULTS / "ct-gemma-route-fields.md"
    container_labels = None
    if label_report.exists():
        label_md = label_report.read_text()
        container_labels = {"held_out": table_after(label_md, "## Held-out 135 photos"),
                            "pilot": table_after(label_md, "## Original 60-photo pilot")}
        if "\n## Collection-number controls\n" in label_md:
            container_labels["number_controls"] = table_after(label_md, "## Collection-number controls")
            container_labels["number_contrasts"] = table_after(label_md, "## Collection-number controls", nth=1)
        if "\n## Paired validation of the revised request\n" in label_md:
            validation_heading = "## Paired validation of the revised request"
            container_labels["validation_accuracy"] = table_after(label_md, validation_heading)
            container_labels["validation_presence"] = table_after(label_md, validation_heading, nth=1)
            container_labels["validation_resources"] = table_after(label_md, validation_heading, nth=2)
            container_labels["validation_proposals"] = table_after(label_md, "### Modeled proposals by marker")
        app_report = RESULTS / "ct-gemma-request-verify.md"   # W49.proc-gemma-request-verify: through the app
        if app_report.exists():
            app_md = app_report.read_text()
            heading = "## Accuracy by field, the proposals the user gets"
            container_labels["app_path"] = (
                [["Bench size", *r] for r in table_after(app_md, heading)]
                + [["Full size", *r] for r in table_after(app_md, heading, nth=1)])
            container_labels["app_path_resources"] = table_after(app_md, "## Time and memory")
        local_fields = RESULTS / "local-field-inputs.md"
        if local_fields.exists():
            field_md = local_fields.read_text()
            container_labels["offline_fields"] = {
                "labels": table_after(field_md, "## Eligible label fields"),
                "box_reference": table_after(field_md, "### Box recovery by reference source"),
                "correspondence": table_after(field_md, "## Correspondence fields"),
                "resources": table_after(field_md, "## Mac timing and memory"),
            }
    tag_charts = tag_subset_charts(routes, extra, inputs, op, regions, regions_gw, layout_photo_data)
    printed_pilot = json.loads(PRINTED_PILOT.read_text()) if PRINTED_PILOT.exists() else None
    if printed_pilot:
        for rid, route in printed_pilot["owner_tesseract"].items():
            routes.append({"id": rid, "name": route["name"], "panel": "mac", "machine": "Mac CPU",
                           "std": 0.0, "batch": None})
            for chart in [*charts, *tag_charts]:
                row = route["groups"][chart["key"]]
                if row["n"] != chart["n"]:
                    sys.exit(f"{rid}: wrong panel size for {chart['key']}")
                chart["scores"][rid] = [round(100 * row["nes"], 2), row["ok"], row["n"]]
    for rid, model in family_rerun["models"].items():
        name, cluster, timing, timed_count = FAMILY_RUNS[rid]
        pages_per_hour = timed_count * 3600 / model["run"][timing]
        routes.append({"id": rid, "name": name, "panel": "farmshare", "pair": None, "cluster": cluster,
                       "std": 0.0, "batch": None, "free_cluster": True,
                       "unpriced_note": "no OpenRouter price · Colab subscription compute" if cluster == "Google Colab" else None,
                       "machine": f"one GPU, {timed_count} timed pages after load",
                       "hw": {"photos_per_hour": pages_per_hour, "gpu_hours_per_100k": 100000 / pages_per_hour}})
        for chart in [*charts, *tag_charts]:
            row = model["owner"][chart["key"]]
            if row["n"] != chart["n"]:
                sys.exit(f"{rid}: wrong panel size for {chart['key']}")
            chart["scores"][rid] = [round(100 * row["nes"], 2), row["ok"], row["n"]]
    ranking = headline(routes, family_rerun, printed_pilot, cache=cache)
    cache.save()
    refreshed = {r["id"] for r in ranking["rows"] if r.get("word_f1") is not None}
    if fm96 and fm96.get("word_f1") is not None:
        refreshed.add("apple-fm-27")
    for r in routes:
        r["prior_ocr_truth"] = r["id"] not in refreshed
        if r["prior_ocr_truth"]:
            r["name"] += " (earlier truth)"
    for r in ranking["rows"]:
        if r["id"] not in refreshed:
            r["name"] += " (earlier truth)"
    for e in extra:
        if e["hw"]["word_f1"] is None:
            e["name"] += " (earlier truth)"
    built = {"routes": routes, "table_only": extra, "charts": charts, "tag_charts": tag_charts, "segmentation": segmentation(op), "handwriting": handwriting(), "r6_spot": json.loads(R6_SPOT.read_text()), "note_link_rules": json.loads(NOTE_LINK_RULES.read_text()),
             "note_link_holdouts": json.loads(NOTE_LINK_HOLDOUTS.read_text()),
             "note_link_vlm_holdouts": json.loads(NOTE_LINK_VLM_HOLDOUTS.read_text()),
             "note_link_crops": json.loads(NOTE_LINK_CROPS.read_text()) if NOTE_LINK_CROPS.exists() else None,
             "farmshare": farmshare(op, own["routes"]), "difficulty": diff, "headline": ranking, "rerun_noise": rerun_noise(),
             "regions_orderfree": regions_orderfree(), "public_segmentation": public_segmentation(),
             "kind_classifier": json.loads(KIND_CLASSIFIER.read_text()) if KIND_CLASSIFIER.exists() else None,
             "kind_round6": json.loads(KIND_ROUND6.read_text()),
             "kind_atrium": json.loads(KIND_ATRIUM.read_text()) if KIND_ATRIUM.exists() else None,
             "mixed_switch": json.loads(MIXED_SWITCH.read_text()) if MIXED_SWITCH.exists() else None,
             "page_kinds": json.loads(PAGE_KINDS.read_text()) if PAGE_KINDS.exists() else None,
             "newspaper_shape": newspaper_shape(),
             "kind_floor": json.loads(KIND_FLOOR.read_text()) if KIND_FLOOR.exists() else None,
             "dating": dating,
             "dating_public": json.loads(DATING_PUBLIC.read_text()) if DATING_PUBLIC.exists() else None,
             "dating_traceable": dating_traceable(),
             "metadata_gateway_replay": json.loads((RESULTS / "metadata-gateway-replay.json").read_text())
                                        if (RESULTS / "metadata-gateway-replay.json").exists() else None,
             "metadata_hydrogen_textonly": metadata_hydrogen_textonly(),
             "dating_enclosure": dating_enclosure(),
             "dating_image": dating_image(),
             "dating_undated": json.loads(DATING_UNDATED.read_text()) if DATING_UNDATED.exists() else None,
             "seg_date": json.loads((RESULTS / "seg-date-model-final.json").read_text())
                         if (RESULTS / "seg-date-model-final.json").exists() else None,
             "seg_context": seg_context(), "seg_adapt_lora": seg_adapt_lora(), "seg_window_modality": seg_window_modality(), "seg_tabme": seg_tabme(),
             "seg_kit_gate_sherlock": seg_kit_gate_sherlock(), "seg_boxes_score": seg_boxes_score(),
             "seg_kit_c3_chatgpt": seg_kit_c3_teacher("seg-kit-c3-chatgpt.json"),
             "seg_kit_c3_gemini": seg_kit_c3_teacher("seg-kit-c3-gemini.json"),
             "seg_general_train": seg_general_train(),
             "seg_1c1_kernel_sizing": json.loads((HERE / "data" / "seg-1c1-kernel-sizing.json").read_text()),
             "seg_general_eval_ship": seg_general_eval_ship(),
             "seg_magazine_rule": seg_magazine_rule(),
             "seg_magazine_c1": seg_magazine_c1(),
             "public": pub, "ocr_scorers": ocr_scorers(), "container_labels": container_labels,
             "family_rerun": {"deepseek_public": family_rerun["models"]["deepseek-ocr-2"]["public"],
                              "newspapers": family_rerun["newspapers"]},
             "owner_photo_pilot": {group: {route: [stats["n"], round(100 * stats["nes"], 2)]
                                           for route, stats in routes.items()}
                                   for group, routes in photo_pilot.items()},
             "ovis_full_comparison": ovis_comparison,
             "ovis_mac_summary": ovis_mac_summary,
             "vision_photo_retry": json.loads(SELECTIVE_RETRY.read_text()).get("capped_vision_photo_pilot") if SELECTIVE_RETRY.exists() else None,
             "vision_language_auto": json.loads(VISION_LANGUAGE_AUTO.read_text()) if VISION_LANGUAGE_AUTO.exists() else None,
             "printed_pilot": {"rows": printed_pilot["rows"]} if printed_pilot else None,
             "ppocrv6_hands": ppocrv6_hands(pub and pub["open_sweep"]),
             "hands_icl": {k: v for k, v in json.loads((RESULTS / "ocr-ppocrv6-hands-paid.json").read_text()).items()
                           if k in ("model", "groups", "comparisons", "cohorts", "charged", "complete", "verdict", "retained_allowance", "acknowledged_failures", "failure_reasons")}
                          if (RESULTS / "ocr-ppocrv6-hands-paid.json").exists() else None,
             # W46.ocr-ppocrv6-hands-qwen: hand_icl.py report, the same frozen pack on Qwen3.6-27B (Sherlock)
             "hands_icl_qwen": {k: v for k, v in json.loads((RESULTS / "ocr-ppocrv6-hands-qwen.json").read_text()).items()
                                if k in ("model", "groups", "comparisons", "cohorts", "verdict", "completion_tokens_max")}
                               if (RESULTS / "ocr-ppocrv6-hands-qwen.json").exists() else None,
             "dewarp": dewarp, "enh_ocr": enh_ocr, "enh_marks": enh_marks(),
             "capture_ladder": json.loads(CAPTURE.read_text()) if CAPTURE.exists() else None,
             "vision_reread": vision_reread(), "vision_unfiltered": vision_unfiltered(), "rotation": rotation(),
             "loops": json.loads(LOOPS.read_text()) if LOOPS.exists() else None, "regions": regions,
             "layout_order": layout_order(), "layout_photo": layout_photo(layout_photo_data), "layout_partition": layout_partition(), "layout_photo_news": layout_photo_news(), "dewarp_real5": dewarp_real5(), "logprob": logprob(), "postread": postread(), "postcorrect": postcorrect(),
             "licence_freed_rest": licence_freed_rest()}
    if GPT_SUBSCRIPTION_OCR.exists():
        built["gpt_subscription_ocr"] = json.loads(GPT_SUBSCRIPTION_OCR.read_text())
    if GPT_SUBSCRIPTION_OCR_FULL.exists():
        built["gpt_subscription_ocr_full"] = json.loads(GPT_SUBSCRIPTION_OCR_FULL.read_text())
    if GPT_LUNA_OCR.exists():
        built["gpt_luna_ocr"] = json.loads(GPT_LUNA_OCR.read_text())
    if GPT_OCR_ASTRA_TERRA.exists():
        built["gpt_ocr_astra_terra"] = json.loads(GPT_OCR_ASTRA_TERRA.read_text())
    note_link_pilot = RESULTS / "gpt-note-link-vlm-pilot.json"
    if note_link_pilot.exists():
        built["note_link_vlm_pilot"] = json.loads(note_link_pilot.read_text())
    built["note_link_mac_readers"] = [
        row for row in table_after(
            (RESULTS / "note-link-6plus1-eval.md").read_text(), "## Priority 1B Part A"
        )
        if row[1] == "44"
    ]
    vision_gap_placement = RESULTS / "place-print-vision-hybrid.json"
    if vision_gap_placement.exists():
        built["vision_gap_placement"] = json.loads(vision_gap_placement.read_text())["summary"]
    built["processor_round5"] = table_after((RESULTS / "processor-round5-memory.md").read_text(), "## Matched runs")
    built["scorable_photos"] = table_after((RESULTS / "ocr-scorable-photos.md").read_text(), "## Matched accuracy")
    if CLAUDE_GATEWAY_OCR.exists():
        built["claude_gateway_ocr"] = json.loads(CLAUDE_GATEWAY_OCR.read_text())
    if built.get("public"):
        built["public"]["world_era"] = build_world_era(built)
        sample_json, sample_images = build_world_era_samples(built["public"]["world_era"])
        sample_ids = {name.removesuffix(".json") for name in sample_json}
        for item in built["public"]["world_era"].get("items", []):
            if item["id"] in sample_ids:
                item["has_sample"] = True
                item["sample_url"] = f"samples/{item['id']}.json"
                item["sample_image_url"] = f"samples/img/{item['id']}.jpg" if f"{item['id']}.jpg" in sample_images else None
            else:
                item["has_sample"] = False
                item["sample_url"] = None
                item["sample_image_url"] = None
    else:
        sample_json, sample_images = {}, {}
    # indent=0: one value per line, so a grep over site/ prints a matching line, not the whole ~1 MB blob
    inline_data = json.dumps(built, indent=0, separators=(",", ":")).replace("</", "<\\/")
    world_map_svg = (HERE / "public" / "vendor" / "world-map.svg").read_text()
    page = TEMPLATE.read_text().replace("__DATA__", inline_data).replace("__WORLD_MAP_SVG__", world_map_svg)
    public_payload = public_export.build_public_payload(built)
    public_page = public_export.render_public_page(PUBLIC_TEMPLATE.read_text(), public_payload)
    public_global = public_export.render_public_page(PUBLIC_GLOBAL_TEMPLATE.read_text(), public_payload)
    public_collections = public_export.render_public_page(PUBLIC_COLLECTIONS_TEMPLATE.read_text(), public_payload)
    public_appendix = public_export.render_public_page(PUBLIC_APPENDIX_TEMPLATE.read_text(), public_payload)
    outputs = {OUT_DATA: json.dumps(built, indent=1) + "\n", OUT_PAGE: page,
               OUT_DIFFICULTY: difficulty.report(diff), OUT_PUBLIC_PAGE: public_page,
               OUT_PUBLIC_GLOBAL: public_global, OUT_PUBLIC_COLLECTIONS: public_collections,
               OUT_PUBLIC_APPENDIX: public_appendix}
    outputs.update({HERE / "public" / "samples" / name: text for name, text in sample_json.items()})
    outputs.update({HERE / "public" / "samples" / "img" / name: data for name, data in sample_images.items()})

    stale = [p for p, value in outputs.items()
             if not p.exists() or (p.read_bytes() != value if isinstance(value, bytes)
                                   else p.read_text() != value)]
    if check:
        if stale:
            sys.exit("out of date: " + ", ".join(str(p.relative_to(HERE)) for p in stale) + " (run build.py)")
        print("up to date")
        return
    for p, value in outputs.items():
        p.parent.mkdir(parents=True, exist_ok=True)
        if isinstance(value, bytes):
            p.write_bytes(value)
        else:
            p.write_text(value)
    print(f"wrote {OUT_DATA.relative_to(HERE)}, {OUT_PAGE.relative_to(HERE)}, {OUT_DIFFICULTY.name} "
          f"and {OUT_PUBLIC_PAGE.relative_to(HERE)}: "
          f"{len(routes)} routes, {len(charts)} charts, {len(built['segmentation'])} segmentation approaches, "
          f"{len(built['handwriting']['readers'])} handwriting readers, {diff['cascades']['n']:,} cascades")


if __name__ == "__main__":
    main()
