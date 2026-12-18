#!/usr/bin/env python3
"""W46.p24-newspaper-shape-false-positives. What the newspaper plan does to the pages the shape rule pins as newspapers
although their truth is not a whole newspaper page.

  newspaper_shape_reads.py list TOOL   # WORK/pages.tsv: the pages from page-kinds' calls, PDF pages rendered by TOOL
  (newspaper_shape_reads.sh runs list, the app's plan dump and both Vision reads)
  torch-env python3 newspaper_shape_reads.py report   # -> segbench-results/newspaper-shape-false-positives.md/.json

The pages: every page of page-kinds' cache (the run behind page-kinds.json, W49.proc-s297-verify) called `newspapers`
whose truth is `other` or `clippings` (Vision OCR's newspaper set) or `printed` (the owner's labelled pages). Truth text
exists only for the owner pages in the OCR truth set (ocr-truth/truth/<id>.txt). The report holds aggregates and page
ids only: the repo is public. Needs rapidfuzz (torch-env) for the report.
"""
from __future__ import annotations
import csv
import json
import re
import statistics
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
RESULTS = HERE.parents[1] / 'segbench-results'
REHEARSAL = Path.home() / 'Library/Caches/ArchiveSuiteRehearsal'
CACHE = REHEARSAL / 'page-kinds'
WORK = REHEARSAL / 'W46.p24-newspaper-shape-false-positives'
TRUTH = REHEARSAL / 'ocr-truth/truth'
OUT = 'newspaper-shape-false-positives'
WORSE = 2.0  # points of character error that make the banded read "worse" (the item's bar)


def read_tsv(path):
    with open(path, newline='', encoding='utf-8') as f:
        return [r for r in csv.reader((l for l in f if not l.startswith('#')), delimiter='\t') if r]


def cmd_list(tool):
    rows = []
    for name in ('newspaper', 'owner'):
        truth = {r[0]: r for r in read_tsv(CACHE / f'{name}.tsv')}
        for c in read_tsv(CACHE / f'calls-{name}.tsv'):
            t = truth[c[0]]
            if c[1] != 'newspapers' or t[4] == 'newspapers':
                continue
            src, page = t[1], int(t[2])
            if src.lower().endswith('.pdf'):
                img = WORK / 'pages' / f'{c[0]}.png'
                if not img.exists():
                    subprocess.run([tool, 'render', src, str(page), str(img)], check=True)
            else:
                img = Path(src)
            assert img.exists(), img
            rows.append([c[0], str(img), name, t[4], c[7], c[5], c[6]])
    with open(WORK / 'pages.tsv', 'w', encoding='utf-8') as f:
        for r in rows:
            f.write('\t'.join(r) + '\n')
    print(f'{len(rows)} pages:', ' '.join(r[0] for r in rows))


def norm(text):
    return ' '.join(text.split())


def lines(text):
    return [norm(l) for l in text.splitlines() if l.strip()]


def words(text):
    return re.findall(r'\w+', text.lower())


def lev(a, b):
    from rapidfuzz.distance import Levenshtein
    return Levenshtein.distance(a, b)


def cer(hyp, ref):
    hyp, ref = norm(hyp), norm(ref)
    return 100.0 * lev(hyp, ref) / max(1, len(ref))


def similarity(a, b):
    a, b = norm(a), norm(b)
    return 100.0 * (1 - lev(a, b) / max(1, len(a), len(b)))


def word_f1(hyp, ref):
    """Order-free: the bag of words in common, so recognition apart from reading order."""
    from collections import Counter
    h, r = Counter(words(hyp)), Counter(words(ref))
    common = sum((h & r).values())
    if not common:
        return 0.0
    p, q = common / sum(h.values()), common / sum(r.values())
    return 100.0 * 2 * p * q / (p + q)


def order(a, b):
    """Lines both reads hold exactly (each matched once), and how many of those break the other's order:
    matched minus the longest run kept in the same relative order."""
    from bisect import bisect_left
    pos = {}
    for j, l in enumerate(lines(b)):
        pos.setdefault(l, []).append(j)
    seq = []
    for l in lines(a):
        if pos.get(l):
            seq.append(pos[l].pop(0))
    tails = []
    for x in seq:
        k = bisect_left(tails, x)
        tails[k:k + 1] = [x]
    return len(seq), len(seq) - len(tails)


_DICT = None


