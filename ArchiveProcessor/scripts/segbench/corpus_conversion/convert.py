#!/usr/bin/env python3
"""W49 Phase 1 entry points. Use a dedicated private state directory throughout."""

import argparse
from collections import Counter, defaultdict
from itertools import islice
import hashlib
import json
import math
import os
from pathlib import Path
import random
import re
import tempfile

from assemble import assemble, preflight_output
from inventory import STATE, REPO, atomic_json, private_destination
import metadata
from metadata_stage import BATCH_ITEMS, Request, run_metadata
from pages import (
    classify, load_vision_fallback, page_calls, page_summary, prepare_vision_fallback, recheck_unknown,
    upload_rows, validate_checkpoint, vision_fallback_eligibility,
)
import rolling

DEFAULT_TOOL = REPO / "ArchiveProcessor/macOS/build/DD/Build/Products/Debug/ArchiveProcessor.app/Contents/MacOS/ArchiveProcessor"


def load(path):
    return json.loads(path.read_bytes())


def estimate(summary, files):
    hours = units = reserved = 0
    completed = summary["classifiedPages"]
    if not completed:
        return {"classifiedPages": 0, "complete": False}
    scale = summary["inventoryPages"] / completed
    for name, observed in rolling.fold_routes(summary["routes"]).items():
        count = round(observed * scale)
        route = rolling.ROUTES[name]
        hours += count / route.pages_per_hour
        units += count / route.pages_per_hour * route.units_per_hour
        size = rolling.ROUTE_BATCH_PAGES[name]
        reserved += sum(route.duration(min(size, count - first)) * route.max_units_per_hour / 3600
                        for first in range(0, count, size))
    metadata_hours = files / rolling.RUNTIME_ROUTES["metadata-l4"].pages_per_hour
    return {
        "classifiedPages": summary["classifiedPages"],
        "complete": completed == summary["inventoryPages"],
        "extrapolated": scale != 1,
        "routePageCountsObserved": summary["routes"],
        "ocrHours": round(hours, 2),
        "ocrCU": round(units, 2),
        "ocrReservedCU": round(reserved, 2),
        "l4MetadataTotalHours": round(hours + metadata_hours, 2),
        "l4MetadataTotalCU": round(units + metadata_hours * rolling.RUNTIME_ROUTES["metadata-l4"].units_per_hour, 2),
    }


def estimate_vision_fallback(summary, files, observed):
    projection = estimate(summary, files)
    typed_fraction = observed["candidatePages"] / summary["classifiedPages"]
    eligible_fraction = observed["eligiblePages"] / observed["sampledPages"]
    local_pages = round(typed_fraction * eligible_fraction * summary["inventoryPages"])
    route = rolling.ROUTES["routine"]
    savings = local_pages * route.units_per_hour / route.pages_per_hour
    return {
        **observed,
        "classifiedPages": summary["classifiedPages"],
        "inventoryPages": summary["inventoryPages"],
        "projectedLocalPages": local_pages,
        "nominalSavedCU": round(savings, 2),
        "nominalL4FallbackTotalCU": round(projection["l4MetadataTotalCU"] - savings, 2),
    }


def document_text(entry, state, transcripts):
    return "\n\n".join(transcripts[call["sha256"]]["text"] for call in page_calls(state, entry))


def transcribe(manifest, state, transport, *, cap, vision):
    local = {}

    def cloud_rows():
        for row in upload_rows(manifest, state):
            sha = row["sha256"]
            if sha in vision:
                local[sha] = vision[sha]
            else:
                yield row

    cloud = rolling.run_pages(cloud_rows(), state, transport, cap=cap)
    return {**cloud, **local}


DECADE = re.compile(r"[0-9]{3}0s")


def model_need(row):
    """(container kind, needs a date) for an item Phase 1 sends to the model, or None to file it from its tags.

    Owner, 2026-12-10: model metadata only for items that need a date or label. A Box or Folder label needs its
    label read; an undated item, one whose tags conflict and a decade-only date need a date. An item that already
    carries a year keeps its tags and gets no model fields in Phase 1 (Phase 2 reads everything).
    """
    tags = metadata.merge(row["tags"], row["colour"])
    date = tags["documentFields"].get("documentDate")
    needs_date = not date or bool(tags.get("conflicts"))
    kind = row["itemType"] if row["itemType"] in {"box", "folder"} else None
    decade = bool(date) and DECADE.fullmatch(str((date.get("value") or {}).get("date", ""))) is not None
    return (kind, needs_date) if kind or needs_date or decade else None


