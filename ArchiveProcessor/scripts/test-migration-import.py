#!/usr/bin/env python3
"""Offline command-line proof on a new synthetic source, originals and derived archive."""

import csv
import hashlib
import json
from pathlib import Path
import runpy
import shlex
import struct
import subprocess
import tempfile
import zlib


FIXTURES = runpy.run_path(str(Path(__file__).with_name("test-migration-mapping.py")))
TOOL = FIXTURES["TOOL"]
IMAGE = FIXTURES["IMAGE"]
blank_pdf = FIXTURES["blank_pdf"]


def snapshot(root):
    def attributes(path):
        names = subprocess.check_output(["xattr", path], text=True).splitlines()
        return {name: subprocess.check_output(["xattr", "-px", name, path]) for name in names}

    return {
        path.relative_to(root).as_posix(): (path.read_bytes(), attributes(path))
        for path in root.rglob("*") if path.is_file()
    }


def run(state, command, *args, error=None):
    result = subprocess.run([TOOL, command, state, *args], capture_output=True, text=True, timeout=90)
    if error is None:
        assert result.returncode == 0, (command, result.stdout, result.stderr)
    else:
        assert result.returncode != 0 and error in result.stderr, (command, result.stdout, result.stderr)
    return result.stdout


def review(state, source, mapping, originals=None, skip=()):
    run(state, "inventory", source, *([originals] if originals else []))
    spec = state / "test-mapping.json"
    spec.write_text(json.dumps(mapping))
    run(state, "dry-run", spec)
    approve(state, skip)


def approve(state, skip=(), notes=None):
    manifest = (state / "migration-manifest.json").read_bytes()
    approved = {}
    review_notes = {}
    for entry in json.loads(manifest)["entries"]:
        if entry["sourceKey"] in skip:
            approved[entry["id"]] = "skip"
        elif not any(issue["blocking"] for issue in entry["issues"]):
            approved[entry["id"]] = "accept"
        if notes and entry["sourceKey"] in notes:
            review_notes[entry["id"]] = notes[entry["sourceKey"]]
    answers = state / "test-answers.json"
    answers.write_text(json.dumps({
        "schemaVersion": 1, "manifestSHA256": hashlib.sha256(manifest).hexdigest(),
        "decisions": approved, "_notes": review_notes,
    }))
    run(state, "decide", "--answers", answers)
    return answers


def zotero_export(scratch):
    state, source, output = (scratch / name for name in ("state", "source", "derived"))
    attachment = "storage/A1/Meeting minutes.pdf"
    duplicate = "storage/B2/Unclear minutes.pdf"
    for relative in (attachment, duplicate):
        path = source / relative
        path.parent.mkdir(parents=True)
        path.write_bytes(blank_pdf())
    state.mkdir(mode=0o700)
    title = 'Council minutes, "April"'
    with (source / "zotero.csv").open("w", encoding="utf-8-sig", newline="") as stream:
        writer = csv.writer(stream)
        writer.writerow(["Key", "Title", "Date", "File Attachments", "path", "title", "date"])
        for key, caption, date, path in (
            ("A1", title, "1964-04", attachment),
            ("B2", "Duplicate row one", "1964", duplicate),
            ("C3", "Duplicate row two", "1965", duplicate),
        ):
            writer.writerow([key, caption, date, "/synthetic/Zotero/" + path, path, caption, date])
    before = snapshot(source)
    run(state, "inventory", source)
    run(state, "propose-mapping", "--offline-template")
    starter = state / "migration-starter.json"
    mapping = json.loads(starter.read_bytes())
    # Duplicate rows prevent automatic suggestion. Supply the join and rules after inspecting inventory.
    assert not mapping["pairing"]["sidecarJoins"]
    mapping["sourceProfile"]["sidecars"] = [{"id": "zotero", "format": "csv", "path": "zotero.csv"}]
    mapping["pairing"]["sidecarJoins"] = [{"sidecar": "zotero", "column": "path", "matchBy": "path"}]
    mapping["fieldRules"] = [
        {"id": "zotero-title", "from": "sidecar:zotero.Title", "to": "title"},
        {"id": "zotero-date", "from": "sidecar:zotero.Date", "to": "documentDate", "parser": "iso-or-decade"},
    ]
    starter.write_text(json.dumps(mapping))
    run(state, "dry-run", starter)
    manifest = state / "migration-manifest.json"
    dry_run = manifest.read_bytes()
    entries = {entry["sourceKey"]: entry for entry in json.loads(dry_run)["entries"]}
    assert entries[attachment]["documentFields"]["title"]["value"] == title
    assert not entries[duplicate]["documentFields"]
    assert "join-ambiguous" in {issue["code"] for issue in entries[duplicate]["issues"]}
    run(state, "review")
    sheet = (state / "review-sheet.html").read_text()
    assert hashlib.sha256(dry_run).hexdigest() in sheet and "join-ambiguous" in sheet
    assert "File Attachments" in sheet and "Download decisions" in sheet
    note = "Two rows name this attachment. Omit it from this migration."
    answers = approve(state, skip=(duplicate,), notes={duplicate: note})
    assert note in manifest.read_text()
    run(state, "decide", "--answers", answers, error="different review sheet")
    run(state, "import", output)
    run(state, "verify", output)
    run(state, "containers", output)
    record = json.loads(Path(str(output / attachment) + ".archivesuite.json").read_bytes())
    fields = record["documents"][0]["fields"]
    assert fields["title"]["value"] == title and fields["title"]["origin"] == "imported"
    assert fields["title"]["evidence"][0]["quote"] == title
    assert fields["documentDate"]["value"]["date"] == "1964-04"
    assert not (output / duplicate).exists()
    assert snapshot(source) == before


