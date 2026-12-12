"""File one derived Suite PDF/catalogue pair per scoped source PDF using the native writers."""

import base64
from concurrent.futures import ProcessPoolExecutor
from contextlib import nullcontext
import hashlib
import json
from multiprocessing import get_context
from pathlib import Path
import shutil
import subprocess
import tempfile
import uuid
import xml.etree.ElementTree as ET

from inventory import FINDER_INFO, FINDER_TAGS, atomic_json, fingerprint, get_xattr, private_destination
from metadata import merge
from pages import native, page_calls, pixels, source_path, validate_checkpoint, verify_source

EXTERNAL = Path("/Volumes/Archive Test")
BASELINE = "test-corpus-baseline.json"


def external_root(output, required_bytes):
    if not output.is_relative_to(EXTERNAL) or output == EXTERNAL or not EXTERNAL.is_mount():
        raise ValueError("Phase 1 output must be below the mounted Archive Test volume")
    mounts = subprocess.run(["/sbin/mount"], check=True, capture_output=True, text=True).stdout.splitlines()
    if not any(f" on {EXTERNAL} ({kind}," in line for line in mounts for kind in ("apfs", "hfs")):
        raise ValueError("Archive Test is neither APFS nor HFS+")
    parent = next(path for path in (output, *output.parents) if path.exists())
    if parent.stat().st_dev != EXTERNAL.stat().st_dev:
        raise ValueError("output is not on the Archive Test volume")
    if shutil.disk_usage(EXTERNAL).free < required_bytes * 2:
        raise ValueError("Archive Test needs twice the inventoried source bytes free")


def make_record(entry, metadata, namespace):
    def identity(name):
        return str(uuid.uuid5(namespace, name))

    file_id = identity("file")
    document = {"id": identity("document"), "ownerFileID": file_id, "fields": metadata["documentFields"]}
    pages = []
    for index in range(entry["pageCount"]):
        for role in ("image", "text"):
            pages.append(dict(id=identity(f"{index}/{role}"), physicalIndex=len(pages),
                              documentID=document["id"], sourcePageID=identity(f"page/{index}"), role=role))
    record = dict(schema=1, fileID=file_id, contentRevision=identity("content"), revision=identity("revision"),
                  parents=[], pages=pages, documents=[document], fileFields=metadata["fileFields"],
                  legacyFinderTags=entry["finderTags"])
    for field in ("conflicts", "enclosureCue"):
        if field in metadata:
            record[field] = metadata[field]
    return record


def validate_pdf(path):
    result = subprocess.run(["verapdf", "--format", "xml", "--flavour", "2b", str(path)],
                            check=True, capture_output=True, timeout=180)
    xml = ET.fromstring(result.stdout)
    reports = [item for item in xml.iter() if item.tag.rsplit("}", 1)[-1] == "validationReport"]
    if len(reports) != 1 or reports[0].get("isCompliant") != "true":
        raise ValueError("derived PDF failed independent PDF/A-2b validation")


def unsigned_bytes(hex_digest):
    return base64.b64encode(bytes.fromhex(hex_digest)).decode("ascii")


def digest(path):
    return fingerprint(path)["sha256"]


def checked_output(path, receipt):
    companion = path.with_name(path.name + ".archivesuite.json")
    if digest(path) != receipt["pdfSHA256"] or digest(companion) != receipt["companionSHA256"]:
        raise ValueError("a previously filed pair changed since the baseline")
    if get_xattr(path, FINDER_TAGS) is not None or (get_xattr(path, FINDER_INFO) or bytes(32))[9] & 14:
        raise ValueError("derived PDF unexpectedly carries Finder tags or label")
    return companion


def preflight_output(manifest, state, output, *, scratch=False):
    output = private_destination(output, manifest["pdfRoot"], manifest["jpegRoot"], state)
    state = private_destination(state, manifest["pdfRoot"], manifest["jpegRoot"], output)
    if scratch:
        if not output.is_relative_to(Path("/private/tmp")):
            raise ValueError("scratch output must be under the Mac temporary directory")
    else:
        external_root(output, manifest["summary"]["pdfBytes"] + manifest["summary"]["jpegBytes"])
    if not manifest["entries"]:
        raise ValueError("assembly requires an inventoried scope")
    cfg_file = state / "assembly.json"
    binding = hashlib.sha256(json.dumps(manifest, sort_keys=True).encode()).hexdigest()
    cfg = json.loads(cfg_file.read_bytes()) if cfg_file.exists() else None
    if cfg is not None:
        if cfg["output"] != str(output) or cfg["inventory"] != binding:
            raise ValueError("assembly checkpoint belongs to another inventory or output")
    elif output.exists() and (not output.is_dir() or any(output.iterdir())):
        raise ValueError("a new assembly needs an empty dedicated output folder")
    return output, state, cfg, binding