def metadata_context(manifest, state, transcripts, results):
    """Yield (row, text, neighbours, need) for each item the model reads; file the rest in `results` from tags."""
    groups = defaultdict(list)
    for entry in manifest["entries"]:
        groups[str(Path(entry["relativePath"]).parent)].append(entry)
    for group in groups.values():
        needs = [model_need(row) for row in group]
        text = [document_text(row, state, transcripts) for row in group] if any(needs) else None
        for index, row in enumerate(group):
            if needs[index] is None:
                results[row["relativePath"]] = {"fields": {}, "route": None, "tagsOnly": True}
                continue
            neighbours = tuple((name, text[other]) for name, other in
                               (("P1", index - 1), ("N1", index + 1)) if 0 <= other < len(group))
            yield row, text[index], neighbours, needs[index]


def metadata_requests(manifest, state, batch, temp):
    requests = []
    for row, text, neighbours, (kind, needs_date) in batch:
        context_key = json.dumps([row["sha256"], row["relativePath"], text, neighbours], ensure_ascii=True)
        opaque = hashlib.sha256(context_key.encode()).hexdigest()
        image = None
        if kind or needs_date:
            image = Path(temp) / (opaque + ".jpg")
            upload = next(upload_rows({**manifest, "entries": [row]}, state))
            image.write_bytes(upload["image"]())
        requests.append(Request(opaque, text, neighbours, kind, image, needs_date))
    return requests


def read_metadata(manifest, state, transport, transcripts, *, cap):
    results = {}
    pending = metadata_context(manifest, state, transcripts, results)
    while batch := list(islice(pending, BATCH_ITEMS)):
        with tempfile.TemporaryDirectory(dir=state) as temp:
            requests = metadata_requests(manifest, state, batch, temp)
            batch_results = run_metadata(requests, state, transport, cap=cap)
            for (row, *_), request in zip(batch, requests, strict=True):
                record = batch_results[request.id]
                results[row["relativePath"]] = {"fields": record["result"], "route": record["model"],
                                                **({"unread": True} if record.get("unread") else {})}
    return results


def remaining_work(manifest, state, vision):
    """(cloud pages full would still read, by route; metadata items it would still send), from the journals.

    Mirrors run_pages and read_metadata without opening a runtime: a page is pending when it has no Colab
    transcript, Vision does not cover it, and its last route is not exhausted; an item is pending when its
    request ID (the same context hash metadata_requests makes) has no row in metadata.jsonl.
    """
    cluster = rolling.ColabTransport.cluster
    with rolling.locked(state / "ocr.lock"):
        with rolling.private_file(state / "transcripts.jsonl") as handle:
            journal = {row["sha256"]: row for row in rolling.read_rows(handle) if row.get("cluster") == cluster}
        with rolling.private_file(state / "failures.jsonl") as handle:
            failures = defaultdict(dict)
            for row in rolling.read_rows(handle):
                route = row.get("route")
                if (row.get("cluster") == cluster and route in rolling.RUNTIME_ROUTES
                        and row.get("model") == rolling.RUNTIME_ROUTES[route].model):
                    failures[row["sha256"]].setdefault(route, []).append(row["failed"])
    with rolling.locked(state / "metadata.lock"), rolling.private_file(state / "metadata.jsonl") as handle:
        answered = {row.get("id") for row in rolling.read_rows(handle)}
    pending, texts = Counter(), {}
    for entry in manifest["entries"]:
        for call in page_calls(state, entry):
            sha = call["sha256"]
            if sha in texts:
                continue
            if sha in vision:
                texts[sha] = {"text": vision[sha]["text"]}
            elif sha in journal:
                texts[sha] = journal[sha]
            else:
                route = rolling.effective_route(rolling.route_for(call), failures[sha])
                if route in rolling.ESCALATE or not rolling.exhausted(failures[sha].get(route, ())):
                    pending[route] += 1
                texts[sha] = {"text": ""}
    items = 0
    for row, text, neighbours, _ in metadata_context(manifest, state, texts, {}):
        context_key = json.dumps([row["sha256"], row["relativePath"], text, neighbours], ensure_ascii=True)
        items += hashlib.sha256(context_key.encode()).hexdigest() not in answered
    return dict(pending), items


