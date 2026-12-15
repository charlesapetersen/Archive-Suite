"""Reconstruct the N10 Nastaliq replacement from pinned DUTI scan–reference pairs."""
from argparse import ArgumentParser
from concurrent.futures import ThreadPoolExecutor
from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path
import subprocess
import unicodedata
from urllib.parse import quote

from PIL import Image

import gt_integrity as gt

REVISION = "20446f29e9b0ac0bff98e00a6e5a121391cc2038"
PROJECT = "clekics/diachronic-urdu-corpus"
RAW = f"https://raw.githubusercontent.com/{PROJECT}/{REVISION}"
SOURCE = "duti-urdu-print"
COUNT = 40

# Where DUTI omits a title page, identify the imprint by its pinned book number and topic.
BOOKS = {
    106: (7, "Magistrates' powers and criminal-court procedure", "Legal manual", [9, 10, 40, 58]),
    116: (7, "Police and prison regulations", "Legal manual", [20, 21, 25, 26, 321]),
    120: (7, "Field survey and revenue records", "Land-survey instructions", [8, 14, 15, 16]),
    165: (9, "Funun, Hyderabad agricultural journal", "Agricultural periodical",
          [5, 6, 34, 35, 81, 82, 156, 157]),
    173: (9, "Tārīkh-i Lāhaur, Kanhaiya Lal", "Local history", [13, 14, 15, 156, 157, 158, 313]),
    175: (9, "Fann-i zirāʿat kī pahlī kitāb, J. B. Fuller", "Farming manual",
          [4, 5, 6, 39, 40, 41, 57, 58, 59, 73, 74, 75]),
}
LOCATIONS = {165: ("Hyderabad, Deccan", "India"), 173: ("Lahore", "Pakistan")}
CONVENTION = (
    "Full scan. Score the main text, in-body headings and transcribed form headings in reading order. "
    "Omit running heads, folios and marginal notes. Preserve the DUTI transcription's historical spelling."
)


def get_asset(path, cache):
    local = cache / Path(path).name
    if not local.exists():
        raw = subprocess.check_output(
            ["curl", "-fsSL", "--retry", "2", "--max-time", "60", f"{RAW}/{quote(path)}"]
        )
        local.write_bytes(raw)
    return local.read_bytes()


def prepare_pair(book, page, cache, output, pins):
    decade, title, kind, _ = BOOKS[book]
    name = f"B{book}_{page}"
    image_path = f"dataset/images/Decade {decade}/{name}.jpg"
    reference_path = f"dataset/text/Decade {decade}/{name}.txt"
    raw_image = get_asset(image_path, cache)
    raw_reference = get_asset(reference_path, cache)
    approved = pins[(book, page)]
    if (sha256(raw_reference).hexdigest() != approved["source_reference_sha256"]
            or sha256(raw_image).hexdigest() != approved["image_sha256"]):
        raise ValueError(f"Unverified DUTI pair for {name}")
    body = " ".join(unicodedata.normalize("NFC", raw_reference.decode("utf-8-sig")).split())
    if len(body) < 500:
        raise ValueError(f"Unexpectedly short reference for {name}")
    with Image.open(BytesIO(raw_image)) as scan:
        width, height = scan.size
        if scan.format != "JPEG" or not 0 < width < height:
            raise ValueError(f"Expected a portrait JPEG for {name}")
        scan.verify()
    page_id = f"duti-b{book}-p{page:03d}"
    stem = output / f"{SOURCE}__{page_id}"
    truth = (body + "\n").encode("utf-8")
    stem.with_suffix(".jpg").write_bytes(raw_image)
    stem.with_suffix(".txt").write_bytes(truth)
    decade_start = 1790 + 10 * decade
    row = dict(
        stratum="N10", source=SOURCE, page_id=page_id, language="Urdu", script="Aran",
        era=f"{decade_start}–{decade_start + 9}", kind=kind, collection=f"{title} (DUTI B{book})",
        source_book=f"B{book}", source_page=page, source_revision=REVISION,
        item_url=f"https://github.com/{PROJECT}/blob/{REVISION}/{quote(image_path)}",
        image_url=f"{RAW}/{quote(image_path)}", reference_url=f"{RAW}/{quote(reference_path)}",
        source_reference_sha256=sha256(raw_reference).hexdigest(),
        licence="DUTI release CC BY-NC-SA 4.0. Credit Shams et al. and the Center for Language Engineering.",
        convention=CONVENTION,
        contamination="Public DUTI scan and manually typed text. See the N10 replacement audit.",
        publish_image=False, width=width, height=height,
        image_sha256=sha256(raw_image).hexdigest(), truth_sha256=sha256(truth).hexdigest(),
        truth_chars=len(body),
    )
    if book in LOCATIONS:
        row["publication_city"], row["publication_country"] = LOCATIONS[book]
    return row


def freeze(stage, expected):
    gt.verify_draws(expected)
    pins = {(int(r["source_book"][1:]), r["source_page"]): r for r in expected}
    cache, output = stage / "candidates", stage / "pages"
    for directory in (cache, output):
        directory.mkdir(parents=True, exist_ok=True)
    selection = [(book, page) for book, (*_, pages) in BOOKS.items() for page in pages]
    if len(selection) != COUNT or len(set(selection)) != COUNT:
        raise ValueError(f"Expected {COUNT} distinct selected leaves")
    with ThreadPoolExecutor(max_workers=8) as pool:
        rows = list(pool.map(lambda pair: prepare_pair(*pair, cache, output, pins), selection))
    if rows != expected:
        raise ValueError("Reconstructed pairs differ from the frozen N10 manifest")
    (stage / "source-pairs.jsonl").write_text(
        "".join(json.dumps(row, ensure_ascii=False, sort_keys=True) + "\n" for row in rows),
        encoding="utf-8",
    )
    return rows


def main():
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("manifest", type=Path)
    parser.add_argument("stage", type=Path)
    args = parser.parse_args()
    expected = [row for line in args.manifest.read_text(encoding="utf-8").splitlines()
                if (row := json.loads(line))["stratum"] == "N10"]
    print(f"{len(freeze(args.stage, expected))} N10 pairs reproduced")


if __name__ == "__main__":
    main()
