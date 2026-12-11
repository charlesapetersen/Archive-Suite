"""One metered L4 probe of the Phase 1 serving settings, then a re-projection from its measured rates.

W49.colab-corpus-convert-approach-review, step 1. The live pilot read about 360 pages an hour on an L4 with bf16
weights and 8 eager sequences. This probe starts rolling_remote's current serving profile once and, in that one
runtime, re-reads the pilot's corpus pages (agreement against the journaled pilot transcripts), reads the 96 owner
truth pages (frozen panel bytes; the truth text stays on the Mac and is scored here), and sends the pilot's gated
metadata requests. Its rows go to a private probe folder, never into the conversion journals, and its runtime is
charged against the same lifetime ledger and cap as every other Phase 1 session.
"""

from collections import Counter
import csv
from difflib import SequenceMatcher
import hashlib
import json
import math
from pathlib import Path
import statistics
import sys
import tempfile
import time
from zipfile import ZIP_STORED, ZipFile

from inventory import atomic_json
import metadata
import metadata_stage
import rolling

HERE = Path(__file__).resolve().parent
PANEL = Path.home() / "Library/Caches/ArchiveSuiteRehearsal/ocr-panel-local"
CHARGE_PER_SECOND = rolling.RUNTIME_ROUTES["probe-l4"].max_units_per_hour / 3600  # settle()'s elapsed charge


def _panel():
    sys.path.insert(0, str(HERE.parent))
    sys.path.insert(0, str(HERE.parent / "institutional-compute"))
    try:
        import cluster_ocr
        import ocr_panel
    finally:
        del sys.path[:2]
    return cluster_ocr, ocr_panel


def truth_jobs():
    manifest = json.loads((PANEL / "manifest.json").read_bytes())
    jobs = [job for job in manifest["jobs"] if job["scale"] == "original"]
    for job in jobs:
        if hashlib.sha256((PANEL / "images" / (job["id"] + ".jpg")).read_bytes()).hexdigest() != job["sha256"]:
            raise ValueError("a frozen panel image changed")
    return jobs


def _rows(path):
    with path.open("r+b") as handle:
        return list(rolling.read_rows(handle))


def agreement(probe_rows, journal):
    """Word-sequence similarity of each re-read page to its journaled pilot transcript (aggregates only)."""
    ratios = []
    for row in probe_rows:
        prior = journal.get(row["sha256"], {}).get("text")
        if prior and row.get("text"):
            ratios.append(SequenceMatcher(None, prior.split(), row["text"].split(), autojunk=False).ratio())
    if not ratios:
        return {"compared": 0}
    return {"compared": len(ratios), "mean": round(statistics.fmean(ratios), 4),
            "median": round(statistics.median(ratios), 4),
            "atLeast95": sum(ratio >= 0.95 for ratio in ratios), "below80": sum(ratio < 0.80 for ratio in ratios)}


def score_truth(replies, out_dir, label, serving):
    cluster_ocr, ocr_panel = _panel()
    strata = {row["page"]: row for row in ocr_panel.rows()}
    jobs = truth_jobs()
    pages = [(job["page"], (ocr_panel.TRUTH / "truth" / (job["page"] + ".txt")).read_text(),
              {key: strata[job["page"]][key] for key in cluster_ocr.STRATA if key != "page"}) for job in jobs]
    replies = {page: (value["reply"], value["meta"]) for page, value in replies.items()}
    rr, aggregate = cluster_ocr.score_pages(pages, replies)
    out_dir.mkdir(parents=True, exist_ok=True)
    cluster_ocr.write_rows(out_dir / "pages.csv", rr)
    accuracy = [row for row in rr if row["page"] not in ocr_panel.AGREEMENT]
    summary = {"label": label, "layout": False, "cluster": "Google Colab L4",
               "env": {"model": serving.get("model"), "vllm": "0.31.0", "serving": serving,
                       "max_tokens": cluster_ocr.BULK_MAX_TOKENS, "guard": True,
                       "note": "W49.colab-corpus-convert probe: the Phase 1 converter's reader and settings"},
               "accuracy_96": aggregate(accuracy), "agreement_3": aggregate([r for r in rr if r["page"] in ocr_panel.AGREEMENT]),
               "all_99": aggregate(rr)}
    return summary, rr


