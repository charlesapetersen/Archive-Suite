"""Render inputs and checkpoint the Processor's on-Mac orientation and page-kind results."""

import hashlib
from collections import Counter
from contextlib import closing
from itertools import islice
import json
import random
from pathlib import Path
import sqlite3
import subprocess
import sys
import tempfile

from PIL import Image, ImageOps, UnidentifiedImageError
import pymupdf

from inventory import atomic_json, finder, fingerprint, identity

PACK_EDGE = 2048
CLASSIFY_BATCH = 96
CLASSIFY_TIMEOUT = 360
NATIVE_TIMEOUT = 1800
ASSEMBLY_SECONDS_PER_PAGE = 120
ASSEMBLY_BULK_SECONDS_PER_PAGE = 12
ASSEMBLY_MAX_TIMEOUT = 10800


def read_checkpoint(state):
    return closing(sqlite3.connect((state / "page-kinds.sqlite").as_uri() + "?mode=ro", uri=True))


def native(tool, state, operation, value):
    with tempfile.TemporaryDirectory(dir=state) as directory:
        request = Path(directory) / "request.json"
        atomic_json(request, value)
        command = [tool, "--corpus-conversion", operation, request]
        timeout = CLASSIFY_TIMEOUT if operation == "classify" else NATIVE_TIMEOUT
        attempts = 1
        if operation == "assemble":
            pages = max(1, len(value.get("pages", ())))
            ceiling = max(NATIVE_TIMEOUT, min(ASSEMBLY_MAX_TIMEOUT, ASSEMBLY_BULK_SECONDS_PER_PAGE * pages))
            timeout = min(ceiling, ASSEMBLY_SECONDS_PER_PAGE * pages)
            retry_paths = (request.parent, Path(value["root"]))
            retry_identity = tuple(identity(path) for path in retry_paths)
            attempts = 2
        for attempt in range(attempts):
            try:
                result = subprocess.run(command, capture_output=True, timeout=timeout)
                break
            except subprocess.TimeoutExpired:
                if attempt + 1 == attempts:
                    raise RuntimeError(
                        f"Processor {operation} timed out. Completed checkpoints remain available."
                    ) from None
                if None in retry_identity or tuple(identity(path) for path in retry_paths) != retry_identity:
                    raise RuntimeError(
                        "Processor assembly timed out and its directories changed. Revalidate before resuming."
                    ) from None
                # subprocess.run has killed and reaped the timed-out child. The exact same
                # operation ID lets the native pair filer recover or verify its existing writes.
                print("Processor assembly timed out. Retrying the same pair once.", file=sys.stderr, flush=True)
        if result.returncode:
            status = (f"killed by signal {-result.returncode}" if result.returncode < 0
                      else f"exited with status {result.returncode}")
            message = f"Processor {operation} {status}."
            try:
                with (state / "native-errors.log").open("ab") as log:
                    log.write(message.encode() + b"\n" + result.stderr + b"\n")
            except OSError as error:
                raise RuntimeError(f"{message} Could not write the private native-errors log.") from error
            raise RuntimeError(f"{message} See the private native-errors log.")
        return json.loads(result.stdout)


def source_path(manifest, entry, original=False):
    item = entry["jpeg"] if original else entry
    root = Path(manifest["jpegRoot" if original else "pdfRoot"])
    path = root / item["relativePath"]
    if path.resolve(strict=True) != path or not path.is_relative_to(root):
        raise ValueError("source path moved or escapes its root")
    if fingerprint(path) != {"sha256": item["sha256"], "bytes": item["bytes"]}:
        raise ValueError("source bytes changed since the inventory")
    return path


def verify_source(manifest, entry):
    pdf = source_path(manifest, entry)
    _, raw, colour = finder(pdf)
    if raw != entry["finderTags"] or colour != entry["colour"]:
        raise ValueError("source Finder attributes changed since inventory")
    return pdf


def _open_image(path):
    try:
        with Image.open(path) as image:
            return ImageOps.exif_transpose(image).convert("RGB")
    except UnidentifiedImageError:
        if path.suffix.lower() not in {".heic", ".heif"} or sys.platform != "darwin":
            raise
        with tempfile.TemporaryDirectory(prefix="archive-heic-") as directory:
            converted = Path(directory) / "page.png"
            try:
                subprocess.run(
                    ["/usr/bin/sips", "-s", "format", "png", str(Path(path).resolve()), "--out", str(converted)],
                    check=True,
                    capture_output=True,
                    timeout=120,
                )
            except subprocess.CalledProcessError as error:
                detail = (error.stderr or error.stdout or b"").decode("utf-8", errors="replace").strip()[-200:]
                raise RuntimeError(f"sips HEIC decode failed (rc={error.returncode}): {detail}") from error
            except subprocess.TimeoutExpired as error:
                raise RuntimeError("sips HEIC decode timed out after 120s") from error
            with Image.open(converted) as image:
                return ImageOps.exif_transpose(image).convert("RGB")


