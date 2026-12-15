"""Freeze page pairs from the 1737 Amsterdam community regulations in Vaybertaytsh."""
import argparse
from pathlib import Path
from hashlib import sha256
from io import BytesIO
from urllib.parse import quote

from PIL import Image

import common as corpus
import extension_manifest as extension

DEPOSIT = "https://doi.org/10.6084/m9.figshare.25422844.v1"
CATALOGUE = "https://www.nli.org.il/en/books/NNL_ALEPH990012586850205171/NLI"
FOLDER = "https://surfdrive.surf.nl/public.php/dav/files/mov7H4wDaog4zkF/" + quote(
    "תקנות הקהילה דקהל קודש 1737"
)
SOURCE = "yidtaknl-amsterdam-1737"
PAGES = tuple(8 + i * 49 // 39 for i in range(40))
LICENCE = (
    "1737 imprint, public domain (National Library of Israel catalogue, Valmadonna Trust provenance). "
    "Paired scans and corrected transcriptions released CC BY 4.0 by Ronny Reshef and Mirjam Gutschow."
)
CONVENTION = (
    "Entire printed page in right-to-left reading order. Keep historical spelling, letter marks, "
    "running titles, folio numbers, section markers and catchwords as supplied in the GT text export."
)


def stage(source, output):
    results = extension.gt.RESULTS
    rows = extension.read(results / extension.NAME, corpus.read_jsonl(results / 'manifest.jsonl'))
    approved = {r['page_id']: r for r in rows if r['stratum'] == 'E11'}
    output.mkdir(parents=True, exist_ok=True)
    rows = []
    for page in PAGES:
        page_id = f"p{page:03d}"
        leaf = f"{page:04d}_{page_id}"
        image = source / f"{leaf}.jpg"
        truth = source / f"{leaf}.txt"
        pinned = approved[page_id]
        raw, scan = truth.read_bytes(), image.read_bytes()
        if (sha256(raw).hexdigest() != pinned['truth_sha256'] or sha256(scan).hexdigest() != pinned['image_sha256']
                or pinned['reference_url'] != f'{FOLDER}/txt/{truth.name}' or pinned['deposit'] != DEPOSIT):
            raise ValueError(f'Unverified YidTakNL pair for {page_id}')
        with Image.open(BytesIO(scan)) as decoded:
            width, height = decoded.size
            if decoded.format != "JPEG" or width >= height:
                raise ValueError(f"Expected a portrait JPEG for {page_id}")
            decoded.load()
        reference = raw.decode(encoding="utf-8-sig")
        if sum("\u05d0" <= c <= "\u05ea" for c in reference) < 400:
            raise ValueError(f"Missing substantial reference text for {page_id}")
        stem = f"{SOURCE}__{page_id}"
        (output / f"{stem}.jpg").write_bytes(scan)
        (output / f"{stem}.txt").write_bytes(raw)
        rows.append(dict(
            stratum="E11", source=SOURCE, page_id=page_id, collection="Amsterdam Ashkenazi community regulations (1737)",
            language="Western Yiddish", script="Hebr", era="1737", kind="Vaybertaytsh print",
            item_url=CATALOGUE, image_url=f"{FOLDER}/{image.name}", reference_url=f"{FOLDER}/txt/{truth.name}",
            deposit=DEPOSIT, licence=LICENCE, licence_permits_images=True, publish_image=False,
            convention=CONVENTION,
            contamination="Public YidTakNL ground truth used for Transkribus training. See the separate CHURRO-DS audit.",
            image_sha256=pinned['image_sha256'], truth_sha256=pinned['truth_sha256'],
            truth_chars=len("".join(reference.split())), width=width, height=height,
        ))
    return rows


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--manifest", type=Path, required=True)
    args = parser.parse_args()
    corpus.write_jsonl(args.manifest, stage(args.source, args.output))