def tropy_export(scratch):
    state, source, output = (scratch / name for name in ("state", "source", "derived"))
    group = source / "City archives" / "Album 27"
    group.mkdir(parents=True)
    state.mkdir(mode=0o700)
    photo = png(3, b"\x30\x60\x90")
    (group / "page1.png").write_bytes(photo)
    title = "Market square & depot"
    export = source / "tropy.jsonld"
    export.write_text(json.dumps({
        "@context": {"dc": "http://purl.org/dc/terms/"},
        "@graph": [{
            "@id": "urn:synthetic:item:27", "path": "City archives/Album 27", "title": title,
            "photo": [{"path": "/synthetic/photos/page1.png"}],
        }],
    }))
    before = snapshot(source)
    run(state, "inventory", source)
    run(state, "propose-mapping", "--offline-template", "--image-mode", "wrap-image-pdf")
    starter = state / "migration-starter.json"
    mapping = json.loads(starter.read_bytes())
    # The inventory profiles file paths. The hand-reviewed join is against an image group's folder path.
    mapping["sourceProfile"]["sidecars"] = [{"id": "tropy", "format": "jsonld", "path": export.name}]
    mapping["pairing"]["sidecarJoins"] = [{"sidecar": "tropy", "column": "path", "matchBy": "path"}]
    mapping["fieldRules"] = [{"id": "tropy-title", "from": "sidecar:tropy.title", "to": "title"}]
    starter.write_text(json.dumps(mapping))
    run(state, "dry-run", starter)
    manifest = json.loads((state / "migration-manifest.json").read_bytes())
    entry, = manifest["entries"]
    assert entry["documentFields"]["title"]["value"] == title
    assert "photo" in manifest["unusedColumns"][export.name]
    sheet = (state / "review-sheet.html").read_text()
    assert "Market square &amp; depot" in sheet and "Turn preview" in sheet
    approve(state)
    run(state, "import", output)
    run(state, "verify", output)
    run(state, "containers", output)
    filed_group = output / "City archives"
    record = json.loads((filed_group / "Album 27.pdf.archivesuite.json").read_bytes())
    assert record["ocrPending"] and record["documents"][0]["fields"]["title"]["value"] == title
    assert next((filed_group / "Preservation").rglob("source-1.png")).read_bytes() == photo
    assert snapshot(source) == before