def file_entry(manifest, entry, output, state, key, tool, model, scope, transcripts):
    rel = entry["relativePath"]
    destination = output / rel
    progress = state / "items" / str(key)
    pdf = verify_source(manifest, entry)
    original = source_path(manifest, entry, original=True) if "jpeg" in entry else None
    merged = merge(entry["tags"], entry["colour"], model.get("fields", {}),
                   model_route=model.get("route"), revision_seed=key)
    record = make_record(entry, merged, key)
    progress.mkdir(mode=0o700, parents=True, exist_ok=True)
    plan = {"record": record, "sourceSHA256": entry["sha256"],
            "jpegSHA256": entry.get("jpeg", {}).get("sha256"),
            "pages": [[call, transcripts[call["sha256"]]] for call in scope]}
    plan_digest = hashlib.sha256(json.dumps(plan, sort_keys=True, ensure_ascii=True).encode()).hexdigest()
    frozen = progress / "input-digest.json"
    if frozen.exists():
        if json.loads(frozen.read_bytes()) != plan_digest:
            raise ValueError("metadata or readings changed after filing started")
    else:
        atomic_json(frozen, plan_digest)
    with tempfile.TemporaryDirectory(dir=progress) as folder:
        pages = []
        for index, call in enumerate(scope):
            reading = transcripts[call["sha256"]]
            # A page its last reader could not read is filed with an empty reading (rolling.unread_row).
            if reading["sha256"] != call["sha256"] or not (reading["text"].strip() or reading.get("unreadable")):
                raise ValueError("OCR result failed its image hash or text check")
            image = Path(folder) / f"{index}.jpg"
            pixels(original or pdf, index).rotate(-call["clockwise"], expand=True).save(image, quality=95)
            pages.append(dict(image=str(image), kind=call["kind"], photographed=call["photographed"],
                              text=reading["text"], model=reading["model"], cluster=reading["cluster"]))
        result = native(tool, state, "assemble", dict(
            root=str(output), work=str(progress), relativePath=rel, source=str(pdf),
            sourceSHA256=unsigned_bytes(entry["sha256"]), originalJPEG=str(original) if original else None,
            originalJPEGSHA256=unsigned_bytes(entry["jpeg"]["sha256"]) if original else None,
            operationID=str(key), record=base64.b64encode(json.dumps(record).encode()).decode(), pages=pages
        ))
    validate_pdf(destination)
    companion = destination.with_name(destination.name + ".archivesuite.json")
    receipt = dict(relativePath=rel, sourceSHA256=entry["sha256"], fileID=record["fileID"],
                   documentID=record["documents"][0]["id"], rootGUID=result["rootGUID"],
                   pdfSHA256=digest(destination), companionSHA256=digest(companion),
                   physicalPages=result["physicalPages"])
    if entry["itemType"] in ("box", "folder"):
        label = merged.get("containerLabel", {})
        receipt["label"] = dict(relativePath=rel, kind=entry["itemType"], text=label.get("text"),
                                reader=model.get("route"))
    checked_output(destination, receipt)
    verify_source(manifest, entry)
    atomic_json(progress / "receipt.json", receipt)
    for staged in progress.glob("*.pdf"):
        staged.unlink()
    return receipt


def assemble(manifest, state, output, tool, transcripts, metadata_results, *, scratch=False, limit=None,
             page_state=None, parallel=False):
    output, state, cfg, binding = preflight_output(manifest, state, output, scratch=scratch)
    page_state = page_state or state
    validate_checkpoint(page_state)
    if cfg is None:
        cfg = {"output": str(output), "inventory": binding, "namespace": str(uuid.uuid4())}
        atomic_json(state / "assembly.json", cfg)
    output.mkdir(mode=0o700, parents=True, exist_ok=True)
    if not scratch:
        external_root(output, 0)

    namespace = uuid.UUID(cfg["namespace"])
    roots = {name: manifest[name] for name in ("pdfRoot", "jpegRoot")}
    receipts = []
    pending = []
    processed = 0

    def finish_pending():
        for index, future in pending:
            receipts[index] = future.result()
        pending.clear()

    # PyMuPDF cannot render from two threads in the same process. Keep at most
    # two small files in flight and clear both before starting a larger file.
    pool = ProcessPoolExecutor(max_workers=2, mp_context=get_context("spawn")) if parallel else nullcontext()
    with pool as workers:
        for entry in manifest["entries"]:
            rel = entry["relativePath"]
            key = uuid.uuid5(namespace, rel)
            receipt_path = state / "items" / str(key) / "receipt.json"
            if receipt_path.exists():
                verify_source(manifest, entry)
                if "jpeg" in entry:
                    source_path(manifest, entry, original=True)
                receipt = json.loads(receipt_path.read_bytes())
                checked_output(output / rel, receipt)
                receipts.append(receipt)
                continue
            if limit is not None and processed >= limit:
                # A parallel worker may have finished a later entry before an interruption.
                continue
            if rel not in metadata_results:
                raise ValueError("metadata checkpoint is incomplete")
            scope = page_calls(page_state, entry)
            readings = {call["sha256"]: transcripts[call["sha256"]] for call in scope}
            args = (roots, entry, output, state, key, tool, metadata_results[rel], scope, readings)
            if workers is not None and len(scope) <= 4:
                pending.append((len(receipts), workers.submit(file_entry, *args)))
                receipts.append(None)
                if len(pending) == 2:
                    finish_pending()
            else:
                finish_pending()
                receipts.append(file_entry(*args))
            processed += 1
        finish_pending()
    if len(receipts) == len(manifest["entries"]):
        if len({receipt["rootGUID"] for receipt in receipts}) != 1:
            raise ValueError("assembly receipts disagree on the Reader root identity")
        labels = [receipt["label"] for receipt in receipts if "label" in receipt]
        existing = state / BASELINE
        if not existing.exists():
            native(tool, state, "containers", dict(root=str(output), labels=labels))
        native(tool, state, "verify", dict(root=str(output), paths=[r["relativePath"] for r in receipts]))
        snapshots = {}
        for folder in {str(Path(label["relativePath"]).parent) for label in labels}:
            containers = output / folder / ".archivesuite" / "containers.json"
            if containers.is_file():
                snapshots[folder] = json.loads(containers.read_bytes())
        baseline = {"schema": 1, "rootGUID": receipts[0]["rootGUID"], "items": receipts, "containers": snapshots}
        if existing.exists():
            if json.loads(existing.read_bytes()) != baseline:
                raise ValueError("the initial baseline already exists and differs")
        else:
            atomic_json(existing, baseline)
    return {"filed": processed, "verified": len(receipts), "total": len(manifest["entries"])}
