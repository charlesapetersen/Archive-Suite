"""Independent S-074 check (W49.proc-s074-check): list each saved link with pypdf, not qpdf.

For every link annotation it prints the source page, the marker rectangle, the text the rectangle covers on the
source page, the destination page and point, and the first text line at or below that point on the destination
page. Run on a folder containing complete.pdf, endnotes-only.pdf, local-only.pdf and incomplete.pdf.
The scan pages carry no text layer, so the two text fields come back empty there; W49.proc-s074-check-ocr.swift
reads the extracted scan images instead.
"""

import hashlib
import json
from pathlib import Path
import sys

from pypdf import PdfReader


def text_runs(page):
    runs = []

    def visit(text, cm, tm, font, size):
        if text.strip():
            x = tm[4] * cm[0] + tm[5] * cm[2] + cm[4]
            y = tm[4] * cm[1] + tm[5] * cm[3] + cm[5]
            runs.append((round(x, 1), round(y, 1), text.strip()))

    page.extract_text(visitor_text=visit)
    return runs


def image_digests(page):
    return [hashlib.sha256(image.data).hexdigest()[:16] for image in page.images]


def links(path):
    reader = PdfReader(path)
    pages = list(reader.pages)
    found = []
    for number, page in enumerate(pages, 1):
        for ref in page.get("/Annots") or []:
            annot = ref.get_object()
            if annot.get("/Subtype") != "/Link":
                continue
            rect = [round(float(v), 2) for v in annot["/Rect"]]
            dest = annot.get("/Dest")
            if dest is None and "/A" in annot:
                dest = annot["/A"].get_object().get("/D")
            target = reader.get_page_number(dest[0].get_object()) + 1
            x, y = float(dest[2]), float(dest[3])
            covered = [t for tx, ty, t in text_runs(page)
                       if rect[0] - 40 <= tx <= rect[2] and rect[1] - 4 <= ty <= rect[3] + 4]
            below = sorted((r for r in text_runs(pages[target - 1]) if r[1] <= y), key=lambda r: -r[1])
            found.append({
                "source_page": number, "rect": rect, "near_marker": covered[-1:] if covered else [],
                "dest_page": target, "dest": [str(dest[1]), round(x, 2), round(y, 2)],
                "first_line_below": below[0][2] if below else None,
            })
    scans = [image_digests(pages[i]) for i in (0, 2, 4)]
    return found, scans, len(pages)


if __name__ == "__main__":
    root = Path(sys.argv[1])
    summary = {}
    for name in ("complete", "endnotes-only", "local-only", "incomplete"):
        found, scans, count = links(root / f"{name}.pdf")
        summary[name] = {"pages": count, "scan_images": scans, "links": found}
        print(f"{name}: {count} pages, {len(found)} link(s)")
        for link in found:
            print("  ", json.dumps(link))
    same = summary["complete"]["scan_images"] == summary["incomplete"]["scan_images"]
    print("Complete and incomplete scan images identical:", same)
    (root / "check-summary.json").write_text(json.dumps(summary, indent=1))