def pdf_import(scratch):
    state, source, originals, output = (scratch / name for name in ("state", "source", "originals", "derived"))
    for folder in (state, source, originals):
        folder.mkdir(mode=0o700)
    scan = source / "Scan.pdf"
    scan.write_bytes(blank_pdf())
    nested = source / "County Records" / "Box 6"
    nested.mkdir(parents=True)
    (nested / "A_Mapped.pdf").write_bytes(blank_pdf())
    (nested / "loose-scan.png").write_bytes(IMAGE)
    (source / "B_Plain.pdf").write_bytes(blank_pdf())
    (source / "Leave out.pdf").write_bytes(blank_pdf())
    subprocess.run(["xattr", "-w", "com.example.fixture", "before", scan], check=True)
    (originals / "Scan.png").write_bytes(IMAGE)
    (source / "records.csv").write_text("filename,title,date\nScan.pdf,A / title,1964-03-02\n")
    mapping = {
        "schemaVersion": 1,
        "sourceProfile": {"roots": ["primary", "originals"], "sidecars": [
            {"id": "table", "format": "csv", "path": "records.csv"},
        ]},
        "pairing": {
            "sidecarJoins": [{"sidecar": "table", "column": "filename", "matchBy": "filename"}],
            "originals": [{"tier": "mirrored", "originalsRoot": "originals"}],
        },
        "fieldRules": [
            {"id": "title", "from": "sidecar:table.title", "to": "title"},
            {"id": "date", "from": "sidecar:table.date", "to": "documentDate", "parser": "iso-or-decade"},
        ],
        "containers": {"folderRules": [
            {"id": "repository-from-path", "depth": 1, "field": "repository"},
            {"id": "box-from-path", "depth": 2, "field": "container"},
        ]},
        "folderLayout": {"mode": "template", "template": "{name}"},
    }
    review(state, source, mapping, originals, skip=("Leave out.pdf",))
    before = snapshot(source), snapshot(originals)

    run(state, "containers", output, error="Run import")
    assert not output.exists()
    subprocess.run(["xattr", "-w", "com.example.fixture", "edited", scan], check=True)
    run(state, "import", output, error="changed")
    assert not output.exists()
    subprocess.run(["xattr", "-w", "com.example.fixture", "before", scan], check=True)
    occupied = scratch / "occupied"
    occupied.mkdir()
    (occupied / "marker").write_bytes(b"owner file")
    unchanged = snapshot(occupied)
    run(state, "import", occupied, error="new or empty")
    assert snapshot(occupied) == unchanged

    run(state, "import", output)
    frozen = snapshot(output)
    assert (output / "Scan.pdf").read_bytes() != scan.read_bytes()
    companion = output / "Scan.pdf.archivesuite.json"
    record = json.loads(companion.read_bytes())
    title = record["documents"][0]["fields"]["title"]
    assert title["value"] == "A / title" and title["origin"] == "imported"
    assert title["evidence"][0]["quote"] == "A / title" and title["evidence"][0]["ruleID"] == "title"
    assert title["evidence"][0]["specSHA256"] == hashlib.sha256((state / "migration-spec.json").read_bytes()).hexdigest()
    preserved = next((output / "Preservation").rglob("source-1.png"))
    assert preserved.read_bytes() == IMAGE

    # Restore the exact on-disk shape after the PDF publish and before the companion publish.
    receipts = output.glob(".archivesuite-pair-*.receipt")
    receipt = next(path for path in receipts if b'"pdfRelativePath":"Scan.pdf"' in path.read_bytes())
    companion.rename(receipt.with_suffix(".json.pending"))
    receipt.rename(receipt.with_suffix(".journal"))
    run(state, "import", output)
    run(state, "verify", output)
    assert snapshot(output) == frozen
    assert (snapshot(source), snapshot(originals)) == before
    assert not (output / "Leave out.pdf").exists()
    run(state, "dry-run", state / "test-mapping.json", error="Filing has begun")

    container = output / ".archivesuite" / "containers.json"
    container.parent.mkdir()
    container.write_text("preexisting")
    run(state, "containers", output, error="Container records differ")
    assert container.read_text() == "preexisting"
    assert not (state / "migration-receipt.md").exists()
    container.unlink()

    # An interrupted containers run is recorded before its first write, so verify checks what it left.
    container.parent.chmod(0o500)
    run(state, "containers", output, error="")
    container.parent.chmod(0o700)
    assert not container.exists() and not (state / "migration-receipt.md").exists()
    run(state, "verify", output, error="Container records differ")

    run(state, "containers", output)
    field_runs = json.loads(container.read_bytes())["runs"]
    assert [row["start"] for row in field_runs] == ["A_Mapped.pdf", "A_Mapped.pdf", "B_Plain.pdf"]
    assert field_runs[0]["fields"]["repository"]["value"] == "County Records"
    assert field_runs[1]["fields"]["container"]["value"] == "Box 6"
    assert not field_runs[2].get("fields")
    receipt = (state / "migration-receipt.md").read_text()
    assert "3 catalogue PDF pairs" in receipt and "1 container files" in receipt
    assert "Leave out.pdf · skip" in receipt and "repository-from-path" in receipt
    assert "1 image folders beside PDFs not imported (1 images)" in receipt and "images-beside-pdfs" in receipt
    original_container = container.read_bytes()
    run(state, "containers", output)
    assert container.read_bytes() == original_container
    run(state, "verify", output)
    container.write_text("modified")
    run(state, "verify", output, error="Container records differ")
    assert "Verification failed" in (state / "verify-report.md").read_text()
    container.write_bytes(original_container)
    preserved.write_bytes(b"modified")
    run(state, "verify", output, error="preservation")


def png(width, colour):
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))

    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, 2, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress((b"\x00" + colour * width) * 2)) + chunk(b"IEND", b""))


