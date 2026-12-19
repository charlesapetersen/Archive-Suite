"""Restore the 23 clean New Norcia 38c Ngarla–Italian vocabulary pages (ca. 1864–1868) from Nyingarn."""
import argparse
from hashlib import sha256
import json
from pathlib import Path
import re
import unicodedata
import urllib.request
import xml.etree.ElementTree as ET

ITEM_ID = "NewNorcia38c"
API_BASE = f"https://repository.nyingarn.net/api/repository/item/{ITEM_ID}"
SOURCE = "nyingarn-newnorcia38c"

SELECTED_RESOURCES = (
    "NewNorcia38c-4004",
    "NewNorcia38c-4005",
    "NewNorcia38c-4006",
    "NewNorcia38c-4007",
    "NewNorcia38c-4009",
    "NewNorcia38c-4013",
    "NewNorcia38c-4014",
    "NewNorcia38c-4016",
    "NewNorcia38c-4019",
    "NewNorcia38c-4021",
    "NewNorcia38c-4022",
    "NewNorcia38c-4023",
    "NewNorcia38c-4024",
    "NewNorcia38c-4026",
    "NewNorcia38c-4030",
    "NewNorcia38c-4031",
    "NewNorcia38c-4032",
    "NewNorcia38c-4033",
    "NewNorcia38c-4034",
    "NewNorcia38c-4035",
    "NewNorcia38c-4039",
    "NewNorcia38c-4040",
    "NewNorcia38c-4043",
)


def extract_page_text(doc_xml: str, resource: str) -> bytes:
    """Extract NFC-normalized diplomatic Italian–Ngarla text, excluding modern English glosses.

    Modern editorial English glosses are wrapped in <span class="tei-supplied"> or lang="en".
    """
    for bad_tag in ("tei-unclear", "tei-gap", "tei-note", "tei-del", "tei-add"):
        if bad_tag in doc_xml:
            raise ValueError(f"{resource}: unexpected editorial tag {bad_tag}")
    root = ET.fromstring(doc_xml)

    def collect(el: ET.Element, buf: list[str]) -> None:
        cls = el.attrib.get("class", "").split()
        if "tei-supplied" in cls:
            return
        if el.attrib.get("lang") == "en" or el.attrib.get("{http://www.w3.org/XML/1998/namespace}lang") == "en":
            return
        if el.tag.endswith("br"):
            buf.append("\n")
            return
        if el.text:
            buf.append(el.text)
        for ch in el:
            collect(ch, buf)
            if ch.tail:
                buf.append(ch.tail)
        if el.tag.endswith("div") and ("tei-p" in cls or "tei-line" in cls):
            buf.append("\n")

    buf: list[str] = []
    collect(root, buf)
    lines = [re.sub(r"\s+", " ", ln).strip() for ln in "".join(buf).splitlines()]
    lines = [unicodedata.normalize("NFC", ln) for ln in lines if ln]
    text = "\n".join(lines) + "\n"
    if "[" in text or "]" in text or "?" in text or len(text.strip()) < 200:
        raise ValueError(f"{resource}: unexpected brackets, '?', or short transcription ({len(text.strip())} chars)")
    return text.encode("utf-8")


def fetch_resource(resource: str) -> tuple[bytes, str]:
    req = urllib.request.Request(f"{API_BASE}/{resource}", headers={"User-Agent": "Mozilla/5.0"})
    payload = json.loads(urllib.request.urlopen(req, timeout=30).read().decode("utf-8"))
    image_url = payload.get("imageUrl")
    doc_xml = payload.get("document") or ""
    if not image_url or not doc_xml:
        raise ValueError(f"{resource}: missing imageUrl or document")
    img_req = urllib.request.Request(image_url, headers={"User-Agent": "Mozilla/5.0"})
    image_bytes = urllib.request.urlopen(img_req, timeout=60).read()
    return image_bytes, doc_xml


def restore(rows, target: Path) -> None:
    target.mkdir(parents=True, exist_ok=True)
    for row in rows:
        resource = row["resource"]
        image_bytes, doc_xml = fetch_resource(resource)
        if sha256(doc_xml.encode("utf-8")).hexdigest() != row["doc_xml_sha256"]:
            raise ValueError(f"{resource}: TEI XML differs from pinned snapshot")
        truth = extract_page_text(doc_xml, resource)
        if sha256(truth).hexdigest() != row["truth_sha256"]:
            raise ValueError(f"{resource}: transcription differs from pinned draw")
        if sha256(image_bytes).hexdigest() != row["image_sha256"]:
            raise ValueError(f"{resource}: image differs from frozen scan")
        stem = f"{SOURCE}__{row['page_id']}"
        (target / f"{stem}.webp").write_bytes(image_bytes)
        (target / f"{stem}.txt").write_bytes(truth)


def main() -> None:
    import common
    import extension_manifest as extension

    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("manifest", type=Path)
    parser.add_argument("target", type=Path)
    args = parser.parse_args()
    rows = extension.read(args.manifest, common.read_jsonl(args.manifest.with_name("manifest.jsonl")))
    draw = [row for row in rows if row["stratum"] == "L47"]
    if len(draw) != len(SELECTED_RESOURCES):
        parser.error(f"expected {len(SELECTED_RESOURCES)} L47 manifest rows, got {len(draw)}")
    restore(draw, args.target)


if __name__ == "__main__":
    main()