def pixels(path, index, *, max_edge=None):
    if path.suffix.lower() != ".pdf":
        image = _open_image(path)
    else:
        with pymupdf.open(path) as document:
            page = document[index]
            # Use the effective resolution of the scanned images placed on the PDF page.
            dpi = max((max(info["width"] * 72 / (box[2] - box[0]),
                           info["height"] * 72 / (box[3] - box[1]))
                       for info in page.get_image_info()
                       if (box := info["bbox"])[2] > box[0] and box[3] > box[1]), default=300)
            scale = min(600, max(72, dpi)) / 72
            if max_edge:
                scale = min(scale, max_edge / max(page.rect.width, page.rect.height))
            pixmap = page.get_pixmap(matrix=pymupdf.Matrix(scale, scale), colorspace=pymupdf.csRGB)
            image = Image.frombytes("RGB", (pixmap.width, pixmap.height), pixmap.samples)
    if max_edge:
        image.thumbnail((max_edge, max_edge), Image.Resampling.LANCZOS)
    return image


def packed_bytes(path, index, clockwise):
    from io import BytesIO

    with BytesIO() as output:
        image = pixels(path, index, max_edge=PACK_EDGE)
        image.rotate(-clockwise, expand=True).save(output, format="JPEG", quality=85)
        return output.getvalue()


def classify_batch(batch, state, tool):
    from rolling import route_for

    with tempfile.TemporaryDirectory(dir=state) as directory:
        folder = Path(directory)
        scans = []
        for serial, (entry, _, index, path) in enumerate(batch):
            picture = folder / f"{serial}.jpg"
            pixels(path, index, max_edge=PACK_EDGE).save(picture, quality=85)
            scans.append(dict(image=str(picture), tags=entry["tags"]))
        calls = native(tool, state, "classify", scans)
        if len(calls) != len(scans):
            raise ValueError("incomplete classification result")
        unknown = [index for index, call in enumerate(calls) if call["kind"] == "unknown"]
        if unknown:
            # A transient Vision failure can leave a readable page without a kind.
            # A second native process gives it one fresh attempt.
            repeated = native(tool, state, "classify", [scans[index] for index in unknown])
            for index, call in zip(unknown, repeated, strict=True):
                if call["kind"] != "unknown":
                    calls[index] = call
        updates = []
        for (_, rel, index, path), call in zip(batch, calls, strict=True):
            raw = packed_bytes(path, index, call["clockwise"])
            call["sha256"] = hashlib.sha256(raw).hexdigest()
            call["route"] = route_for(call)
            updates.append((rel, index, call))
    return updates


def classify(manifest_file, state, tool, *, limit=None):
    manifest = json.loads(manifest_file.read_bytes())

    with closing(sqlite3.connect(state / "page-kinds.sqlite")) as db, db:
        db.execute("PRAGMA synchronous=FULL")
        db.execute("CREATE TABLE IF NOT EXISTS inventory (digest TEXT PRIMARY KEY)")
        db.execute("CREATE TABLE IF NOT EXISTS pages (relative TEXT, page INTEGER, call TEXT, PRIMARY KEY (relative, page))")
        digest = fingerprint(manifest_file)["sha256"]
        db.execute("INSERT INTO inventory SELECT ? WHERE NOT EXISTS (SELECT * FROM inventory)", (digest,))
        if db.execute("SELECT digest FROM inventory").fetchone()[0] != digest:
            raise ValueError("page checkpoint belongs to a different inventory")
        completed = set(db.execute("SELECT relative, page FROM pages"))
        db.commit()

        entries = manifest["entries"].copy()
        random.Random(digest).shuffle(entries)

        def missing():
            for entry in entries:
                rel = entry["relativePath"]
                indices = [index for index in range(entry["pageCount"]) if (rel, index) not in completed]
                if indices:
                    pdf = verify_source(manifest, entry)
                    path = source_path(manifest, entry, original=True) if "jpeg" in entry else pdf
                    yield from ((entry, rel, index, path) for index in indices)

        remaining = islice(missing(), limit)
        while batch := list(islice(remaining, CLASSIFY_BATCH)):
            updates = classify_batch(batch, state, tool)
            db.executemany("INSERT INTO pages VALUES (?, ?, ?)",
                           ((rel, index, json.dumps(call, sort_keys=True)) for rel, index, call in updates))
            db.commit()

    summary = page_summary(state, manifest["summary"]["pages"])
    atomic_json(state / "page-summary.json", summary)
    return summary


