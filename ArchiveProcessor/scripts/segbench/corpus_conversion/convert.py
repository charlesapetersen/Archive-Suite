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
    for name, observed in summary["routes"].items():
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


def read_metadata(manifest, state, transport, transcripts, *, cap):
    groups = defaultdict(list)
    for entry in manifest["entries"]:
        groups[str(Path(entry["relativePath"]).parent)].append(entry)
    def context():
        for group in groups.values():
            text = [document_text(row, state, transcripts) for row in group]
            for index, row in enumerate(group):
                neighbours = tuple((name, text[other]) for name, other in
                                   (("P1", index - 1), ("N1", index + 1)) if 0 <= other < len(group))
                yield row, text[index], neighbours

    results = {}
    pending = context()
    while batch := list(islice(pending, 500)):
        with tempfile.TemporaryDirectory(dir=state) as temp:
            requests = []
            for row, text, neighbours in batch:
                tags = metadata.merge(row["tags"], row["colour"])
                needs_date = not tags["documentFields"].get("documentDate") or bool(tags.get("conflicts"))
                kind = row["itemType"] if row["itemType"] in {"box", "folder"} else None
                context_key = json.dumps([row["sha256"], row["relativePath"], text, neighbours], ensure_ascii=True)
                opaque = hashlib.sha256(context_key.encode()).hexdigest()
                image = None
                if kind or needs_date:
                    image = Path(temp) / (opaque + ".jpg")
                    upload = next(upload_rows({**manifest, "entries": [row]}, state))
                    image.write_bytes(upload["image"]())
                requests.append(Request(opaque, text, neighbours, kind, image, needs_date))
            batch_results = run_metadata(requests, state, transport, cap=cap)
            for (row, _, _), request in zip(batch, requests, strict=True):
                record = batch_results[request.id]
                results[row["relativePath"]] = {"fields": record["result"], "route": record["model"],
                                                **({"unread": True} if record.get("unread") else {})}
    return results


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
    needed = {**summary["routes"], metadata_route: total_items}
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
    metrics = measured_projection(state, summary, len(manifest["entries"]), "metadata-l4", transcripts, model_fields)
    # Owner, 2026-12-10: pages the last reader could not read are recorded, not escalated.
    metrics["unreadablePages"] = sum(1 for row in transcripts.values() if row.get("unreadable"))
    metrics["unreadMetadataItems"] = sum(1 for row in model_fields.values() if row.get("unread"))
    receipt = {"cataloguePairs": output["verified"], "metrics": metrics, "visionSHA256": vision_digest,
               "inventorySHA256": hashlib.sha256((state / "corpus-manifest.json").read_bytes()).hexdigest()}
    atomic_json(state / "live-pilot-receipt.json", receipt)
    return receipt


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
    full = sub.add_parser("full")
    full.add_argument("--cap", type=float, default=rolling.CAP)
    full.add_argument("output", type=Path)
    args = cli.parse_args()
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
                transport = rolling.ColabTransport(state)
                transcripts = transcribe(manifest, state, transport, cap=args.cap, vision=vision)
                results = read_metadata(manifest, state, transport, transcripts, cap=args.cap)
                result = assemble(manifest, state, output, args.tool, transcripts, results)
    print(json.dumps(result, sort_keys=True))


if __name__ == "__main__":
    main()
