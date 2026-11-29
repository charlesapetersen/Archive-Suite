#!/usr/bin/env python3
"""Assert a ProcessFilesTestDriver run against the Tier-2 contract — reading everything from disk.

Usage: tier2_assert.py <runDir> <mode> [--gt <ground_truth.csv>] [--check-exports]

The app driver writes only a tiny `manifest.tsv` (per-file classification + status from the pipeline's
in-memory state) plus the output PDFs and their catalogue records. This asserter reads the run dir externally
(after the app has exited — no metadata-subsystem contention): PDF page count + page-2 header via
pypdf, catalogue identity and fields, and Finder metadata via the raw xattr.

Hard checks (exit 1 on any failure) verify the PIPELINE produced correct output for the tagging mode.
Segmentation accuracy vs the LLM is reported as a metric, not a hard gate.
"""
import sys, os, csv, glob, logging
from xml.parsers.expat import ExpatError
from journey_bulk_ocr_check import field_value, read_catalogue

# The Finder-tag xattr read is shared with assert_mac.py — one Spotlight-free reader, one place. Unlike the
# legacy compatibility shape, this preserves the distinction between verified-empty and unreadable so the
# Tier-2 oracle cannot report a blind tag read as a pass.
from finder_tags import read_tags, UNREADABLE

logging.getLogger("pypdf").setLevel(logging.ERROR)   # silence "Ignoring wrong pointing object" noise
try:
    from pypdf import PdfReader
    from pypdf.errors import PdfReadError
except Exception:
    PdfReader = None

GT_MAP = {'box': 'box_label', 'folder': 'folder_label',
          'new': 'document_start', 'cont': 'document_continuation'}


def pdf_facts(path):
    """(pageCount, page2_text) via pypdf; (None,'') if unreadable."""
    if PdfReader is None:
        return None, ''
    try:
        r = PdfReader(path)
        n = len(r.pages)
        p2 = r.pages[1].extract_text() if n > 1 else ''
        return n, (p2 or '')
    except Exception:
        return None, ''


def main():
    if len(sys.argv) < 3:
        print("usage: tier2_assert.py <runDir> <mode> [--gt csv] [--check-exports]"); return 2
    run_dir, mode = sys.argv[1], sys.argv[2]
    gt = sys.argv[sys.argv.index('--gt') + 1] if '--gt' in sys.argv else None
    check_exports = '--check-exports' in sys.argv
    fails, warns = [], []

    def check(cond, msg):
        if not cond:
            fails.append(msg)

    # Manifest: per-file (pdf_basename, classification, status), in pipeline order.
    manifest_path = os.path.join(run_dir, 'manifest.tsv')
    check(os.path.exists(manifest_path), "no manifest.tsv (driver did not finish)")
    header, entries = '', []
    if os.path.exists(manifest_path):
        for line in open(manifest_path):
            line = line.rstrip('\n')
            if line.startswith('# provider'):
                header = line
            elif line.startswith('#') or not line.strip():
                continue
            else:
                parts = line.split('\t')
                if len(parts) >= 3:
                    entries.append({'pdf': parts[0], 'classification': parts[1], 'status': parts[2]})
    print(f"  mode={mode}  {header.lstrip('# ')}")
    check(len(entries) > 0, "manifest has no file rows")
    check(PdfReader is not None, "pypdf not available — cannot verify PDF structure")

    catalogues = {}
    owners = {}
    if PdfReader is not None:
        for entry in entries:
            name = entry['pdf']
            if not name:
                continue
            try:
                record, document = read_catalogue(os.path.join(run_dir, name))
                file_id = record['fileID']
                check(file_id not in owners, f"{name}: repeated file identity")
                owners[file_id] = document
                catalogues[name] = (record, document)
            except (OSError, KeyError, TypeError, ValueError, AttributeError, ExpatError, PdfReadError) as error:
                fails.append(f"{name}: invalid catalogue: {error}")
    for e in entries:
        name = e['pdf'] or '(no pdf)'
        if e['status'] != 'succeeded':
            fails.append(f"{name}: status={e['status']}")
            continue
        check(bool(e['pdf']), f"{name}: no output PDF recorded")
        pdf_path = os.path.join(run_dir, e['pdf'])
        check(os.path.exists(pdf_path), f"{name}: output PDF missing on disk")
        if not os.path.exists(pdf_path):
            continue
        npages, p2 = pdf_facts(pdf_path)
        check(npages == 2, f"{name}: pageCount={npages} (want 2)")
        check(p2.startswith('Extracted text.'), f"{name}: page-2 header not 'Extracted text.' (got {p2[:20]!r})")

        tags, label, status = read_tags(pdf_path)
        check(status != UNREADABLE, f"{name}: Finder metadata could not be read")
        if status != UNREADABLE:
            check(tags == [] and label == 0, f"{name}: output projects Finder metadata")
        check(not os.path.lexists(os.path.splitext(pdf_path)[0] + '.json'),
              f"{name}: wrote the retired segment JSON file")

        if name not in catalogues:
            continue
        record, document = catalogues[name]
        owner = owners.get(document['ownerFileID'])
        if (owner is None or owner['id'] != document['id'] or owner['ownerFileID'] != document['ownerFileID']
                or 'fields' not in owner or (document is not owner and ('fields' in document or 'enclosedWith' in document))):
            fails.append(f"{name}: catalogue document owner did not resolve")
            continue
        fields = owner['fields']
        state = field_value(record['fileFields'], 'readState')
        if mode == 'automatic':
            check(state == 'unread', f"{name}: automatic output missing unread state")
            expected_type = {'box_label': 'box', 'folder_label': 'folder'}.get(e['classification'])
            check(field_value(fields, 'itemType') == expected_type, f"{name}: incorrect catalogue item type")
            if expected_type is None:
                subjects = field_value(fields, 'subjects', [])
                if not 2 <= len(subjects) <= 6:
                    warns.append(f"{name}: {len(subjects)} subject fields (expected 2–6)")
        else:
            check(state != 'unread', f"{name}: {mode} must not stamp Unread")

    if check_exports:
        imgs = [x for x in glob.glob(os.path.join(run_dir, '*'))
                if x.lower().rsplit('.', 1)[-1] in ('jpg', 'jpeg', 'png', 'tiff', 'tif', 'heic')]
        check(len(imgs) >= len([e for e in entries if e['status'] == 'succeeded']),
              f"exportOriginals: only {len(imgs)} sibling images for {len(entries)} outputs")
        print(f"  exportOriginals: {len(imgs)} sibling images present")

    if gt and os.path.exists(gt):
        expected = []
        with open(gt, newline='') as g:
            for row in csv.DictReader(g):
                expected.append(GT_MAP.get((row.get('Status') or '').strip().lower()))
        got = [e['classification'] for e in entries]
        n = min(len(expected), len(got))
        match = sum(1 for i in range(n) if expected[i] and expected[i] == got[i])
        rate = (match / n * 100) if n else 0
        print(f"  segmentation vs ground truth: {match}/{n} = {rate:.0f}% match")
        if rate < 60:
            warns.append(f"segmentation match {rate:.0f}% < 60% vs ground truth (LLM call rate; not a pipeline bug)")

    for w in warns:
        print(f"  ⚠ WARN  {w}")
    if fails:
        for x in fails:
            print(f"  ✗ FAIL  {x}")
        print(f"  RESULT: FAIL ({len(fails)} hard failures, {len(warns)} warnings)")
        return 1
    print(f"  RESULT: PASS ({len(entries)} files, {len(warns)} warnings)")
    return 0


if __name__ == '__main__':
    sys.exit(main())
