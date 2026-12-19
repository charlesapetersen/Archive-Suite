#!/usr/bin/env python3
"""Freeze 31 full-page 19th-century Spanish/Latin American print pages from FONDUE-ES-PRINT-19.

Pulls untouched human-verified SegmOnto ALTO v4 XMLs and original JPEG/PNG page scans from
FoNDUE-HTR/FONDUE-ES-PRINT-19 (CC BY 4.0, transcribed by Carmen Carrasco Luján & Simon Gabay,
University of Geneva).

To satisfy pre-freeze Check 1 (no heavily mirrored canonical authors) and image-resolution hygiene,
we exclude:
  - `perez_galdos_luchana` (5 pp., Benito Pérez Galdós — canonical novel)
  - `pardo_bazan_de_mi_tierra` (5 pp., Emilia Pardo Bazán — canonical author, low-res 599x1017)
  - `ricardo_palma_apocaliptica_1883` (1 p., Ricardo Palma — canonical Tradiciones peruanas)
  - `eduardo_l_holmberg_horacio` (5 pp., Horacio Kalibang — widely mirrored early sci-fi novella)
  - `antonio_jose_valdes_delirio_1816` `page-0010` (only 8 MainZone lines + advertising zone)

The retained 31 full pages span 4 non-canonical 19th-century works (5 folders) across 3 cities:
  - `antonio_jose_valdes_delirio_1816`: 8 pp. (Buenos Aires, 1816, La Prensa Argentina)
  - `antonio_jose_valdes_delirio_ii`: 5 pp. (Buenos Aires, 1816, La Prensa Argentina)
  - `aquiles_sioen_buenos_aires_en_el`: 7 pp. (Buenos Aires, 1879, Igon Hermanos)
  - `juan_egana_progresos_de_la_civilizacion`: 4 pp. (London, 1829, Imp. Manuel Calero)
  - `julian_m_del_portillo_lima_de`: 7 pp. (Lima, 1843, Imp. del Comercio)
"""
import argparse
import hashlib
import re
from pathlib import Path
import unicodedata
import xml.etree.ElementTree as ET

from PIL import Image

import common as corpus

REPO_RAW = "https://raw.githubusercontent.com/FoNDUE-HTR/FONDUE-ES-PRINT-19/main"
SOURCE = "fondue-es-print-19"
MIN_LINES, MIN_CHARS = 15, 400
ALTO_NS = {"a": "http://www.loc.gov/standards/alto/ns-v4#"}

WORKS = {
    "antonio_jose_valdes_delirio_1816": {
        "prefix": "valdes_delirio1",
        "collection": "La Prensa Argentina. Semanario Político y Económico — Antonio José Valdés, 'Delirio' I (1816)",
        "document_date": "1816-06-11",
        "city": "Buenos Aires",
        "country": "Argentina",
        "printer": "Imprenta de Gandarillas y socios",
        "item_url": "https://catalogo.bn.gov.ar/F/?func=direct&doc_number=001197833",
        "kind": "19th-century Spanish political/economic periodical print (Buenos Aires, 1816)",
    },
    "antonio_jose_valdes_delirio_ii": {
        "prefix": "valdes_delirio2",
        "collection": "La Prensa Argentina. Semanario Político y Económico — Antonio José Valdés, 'Delirio' II (1816)",
        "document_date": "1816-06-18",
        "city": "Buenos Aires",
        "country": "Argentina",
        "printer": "Imprenta de Gandarillas y socios",
        "item_url": "https://catalogo.bn.gov.ar/F/?func=direct&doc_number=001197833",
        "kind": "19th-century Spanish political/economic periodical print (Buenos Aires, 1816)",
    },
    "aquiles_sioen_buenos_aires_en_el": {
        "prefix": "sioen_ba2080",
        "collection": "Aquiles Sioen, Buenos Aires en el año 2080. Historia verosímil (1879)",
        "document_date": "1879",
        "city": "Buenos Aires",
        "country": "Argentina",
        "printer": "Igon Hermanos Editores",
        "item_url": "https://books.google.ch/books?id=9VARAQAAIAAJ",
        "kind": "19th-century Spanish book print (Buenos Aires, 1879)",
    },
    "juan_egana_progresos_de_la_civilizacion": {
        "prefix": "egana_ocios",
        "collection": "Juan Egaña, Ocios filosóficos y poéticos en la Quinta de las Delicias, t. 4 (1829)",
        "document_date": "1829",
        "city": "London",
        "country": "United Kingdom",
        "printer": "Imp. Manuel Calero",
        "item_url": "https://www.memoriachilena.gob.cl/602/w3-article-9715.html",
        "kind": "19th-century Spanish book print (London, 1829)",
    },
    "julian_m_del_portillo_lima_de": {
        "prefix": "portillo_lima",
        "collection": "Julián M. del Portillo, Lima de aquí a cien años (1843)",
        "document_date": "1843",
        "city": "Lima",
        "country": "Peru",
        "printer": "Imp. del Comercio",
        "item_url": "https://repositorio.pucp.edu.pe/index/handle/123456789/172882",
        "kind": "19th-century Spanish book print (Lima, 1843)",
    },
}