def transcript_route(call, vision):
    return "vision-fallback" if call.get("sha256") in vision else call["route"]


def pilot_scope(manifest, state, target_files, *, vision=None):
    vision = vision or {}
    info = []
    for entry in manifest["entries"]:
        if entry["pageCount"] > 20 or entry["itemType"] == "ambiguous-label":
            continue
        calls = page_calls(state, entry)
        tags = metadata.merge(entry["tags"], entry["colour"])
        coverage = {"kind:" + call["kind"] for call in calls} | {
            "route:" + transcript_route(call, vision) for call in calls
        }
        coverage |= {entry["itemType"], "jpeg" if "jpeg" in entry else "pdf", "multi" if len(calls) > 1 else "single"}
        coverage.add("date" if "documentDate" in tags["documentFields"] else "undated")
        if "Checked Date" in entry["tags"]:
            coverage.add("checked date")
        info.append((entry, coverage))
    random.Random("W49 Stage 0").shuffle(info)
    remaining = set().union(*(coverage for _, coverage in info))
    chosen, used = [], set()
    total_pages = 0
    page_limit = max(500, target_files + 100)

    def accept(entry):
        nonlocal total_pages
        if entry["relativePath"] in used or total_pages + entry["pageCount"] > page_limit:
            return False
        chosen.append(entry)
        used.add(entry["relativePath"])
        total_pages += entry["pageCount"]
        return True

    while remaining:
        entry, coverage = max(info, key=lambda pair: (
            len(pair[1] & remaining) if pair[0]["relativePath"] not in used else 0, -pair[0]["pageCount"]
        ))
        if not (coverage & remaining) or not accept(entry):
            raise ValueError("pilot page limit cannot cover the inventoried routes")
        remaining -= coverage
    for entry, _ in info:
        if len(chosen) == target_files:
            break
        accept(entry)
    if len(chosen) < target_files:
        raise ValueError("insufficient whole PDFs for the requested representative pilot")
    return {**manifest, "entries": sorted(chosen, key=lambda row: row["relativePath"])}


def escalations(state, transcripts):
    """Per base route: (pages escalated past it, pages it attempted) in the pilot's Colab failure journal."""
    with rolling.locked(state / "ocr.lock"), rolling.private_file(state / "failures.jsonl") as handle:
        rows = list(rolling.read_rows(handle))
    failed = defaultdict(lambda: defaultdict(list))
    for row in rows:
        if row.get("cluster") == rolling.ColabTransport.cluster:
            failed[row["route"]][row["sha256"]].append(row["failed"])
    result = {}
    for route in rolling.ESCALATE:
        moved = sum(rolling.exhausted(reasons) for reasons in failed[route].values())
        read = sum(1 for row in transcripts.values()
                   if row.get("route") == route and not row.get("unreadable") and row.get("cluster") == rolling.ColabTransport.cluster)
        if moved:
            result[route] = (moved, moved + read)
    return result