def sideways_tiff():
    # A 5 × 2 grayscale TIFF whose orientation explicitly turns it 90 degrees clockwise.
    tags = [(256, 4, 5), (257, 4, 2), (258, 3, 8), (259, 3, 1), (262, 3, 1),
            (273, 4, 8 + 2 + 12 * 10 + 4), (274, 3, 6), (277, 3, 1), (278, 4, 2), (279, 4, 10)]
    return (b"II" + struct.pack("<HIH", 42, 8, len(tags))
            + b"".join(struct.pack("<HHII", tag, kind, 1, value) for tag, kind, value in tags)
            + struct.pack("<I", 0) + bytes(range(30, 130, 10)))


def images_import(scratch, mode):
    state, source, output = (scratch / name for name in ("state", "source", "historian's derived archive"))
    album = source / "Album"
    album.mkdir(parents=True)
    state.mkdir(mode=0o700)
    first, second = png(3, b"\x30\x60\x90"), sideways_tiff()
    (album / "page10.tif").write_bytes(second)
    (album / "page2.png").write_bytes(first)
    (source / "photo register.tsv").write_text("Album ID\tCaption\nAlbum\tCounty photo register\n")
    mapping = {
        "schemaVersion": 1,
        "sourceProfile": {"roots": ["primary"], "sidecars": [
            {"id": "register", "format": "tsv", "path": "photo register.tsv"},
        ]},
        "pairing": {
            "sidecarJoins": [{"sidecar": "register", "column": "Album ID", "matchBy": "filename"}],
            "imageGrouping": {"mode": "folder-as-document", "sortBy": "natural-filename", "importMode": mode},
        },
        "fieldRules": [{"id": "register-title", "from": "sidecar:register.Caption", "to": "title"}],
    }
    review(state, source, mapping)
    before = snapshot(source)
    handoff = run(state, "import", output)
    derived = snapshot(output)

    if mode == "wrap-image-pdf":
        pdf = output / "Album.pdf"
        assert subprocess.check_output(["qpdf", "--show-npages", pdf]).strip() == b"2"
        graph = json.loads(subprocess.check_output(["qpdf", "--json", "--json-key=pages", "--json-key=qpdf", pdf]))
        boxes = [graph["qpdf"][1]["obj:" + page["object"]]["value"]["/MediaBox"] for page in graph["pages"]]
        assert boxes == [[0, 0, 3, 2], [0, 0, 2, 5]]
        record = json.loads((output / "Album.pdf.archivesuite.json").read_bytes())
        assert record["ocrPending"] and [page["role"] for page in record["pages"]] == ["image", "image"]
        assert record["documents"][0]["fields"]["title"]["value"] == "County photo register"
        folder = (output / "Preservation").joinpath(record["documents"][0]["id"].lower(), record["fileID"].lower())
        assert (folder / "source-1.png").read_bytes() == first
        assert (folder / "source-2.tiff").read_bytes() == second
    else:
        group = output / ".archivesuite" / "processor-intake" / "Album"
        reveal, = (line for line in handoff.splitlines() if line.startswith("  open -R "))
        assert shlex.split(reveal) == ["open", "-R", str(group.resolve())]
        metadata = json.loads((group / "migration-intake.json").read_bytes())
        assert [page["sourcePath"] for page in metadata["pages"]] == ["Album/page2.png", "Album/page10.tif"]
        title = metadata["documentFields"]["title"]
        assert title["value"] == "County photo register" and title["rule"] == "register-title"
        assert (group / "000001.png").read_bytes() == first
        assert (group / "000002.tiff").read_bytes() == second
        assert not list(output.rglob("*.pdf"))
        # Recreate the ready-to-publish staging directory left by an interruption.
        group.rename(group.with_name(".migration-intake-" + metadata["entryID"]))

    run(state, "import", output)
    run(state, "verify", output)
    run(state, "containers", output)
    assert snapshot(output) == derived
    assert snapshot(source) == before
    if mode == "stage-for-processor":
        (group / "000002.tiff").write_bytes(first)
        run(state, "verify", output, error="intake image differs")


if __name__ == "__main__":
    for example in (zotero_export, tropy_export, pdf_import):
        with tempfile.TemporaryDirectory(prefix="migration-import-proof-") as folder:
            example(Path(folder))
    for mode in ("wrap-image-pdf", "stage-for-processor"):
        with tempfile.TemporaryDirectory(prefix="migration-image-proof-") as folder:
            images_import(Path(folder), mode)
    print("Zotero-style CSV, Tropy-style JSON-LD, and photo-register TSV passed offline migration.")
    print("Review decisions, PDF filing, both image routes, recovery, containers and receipt passed.")
