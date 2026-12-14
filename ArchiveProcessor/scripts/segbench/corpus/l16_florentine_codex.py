"""Freeze both sides of twenty folios from Book XII of the Florentine Codex."""
import argparse
from pathlib import Path
import re
import shutil
import subprocess
from tempfile import TemporaryDirectory

from PIL import Image

import common as corpus

SOURCE = "loc-florentine-codex-book12"
CATALOGUE = "https://www.loc.gov/item/2021667857/"
PDF = "https://tile.loc.gov/storage-services/service/gdc/gdcwdl/wd/l_/10/62/3/wdl_10623/wdl_10623.pdf"
DEPOSIT = "https://doi.org/10.5281/zenodo.7213020"
REFERENCE = "https://zenodo.org/records/7213020/files/Book%2012%20-%20The%20Conquest%20of%20Mexico.txt"
PDF_SHA256 = "38752082155b1c9a382c09aeca529295079cd527267be3dd8a78b59d4693522e"
REFERENCE_SHA256 = "160286278179d70f9956c9e41f07457dd7f21d32f24ff9c803f6428f7a7d2678"

# First verso line (zero-based, including paragraph breaks) in each folio's deposit text.
# Checked against the manuscript and the Getty folio-specific edition.
VERSO_START = {
    2: 29, 6: 32, 10: 31, 15: 32, 19: 30, 24: 31, 28: 30, 32: 29, 37: 31, 41: 29,
    46: 29, 50: 27, 55: 27, 59: 27, 63: 27, 68: 28, 72: 27, 77: 27, 81: 27, 86: 24,
}
LICENCE = (
    "1577 manuscript in the public domain. Library of Congress reports no known restrictions "
    "on the World Digital Library scan. Transcription edited by Valery A. Berthoud F., CC BY 4.0."
)
CONVENTION = (
    "Full folio-side scan, with the handwritten Nahuatl column scored. Preserve original spelling "
    "and deposit spacing. Omit Spanish, running titles, folio labels and modern editorial callouts."
)


def stage(pdf, transcript, output):
    if corpus.sha256(pdf) != PDF_SHA256 or corpus.sha256(transcript) != REFERENCE_SHA256:
        raise ValueError("The Book XII scan or transcription differs from the pinned source.")
    sections = re.split(r"(?m)^ *fo\. *(\d+) *$", transcript.read_text(encoding="utf-8"))[1:]
    folios = {int(number): body.strip().splitlines() for number, body in zip(sections[::2], sections[1::2])}
    if set(folios) != set(range(1, 88)):
        raise ValueError("Expected eighty-seven numbered folios in the deposited transcription.")
    output.mkdir(parents=True, exist_ok=True)
    rows = []
    with TemporaryDirectory(prefix="florentine-", dir=output.parent) as scratch:
        prefix = Path(scratch) / "scan"
        subprocess.run(["pdfimages", "-j", str(pdf), str(prefix)], check=True)
        scans = sorted(Path(scratch).glob("scan-*.jpg"))
        if len(scans) != 177:
            raise ValueError("Expected one original JPEG per PDF page.")
        for folio, start in VERSO_START.items():
            lines = folios[folio]
            for offset, (side, side_lines) in enumerate(zip("rv", (lines[:start], lines[start:]))):
                page = 2 * folio + 3 + offset
                page_id = f"f{folio:03d}{side}"
                stem = output / f"{SOURCE}__{page_id}"
                image = stem.with_suffix(".jpg")
                truth = stem.with_suffix(".txt")
                reference = re.sub(r"\(\d+\)", "", "\n".join(line.rstrip() for line in side_lines)).strip() + "\n"
                truth_chars = len("".join(reference.split()))
                if truth_chars < 350:
                    raise ValueError(f"Incomplete reference for {page_id}")
                shutil.copyfile(scans[page - 1], image)
                truth.write_text(reference, encoding="utf-8")
                with Image.open(image) as decoded:
                    width, height = decoded.size
                    decoded.load()
                rows.append(dict(
                    stratum="L16", source=SOURCE, page_id=page_id, collection="Florentine Codex, Book XII",
                    language="Classical Nahuatl", script="Latn", era="1577", kind="Handwritten illustrated codex",
                    item_url=CATALOGUE, image_url=f"{PDF}#page={page}", reference_url=REFERENCE, deposit=DEPOSIT,
                    licence=LICENCE, licence_permits_images=True, publish_image=False, convention=CONVENTION,
                    contamination="Public manuscript facsimile and edition. See the separate CHURRO-DS audit.",
                    image_sha256=corpus.sha256(image), truth_sha256=corpus.sha256(truth),
                    truth_chars=truth_chars, width=width, height=height,
                ))
    return rows


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--pdf", type=Path, required=True)
    parser.add_argument("--transcript", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--manifest", type=Path, required=True)
    args = parser.parse_args()
    corpus.write_jsonl(args.manifest, stage(args.pdf, args.transcript, args.output))
