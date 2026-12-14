"""Reconstruct the frozen N35 Old Church Slavonic manuscript draw."""
import argparse
from collections import defaultdict
from pathlib import Path
import re
import subprocess
import tempfile

from PIL import Image

import common as corpus

SCAN = "https://upload.wikimedia.org/wikipedia/commons/d/d3/Codex_Suprasliensis_%28Kopitar%27s_Collection%29.pdf"
SCAN_SHA256 = "3a1804abc425fe8ff632ed8a0a57963f11bbdeeef22127384001a8d297428a42"
REFERENCE = "https://www.kielipankki.fi/download/ccmh-src/www/suprasliensis.txt"
REFERENCE_SHA256 = "845fe64f314aa172104d1f6322395369b21a8c7ab2ef91f51c88efbed3a7ef8e"
CATALOGUE = "https://www.dlib.si/details/URN:NBN:SI:DOC-2YSFUWUS"
LICENCE = ("Public-domain National and University Library of Slovenia scan via Wikimedia Commons. "
           "Corpus Cyrillo-Methodianum Helsingiense transcription, CC BY 1.0.")
CONVENTION = ("One manuscript side per image. Transcribe the main column in early Cyrillic, "
              "with editorial word spaces and original punctuation. Omit editorial hyphens, "
              "marginalia, and supralinear marks, retaining abbreviated letters unexpanded.")

# CCMH's case-sensitive grapheme inventory. Use the two-letter spellings
# before single characters, and retain the manuscript's two forms of uk.
LETTERS = dict(zip(
    "a b v g d e Z D z i I k l m n o p r s t u U f x w q c C S & $ y @ ju ja je E jE O jO X P T Y".split(),
    "а б в г д е ж ѕ ꙁ и і к л м н о п р с т оу ꙋ ф х ѡ щ ц ч ш ъ ь ꙑ ѣ ю ꙗ ѥ ѧ ѩ ѫ ѭ ѯ ѱ ѳ ѵ".split(),
    strict=True,
))
TOKEN = re.compile(r"j[uaeEO]|.")
IGNORED_MARKS = str.maketrans("", "", '*!\'^()"')
GRAPHEMES = LETTERS | {".": "·", ":": ":", ",": ",", " ": " ", "-": " "}


def unicode_body(lines):
    joined = ""
    for line in lines:
        if joined.endswith("-"):
            joined = joined[:-1] + line
        else:
            joined += " " + line
    joined = joined.removesuffix("-").translate(IGNORED_MARKS)
    joined = " ".join(joined.split())
    return " ".join("".join(GRAPHEMES[token] for token in TOKEN.findall(joined)).split()) + "\n"


def reference_pages(reference):
    rows = defaultdict(list)
    for number, body in (line.split(maxsplit=1) for line in reference.read_text(encoding="utf-8").splitlines()
                         if line.strip()):
        if number.startswith("1"):
            rows[number[1:5]].append((int(number[5:]), body))
    if len(rows) != 236:
        raise ValueError("Expected 236 manuscript sides in the Ljubljana portion")
    return rows


def selected_pages(reference, selected):
    # The transcription places folio 38 after folio 88 in reading order.
    # The PDF follows the folio labels in ascending order.
    records = sorted(reference_pages(reference).items())
    for page in selected:
        label, records_on_page = records[page - 1]
        if [number for number, _ in records_on_page] != list(range(1, len(records_on_page) + 1)):
            raise ValueError(f"Missing reference lines for leaf {page}")
        folio = f"{label[:3]}{'r' if label[-1] == '1' else 'v'}"
        yield page, folio, unicode_body([body for _, body in records_on_page])


def extract_scan(scan, page, image, pdfimages):
    with tempfile.TemporaryDirectory(dir=image.parent) as directory:
        prefix = Path(directory) / "scan"
        subprocess.run([pdfimages, "-f", str(page), "-l", str(page), "-j", str(scan), str(prefix)], check=True)
        scans = list(Path(directory).iterdir())
        if len(scans) != 1 or scans[0].suffix != ".jpg":
            raise ValueError(f"Expected one embedded JPEG scan on PDF leaf {page}")
        native_sha256 = corpus.sha256(scans[0])
        with Image.open(scans[0]) as decoded:
            decoded.convert("RGB").save(image)
            return decoded.width, decoded.height, native_sha256


def stage(scan, reference, output, selected, pdfimages):
    if corpus.sha256(scan) != SCAN_SHA256 or corpus.sha256(reference) != REFERENCE_SHA256:
        raise ValueError("Scan or reference differs from the pinned source")
    if len(selected) != 40 or selected != sorted(set(selected)) or not all(1 <= p <= 236 for p in selected):
        raise ValueError("Expected 40 distinct PDF leaves in order")
    output.mkdir(parents=True, exist_ok=True)
    rows = []
    for page, folio, reference in selected_pages(reference, selected):
        if sum(char.isalpha() for char in reference) < 600:
            raise ValueError(f"Incomplete reference on folio {folio}")
        stem = output / f"codex-suprasliensis__f{folio}"
        image, truth = stem.with_suffix(".png"), stem.with_suffix(".txt")
        width, height, native_sha256 = extract_scan(scan, page, image, pdfimages)
        truth.write_text(reference, encoding="utf-8")
        rows.append(dict(
            stratum="N35", source="codex-suprasliensis", page_id=f"f{folio}", source_page=page,
            collection="Codex Suprasliensis (Ljubljana, Cod. Kop. 2)",
            language="Old Church Slavonic", script="Cyrs", era="Late 10th–early 11th century",
            kind="Parchment manuscript",
            item_url=f"{SCAN}#page={page}", catalogue_url=CATALOGUE, image_url=SCAN,
            source_scan_sha256=SCAN_SHA256, native_image_sha256=native_sha256,
            reference_url=REFERENCE, reference_sha256=REFERENCE_SHA256,
            reference_folio=folio, licence=LICENCE, licence_permits_images=True,
            publish_image=False, convention=CONVENTION,
            contamination="Public manuscript and edition. See the N35 CHURRO-DS overlap audit.",
            image_sha256=corpus.sha256(image), truth_sha256=corpus.sha256(truth),
            truth_chars=len("".join(reference.split())), width=width, height=height,
        ))
    return rows


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--scan", type=Path, required=True)
    parser.add_argument("--reference", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--frozen", type=Path, required=True, help="Path to the frozen extension manifest.")
    parser.add_argument("--pdfimages", default="pdfimages")
    args = parser.parse_args()
    frozen = [row for row in corpus.read_jsonl(args.frozen) if row["stratum"] == "N35"]
    result = stage(args.scan, args.reference, args.output,
                   [row["source_page"] for row in frozen], args.pdfimages)
    if result != frozen:
        raise SystemExit("Reconstruction differs from the frozen N35 rows")