def recheck_unknown(manifest, state, tool, *, limit=None):
    """Retry old unknown calls before downstream work binds to their image hashes."""
    for name in ("usage.jsonl", "transcripts.jsonl", "failures.jsonl"):
        journal = state / name
        if journal.exists() and journal.stat().st_size:
            raise ValueError("classification cannot change after Colab or OCR work starts")
    entries = {entry["relativePath"]: entry for entry in manifest["entries"]}
    with closing(sqlite3.connect(state / "page-kinds.sqlite")) as db, db:
        db.execute("PRAGMA synchronous=FULL")
        if db.execute("SELECT 1 FROM sqlite_master WHERE name = 'vision_fallback'").fetchone():
            if db.execute("SELECT 1 FROM vision_fallback LIMIT 1").fetchone():
                raise ValueError("classification cannot change after local transcripts are prepared")
        db.execute("CREATE TABLE IF NOT EXISTS page_kind_rechecks "
                   "(relative TEXT, page INTEGER, previous TEXT, PRIMARY KEY (relative, page))")
        old = list(islice(db.execute(
            "SELECT relative, page, call FROM pages WHERE json_extract(call, '$.kind') = 'unknown' "
            "ORDER BY rowid"
        ), limit))
        recovered = 0
        for start in range(0, len(old), CLASSIFY_BATCH):
            saved = old[start:start + CLASSIFY_BATCH]
            scans = []
            for relative, page, _ in saved:
                entry = entries[relative]
                pdf = verify_source(manifest, entry)
                path = source_path(manifest, entry, original=True) if "jpeg" in entry else pdf
                scans.append((entry, relative, page, path))
            updates = classify_batch(scans, state, tool)
            for (relative, page, previous), (_, _, call) in zip(saved, updates, strict=True):
                if call["kind"] == "unknown":
                    continue
                db.execute("INSERT INTO page_kind_rechecks VALUES (?, ?, ?)", (relative, page, previous))
                db.execute("UPDATE pages SET call = ? WHERE relative = ? AND page = ?",
                           (json.dumps(call, sort_keys=True), relative, page))
                recovered += 1
            db.commit()
    summary = page_summary(state, manifest["summary"]["pages"])
    atomic_json(state / "page-summary.json", summary)
    return {"retried": len(old), "recovered": recovered, "classification": summary}


def page_summary(state, inventory_pages):
    with read_checkpoint(state) as db:
        kinds = dict(db.execute("SELECT json_extract(call, '$.kind'), count(*) FROM pages GROUP BY 1"))
        routes = dict(db.execute("SELECT json_extract(call, '$.route'), count(*) FROM pages GROUP BY 1"))
        turned, uncertain = db.execute(
            "SELECT sum(json_extract(call, '$.clockwise') != 0), "
            "sum(json_extract(call, '$.orientationUncertain')) FROM pages"
        ).fetchone()
    return {"classifiedPages": sum(kinds.values()), "inventoryPages": inventory_pages, "kinds": kinds,
            "routes": routes, "turned": turned or 0, "orientationUncertain": uncertain or 0}


def page_calls(state, entry):
    with read_checkpoint(state) as db:
        rows = db.execute("SELECT page, call FROM pages WHERE relative = ? ORDER BY page",
                          (entry["relativePath"],)).fetchall()
    if [index for index, _ in rows] != list(range(entry["pageCount"])):
        raise ValueError("page kind checkpoint is incomplete")
    return [json.loads(call) for _, call in rows]


def validate_checkpoint(state):
    with read_checkpoint(state) as db:
        expected = db.execute("SELECT digest FROM inventory").fetchone()
    if expected != (fingerprint(state / "corpus-manifest.json")["sha256"],):
        raise ValueError("page checkpoint belongs to a different inventory")


def checked_pack(path, index, call):
    raw = packed_bytes(path, index, call["clockwise"])
    if hashlib.sha256(raw).hexdigest() != call["sha256"]:
        raise ValueError("prepared input no longer matches the inventory image")
    return raw


def read_vision_candidates(entries, manifest, state, tool, candidates):
    with tempfile.TemporaryDirectory(dir=state) as folder:
        scans = []
        for serial, (relative, page, call) in enumerate(candidates):
            entry = entries[relative]
            pdf = verify_source(manifest, entry)
            path = source_path(manifest, entry, original=True) if "jpeg" in entry else pdf
            image = Path(folder) / f"{serial}.jpg"
            image.write_bytes(checked_pack(path, page, call))
            scans.append(dict(image=str(image), kindConfidence=call["confidence"]))
        readings = native(tool, state, "vision-fallback", scans)
    if len(readings) != len(scans) or any(
        text is not None and (not isinstance(text, str) or not text.strip()) for text in readings
    ):
        raise ValueError("invalid Apple Vision fallback assessment")
    return readings