def measured_projection(state, summary, total_items, metadata_route, transcripts, model_fields):
    with rolling.locked(state / "ocr.lock"), rolling.private_file(state / "usage.jsonl") as handle:
        ledger = list(rolling.read_rows(handle))
    sessions = {row["session"]: row for row in ledger if "route" in row}
    settled = {row["session"]: row for row in ledger if "charge" in row}
    if not sessions or sessions.keys() != settled.keys():
        raise ValueError("pilot sessions must all have verified stop receipts")
    totals = defaultdict(lambda: {"charge": 0.0, "elapsed": 0.0, "variable": 0.0, "maxSetup": 0.0})
    for session, pending in sessions.items():
        row = settled[session]
        elapsed = row.get("elapsedSeconds")
        # A start that failed did no work, so its time is not a batch's setup. Its charge still counts.
        if elapsed is None or row.get("unassigned") or row.get("variableSeconds") == 0:
            continue
        # A session on hardware the route no longer uses (the A100 hard route before 2026-12-10) says nothing
        # about the current route's speed. Its charge still counts.
        current = rolling.RUNTIME_ROUTES.get(pending["route"])
        if current is None or pending.get("rate_ceiling", current.max_units_per_hour) > current.max_units_per_hour:
            continue
        variable = row.get("variableSeconds")
        if variable is None:
            variable = elapsed
        if not 0 <= variable <= elapsed or not math.isfinite(elapsed):
            raise ValueError("invalid timing in the pilot settlement")
        timing = totals[pending["route"]]
        timing["charge"] += row["charge"]
        timing["elapsed"] += elapsed
        timing["variable"] += variable
        timing["maxSetup"] = max(timing["maxSetup"], elapsed - variable)
    charge = sum(row["charge"] for row in settled.values())
    projected_cu, projected_hours = charge, 0.0
    measured_rows = Counter(row["route"] for row in transcripts.values())
    # A page a route tried and passed on also took that route's time. Without it a route whose every pilot page
    # escalated (the one broadsheet page on 2026-12-10) has no timing samples at all.
    with rolling.locked(state / "ocr.lock"), rolling.private_file(state / "failures.jsonl") as handle:
        tried = {(row["route"], row["sha256"]) for row in rolling.read_rows(handle)
                 if row.get("cluster") == rolling.ColabTransport.cluster}
    for route, sha in tried:
        if transcripts.get(sha, {}).get("route") != route:
            measured_rows[route] += 1
    selected_model = rolling.RUNTIME_ROUTES[metadata_route].model
    measured_rows[metadata_route] = sum(row["route"] == selected_model for row in model_fields.values())
    needed = {**rolling.fold_routes(summary["routes"]), metadata_route: total_items}
    # Pages a route could not read also cost a hard read in the full run. Charge the pilot's escalation share.
    escalated = escalations(state, transcripts)
    for route, (moved, attempted) in escalated.items():
        needed[rolling.ESCALATE[route]] = needed.get(rolling.ESCALATE[route], 0) + math.ceil(
            needed.get(route, 0) * moved / attempted)
    for route, count in needed.items():
        timing = totals[route]
        samples = measured_rows[route]
        if not samples or not timing["elapsed"] or not timing["variable"]:
            raise ValueError("missing representative pilot timing for a required route")
        # The full-folder prompt has different neighbours than the live-pilot subset.
        remainder = count if route == metadata_route else max(0, count - samples)
        batch_size = BATCH_ITEMS if route == metadata_route else rolling.ROUTE_BATCH_PAGES[route]
        seconds = math.ceil(remainder / batch_size) * timing["maxSetup"] + remainder * timing["variable"] / samples
        projected_cu += seconds * timing["charge"] / timing["elapsed"]
        projected_hours += seconds / 3600
    return {"pilotChargedCU": round(charge, 3), "projectedTotalCU": round(projected_cu, 3),
            "projectedRemainingHours": round(projected_hours, 2), "sampleCounts": dict(measured_rows),
            "escalations": {route: moved for route, (moved, _) in escalated.items()},
            "withinCap": projected_cu <= rolling.CAP}


