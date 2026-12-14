"""Rebuild the N14 pairs from a pinned Beta maṣāḥǝft edition and British Library IIIF scans."""
import argparse
from collections import defaultdict
import json
from pathlib import Path
import re
import shutil
import xml.etree.ElementTree as ET

from PIL import Image

import common as corpus

TEI = "{http://www.tei-c.org/ns/1.0}"
REVISION = "4a87e56e5ed81f0c1c845afa1ccfd61f08d3be88"
EDITION = f"https://github.com/BetaMasaheft/Manuscripts/blob/{REVISION}/LondonBritishLibrary/orient/BLorient718.xml"
EDITION_SHA256 = "5f45cbd43c935d588785135f21dbbf2cfc26e7ee7cf48dbff581a118c514a382"
IIIF = "https://bl.digirati.io/iiif/ark:/81055/vdc_100054939146.0x000001"
IIIF_SHA256 = "520bb42c68eeaed5f04ed728601085551dac939e4a5c16b213b10cdf00133452"
CATALOGUE = "https://searcharchives.bl.uk/catalog/032-003358963"
SOURCE = "bl-or718"
FOLIOS = (
    "5r", "8r", "11r", "14v", "17r", "20v", "23r", "26v", "29r", "32v",
    "36r", "40v", "42r", "44r", "47r", "50v", "53r", "56v", "58r", "62v",
    "65r", "68v", "71r", "74v", "77r", "80v", "83r", "87r", "89r", "92r",
    "95r", "98v", "101r", "104r", "107v", "110v", "113v", "116v", "119r", "122v",
)
LICENCE = (
    "British Library, Or 718. The item usage statement identifies the Ethiopian manuscript as out "
    "of copyright under Ethiopian law and asks for respectful image reuse. Beta maṣāḥǝft "
    "transcription by Nafisa Valieva et al., CC BY-SA 4.0."
)
CONVENTION = (
    "Full folio side. Read the main text in the edition's column order, with rubrication, Ethiopic "
    "word separators, punctuation and numerals. Flatten inline styling and whitespace. Omit "
    "marginalia and modern foliation."
)


def references(xml):
    if corpus.sha256(xml) != EDITION_SHA256:
        raise ValueError("Or 718 edition differs from the frozen SHA-256")
    root = ET.parse(xml).getroot()
    edition = root.find(f".//{TEI}div[@type='edition']")
    pages = defaultdict(list)
    for paragraph in edition.iter(f"{TEI}ab"):
        blocks = None
        for node in paragraph:
            tag = node.tag.removeprefix(TEI)
            if tag == "pb":
                blocks = []
                pages[node.attrib["n"]].append(blocks)
            if blocks is None:
                continue
            if tag == "cb":
                blocks.append([])
            elif tag == "hi":
                blocks[-1].append("".join(node.itertext()))
            elif tag != "pb":
                raise ValueError(f"Unexpected edition markup: {node.tag}")
            if blocks:
                blocks[-1].append(node.tail or "")
            elif (node.tail or "").strip():
                raise ValueError("Unexpected folio text outside a column")
    for folio in FOLIOS:
        (blocks,) = pages[folio]
        columns = [" ".join("".join(parts).split()) for parts in blocks]
        if len(columns) != 2 or any(len(column) < 180 for column in columns):
            raise ValueError(f"Expected two substantial columns on f. {folio}")
        text = "\n".join(columns) + "\n"
        if re.search(r"[^\s\u1200-\u139f]", text):
            raise ValueError(f"Editorial placeholders on f. {folio}")
        yield folio, text


def stage(source, output):
    manifest = source / "or718-manifest.json"
    if corpus.sha256(manifest) != IIIF_SHA256:
        raise ValueError("Or 718 IIIF manifest differs from the frozen SHA-256")
    canvases = {row["label"]["en"][0]: row for row in json.loads(manifest.read_bytes())["items"]}
    output.mkdir(parents=True, exist_ok=True)
    rows = []
    for folio, reference in references(source / "BLorient718.xml"):
        canvas = canvases[f"f.{folio}"]
        body = canvas["items"][0]["items"][0]["body"]
        image_url = body["service"][0]["@id"] + "/full/1600,/0/default.jpg"
        page_id = folio.zfill(4)
        image = output / f"{SOURCE}__{page_id}.jpg"
        truth = image.with_suffix(".txt")
        shutil.copyfile(source / "images" / f"{folio}.jpg", image)
        with Image.open(image) as decoded:
            width, height = decoded.size
            if decoded.format != "JPEG" or width not in (1600, 1601):
                raise ValueError(f"Unexpected IIIF image for f. {folio}")
            decoded.verify()
        truth.write_text(reference, encoding="utf-8")
        rows.append(dict(
            stratum="N14", source=SOURCE, page_id=page_id, collection="The Acts of Lālibalā (BL Or 718)",
            language="Ge’ez", script="Ethi", era="1837–1839", kind="Manuscript handwriting", folio=folio,
            item_url=CATALOGUE, iiif_canvas=canvas["id"], image_url=image_url,
            reference_url=EDITION, reference_snapshot_sha256=EDITION_SHA256,
            iiif_manifest=IIIF, iiif_manifest_sha256=IIIF_SHA256, licence=LICENCE,
            licence_permits_images=True, publish_image=False, convention=CONVENTION,
            contamination="Public scans and edition. See the N14 freeze audit for CHURRO-DS coverage.",
            image_sha256=corpus.sha256(image), truth_sha256=corpus.sha256(truth),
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