LICENCE = (
    "FoNDUE-ES-PRINT-19 (Carmen Carrasco Luján & Simon Gabay, University of Geneva; "
    "FoNDUE-HTR/FONDUE-ES-PRINT-19): annotations licensed under CC BY 4.0 "
    "(README badge lists CC BY 2.0; htr-united.yml specifies CC-BY 4.0). "
    "Page images belong to the respective digital libraries."
)
CONVENTION = (
    "Full single-page scan of a 19th-century Spanish/Latin American printed book or weekly "
    "(FoNDUE-ES-PRINT-19 non-canonical subset: Valdés 1816, Egaña 1829, Portillo 1843, Sioen 1879). "
    "Score MainZone lines only in top-to-bottom reading order from the SegmOnto ALTO v4 XML truth "
    "(NFC-normalized; no-break spaces mapped to ASCII spaces; SegmOnto line-end soft-hyphen encoding "
    "U+00AC '¬' deterministically mapped to printed ASCII hyphen '-'; zero manual edits), preserving "
    "19th-century pre-reform Spanish orthography and accents (e.g. á, ó, é, magestuosas, imajen, escuras). "
    "Exclude NumberingZone page numbers, RunningTitleZone headers, CustomZone:CuratorNumbering "
    "handwritten archival foliation, CustomZone:Numbering, and CustomZone:advertising."
)
CONTAMINATION = (
    "CHURRO-DS (pinned cbeaba69) includes this corpus as upstream `fondue-es-print-19` "
    "(all 31 retained pages present in metadata across train-00073-of-00101, dev-00001-of-00003, "
    "and test-00001-of-00003: 13/13 JPEG pages exact image_byte_sha256 hits — 9 train, 1 dev, 3 test; "
    "remaining 18 PNG pages match perceptually in dev/test and by metadata in train, re-encoded in "
    "CHURRO-DS; 13 passage hits, 0 intra-draw duplicates across 465 pairs, 0 manifest duplicates). "
    "Exclude CHURRO-3B, any CHURRO-DS-trained model, and any FoNDUE / FONDUE-ES-PRINT-19-trained "
    "Kraken model from scoring on E23. See e23-fondue-es-churro-audit.json."
)


def parse_mainzone_alto(path: Path) -> tuple[tuple[int, int], list[str]]:
    root = ET.parse(path).getroot()
    page = root.find(".//a:Page", ALTO_NS)
    size = (int(page.attrib["WIDTH"]), int(page.attrib["HEIGHT"]))
    tag_map = {
        t.attrib["ID"]: t.attrib["LABEL"]
        for t in root.findall(".//a:OtherTag", ALTO_NS)
        if "ID" in t.attrib and "LABEL" in t.attrib
    }
    lines: list[tuple[float, float, str]] = []
    for tb in page.findall(".//a:TextBlock", ALTO_NS):
        refs = tb.attrib.get("TAGREFS", "").split()
        labels = [tag_map.get(r, r) for r in refs]
        if "MainZone" not in labels:
            continue
        for tl in tb.findall("./a:TextLine", ALTO_NS):
            lv = float(tl.attrib.get("VPOS", 0))
            lh = float(tl.attrib.get("HPOS", 0))
            txt = " ".join(s.attrib.get("CONTENT", "") for s in tl.findall("./a:String", ALTO_NS)).strip()
            txt = txt.replace("\u00a0", " ")
            txt = re.sub(r"\s+", " ", txt)
            if txt.endswith("\u00ac"):
                txt = txt[:-1] + "-"
            if txt:
                lines.append((lv, lh, txt))
    lines.sort(key=lambda x: (x[0], x[1]))
    return size, [t for _, _, t in lines]