def cloud_pilot(manifest, state, args, summary, *, vision=None, vision_digest=None):
    vision = vision or {}
    scratch = load(private_destination(args.scratch_summary))
    if (not scratch.get("sourcePreservation") or not scratch.get("resumeAndIdempotency")
            or not 5 <= scratch.get("pdfa2b", 0) <= 10 or scratch.get("pdfa2b") != scratch.get("cataloguePairs")):
        raise ValueError("run and verify the small offline scratch pilot before Colab")
    scope = pilot_scope(manifest, state, args.files, vision=vision)
    pilot_state = state / ("cloud-pilot-vision" if vision_digest else "cloud-pilot")
    pilot_state.mkdir(mode=0o700, exist_ok=True)
    pilot_output, *_ = preflight_output(scope, pilot_state, args.output, scratch=True)
    private_destination(pilot_output, state)
    covered = {transcript_route(call, vision) for entry in scope["entries"] for call in page_calls(state, entry)}
    required = set(summary["routes"])
    if vision:
        required.add("vision-fallback")
    if covered != required:
        raise ValueError("pilot selection does not cover each inventoried OCR route")
    transport = rolling.ColabTransport(state)
    transcripts = transcribe(scope, state, transport, cap=args.cap, vision=vision)
    model_fields = read_metadata(scope, state, transport, transcripts, cap=args.cap)
    output = assemble(scope, pilot_state, pilot_output, args.tool, transcripts, model_fields,
                      scratch=True, page_state=state)
    if output["verified"] != len(scope["entries"]):
        raise ValueError("live pilot catalogue is incomplete")
    model_items = sum(model_need(entry) is not None for entry in manifest["entries"])
    metrics = measured_projection(state, summary, model_items, "metadata-l4", transcripts, model_fields)
    # Owner, 2026-12-10: pages the last reader could not read are recorded, not escalated.
    metrics["unreadablePages"] = sum(1 for row in transcripts.values() if row.get("unreadable"))
    metrics["unreadMetadataItems"] = sum(1 for row in model_fields.values() if row.get("unread"))
    receipt = {"cataloguePairs": output["verified"], "metrics": metrics, "visionSHA256": vision_digest,
               "inventorySHA256": hashlib.sha256((state / "corpus-manifest.json").read_bytes()).hexdigest()}
    atomic_json(state / "live-pilot-receipt.json", receipt)
    return receipt


class _NoNewReads(rolling.ColabTransport):
    """The probe re-reads only pilot pages that already have a reading; it never opens a runtime to fill one."""

    def reserve(self, route, page_count):
        raise rolling.RollingError("a pilot page has no reading yet; rerun cloud-pilot before probing")


def record_projection(manifest, state, summary, measures, label_date, label, *, vision_fallback=False):
    import probe

    vision, vision_digest = {}, None
    if vision_fallback:
        # Pages the Mac already read with Apple Vision leave the cloud routes; full checks the plan is unchanged.
        vision, cloud_routes, vision_digest = load_vision_fallback(state)
        summary = {**summary, "routes": cloud_routes}

    # Only the work full would still do: pages read, exhausted or covered by Vision and metadata items already
    # journaled are not projected again (2026-12-12: the manifest count overstated the remainder by ~9 units).
    pending, model_items = remaining_work(manifest, state, vision)
    projection = probe.probe_projection(state, summary, model_items, measures, {}, pending=pending)
    receipt_path = state / "live-pilot-receipt.json"
    receipt = load(receipt_path)
    receipt.setdefault("pilotMetrics", receipt["metrics"])
    receipt["metrics"] = {**projection, "unreadablePages": receipt["pilotMetrics"].get("unreadablePages"),
                          "unreadMetadataItems": receipt["pilotMetrics"].get("unreadMetadataItems")}
    receipt["probe"] = {"serving": measures.get("serving", {}), "label": label}
    receipt["visionSHA256"] = vision_digest
    atomic_json(state / f"probe-receipt-{label_date}.json", {"measures": measures, "projection": projection,
                                                            "visionSHA256": vision_digest})
    atomic_json(receipt_path, receipt)
    return {"measures": measures, "projection": projection}


