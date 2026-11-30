"""Report S-074 saved destinations from qpdf. Run on a folder containing the four PDFs."""

import hashlib
import json
from pathlib import Path
import subprocess
import sys


def inspect(pdf):
    def qpdf(*args):
        return subprocess.check_output(["qpdf", *args, str(pdf)])

    qpdf("--check")
    graph = json.loads(qpdf("--json"))
    pages = [p["object"] for p in graph["pages"]]
    if len(pages) != 6:
        raise ValueError(f"{pdf.name}: expected three scan/text pairs")

    def resolve(value):
        return graph["qpdf"][1]["obj:" + value]["value"] if isinstance(value, str) else value

    scans, links = [], []
    for i, page in enumerate(graph["pages"]):
        if i in (0, 2, 4):
            images = []
            for image in page["images"]:
                obj, gen, _ = image["object"].split()
                stream = qpdf(f"--show-object={obj},{gen}", "--raw-stream-data")
                images.append(hashlib.sha256(stream).hexdigest())
            if not images:
                raise ValueError(f"{pdf.name}: missing scan image on page {i + 1}")
            scans.append(images)
        for entry in resolve(resolve(page["object"]).get("/Annots", [])):
            annot = resolve(entry)
            if annot.get("/Subtype") == "/Link":
                target, mode, x, y, _ = annot["/Dest"]
                links.append((i + 1, annot["/Rect"], pages.index(target) + 1, mode, x, y))
    print(pdf.name, json.dumps(links))
    return scans, links


def check_jumps(links, target, rows, *, require_both=True):
    # Each expected source point lies in a printed superscript on the 612 x 792 pt scan.
    # The writer scrolls to just above the target line (12 pt above its recognized box).
    remaining = dict(zip([(330, 558), (292, 496)], rows))
    for link in links:
        source, (left, bottom, right, top), page, mode, x, y = link
        hits = [p for p in remaining if left <= p[0] <= right and bottom <= p[1] <= top]
        if source != 1 or len(hits) != 1:
            raise ValueError(f"unexpected or duplicate source: {link}")
        row = remaining.pop(hits[0])
        if not (page == target and mode == "/XYZ" and row < y < row + 28
                and abs(x - (66 if target == 1 else 83)) < 8):
            raise ValueError(f"unexpected destination: {link}")
    if require_both and remaining:
        raise ValueError(f"missing positive-control link(s): {list(remaining)}")


if __name__ == "__main__":
    root = Path(sys.argv[1])
    intact, complete = inspect(root / "complete.pdf")
    _, endnotes = inspect(root / "endnotes-only.pdf")
    _, local = inspect(root / "local-only.pdf")
    faulted, incomplete = inspect(root / "incomplete.pdf")
    if intact != faulted:
        raise ValueError("complete and incomplete books have different scan image streams")
    print("Identical scan image streams on pages 1, 3 and 5:", json.dumps(intact))
    check_jumps(endnotes, 5, [527, 501])
    check_jumps(local, 1, [170, 142])
    if complete:
        raise ValueError("complete book already links a competing marker")
    if incomplete:
        check_jumps(incomplete, 1, [170, 142], require_both=False)
        print(f"{len(incomplete)} competing marker(s) acquired local destinations.")
    else:
        print("Both competing markers stayed unlinked. Verify the scan failure in the run log.")