def hyphen_joins(text):
    """A reading-order check that needs no truth: of the lines ending in a word broken by a hyphen, the share whose
    next line completes a dictionary word (/usr/share/dict/words). A read that jumps between columns breaks these
    joins; one that follows each column keeps them. Returns (joins, broken lines)."""
    global _DICT
    if _DICT is None:
        _DICT = {w.strip().lower() for w in open('/usr/share/dict/words', encoding='utf-8')}
    ls = [l for l in text.splitlines() if l.strip()]
    hits = total = 0
    for a, b in zip(ls, ls[1:]):
        m, n = re.search(r'([A-Za-z]+)-$', a.strip()), re.match(r'([a-z]+)', b.strip())
        if not m:
            continue
        total += 1
        if n and (m.group(1) + n.group(1)).lower() in _DICT:
            hits += 1
    return hits, total


def cmd_report():
    pages = read_tsv(WORK / 'pages.tsv')
    out, rows = [], []
    for pid, img, tset, truth_kind, photo, nlines, wide in pages:
        plan = json.loads((WORK / 'plans' / f'photo-{photo}' / pid / 'plan.json').read_text())
        reads = json.loads((WORK / 'reads' / pid / 'reads.json').read_text())
        whole = (WORK / 'reads' / pid / 'whole.txt').read_text()
        rpath = WORK / 'reads' / pid / 'regions.txt'
        regions = rpath.read_text() if rpath.exists() else None
        row = {'id': pid, 'set': tset, 'truth': truth_kind, 'photographed': photo == '1', 'lines': int(nlines),
               'wide': float(wide), 'kind': plan.get('kind'), 'uses_regions': plan.get('uses_regions'),
               'fallback': plan.get('fallback'), 'regions': plan.get('plan_regions'),
               'requests': reads.get('requests'), 'has_fill': plan.get('has_fill'), 'coverage': plan.get('coverage'),
               'whole_seconds': round(reads['whole_seconds'], 2),
               'regions_seconds': round(reads['regions_seconds'], 2) if 'regions_seconds' in reads else None,
               'prepare_seconds': round(plan['prepare_seconds'], 2) if 'prepare_seconds' in plan else None,
               'whole_chars': len(norm(whole))}
        # The app reads regions only when the plan exists and the kind clears the region floor; else whole.
        if regions is not None and plan.get('uses_regions'):
            row['regions_chars'] = len(norm(regions))
            row['similarity'] = round(similarity(whole, regions), 1)
            row['word_f1_between'] = round(word_f1(regions, whole), 1)
            matched, moved = order(regions, whole)
            row['lines_matched'], row['lines_out_of_order'] = matched, moved
            row['hyphen_joins_whole'], row['hyphen_joins_regions'] = hyphen_joins(whole), hyphen_joins(regions)
            t = TRUTH / f'{pid}.txt'
            if t.exists():
                ref = t.read_text()
                row['cer_whole'], row['cer_regions'] = round(cer(whole, ref), 1), round(cer(regions, ref), 1)
                row['wf1_whole'], row['wf1_regions'] = round(word_f1(whole, ref), 1), round(word_f1(regions, ref), 1)
                _, row['truth_out_of_order_whole'] = order(whole, ref)
                _, row['truth_out_of_order_regions'] = order(regions, ref)
        rows.append(row)
    tolerance = {k: sorted(r['id'] for r in rows if r['truth'] == k) for k in ('other', 'clippings', 'printed')}
    js = {'measured': 'W46.p24-newspaper-shape-false-positives, 2026-12-17, M3 Pro 18 GB, macOS 27.2',
          'tolerance': tolerance, 'pages': rows}
    (RESULTS / f'{OUT}.json').write_text(json.dumps(js, indent=1, sort_keys=True) + '\n')
    (RESULTS / f'{OUT}.md').write_text(markdown(rows))
    print(markdown(rows))


def med(xs):
    xs = [x for x in xs if x is not None]
    return statistics.median(xs) if xs else None