def probe_projection(state, summary, model_items, probe, journal):
    """The Phase 1 bill from here at the probe's rates, plus everything the ledger has already charged."""
    with rolling.locked(state / "ocr.lock"), rolling.private_file(state / "usage.jsonl") as handle:
        ledger = list(rolling.read_rows(handle))
    sessions = {row["session"] for row in ledger if "route" in row}
    settled = {row["session"]: row for row in ledger if "charge" in row}
    if sessions != settled.keys():
        raise ValueError("every session needs a verified stop receipt before projecting")
    charged = sum(row["charge"] for row in settled.values())
    needed = rolling.fold_routes(summary["routes"])
    done = Counter(row["route"] for row in journal.values() if row.get("cluster") == rolling.ColabTransport.cluster)
    page_bytes = probe["upload"]["bytes"] / probe["upload"]["pages"]
    upload_per_page = probe["upload"]["seconds"] / probe["upload"]["pages"]
    per_runtime = probe["setupSeconds"] + probe["overheadSeconds"]
    seconds, detail = 0.0, {}
    for route in ("routine", "hard"):
        remaining = max(0, needed.get(route, 0) - done[route])
        per_page = probe[route]["seconds"] / probe[route]["pages"] + upload_per_page
        batch = min(rolling.ROUTE_BATCH_PAGES[route], int(rolling.MAX_BYTES // (page_bytes + rolling.ENTRY_ALLOWANCE)))
        runtimes = math.ceil(remaining / batch)
        cost = runtimes * per_runtime + remaining * per_page
        detail[route] = {"pages": remaining, "runtimes": runtimes, "secondsPerPage": round(per_page, 2),
                         "CU": round(cost * CHARGE_PER_SECOND, 2)}
        seconds += cost
    per_item = probe["metadata"]["seconds"] / probe["metadata"]["items"]
    runtimes = math.ceil(model_items / metadata_stage.BATCH_ITEMS)
    cost = runtimes * per_runtime + model_items * per_item
    detail["metadata-l4"] = {"items": model_items, "runtimes": runtimes, "secondsPerItem": round(per_item, 2),
                             "CU": round(cost * CHARGE_PER_SECOND, 2)}
    seconds += cost
    total = charged + seconds * CHARGE_PER_SECOND
    return {"chargedCU": round(charged, 3), "projectedTotalCU": round(total, 3),
            "projectedRemainingHours": round(seconds / 3600, 2), "routes": detail,
            "withinCap": total <= rolling.CAP, "rates": "probe"}


def _download_rows(transport, session, name, temp, deadline):
    target = temp / name
    transport.download(session, name, target, deadline)
    rows = _rows(target)
    target.unlink()
    return rows


def run_probe(scope, state, transport, transcripts, requests, *, cap):
    """Read the pilot pages, the truth pages and the metadata requests in one L4 runtime. Returns raw measures."""
    from pages import upload_rows

    pages = {}
    for page in upload_rows(scope, state):
        pages.setdefault(page["sha256"], page)
    groups = {"routine": [], "hard": []}
    for sha, page in pages.items():
        groups[rolling.route_for(page)].append(sha)
    jobs = truth_jobs()
    wires = [request.wire() for request in requests]
    slices = list(metadata_stage._slice_rows(wires))
    count = len(pages) + len(jobs) + len(wires)
    probe_dir = rolling.private_state(state / "probe")
    measures = {"pages": {route: len(keys) for route, keys in groups.items()}, "truthPages": len(jobs),
                "metadataItems": len(wires)}
    with tempfile.TemporaryDirectory(prefix="probe-", dir=probe_dir) as temp, \
            rolling.locked(state / "ocr.lock"), rolling.private_file(state / "usage.jsonl") as ledger:
        temp = Path(temp)
        images, truth = temp / "images.zip", temp / "truth.zip"
        with ZipFile(images, "w", compression=ZIP_STORED, allowZip64=False) as bundle:
            for sha, page in pages.items():
                bundle.writestr(sha + ".jpg", rolling.image_bytes(page))
        with ZipFile(truth, "w", compression=ZIP_STORED, allowZip64=False) as bundle:
            for job in jobs:
                bundle.write(PANEL / "images" / (job["id"] + ".jpg"), job["page"] + ".jpg")
        model = transport.model("probe-l4")
        with rolling.reserved_session(ledger, transport, "probe-l4", count, cap) as runtime:
            session, deadline = runtime.session, runtime.deadline
            ready = time.monotonic()
            runtime.begin_work()
            transport.upload_support(session, temp, deadline)
            clock = time.monotonic()
            parts = transport.upload_parts(session, images, temp, deadline)
            truth_parts = transport.upload_parts(session, truth, temp, deadline, prefix="w49-truth")
            measures["upload"] = {"seconds": time.monotonic() - clock, "pages": len(pages) + len(jobs),
                                  "bytes": images.stat().st_size + truth.stat().st_size}
            clock = time.monotonic()
            output = transport.execute(session, (
                transport.join_code(parts, "/content/w49-images.zip")
                + transport.join_code(truth_parts, "/content/w49-truth.zip", prefix="w49-truth")
                + "import sys, shutil, zipfile\n"
                "with zipfile.ZipFile('/content/w49-support.zip') as support: support.extractall('/content/w49-code')\n"
                "sys.path.insert(0, '/content/w49-code')\n"
                "import rolling_remote\n"
                f"w49_reader = rolling_remote.Reader('routine', {model!r})\n"
                "print('W49_DISK', shutil.disk_usage('/content').free, flush=True)\n"
                "print('W49_REMOTE_OK', flush=True)\n"
            ), deadline, limit=3000)  # install, download, and a failed fp8 start before bf16
            measures["setupSeconds"] = time.monotonic() - clock
            for line in output.splitlines():
                if line.startswith("W49_SERVING "):
                    measures["serving"] = json.loads(line.split(" ", 1)[1])
                elif line.startswith("W49_SERVING_FAILED "):
                    measures.setdefault("servingFailed", []).append(line.split(" ", 1)[1])
                elif line.startswith("W49_DISK "):
                    measures["contentFreeBytes"] = int(line.split()[1])
            probe_rows, index = [], 0
            for route, keys in groups.items():
                clock = time.monotonic()
                for offset in range(0, len(keys), rolling.DOWNLOAD_PAGES):
                    name, index = f"w49-results-{index}.jsonl", index + 1
                    transport.check_rate("probe-l4", deadline - 45)
                    transport.execute(session, (
                        f"w49_route = rolling_remote.Reader({route!r}, {model!r})\n"
                        f"w49_route.process({keys[offset:offset + rolling.DOWNLOAD_PAGES]!r}, {name!r})\n"
                        "print('W49_REMOTE_OK', flush=True)\n"
                    ), deadline - 45, limit=1500)
                    probe_rows.extend(_download_rows(transport, session, name, temp, deadline))
                measures[route] = {"pages": len(keys), "seconds": time.monotonic() - clock}
            clock = time.monotonic()
            transport.execute(session, (
                "import json, zipfile\nfrom pathlib import Path\nimport cluster_ocr\n"
                "w49_truth = zipfile.ZipFile('/content/w49-truth.zip')\n"
                "w49_items = [(name[:-4], (lambda name=name: w49_truth.read(name))) for name in sorted(w49_truth.namelist())]\n"
                "w49_replies, w49_wall = cluster_ocr.run_all(w49_reader.reader, w49_items, "
                "max(12, rolling_remote.SERVING['seqs'] * 3 // 2))\n"
                "Path('/content/w49-truth-replies.json').write_text(json.dumps("
                "{key: {'reply': reply, 'meta': meta} for key, (reply, meta) in w49_replies.items()}))\n"
                "print('W49_REMOTE_OK', flush=True)\n"
            ), deadline - 45, limit=1800)
            measures["truth"] = {"pages": len(jobs), "seconds": time.monotonic() - clock}
            transport.download(session, "w49-truth-replies.json", temp / "truth-replies.json", deadline)
            replies = json.loads((temp / "truth-replies.json").read_bytes())
            clock = time.monotonic()
            transport.execute(session, (
                "import metadata_remote\nw49_metadata = metadata_remote.Reader('metadata-l4')\n"
                "print('W49_REMOTE_OK', flush=True)\n"
            ), deadline - 45)
            metadata_replies = []
            for rows in slices:
                upload = temp / "input.json"
                upload.write_bytes(b"[" + b",".join(map(metadata_stage._json_bytes, rows)) + b"]")
                transport.upload(session, upload, "w49-metadata-input.json", deadline)
                transport.execute(session, (
                    "from pathlib import Path\nPath('/content/w49-metadata-results.jsonl').unlink(missing_ok=True)\n"
                    "w49_metadata.read_chunk()\nprint('W49_REMOTE_OK', flush=True)\n"
                ), deadline - 45, limit=1500)
                metadata_replies.extend(_download_rows(transport, session, "w49-metadata-results.jsonl", temp, deadline))
            measures["metadata"] = {"items": len(wires), "seconds": time.monotonic() - clock}
            runtime.end_work()
            measures["workSeconds"] = time.monotonic() - ready
        receipt = [row for row in rolling.read_rows(ledger) if "charge" in row][-1]
    if receipt["session"] != session:
        raise rolling.RollingError("The probe's stop receipt is missing from the ledger")
    # Starting, the watchdog exec and the verified stop: what each future runtime pays beyond setup and work.
    # The ledger's elapsed time starts at the granted request, so capacity refusals before it are left out.
    measures["elapsedSeconds"], measures["chargedCU"] = receipt["elapsedSeconds"], receipt["charge"]
    measures["overheadSeconds"] = receipt["elapsedSeconds"] - measures["workSeconds"]
    by_id = {request.id: request for request in requests}
    parsed = Counter()
    for row in metadata_replies:
        request = by_id[row["id"]]
        try:
            metadata.normalize_unified_reply(row.get("text") or "", request.text, request.neighbours,
                                             has_image=request.image is not None)
            parsed["ok" if row.get("status") == "ok" else row.get("status", "missing")] += 1
        except ValueError:
            parsed["unparsed" if row.get("status") == "ok" else row.get("status", "missing")] += 1
    measures["metadataStatus"] = dict(parsed)
    measures["pageStatus"] = dict(Counter("ok" if "text" in row else row.get("failed") for row in probe_rows))
    measures["agreement"] = {route: agreement([row for row in probe_rows if row.get("route") == route], transcripts)
                             for route in groups}
    return measures, replies