def probe_serving(manifest, state, summary, args):
    import probe

    if args.reproject:
        saved = load(state / f"probe-receipt-{args.label_date}.json")
        serving = saved["measures"].get("serving", {})
        label = f"qwen3.5-9b-colab-l4-{serving.get('profile', 'unknown')}-{args.label_date}"
        return record_projection(manifest, state, summary, saved["measures"], args.label_date, label,
                                 vision_fallback=args.vision_fallback)
    scope = pilot_scope(manifest, state, 100)
    transcripts = transcribe(scope, state, _NoNewReads(state), cap=args.cap, vision={})
    transport = rolling.ColabTransport(state)
    with tempfile.TemporaryDirectory(dir=state) as temp:
        tags_only = {}
        requests = metadata_requests(scope, state, list(metadata_context(scope, state, transcripts, tags_only)), temp)
        partial = state / f"probe-partial-{args.label_date}.json"
        measures, replies = probe.run_probe(scope, state, transport, transcripts, requests, cap=args.cap,
                                            checkpoint=lambda measures: atomic_json(partial, measures))
    serving = measures.get("serving", {})
    label = f"qwen3.5-9b-colab-l4-{serving.get('profile', 'unknown')}-{args.label_date}"
    truth, _ = probe.score_truth(replies, args.bench_out / label, label, serving)
    cluster_ocr, _ = probe._panel()
    # The wall time is the Mac's clock around the exec, so it includes the Colab round trip.
    truth["throughput"] = cluster_ocr.throughput({page: (value["reply"], value["meta"]) for page, value in replies.items()},
                                                 measures["truth"]["seconds"], 1)
    truth["env"]["FS_PRESET"] = f"colab-l4-{serving.get('profile', 'unknown')}"
    atomic_json(args.bench_out / label / "summary.json", truth)
    measures["truthNES96"] = truth["accuracy_96"]
    # Saved before projecting, so a projection error never loses what the runtime measured.
    atomic_json(state / f"probe-receipt-{args.label_date}.json", {"measures": measures})
    return record_projection(manifest, state, summary, measures, args.label_date, label,
                             vision_fallback=args.vision_fallback)


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--state", type=Path, default=STATE)
    cli.add_argument("--tool", type=Path, default=DEFAULT_TOOL)
    sub = cli.add_subparsers(required=True, dest="command")
    classification = sub.add_parser("classify")
    classification.add_argument("--limit", type=int)
    recheck = sub.add_parser("recheck-unknown")
    recheck.add_argument("--limit", type=int)
    sub.add_parser("estimate")
    vision = sub.add_parser("estimate-vision-fallback")
    vision.add_argument("--limit", type=int, choices=range(1, 501), default=100, metavar="1–500")
    prepare_vision = sub.add_parser("prepare-vision-fallback")
    prepare_vision.add_argument("--limit", type=int)
    pilot = sub.add_parser("cloud-pilot")
    pilot.add_argument("--files", type=int, choices=range(100, 501), default=100, metavar="100–500")
    pilot.add_argument("--cap", type=float, default=rolling.CAP)
    pilot.add_argument("--scratch-summary", type=Path, required=True)
    pilot.add_argument("--vision-fallback", action="store_true")
    pilot.add_argument("output", type=Path)
    serving = sub.add_parser("probe")
    serving.add_argument("--cap", type=float, default=rolling.CAP)
    serving.add_argument("--label-date", required=True)
    serving.add_argument("--bench-out", type=Path, required=True)
    serving.add_argument("--reproject", action="store_true", help="recompute from the saved probe receipt; no runtime")
    serving.add_argument("--vision-fallback", action="store_true", help="project with the prepared Apple Vision reads")
    full = sub.add_parser("full")
    full.add_argument("--cap", type=float, default=rolling.CAP)
    mode = full.add_mutually_exclusive_group()
    mode.add_argument("--no-assemble", action="store_true",
                      help="stop after the Colab stages; assembly is local work and runs under the heavy lock")
    mode.add_argument("--assemble-only", action="store_true",
                      help="assemble under the heavy lock using completed journals without connecting to Colab")
    full.add_argument("--assembly-limit", type=int, metavar="FILES",
                      help="checkpoint after filing this many new pairs; requires --assemble-only")
    full.add_argument("--parallel-assembly", action="store_true",
                      help="file up to two small documents at a time; requires --assemble-only")
    full.add_argument("output", type=Path)
    args = cli.parse_args()
    if (args.command == "full" and args.assembly_limit is not None
            and (not args.assemble_only or args.assembly_limit < 1)):
        cli.error("--assembly-limit requires --assemble-only and a positive file count")
    if args.command == "full" and args.parallel_assembly and not args.assemble_only:
        cli.error("--parallel-assembly requires --assemble-only")
    os.umask(0o077)
    state = private_destination(args.state)
    manifest_file = state / "corpus-manifest.json"
    manifest = load(manifest_file)
    state = private_destination(state, manifest["pdfRoot"], manifest["jpegRoot"])
    if args.command == "estimate":
        validate_checkpoint(state)
        summary = page_summary(state, manifest["summary"]["pages"])
        print(json.dumps({"classification": summary, "projection": estimate(summary, len(manifest["entries"]))},
                         sort_keys=True))
        return
    with rolling.locked(state / "conversion.lock"):
        if args.command == "classify":
            result = classify(manifest_file, state, args.tool, limit=args.limit)
        elif args.command == "recheck-unknown":
            validate_checkpoint(state)
            result = recheck_unknown(manifest, state, args.tool, limit=args.limit)
            projection = estimate(result["classification"], len(manifest["entries"]))
            atomic_json(state / "stage1-projection.json",
                        {"classification": result["classification"], "projection": projection})
            result["projection"] = projection
        elif args.command == "estimate-vision-fallback":
            validate_checkpoint(state)
            summary = page_summary(state, manifest["summary"]["pages"])
            observed = vision_fallback_eligibility(manifest, state, args.tool, limit=args.limit)
            result = estimate_vision_fallback(summary, len(manifest["entries"]), observed)
        elif args.command == "prepare-vision-fallback":
            validate_checkpoint(state)
            summary = page_summary(state, manifest["summary"]["pages"])
            if summary["classifiedPages"] != summary["inventoryPages"]:
                raise ValueError("complete Stage 1 classification before preparing fallback transcripts")
            result = prepare_vision_fallback(manifest, state, args.tool, limit=args.limit)
            if result["complete"]:
                _, routes, _ = load_vision_fallback(state)
                result["nominalProjection"] = estimate({**summary, "routes": routes}, len(manifest["entries"]))
        else:
            validate_checkpoint(state)
            summary = page_summary(state, manifest["summary"]["pages"])
            projection = estimate(summary, len(manifest["entries"]))
            if not projection["complete"]:
                raise ValueError("complete Stage 1 classification before launching Colab")
            elif args.command == "probe":
                result = probe_serving(manifest, state, summary, args)
            elif args.command == "cloud-pilot":
                vision, vision_digest = {}, None
                if args.vision_fallback:
                    prior_receipt = state / "live-pilot-receipt.json"
                    prior = load(prior_receipt) if prior_receipt.exists() else {}
                    same_inventory = prior.get("inventorySHA256") == hashlib.sha256(manifest_file.read_bytes()).hexdigest()
                    prior_over_cap = same_inventory and not prior["metrics"]["withinCap"]
                    previous_vision = same_inventory and prior.get("visionSHA256")
                    if projection["l4MetadataTotalCU"] <= args.cap and not prior_over_cap and not previous_vision:
                        raise ValueError("the Vision fallback requires a projection over the Colab cap")
                    vision, cloud_routes, vision_digest = load_vision_fallback(state)
                    summary = {**summary, "routes": cloud_routes}
                # The nominal projection uses provisional page rates, which the pilot exists to measure, so it
                # does not stop the pilot. Each pilot batch still reserves within the cap, and the full run
                # requires the pilot's measured projection to fit.
                result = cloud_pilot(manifest, state, args, summary, vision=vision, vision_digest=vision_digest)
            else:
                receipt = load(state / "live-pilot-receipt.json")
                if (receipt["inventorySHA256"] != hashlib.sha256(manifest_file.read_bytes()).hexdigest()
                        or not receipt["metrics"]["withinCap"] or not 0 < args.cap <= rolling.CAP
                        or receipt["metrics"]["projectedTotalCU"] > args.cap):
                    raise ValueError("live pilot did not verify this inventory and budget")
                vision = {}
                if receipt.get("visionSHA256"):
                    vision, _, digest = load_vision_fallback(state)
                    if digest != receipt["visionSHA256"]:
                        raise ValueError("the local Vision plan changed since the live pilot")
                output, *_ = preflight_output(manifest, state, args.output)
                transport = rolling.ColabTransport(state, journal_only=args.assemble_only)
                # A probe-based projection holds only for the serving profile the probe measured.
                transport.profile = receipt.get("probe", {}).get("serving", {}).get("profile")
                transcripts = transcribe(manifest, state, transport, cap=args.cap, vision=vision)
                results = read_metadata(manifest, state, transport, transcripts, cap=args.cap)
                if args.no_assemble:
                    result = {"assembled": False, "transcripts": len(transcripts), "metadataItems": len(results)}
                else:
                    result = assemble(manifest, state, output, args.tool, transcripts, results,
                                      limit=args.assembly_limit, parallel=args.parallel_assembly)
    print(json.dumps(result, sort_keys=True))


if __name__ == "__main__":
    main()