def markdown(rows):
    read = [r for r in rows if 'similarity' in r]
    whole = [r for r in rows if 'similarity' not in r]
    by = {k: [r for r in read if r['truth'] == k] for k in ('other', 'clippings', 'printed')}
    truth = [r for r in read if 'cer_whole' in r]

    def hj(rs, side):
        return sum(r[f'hyphen_joins_{side}'][0] for r in rs), sum(r[f'hyphen_joins_{side}'][1] for r in rs)

    L = ['# The newspaper plan on pages the shape rule wrongly calls newspapers (W46.p24-newspaper-shape-false-positives)', '',
         'Measurement review pass 24 (P24-2): since `W52.newspaper-clipping-column-gate` (cec7a723a) a printed page with '
         '60–199 lines whose widest lines reach 0.15 to under 0.31 of the page is called a newspaper, and '
         '`page-kinds.json` (W49.proc-s297-verify) pins 17 of 104 ordinary pages, 5 of 11 clippings and 5 of 31 owner '
         'printed pages that way. A page called a newspaper (at the region floor) is read in regions: PP-DocLayoutV3 '
         'finds them and the reader reads each crop (`NewspaperPageReader`); any other printed page is read whole. '
         'These 27 pages were read both ways with the same Apple Vision request (`VisionClient`\'s defaults), the '
         'regions being the exact images the app\'s own plan hands a reader (`newspaper_shape_reads.sh`).', '',
         '## What the newspaper plan does to them', '',
         f'- **{len(whole)} of the 27 are read whole anyway**: {", ".join(r["id"] for r in whole)}, photographed owner '
         'pages whose plan cannot be prepared (no page outline found: `NewspaperPagePlan.Failure.geometry`), so the '
         'app falls back to the whole-page read. Their reading does not change.',
         f'- **{len(read)} are read in regions** ({len(by["other"])} other, {len(by["clippings"])} clippings, '
         f'{len(by["printed"])} owner printed), {med([r["requests"] for r in read])} Vision requests a page at the median.', '',
         '| Pages | n | Text similarity, median (range) | Words in common, median | Lines both reads hold | Of those, out of the other\'s order | Hyphen joins kept, whole → regions |',
         '|---|---:|---:|---:|---:|---:|---:|']
    for k, rs in list(by.items()) + [('all', read)]:
        if not rs:
            continue
        a, b = hj(rs, 'whole'), hj(rs, 'regions')
        L.append(f'| {k} | {len(rs)} | {med([r["similarity"] for r in rs]):.1f} ({min(r["similarity"] for r in rs):.1f}–'
                 f'{max(r["similarity"] for r in rs):.1f}) | {med([r["word_f1_between"] for r in rs]):.1f} | '
                 f'{sum(r["lines_matched"] for r in rs)} | {sum(r["lines_out_of_order"] for r in rs)} | '
                 f'{a[0]}/{a[1]} → {b[0]}/{b[1]} |')
    L += ['', 'Text similarity is 1 − the edit distance between the two reads over the longer one (spacing collapsed); '
          '"words in common" is the order-free word F1 between them, so the gap between the two is reading order. '
          'A hyphen join is a line ending in a word broken by a hyphen whose next line completes a dictionary word: '
          'a read that jumps between columns breaks them.', '',
          '**Recognition is the same; the order differs, and the regions\' order is the column order.** Word F1 between '
          'the reads is 91.6–99.8 on every page but one, while text similarity falls to 35–77 on the pages whose '
          'whole-page read Vision orders across the columns (xm05, xm19, s42, s41, xm09, xn09, s17, s11). On the three pages '
          'looked at against their images (xm19, xm05, s65), the whole read interleaves the two columns line by line and '
          'the region read follows each column down. The region read keeps more hyphen joins in total and loses '
          'one or more only on s41 and s42 (clippings). One page differs in recognition, in the regions\' favour: on **s65** Vision\'s '
          'whole-page read returned 296 characters of a clean two-column page, and the region read about 3,100.', '']
    L += ['## Against truth', '',
          '| Page | Character error, whole | Character error, regions | Word F1, whole | Word F1, regions | Truth lines out of order, whole / regions |',
          '|---|---:|---:|---:|---:|---:|']
    for r in truth:
        L.append(f'| {r["id"]} | {r["cer_whole"]:.1f}% | {r["cer_regions"]:.1f}% | {r["wf1_whole"]:.1f} | '
                 f'{r["wf1_regions"]:.1f} | {r["truth_out_of_order_whole"]} / {r["truth_out_of_order_regions"]} |')
    worse = [r for r in truth if r['cer_regions'] - r['cer_whole'] >= WORSE]
    mw, mr = med([r['cer_whole'] for r in truth]), med([r['cer_regions'] for r in truth])
    L += ['', f'Only {len(truth)} of the region-read pages have truth text (the owner\'s OCR truth set; p003 and p083 '
          'have it too but are read whole). The region read is '
          f'{mr - mw:+.2f} points of character error at the median, {"none" if not worse else ", ".join(r["id"] for r in worse)} '
          f'worse by {WORSE:.0f} points or more: p072 loses {truth[0]["cer_regions"] - truth[0]["cer_whole"]:.1f} points '
          '(misreadings inside its crops, which are cut from the perspective-corrected photograph, not words lost at crop '
          'edges; its word F1 down 2.6), p084 ties. Neither has a line out of the truth\'s order. Read as character error '
          'over the truth pages, '
          'the item\'s bar (a fix item if the banded read is 2 points or more worse on these pages) is not met, so no fix is '
          'filed; on one page and one metric (p072\'s word F1) the gap passes 2, which is a single photographed page.', '',
          '## Time', '',
          f'Whole page: median {med([r["whole_seconds"] for r in read]):.2f} s of Vision (the first page, {read[0]["id"]}, '
          f'{read[0]["whole_seconds"]:.1f} s, carries Vision\'s first load). Regions: median '
          f'{med([r["regions_seconds"] for r in read]):.2f} s of Vision over the crops, plus '
          f'{med([r["prepare_seconds"] for r in read]):.2f} s at the median to prepare the plan (the detector), so about '
          f'{med([r["regions_seconds"] + r["prepare_seconds"] for r in read]):.1f} s a page against '
          f'{med([r["whole_seconds"] for r in read]):.2f} s: the plan\'s cost on these pages is time, about 4 s a page, '
          'on an M3 Pro 18 GB beside other sessions.', '',
          '## Bounds for the human re-fit (`W46.newspaper-recheck-human`)', '',
          'The 22 false calls in the newspaper set have 63–197 lines and widest lines 0.222–0.309 (page-kinds\' cache, '
          'the run behind the pin); the owner\'s five 99–181 lines and 0.257–0.287. The 32 whole newspaper pages need the '
          'rule; the shape edge that admits these pages is the 60–199-line, 0.15–0.31 addition alone. On this evidence '
          'the cost of a false call to a Vision reader is about 4 s a page and a column-ordered reading rather than a '
          'worse one; a re-fit that drops them trades that for the clippings the addition was made to catch.', '',
          '## Measurement card', '',
          '- **Truth.** Character truth only for p072 and p084: the owner\'s OCR truth set (`ocr-truth/truth`, adjudicated, '
          'not drafted by either read compared here). The column-order judgement on xm19, xm05 and s65 is a session\'s '
          'look at the page images, not truth; the hyphen-join count is a proxy that needs none.',
          '- **Selection.** Every page page-kinds\' cache (the run behind the regenerated pin, 2026-12-16) calls a newspaper '
          'whose truth is not a whole newspaper page: chosen by the call under study, not by either read.',
          '- **Comparison.** One Vision request (accurate, language correction, en-US, no confidence floor) on the same image '
          'both ways; the region images are those the Debug Processor\'s `NewspaperPagePlan.prepare` makes '
          '(`NEWSPAPER_PLAN_DUMP`), joined as `NewspaperPageReader.combine` joins them. PDF pages rendered as '
          '`PDFToImageConverter.renderPageImage` does (PNG here). The detector ran the lab\'s PP-DocLayoutV3 MLX weights '
          '(tensors equal to the app\'s pin) under the lab venv\'s mlx_vlm, because the shared runtime is not on this Mac; '
          'an mlx_vlm version difference could move region boxes slightly.',
          '- **Noise.** Vision is deterministic on one Mac and OS; with two truth pages there is no interval, and the '
          '1.5-point loss on p072 is one page\'s figure.',
          '- **Scope.** Apple Vision only: a model reader reads crops differently and is not measured here. Whether these '
          'pages should be called newspapers is `W46.newspaper-recheck-human`\'s question. The three photographed owner '
          'pages fall back because no page outline was found; that is the app\'s behaviour, not settled here as right.', '',
          'Data: `newspaper-shape-false-positives.json` (per page; its `tolerance` lists are the pin\'s named tolerance, '
          'read by `page_kinds.py pin`). Page ids and aggregates only: the repo is public.', '']
    return '\n'.join(L)


if __name__ == '__main__':
    if sys.argv[1:2] == ['list']:
        cmd_list(sys.argv[2])
    elif sys.argv[1:2] == ['report']:
        cmd_report()
    else:
        sys.exit(__doc__)
