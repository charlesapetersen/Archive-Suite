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
               # ArchiveOCRBench's FarmShare table reads the clippings score beside the 96 (farmshare_truth96.py).
               "clippings": aggregate([r for r in accuracy if (r["clippings"] or "no") != "no"]),
               "all_99": aggregate(rr)}
    return summary, rr


MARGIN = 1.10  # The probe is one runtime and about 50 pages a route; the full run also retries transient failures.


def probe_projection(state, summary, model_items, probe, journal, *, transport=None, pending=None):
    """The Phase 1 bill from here at the probe's rates, plus everything the ledger has already charged.

    `pending` (route to pages still to read) replaces the summary's counts less the journal when the caller has
    worked out what the run would actually still read; `model_items` is then the items still to send.

    Rates divide by pages that were read, not attempts. Each future runtime pays the probe's setup and start/stop
    overhead and settle()'s 0.02. withinCap also needs every batch to fit its runtime deadline and the largest
    reservation to fit under the cap after the rest of the work, as reserved_session requires.
    """
    transport = transport or rolling.ColabTransport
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
    projected, detail, fits, largest_reserve = 0.0, {}, True, 0.0

    def plan(route, count, per_unit, batch_size):
        nonlocal projected, fits, largest_reserve
        runtimes = math.ceil(count / batch_size)
        seconds = runtimes * per_runtime + count * per_unit
        cost = seconds * CHARGE_PER_SECOND + 0.02 * runtimes
        batch = min(batch_size, count)
        deadline_ok = per_runtime + batch * per_unit <= rolling.RUNTIME_ROUTES[route].duration(batch) - 45 if count else True
        fits = fits and deadline_ok
        if count:
            settings = rolling.RUNTIME_ROUTES[route]
            largest_reserve = max(largest_reserve, settings.max_units_per_hour
                                  * (settings.duration(batch) + rolling.STOP_SECONDS) / 3600 + 0.05)
        projected += cost
        return {"count": count, "runtimes": runtimes, "secondsPerUnit": round(per_unit, 2),
                "CU": round(cost, 2), "deadlineOK": deadline_ok}

    for route in ("routine", "hard"):
        remaining = (rolling.fold_routes(pending).get(route, 0) if pending is not None
                     else max(0, needed.get(route, 0) - done[route]))
        read = probe[route].get("ok", probe["agreement"][route].get("compared", 0))
        if not read:
            raise ValueError(f"the probe read no {route} page")
        per_page = probe[route]["seconds"] / read + upload_per_page
        batch = min(rolling.ROUTE_BATCH_PAGES[route], int(rolling.MAX_BYTES // (page_bytes + rolling.ENTRY_ALLOWANCE)))
        detail[route] = plan(route, remaining, per_page, batch)
    answered = probe["metadataStatus"].get("ok", 0)
    if not answered:
        raise ValueError("the probe got no usable metadata reply")
    detail["metadata-l4"] = plan("metadata-l4", model_items, probe["metadata"]["seconds"] / answered,
                                 metadata_stage.BATCH_ITEMS)
    total = charged + MARGIN * projected
    reserve_fits = total - max((row["CU"] for row in detail.values()), default=0) + largest_reserve <= rolling.CAP
    return {"chargedCU": round(charged, 3), "projectedTotalCU": round(total, 3), "margin": MARGIN,
            "projectedRemainingHours": round(projected / CHARGE_PER_SECOND / 3600, 2), "routes": detail,
            "deadlinesFit": fits, "largestReserveCU": round(largest_reserve, 2), "reserveFits": reserve_fits,
            "withinCap": total <= rolling.CAP and fits and reserve_fits, "rates": "probe"}


def _download_rows(transport, session, name, temp, deadline):
    target = temp / name
    transport.download(session, name, target, deadline)
    rows = _rows(target)
    target.unlink()
    return rows


def run_probe(scope, state, transport, transcripts, requests, *, cap, checkpoint=None):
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
                "print('W49_DISK', shutil.disk_usage('/content').free, flush=True)\n"
                "print('W49_REMOTE_OK', flush=True)\n"
            ), deadline, limit=600)
            for line in output.splitlines():
                if line.startswith("W49_DISK "):
                    measures["contentFreeBytes"] = int(line.split()[1])
            # Install, download, and a failed fp8 start before bf16 if it comes to that.
            measures["serving"] = transport.start_reader(session, f"rolling_remote.Reader('routine', {model!r})",
                                                         "w49_reader", deadline)
            measures["setupSeconds"] = time.monotonic() - clock
            if checkpoint:
                checkpoint(measures)  # A later failure must not lose what this runtime already measured.
            probe_rows, index = [], 0
            for route, keys in groups.items():
                clock = time.monotonic()
                for offset in range(0, len(keys), rolling.DOWNLOAD_PAGES):
                    name, index = f"w49-results-{index}.jsonl", index + 1
                    transport.check_rate("probe-l4", deadline - 45)
                    transport.run_job(session, f"rolling_remote.Reader({route!r}, {model!r}).process("
                                      f"{keys[offset:offset + rolling.DOWNLOAD_PAGES]!r}, {name!r})",
                                      deadline - 45, limit=1500)
                    probe_rows.extend(_download_rows(transport, session, name, temp, deadline))
                measures[route] = {"pages": len(keys), "seconds": time.monotonic() - clock,
                                   "ok": sum(1 for row in probe_rows if row.get("route") == route and "text" in row)}
                if checkpoint:
                    checkpoint(measures)  # A later failure must not lose what this runtime already measured.
            clock = time.monotonic()
            transport.execute(session, (
                "import json, zipfile\nfrom pathlib import Path\nimport cluster_ocr\n"
                "def w49_truth_job():\n"
                "    bundle = zipfile.ZipFile('/content/w49-truth.zip')\n"
                "    items = [(name[:-4], (lambda name=name: bundle.read(name))) for name in sorted(bundle.namelist())]\n"
                "    replies, _ = cluster_ocr.run_all(w49_reader.reader, items, max(12, rolling_remote.SERVING['seqs'] * 3 // 2))\n"
                "    Path('/content/w49-truth-replies.json').write_text(json.dumps("
                "{key: {'reply': reply, 'meta': meta} for key, (reply, meta) in replies.items()}))\n"
                "print('W49_REMOTE_OK', flush=True)\n"
            ), deadline - 45, limit=120)
            transport.run_job(session, "w49_truth_job()", deadline - 45, limit=1800)
            measures["truth"] = {"pages": len(jobs), "seconds": time.monotonic() - clock}
            if checkpoint:
                checkpoint(measures)  # A later failure must not lose what this runtime already measured.
            transport.download(session, "w49-truth-replies.json", temp / "truth-replies.json", deadline)
            replies = json.loads((temp / "truth-replies.json").read_bytes())
            # Kept privately beside the state, so a later failure in this runtime does not cost the truth reads.
            (temp / "truth-replies.json").replace(probe_dir / "truth-replies-latest.json")
            clock = time.monotonic()
            transport.execute(session, "import metadata_remote\nprint('W49_REMOTE_OK', flush=True)\n", deadline - 45)
            transport.start_reader(session, "metadata_remote.Reader('metadata-l4')", "w49_metadata", deadline - 45)
            metadata_replies = []
            for rows in slices:
                upload = temp / "input.json"
                upload.write_bytes(b"[" + b",".join(map(metadata_stage._json_bytes, rows)) + b"]")
                transport.upload(session, upload, "w49-metadata-input.json", deadline)
                transport.run_job(session, "w49_metadata.read_chunk()", deadline - 45, limit=1500, prelude=(
                    "from pathlib import Path\nPath('/content/w49-metadata-results.jsonl').unlink(missing_ok=True)\n"))
                metadata_replies.extend(_download_rows(transport, session, "w49-metadata-results.jsonl", temp, deadline))
            measures["metadata"] = {"items": len(wires), "seconds": time.monotonic() - clock}
            if checkpoint:
                checkpoint(measures)  # A later failure must not lose what this runtime already measured.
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