def _slug(s: str) -> str:
    s = unicodedata.normalize("NFKD", s).encode("ascii", "ignore").decode("ascii")
    s = re.sub(r"[^A-Za-z0-9]+", "_", s).strip("_").lower()
    return s


def stage(raw_root: Path, out_dir: Path) -> list[dict]:
    data_dir = raw_root / "data"
    pages_dir = out_dir / "pages"
    pages_dir.mkdir(parents=True, exist_ok=True)
    rows: list[dict] = []
    idx = 0
    for folder in sorted(WORKS):
        meta = WORKS[folder]
        fdir = data_dir / folder
        if not fdir.is_dir():
            raise FileNotFoundError(f"Missing folder: {fdir}")
        for xml_p in sorted(fdir.glob("*.xml")):
            size, lines = parse_mainzone_alto(xml_p)
            chars = sum(len(t) for t in lines)
            if len(lines) < MIN_LINES or chars < MIN_CHARS:
                print(f"SKIP {folder}/{xml_p.name}: {len(lines)} lines, {chars} chars")
                continue
            matches = [
                p for p in fdir.iterdir()
                if p.stem == xml_p.stem and p.suffix.lower() in (".jpg", ".jpeg", ".png")
            ]
            if len(matches) != 1:
                raise FileNotFoundError(f"Expected 1 image for {xml_p.name}, found {matches}")
            src_img = matches[0]
            ext = src_img.suffix.lower()
            with Image.open(src_img) as im:
                if im.size != size:
                    raise ValueError(f"{src_img.name}: size mismatch {im.size} vs alto {size}")
                im.load()
            idx += 1
            m_num = re.search(r"(\d+)$", xml_p.stem)
            pnum = m_num.group(1) if m_num else _slug(xml_p.stem)
            pid = f"{meta['prefix']}_p{pnum}"
            stem = pages_dir / f"{SOURCE}__{pid}"
            out_img = stem.with_suffix(ext)
            out_img.write_bytes(src_img.read_bytes())
            truth = unicodedata.normalize("NFC", "\n".join(lines))
            out_txt = stem.with_suffix(".txt")
            out_txt.write_bytes((truth + "\n").encode("utf-8"))
            xml_bytes = xml_p.read_bytes()
            rows.append(
                {
                    "stratum": "E23",
                    "track": "depth",
                    "source": SOURCE,
                    "page_id": pid,
                    "source_page": idx,
                    "source_filename": src_img.name,
                    "source_altoxml": xml_p.name,
                    "source_altoxml_sha256": hashlib.sha256(xml_bytes).hexdigest(),
                    "collection": meta["collection"],
                    "language": "Spanish",
                    "script": "Latn",
                    "era": "19th century (1816–1879 Spanish/Latin American print)",
                    "document_date": meta["document_date"],
                    "publication_city": meta["city"],
                    "publication_country": meta["country"],
                    "printer": meta["printer"],
                    "kind": meta["kind"],
                    "item_url": meta["item_url"],
                    "image_url": f"{REPO_RAW}/data/{folder}/{src_img.name}",
                    "reference_url": f"{REPO_RAW}/data/{folder}/{xml_p.name}",
                    "licence": LICENCE,
                    "licence_permits_images": True,
                    "publish_image": False,
                    "convention": CONVENTION,
                    "contamination": CONTAMINATION,
                    "width": size[0],
                    "height": size[1],
                    "truth_lines": len(lines),
                    "truth_chars": len(truth),
                    "image_sha256": corpus.sha256(out_img),
                    "truth_sha256": corpus.sha256(out_txt),
                }
            )
    if len(rows) < 20:
        raise RuntimeError(f"Only {len(rows)} qualifying pages, need >=20")
    corpus.write_jsonl(out_dir / "source-pairs.jsonl", rows)
    print(f"Staged {len(rows)} pages, {sum(r['truth_chars'] for r in rows)} chars -> {out_dir}")
    print("source-pairs.jsonl sha256:", corpus.sha256(out_dir / "source-pairs.jsonl"))
    return rows


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("raw_root", type=Path)
    ap.add_argument("out_dir", type=Path)
    a = ap.parse_args()
    stage(a.raw_root, a.out_dir)


if __name__ == "__main__":
    main()
