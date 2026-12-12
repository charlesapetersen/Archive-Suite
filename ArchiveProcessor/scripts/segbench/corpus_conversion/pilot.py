"""Synthetic end-to-end scratch pilot using offline Apple Vision and the native Suite writers."""

import argparse
import json
import os
from pathlib import Path
import subprocess
import tempfile

from PIL import Image, ImageDraw, ImageFont
import pymupdf

from assemble import assemble
from convert import DEFAULT_TOOL
from inventory import FINDER_TAGS, atomic_json, finder, fingerprint, inventory, private_destination
from pages import classify, native, upload_rows
from rolling import LocalTransport, run_pages

FONT = Path("/System/Library/Fonts/Supplemental/Courier New.ttf")
FIXTURES = (
    ("01.pdf", ["Unread", "P10", "Policy", "1968"], 1, "NORTH RIVER RESEARCH OFFICE"),
    ("02.pdf", ["Unread", "P10", "1968", "Checked Date"], 1, "ARCHIVE READING ROOM"),
    ("03.pdf", ["Unread", "P10", "1969"], 1, "FIELD REPORT NUMBER THREE"),
    ("04.pdf", ["Unread", "P10"], 2, "MULTIPAGE COLLECTION NOTES"),
    ("05.pdf", ["Box"], 1, "RECORDS OF THE NORTH RIVER OFFICE"),
    ("06.pdf", ["Folder"], 1, "MEETING MINUTES AND REPORTS"),
    ("07.pdf", ["Unread"], 1, "EXCLUDED UNREAD ONLY"),
    ("08.pdf", ["P10"], 1, "EXCLUDED QUALITY ONLY"),
)
DECOY = "LEGACY TEXT MUST NEVER BE COPIED"


def fixtures(source, originals, state):
    for root in (source, originals):
        (root / "Collection").mkdir(parents=True)
    font = ImageFont.truetype(FONT, 34)
    for index, (name, tags, count, heading) in enumerate(FIXTURES):
        path = source / "Collection" / name
        with pymupdf.open() as document:
            for page_index in range(count):
                image = Image.new("RGB", (1200, 1500), "white")
                drawing = ImageDraw.Draw(image)
                for line, text in enumerate((
                    heading, f"ARCHIVAL SAMPLE {index + 1} PAGE {page_index + 1}",
                    "March 14, 1968", "The committee met on Thursday morning.",
                    "The catalog contains letters and minutes.", "The records will stay in their original order.",
                )):
                    drawing.text((90, 150 + 90 * line), text, fill="black", font=font)
                jpeg = state / "scratch-image.jpg"
                image.save(jpeg, quality=96)
                if index == 0:
                    (originals / "Collection" / (path.stem + ".jpg")).write_bytes(jpeg.read_bytes())
                page = document.new_page(width=576, height=720)
                page.insert_image(page.rect, filename=str(jpeg))
                page.insert_text((90, 90), DECOY, fontname="helv", render_mode=3)
            document.save(path)
        import plistlib
        subprocess.run(["xattr", "-wx", FINDER_TAGS.decode(),
                        plistlib.dumps(tags, fmt=plistlib.FMT_BINARY).hex(), str(path)], check=True)


