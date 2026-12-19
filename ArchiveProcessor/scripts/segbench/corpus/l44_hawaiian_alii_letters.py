"""Restore the 21 clean Hawaiian Aliʻi Letters (1836–1850) test+validation pages from Hugging Face."""
import argparse
from hashlib import sha256
from pathlib import Path
import unicodedata
import xml.etree.ElementTree as ET

HF_REPO = "Jaxson123/Hawaiian-Alii-Letters-HTR"
HF_REVISION = "4b1e58b0631ff53f5e4840d1b15bbf3e2c8df324"
SOURCE = "hf-hawaiian-alii-letters"
PAGE_NS = {"p": "http://schema.primaresearch.org/PAGE/gts/pagecontent/2019-07-15"}

# Verified reading-order fixes for eScriptorium XML export swaps (confirmed visually against scans).
ORDER_FIX = {
    "Kekuanaoa__letter-161_page-001.png": lambda lines: [lines[1], lines[0]] + lines[2:],
    "Kekuanaoa__letter-163_page-000.png": lambda lines: [lines[0], lines[2], lines[1]] + lines[3:],
}

EXPECTED_PARQUET_FILES = (
    "pages/test-00000-of-00001.parquet",
    "pages/validation-00000-of-00001.parquet",
)


def extract_page_text(page_xml: str, hf_page: str) -> bytes:
    """Extract NFC-normalized line-by-line Unicode text from eScriptorium PAGE-XML."""
    root = ET.fromstring(page_xml)
    lines = []
    for tl in root.findall(".//p:TextLine", PAGE_NS):
        te = tl.find("p:TextEquiv/p:Unicode", PAGE_NS)
        if te is not None and te.text and te.text.strip():
            lines.append(unicodedata.normalize("NFC", te.text.strip()))
    if hf_page in ORDER_FIX:
        lines = ORDER_FIX[hf_page](lines)
    text = "\n".join(lines) + "\n"
    if "[" in text or "]" in text or len(text.strip()) < 200:
        raise ValueError(f"{hf_page}: unexpected brackets or short transcription")
    return text.encode("utf-8")


def restore(rows, target: Path, cache_dir: Path | None = None) -> None:
    """Download pinned HF test/validation parquets and materialize verified PNG+TXT pairs."""
    from huggingface_hub import hf_hub_download
    import pyarrow.parquet as pq

    target.mkdir(parents=True, exist_ok=True)
    needed_by_split: dict[str, dict[str, dict]] = {"test": {}, "validation": {}}
    for row in rows:
        needed_by_split[row["split"]][row["hf_page"]] = row

    for split, expected in needed_by_split.items():
        if not expected:
            continue
        parquet_path = hf_hub_download(
            repo_id=HF_REPO,
            filename=f"pages/{split}-00000-of-00001.parquet",
            repo_type="dataset",
            revision=HF_REVISION,
            local_dir=str(cache_dir) if cache_dir else None,
        )
        table = pq.read_table(parquet_path)
        found = 0
        for i in range(table.num_rows):
            hf_page = table.column("page")[i].as_py()
            row = expected.get(hf_page)
            if row is None:
                continue
            found += 1
            xml = table.column("page_xml")[i].as_py()
            if sha256(xml.encode("utf-8")).hexdigest() != row["page_xml_sha256"]:
                raise ValueError(f"{hf_page}: PAGE-XML differs from pinned snapshot")
            truth = extract_page_text(xml, hf_page)
            if sha256(truth).hexdigest() != row["truth_sha256"]:
                raise ValueError(f"{hf_page}: transcription differs from pinned draw")
            image_bytes = table.column("image")[i].as_py()["bytes"]
            if sha256(image_bytes).hexdigest() != row["image_sha256"]:
                raise ValueError(f"{hf_page}: image differs from frozen scan")
            stem = f"{SOURCE}__{row['page_id']}"
            (target / f"{stem}.png").write_bytes(image_bytes)
            (target / f"{stem}.txt").write_bytes(truth)
        if found != len(expected):
            raise ValueError(f"{split}: expected {len(expected)} pages, found {found}")


def main() -> None:
    import common
    import extension_manifest as extension

    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("manifest", type=Path)
    parser.add_argument("target", type=Path)
    parser.add_argument("--cache-dir", type=Path, default=None)
    args = parser.parse_args()
    rows = extension.read(args.manifest, common.read_jsonl(args.manifest.with_name("manifest.jsonl")))
    draw = [row for row in rows if row["stratum"] == "L44"]
    if len(draw) != 21:
        parser.error(f"expected all 21 L44 manifest rows, got {len(draw)}")
    restore(draw, args.target, args.cache_dir)


if __name__ == "__main__":
    main()