def vision_fallback_eligibility(manifest, state, tool, *, limit):
    """Measure the approved local OCR threshold without retaining transcripts."""
    with read_checkpoint(state) as db:
        candidates = db.execute(
            "SELECT relative, page, call FROM pages WHERE json_extract(call, '$.kind') = 'typewritten' "
            "AND json_extract(call, '$.route') = 'routine' ORDER BY relative, page"
        ).fetchall()
    if not candidates:
        raise ValueError("classify typewritten pages before measuring the local fallback")
    sample = random.Random("W49 typed Vision fallback").sample(candidates, min(limit, len(candidates)))
    entries = {row["relativePath"]: row for row in manifest["entries"]}
    eligible = 0
    for start in range(0, len(sample), CLASSIFY_BATCH):
        batch = [(relative, page, json.loads(record)) for relative, page, record in sample[start:start + CLASSIFY_BATCH]]
        readings = read_vision_candidates(entries, manifest, state, tool, batch)
        eligible += sum(text is not None for text in readings)
    return {"candidatePages": len(candidates), "sampledPages": len(sample), "eligiblePages": eligible}


def vision_candidates(db):
    """A shared image can use Apple Vision only if all its occurrences are typed."""
    candidates, other_kinds = {}, set()
    for relative, page, record in db.execute("SELECT relative, page, call FROM pages ORDER BY relative, page"):
        call = json.loads(record)
        sha = call["sha256"]
        if call["kind"] != "typewritten" or call["route"] != "routine":
            other_kinds.add(sha)
            continue
        existing = candidates.get(sha)
        if existing is None or call["confidence"] < existing[2]["confidence"]:
            candidates[sha] = (relative, page, call)
    for sha in other_kinds:
        candidates.pop(sha, None)
    return candidates


def prepare_vision_fallback(manifest, state, tool, *, limit=None):
    """Checkpoint qualified reads once the page-kind inventory is complete."""
    entries = {row["relativePath"]: row for row in manifest["entries"]}
    with closing(sqlite3.connect(state / "page-kinds.sqlite")) as db, db:
        db.execute("PRAGMA synchronous=FULL")
        db.execute("CREATE TABLE IF NOT EXISTS vision_fallback (sha TEXT PRIMARY KEY, text TEXT)")
        candidates = vision_candidates(db)
        done = {sha for (sha,) in db.execute("SELECT sha FROM vision_fallback")}
        if not done.issubset(candidates):
            raise ValueError("Apple Vision checkpoint no longer matches the typed inventory")
        pending = islice((sha for sha in candidates if sha not in done), limit)
        while batch := list(islice(pending, CLASSIFY_BATCH)):
            readings = read_vision_candidates(entries, manifest, state, tool, [candidates[sha] for sha in batch])
            db.executemany("INSERT INTO vision_fallback VALUES (?, ?)", zip(batch, readings, strict=True))
            db.commit()
        checked, accepted = db.execute("SELECT count(*), count(text) FROM vision_fallback").fetchone()
    return {"candidateImages": len(candidates), "checkedImages": checked, "eligibleImages": accepted,
            "complete": checked == len(candidates)}


def load_vision_fallback(state):
    """Return verified local transcripts, remaining cloud page counts, and the plan digest."""
    with read_checkpoint(state) as db:
        if not db.execute("SELECT 1 FROM sqlite_master WHERE name = 'vision_fallback'").fetchone():
            raise ValueError("prepare the local Vision fallback before the live pilot")
        saved = dict(db.execute("SELECT sha, text FROM vision_fallback ORDER BY sha"))
        if saved.keys() != vision_candidates(db).keys():
            raise ValueError("local Vision fallback preparation is incomplete")
        readings = {}
        for sha, text in saved.items():
            if text is None:
                continue
            if not isinstance(text, str) or not text.strip():
                raise ValueError("invalid text in the local Vision checkpoint")
            readings[sha] = {"sha256": sha, "text": text, "route": "vision-fallback",
                             "model": "Apple Vision", "cluster": "Mac"}
        remaining = Counter()
        for record, in db.execute("SELECT call FROM pages"):
            call = json.loads(record)
            if call["sha256"] not in readings:
                remaining[call["route"]] += 1
    digest = hashlib.sha256(json.dumps(saved, sort_keys=True, ensure_ascii=True).encode()).hexdigest()
    return readings, dict(remaining), digest


def upload_rows(manifest, state):
    for entry in manifest["entries"]:
        pdf = verify_source(manifest, entry)
        path = source_path(manifest, entry, original=True) if "jpeg" in entry else pdf
        for index, call in enumerate(page_calls(state, entry)):
            def image(p=path, i=index, reading=call):
                return checked_pack(p, i, reading)

            yield {**call, "image": image}