def run(parent, tool, *, parallel=False):
    parent = private_destination(parent)
    if not parent.is_relative_to(Path("/private/tmp")):
        raise ValueError("synthetic pilot requires a Mac temporary directory")
    parent.mkdir(mode=0o700, parents=False)
    source, originals, state, output = [parent / name for name in ("source", "originals", "state", "derived")]
    state.mkdir(mode=0o700)
    fixtures(source, originals, state)
    originals_snapshot = {p: (fingerprint(p), finder(p)) for base in (source, originals) for p in base.rglob("*")
                          if p.is_file()}
    manifest = inventory(source, originals)
    assert manifest["summary"]["totalPDFs"] == 6 and manifest["summary"]["pages"] == 7
    manifest_file = state / "corpus-manifest.json"
    atomic_json(manifest_file, manifest)
    kinds = classify(manifest_file, state, tool)
    assert kinds["classifiedPages"] == 7

    def read(sha, image, route):
        with tempfile.TemporaryDirectory(dir=state) as folder:
            jpeg = Path(folder) / (sha + ".jpg")
            jpeg.write_bytes(image)
            return native(tool, state, "read", str(jpeg))

    rows = list(upload_rows(manifest, state))
    transport = LocalTransport(read, "Apple Vision")
    assert len(run_pages(rows[:2], state, transport, max_pages=2)) == 2
    transcripts = run_pages(rows, state, transport, max_pages=2)
    assert len(transcripts) == 7 and all(DECOY not in record["text"] for record in transcripts.values())

    def already_read(*_args):
        raise AssertionError("resume repeated a completed OCR reading")

    assert run_pages(rows, state, LocalTransport(already_read, "Apple Vision")) == transcripts
    metadata = {}
    for entry in manifest["entries"]:
        rel = entry["relativePath"]
        record = {"documentDate": {"date": "1968-03-14", "uncertain": False, "quote": "March 14, 1968"},
                  "subjects": ["model invention"]}
        if entry["itemType"] in {"box", "folder"}:
            record["containerLabel"] = {"text": "Archive specimen"}
        metadata[rel] = {"fields": record, "route": "scratch verified fixture"}
    first = assemble(manifest, state, output, tool, transcripts, metadata, scratch=True, limit=2, parallel=parallel)
    assert first == {"filed": 2, "verified": 2, "total": 6}
    assert not (state / "test-corpus-baseline.json").exists()
    resumed = assemble(manifest, state, output, tool, transcripts, metadata, scratch=True, parallel=parallel)
    assert resumed == {"filed": 4, "verified": 6, "total": 6}
    baseline = json.loads((state / "test-corpus-baseline.json").read_bytes())
    assert [row["relativePath"] for row in baseline["items"]] == [row["relativePath"] for row in manifest["entries"]]
    assert {row["rootGUID"] for row in baseline["items"]} == {baseline["rootGUID"]}
    completed = {p: fingerprint(p) for p in output.rglob("*") if p.is_file()}
    assert assemble(manifest, state, output, tool, transcripts, metadata, scratch=True)["filed"] == 0
    assert all(fingerprint(p) == saved for p, saved in completed.items())
    assert all((fingerprint(p), finder(p)) == saved for p, saved in originals_snapshot.items())
    containers = output / "Collection/.archivesuite/containers.json"
    assert len(json.loads(containers.read_bytes())["runs"]) == 2
    for i, expected in enumerate(("1968-03-14", "1968", "1969", "1968-03-14"), 1):
        pair = output / "Collection" / f"{i:02}.pdf.archivesuite.json"
        fields = json.loads(pair.read_bytes())["documents"][0]["fields"]
        assert fields["documentDate"]["value"]["date"] == expected
        assert fields.get("subjects", {}).get("value", []) == (["Policy"] if i == 1 else [])
    glyphless = 0
    for path in (output / "Collection").glob("*.pdf"):
        with pymupdf.open(path) as doc:
            assert doc.page_count == (4 if path.name == "04.pdf" else 2)
            for index in range(0, doc.page_count, 2):
                assert "March 14, 1968" in doc[index + 1].get_text()
                if any("ArchiveOCR" in str(font) for font in doc[index].get_fonts()):
                    assert b" 3 Tr " in doc[index].read_contents() and b" Tz " in doc[index].read_contents()
                    assert "March 14, 1968" in doc[index].get_text()
                    glyphless += 1
    assert glyphless > 0, "no qualifying image page received the shipped glyphless font"
    summary = {"sourcePDFsVerified": len(FIXTURES), "originalJPEGsVerified": 1, "cataloguePairs": 6,
               "sourcePages": 7, "pdfa2b": 6, "physicalPages": 14, "glyphlessImagePages": glyphless,
               "containers": 2, "sourcePreservation": True, "resumeAndIdempotency": True,
               "colabCU": 0, "paidAPIUSD": 0}
    atomic_json(state / "pilot-summary.json", summary)
    return summary


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("scratch", type=Path)
    cli.add_argument("--tool", type=Path, default=DEFAULT_TOOL)
    cli.add_argument("--parallel-assembly", action="store_true")
    args = cli.parse_args()
    os.umask(0o077)
    print(json.dumps(run(args.scratch, args.tool, parallel=args.parallel_assembly), sort_keys=True))
