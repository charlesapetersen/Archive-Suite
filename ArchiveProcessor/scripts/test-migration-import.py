#!/usr/bin/env python3
"""Offline command-line proof on a new synthetic source, originals and derived archive."""

import hashlib
import json
from pathlib import Path
import runpy
import subprocess
import tempfile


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


def review(state, source, mapping, originals=None):
    run(state, "inventory", source, *([originals] if originals else []))
    spec = state / "test-mapping.json"
    spec.write_text(json.dumps(mapping))
    run(state, "dry-run", spec)
    manifest = state / "migration-manifest.json"
    approved = {entry["id"]: "accept" for entry in json.loads(manifest.read_bytes())["entries"]
                if not any(issue["blocking"] for issue in entry["issues"])}
    answers = state / "test-answers.json"
    answers.write_text(json.dumps({
        "schemaVersion": 1, "manifestSHA256": hashlib.sha256(manifest.read_bytes()).hexdigest(),
        "decisions": approved, "_notes": {},
    }))
    run(state, "decide", "--answers", answers)


def pdf_import(scratch):
    state, source, originals, output = (scratch / name for name in ("state", "source", "originals", "derived"))
    for folder in (state, source, originals):
        folder.mkdir(mode=0o700)
    scan = source / "Scan.pdf"
    scan.write_bytes(blank_pdf())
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
    }
    review(state, source, mapping, originals)
    before = snapshot(source), snapshot(originals)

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
    receipt = next(output.glob(".archivesuite-pair-*.receipt"))
    companion.rename(receipt.with_suffix(".json.pending"))
    receipt.rename(receipt.with_suffix(".journal"))
    run(state, "import", output)
    run(state, "verify", output)
    assert snapshot(output) == frozen
    assert (snapshot(source), snapshot(originals)) == before
    preserved.write_bytes(b"modified")
    run(state, "verify", output, error="preservation")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="migration-import-proof-") as folder:
        pdf_import(Path(folder))
    print("Offline migration PDF filing and verification passed.")
