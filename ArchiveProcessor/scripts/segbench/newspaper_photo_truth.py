#!/usr/bin/env python3
"""W46.newspaper-photo-truth: a small word-level truth set of photographed newspaper pages from the owner's corpus.

Owner review of the pipeline doc, 2026-11-17: no photographed newspaper with truth exists (L9 is 15 scans), so the
staged route on photographed newspapers (W46.layout-photo-newspapers: the quad correction, then a layout detector)
has nothing to be scored on. This draws the pages, screens them, drafts their truth through the gateway and builds
the owner's sheet of disputes. The drafting, comparing, sheet and fold are owner_set_grow.py's, run on this item's
cache (its OUT is pointed here), so the two truth sets are made the same way.

  python3 newspaper_photo_truth.py pool                 # Clippings-tagged corpus PDFs (getxattr, read only) -> cache
  heavy-run.py run -- /usr/local/bin/python3 newspaper_photo_truth.py draw    # CANDIDATES pages, JPEG originals
  heavy-run.py run -- /usr/local/bin/python3 newspaper_photo_truth.py vision  # Vision word boxes, four-turn scores,
                                                        # and Vision OCR's page sorter on each prepared image
  python3 newspaper_photo_truth.py size                 # the owner's minutes, estimated before any draft ($0)
  python3 newspaper_photo_truth.py screen               # one short gateway question a page: newspaper or not (paid)
  python3 newspaper_photo_truth.py select               # the first TARGET newspaper pages with camera provenance
  python3 newspaper_photo_truth.py draft --drafter NAME # owner_set_grow's blind truth draft, on the set (paid, CAP)
  python3 newspaper_photo_truth.py compare | sheet | fold ANSWERS.json | report
  python3 newspaper_photo_truth.py student-pack [--reader s1]   # the frozen sheet as an offline student ZIP

THE DRAW RULE, written before the draw ran (seed SEED):
  * Pool: every corpus PDF carrying the Finder tag "Clippings", outside the numbered workflow folders (as
    ocr_truth's pool), not tagged Red or Purple (box and folder label photos). The tag is the owner's, so no tested
    route chose the pool. Not all clippings are newspapers (magazines, newsletters, press releases are tagged too),
    hence the screen.
  * Order: sha256(SALT + the PDF's corpus path), ascending. Walking that order, a PDF is taken unless its folder
    already gave FOLDER_MAX or its collection (the top-level folder) COLLECTION_MAX; CANDIDATES are prepared.
    An optional top-up exhausts those caps first, then makes one pass with the higher caps over unseen paths.
  * Images: ocr_truth.prepare, with the JPEG-originals rule (the original by exact name, else its pairs.tsv JPEG at
    MIN_CORR, else the PDF's image; each row says which).
  * Screen: Gemini 3.7 Flash through the gateway answers SCREEN_PROMPT (newspaper, magazine or other; columns) on the
    upright page. The set is the first TARGET NEWSPAPER pages in the hashed order with matched iPad camera
    originals supported by EXIF. The screener is a kind judgement, not a reading; the owner's
    sheet lists the screen's answer on every page, and a note can drop a page that is not a newspaper.
  * Vision OCR's page sorter (vision_kind/run.sh) is run on every candidate and recorded beside the screen, so its
    newspaper call can be checked against it. It does not select.

THE TRUTH: owner_set_grow's (two blind gateway drafters of different families; every disputed span and CONTROLS
agreed spans go to the owner, boxed from Apple Vision's word positions). A drafter that a later item scores is
scored there only on owner-ruled spans.

Reads the corpus read only; writes the bench cache (OUT). The committed result, segbench-results/newspaper-photo-
truth.md, is counts only: the repo is public and the pages are the owner's.
"""
from __future__ import annotations

import argparse
import collections
import hashlib
import json
import os
import re
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE / 'corpus')]
import ocr_truth as T                      # noqa: E402
import owner_set_grow as G                 # noqa: E402

REH = Path.home() / 'Library/Caches/ArchiveSuiteRehearsal'
OUT = Path(os.environ.get('NEWSPAPER_PHOTO_TRUTH_CACHE', REH / 'newspaper-photo-truth'))
G.OUT = OUT                                # owner_set_grow's drafting, compare, sheet and fold run on this cache
RESULTS = HERE.parents[1] / 'segbench-results' / 'newspaper-photo-truth.md'
VISION_KIND = HERE / 'vision_kind' / 'run.sh'
SALT = 'W46.newspaper-photo-truth'
SEED = 20261118
FOLDER_MAX, COLLECTION_MAX = 3, 8
TOPUP_CAPS = (4, 10)
CANDIDATES = 60
TARGET = 20                                # L9's size (15) and some; the owner's minutes decide the final count
REVIEW_PAGES = 4                           # Owner, 2026-12-01: first four selected pages in sample order
SCOPED_RULINGS = 'scoped-rulings.json'
SCREENER = 'gemini-3.7-flash'
G.CAP = CAP = 3.00                         # the item's gateway total, screen and both drafters, under the $7 rule
SCREEN_PROMPT = """This is a photograph of one page or clipping from a US archive.
Answer in exactly two lines:
SOURCE: NEWSPAPER, MAGAZINE or OTHER (NEWSPAPER: printed newsprint, a newspaper page or a clipping cut from one; MAGAZINE: a magazine or journal page; OTHER: anything else, such as a letter, report, newsletter, press release or typed copy of an article)
COLUMNS: the number of text columns on the page (a whole number)"""
SKIP_TAGS = {'Red', 'Purple'}


def sh256(s: str) -> str:
    return hashlib.sha256(s.encode()).hexdigest()


def collection(path: str) -> str:
    return path.split('/', 1)[0]


# ---------------------------------------------------------------- the pool and the draw (pure parts first)

def hashed_order(paths: list[str]) -> list[str]:
    return sorted(paths, key=lambda p: sh256(SALT + p))


def capped(order, folder_max=FOLDER_MAX, collection_max=COLLECTION_MAX, topup=None):
    """Yield paths in order, skipping one whose folder or collection is already at its cap (the cap counts taken
    paths; the caller stops when it has enough, and tells the generator a path failed with .send(False))."""
    nf, nc = collections.Counter(), collections.Counter()
    tried = set()
    caps = [(folder_max, collection_max)]
    if topup is not None:
        caps.append(topup)
    for folder_max, collection_max in caps:
        for p in order:
            f, c = os.path.dirname(p), collection(p)
            if p in tried or nf[f] >= folder_max or nc[c] >= collection_max:
                continue
            tried.add(p)
            ok = yield p
            if ok is not False:
                nf[f] += 1
                nc[c] += 1


def cmd_pool(_):
    import corpus_survey as CS
    paths = []
    for coll in T.collection_folders():
        for rel, pdfs in CS.walk(str(T.CORPUS / coll)):
            rel = coll if rel == '.' else os.path.join(coll, rel)
            for p in pdfs:
                tags = CS.read_tags(str(T.CORPUS / rel / p))
                if 'Clippings' in tags and not SKIP_TAGS & set(tags):
                    paths.append({'path': f'{rel}/{p}', 'tags': tags})
    OUT.mkdir(parents=True, exist_ok=True)
    (OUT / 'pool.jsonl').write_text(''.join(json.dumps(r, ensure_ascii=False) + '\n' for r in paths))
    by = collections.Counter(collection(r['path']) for r in paths)
    print(len(paths), 'Clippings PDFs in', len(by), 'collections,', len({os.path.dirname(r['path']) for r in paths}),
          'folders')


def cmd_draw(a):
    if a.candidates < 1:
        raise SystemExit('draw candidate count must be positive')
    if (OUT / 'pages.jsonl').exists():
        raise SystemExit(f'{OUT / "pages.jsonl"} exists: the draw is made once')
    pool = {r['path']: r['tags'] for r in G.load_jsonl(OUT / 'pool.jsonl')}
    idx = T.load_index()
    truth_cache, T.CACHE = T.CACHE, OUT          # ocr_truth.prepare writes under OUT/prep
    rows, failed = [], []
    topup = TOPUP_CAPS if a.top_up else None
    gen = capped(hashed_order(list(pool)), topup=topup)
    ok = None
    try:
        while len(rows) < a.candidates:
            p = gen.send(ok) if ok is not None else next(gen)
            folder, name = os.path.split(p)
            rec = T.prepare(folder, name, pool[p], idx['originals'])
            ok = 'error' not in rec
            if not ok:
                failed.append({'path': p, 'error': rec['error'][:200]})
                continue
            rows.append({'id': f'n{len(rows) + 1:03d}', 'set': 'news', 'key': rec['key'], 'folder': folder,
                         'name': name, 'tags': pool[p], 'source': rec['source'],
                         'source_method': rec.get('source_method'), 'pair_rejected': rec.get('pair_rejected'),
                         'vision_words': rec['words'], 'order': len(rows) + len(failed)})
            print(len(rows), rec['source'], rec['words'], 'words', flush=True)
    except StopIteration:
        pass
    T.CACHE = truth_cache
    (OUT / 'candidates.jsonl').write_text(''.join(json.dumps(r, ensure_ascii=False) + '\n' for r in rows))
    (OUT / 'draw.json').write_text(json.dumps({
        'salt': SALT, 'seed': SEED, 'pool': len(pool), 'candidates': len(rows), 'failed': failed,
        'folder_max': FOLDER_MAX, 'collection_max': COLLECTION_MAX,
        'topup_caps': topup,
        'collections': collections.Counter(collection(r['folder']) for r in rows),
        'sources': collections.Counter(r['source'].split(' (')[0] for r in rows)}, indent=1))
    # owner_set_grow's vision step reads pages.jsonl: the candidates stand in until `select` writes the set
    (OUT / 'pages.jsonl').write_text((OUT / 'candidates.jsonl').read_text())
    print(len(rows), 'candidates,', len(failed), 'not readable')


def candidates() -> list[dict]:
    return G.load_jsonl(OUT / 'candidates.jsonl')


def cmd_vision(a):
    G.cmd_vision(a)
    rows = candidates()
    lst = OUT / 'sorter-list.tsv'
    lst.write_text(''.join(f"{r['id']}\t{G.image(r)}\n" for r in rows))
    out = subprocess.run(['bash', str(VISION_KIND), str(lst)], capture_output=True, text=True)
    if out.returncode:
        raise SystemExit(f'vision_kind: rc {out.returncode}\n{out.stderr[-1500:]}')
    (OUT / 'sorter.tsv').write_text(out.stdout)
    kinds = collections.Counter(line.split('\t')[1] for line in out.stdout.splitlines()[1:] if '\t' in line)
    print('sorter:', dict(kinds), out.stderr.strip().splitlines()[0] if out.stderr.strip() else '')


def sorter() -> dict[str, str]:
    f = OUT / 'sorter.tsv'
    if not f.exists():
        return {}
    return {x[0]: x[1] for x in (l.split('\t') for l in f.read_text().splitlines()[1:]) if len(x) > 1}


# ---------------------------------------------------------------- sizing the owner's time before any draft

def dispute_rate(rows: list[dict], kind: str | None = None) -> float:
    """Disputed spans a 1,000 words between two drafters, over ocr_truth compare.json rows (both drafters' kind
    `kind` when given): the prior for `size`. Words are the mean of the two drafts'."""
    n_disp = n_words = 0
    for p in rows:
        if kind and set(p['kind'].values()) != {kind}:
            continue
        n_disp += p['n_disputes']
        n_words += sum(p['words'].values()) / len(p['words'])
    if not n_words:
        raise SystemExit('no compare rows to count')
    return 1000 * n_disp / n_words


def estimate(words: list[int], rate: float, controls: int = G.CONTROLS) -> dict:
    disputes = round(sum(words) * rate / 1000)
    return {'pages': len(words), 'words': sum(words), 'disputes': disputes,
            'minutes': round(G.owner_minutes(len(words), disputes, controls, 0))}


def cmd_size(_):
    rows = candidates()
    cmp96 = json.loads((T.CACHE / 'compare.json').read_text())
    rate, printed = dispute_rate(cmp96), dispute_rate(cmp96, 'printed')
    words = sorted(r['vision_words'] for r in rows)
    per = sum(words) / len(words)
    out = {'disputes_per_kword_96': round(rate, 1), 'disputes_per_kword_96_printed': round(printed, 1),
           'vision_words_median': words[len(words) // 2], 'vision_words_mean': round(per),
           'at_printed_rate': {n: estimate([round(per)] * n, printed) for n in (10, 15, 20, 30)},
           'at_all_rate': {n: estimate([round(per)] * n, rate) for n in (10, 15, 20, 30)}}
    (OUT / 'size.json').write_text(json.dumps(out, indent=1))
    print(json.dumps(out, indent=1))


# ---------------------------------------------------------------- the screen (gateway) and the set

def parse_screen(raw: str | None):
    if not raw:
        return None
    s = re.search(r'^[\s*_#]*SOURCE[\s*_]*:[\s*_]*(NEWSPAPER|MAGAZINE|OTHER)\b', raw, re.M | re.I)
    c = re.search(r'^[\s*_#]*COLUMNS[\s*_]*:[\s*_]*(\d+)', raw, re.M | re.I)
    return {'source': s.group(1).upper(), 'columns': int(c.group(1)) if c else None} if s else None


def screen_path(r) -> Path:
    return OUT / 'screen' / f"{r['id']}.json"


def screened(r):
    d = screen_path(r)
    return parse_screen(json.loads(d.read_text()).get('raw')) if d.exists() else None


def cmd_screen(a):
    GW = G.gateway(SCREENER)
    rows = candidates()[:a.limit] if a.limit else candidates()
    got = collections.Counter()
    for r in rows:
        reply = GW.call('screen', r['id'], G.draft_image_bytes(r), SCREEN_PROMPT, screen_path(r))
        meta = reply['meta']
        answer = parse_screen(reply.get('raw'))
        if meta['http'] != 200 or meta['finish'] != 'stop' or not answer or answer['columns'] is None:
            raise SystemExit(f"screen {r['id']}: incomplete reply (HTTP {meta['http']})")
        if (meta.get('gateway_cost') or 0) > meta['cost'] + 0.000001:
            raise SystemExit(f"screen {r['id']}: gateway charge exceeded the estimated price")
        got[answer['source']] += 1
    print(dict(got), f'${GW.spent():.4f} spent in all')


def camera_original(r: dict) -> bool:
    """Require the camera and capture timestamp recorded from the matched original in this frozen draw."""
    prep = OUT / 'prep' / f"{r['key']}.json"
    if not prep.exists():
        return False
    meta = json.loads(prep.read_text())
    return (meta['source'] == 'original' and meta.get('camera') == 'Apple iPad'
            and bool(meta.get('taken')) and meta.get('taken_from') != 'mtime')


def choose(rows: list[dict], screens: dict, photo_ids: set[str], target: int = TARGET) -> list[dict]:
    """Keep camera-original newspapers in draw order without renumbering rows."""
    return [r for r in sorted(rows, key=lambda r: r['order'])
            if r['id'] in photo_ids and (screens.get(r['id']) or {}).get('source') == 'NEWSPAPER'][:target]


def cmd_select(a):
    rows = candidates()
    if a.limit is not None:
        if a.limit < 1:
            raise SystemExit('selection screen limit must be positive')
        rows = rows[:a.limit]
    screens = {r['id']: screened(r) for r in rows}
    if any(v is None for v in screens.values()):
        raise SystemExit(f"{sum(v is None for v in screens.values())} candidates are not screened yet")
    photo_ids = {r['id'] for r in rows if camera_original(r)}
    chosen = choose(rows, screens, photo_ids)
    (OUT / 'pages.jsonl').write_text(''.join(json.dumps({**r, 'screen': screens[r['id']]}, ensure_ascii=False)
                                             + '\n' for r in chosen))
    print(len(chosen), 'pages in the set of', len(rows), 'candidates;',
          dict(collections.Counter(v['source'] for v in screens.values())))


# ---------------------------------------------------------------- the sheet: owner_set_grow's, with this set's fields

def draft_for_comparison(label, r):
    """Keep the raw reply and omit stand-alone separators ignored by the word scorer from the review."""
    reply = G.draft(label, r, complete_only=True)
    if reply is None:
        return None
    tokens, keys = G.norm_tokens(reply['text'])
    return {**reply, 'text': ' '.join(token for token, key in zip(tokens, keys) if key)}


def cmd_compare(a):
    G.cmd_compare(a, read_draft=draft_for_comparison)


def cmd_draft(a):
    G.cmd_draft(a, complete_only=True)


def cmd_sheet(a):
    base_build, kinds = G.build, sorter()

    def build(cmp, rows, turns, vision):
        items, key = base_build(cmp, rows, turns, vision)
        by_id = {r['id']: r for r in rows}
        for it in items:
            r = by_id[it['page']]
            s = r.get('screen') or {}
            it['fields'] += [('screened as', f"{s.get('source', '?').lower()}, {s.get('columns', '?')} columns "
                                             "(Gemini 3.7 Flash; use the page note to flag a misclassified page)"),
                             ('Vision OCR sorter', kinds.get(r['id'], 'not run'))]
        key['build'] = hashlib.sha256(json.dumps(items, sort_keys=True).encode()).hexdigest()[:12]
        return items, key

    G.build = build
    try:
        G.cmd_sheet(a)
    finally:
        G.build = base_build
    f = OUT / 'sheet' / 'index.html'
    html = f.read_text()
    html = html.replace('W46 owner set: disputed words', 'W46 photographed newspapers: disputed words')
    html = html.replace('owner-set-grow-answers.json', 'newspaper-photo-truth-answers.json')
    html = html.replace(
        ' Below them, grey and dashed, are places where a third reader matched one\n'
        'of the two exactly: those are settled 2 to 1 and only listed, with the reading they take; nothing to do unless one\n'
        'is wrong, and then a note on it says so.', '')
    html = html.replace(' 0 pages are new to\nyou and ask one more thing first: does the page have text?', '')
    f.write_text(html)


# ---------------------------------------------------------------- the student packet (owner, 2026-12-04)

HANDOFF = REH / 'newspaper-photo-truth' / 'student-handoff'   # the item's private handoff folder
STUDENT_MINUTES = '2 to 2.5 hours'
STUDENT_TEMPLATES = HERE / 'newspaper_student'
STUDENT_HANDOFF = """Photographed newspaper review · Owner handoff

Share {zip} privately with the student. The packet contains all {pages} photographs.
Ask them to extract the whole folder to Desktop or Documents, then open
00_READ_ME_FIRST.html for the instructions and worked examples. The assignment
opens in START_HERE.html and works offline. Allow {minutes} in all.

Ask them to click Save Backup File at the end of every sitting and return only
the newest {answers} privately when finished. Keep the photographs, review
materials and returned answers private.

Owner follow-up after the answers arrive
The answers carry the frozen build {build} and match sheet/key.json. The review
covers all {pages} pages. Follow the resume procedure in
execution-plans/items/W46.newspaper-photo-truth.md to widen the current fold
scope and apply notes and exclusions before scoring. The frozen sheet is in:
  {cache}/sheet/
"""


def student_page_fields(fields):
    """Keep unasked page details visible without exposing the reading tools."""
    labels = {
        'folder tags': 'Existing archive labels',
        'kind of writing': 'Kind of writing',
        'mostly a table or form': 'Mostly a table or form',
        'language': 'Language',
        'image': 'Photograph source',
        'has text': 'Amount of text',
        'screened as': 'Page type and column count',
        'Vision OCR sorter': 'Second page-type estimate',
    }
    values = {
        'JPEG original': 'Original photograph',
        "the PDF's image (no original found)": 'Copy of the photograph',
        'a page of text (your answer of 11 Nov)': 'A page of text',
        'not run': 'No estimate',
        '?': 'Unknown',
    }
    ratings = {'P7': 'Unrated', **{f'P{i + 7}': f'{i}-star rating' for i in range(1, 4)}}
    for label, value in fields:
        if label == 'screened as':
            value = value.split(' (', 1)[0].replace('1 columns', '1 column')
        if label == 'folder tags':
            value = ', '.join(ratings.get(tag, tag) for tag in value.split(', '))
        yield labels[label], values.get(value, value)


def student_pack(reader: str = 's1') -> Path:
    """Package the frozen sheet's questions and photos with an offline student interface."""
    if not re.fullmatch(r'[a-z0-9][a-z0-9-]{0,30}', reader):
        raise ValueError('reader must be a short lower-case label')
    sheet = OUT / 'sheet'
    html = (sheet / 'index.html').read_text(encoding='utf-8')
    key = json.loads((sheet / 'key.json').read_text(encoding='utf-8'))
    anchor = '\nconst items='
    if html.count(anchor) != 1:
        raise ValueError('The sheet template changed: expected one frozen item list')
    source = html.split(anchor, 1)[1]
    items, end = json.JSONDecoder().raw_decode(source)
    build = key['build']
    if (not re.fullmatch(r'[0-9a-f]{12}', build)
            or not source[end:].startswith(f";const BUILD='{build}';")
            or sh256(json.dumps(items, sort_keys=True))[:12] != build):
        raise ValueError('The sheet and its key are not the same build')
    if not items or [page['page'] for page in items] != list(key['pages']):
        raise ValueError('The sheet pages differ from its key')

    name = f'newspaper-review-{reader}'
    answers = f'newspaper-photo-truth-answers-{reader}.json'
    files = {}
    for page in items:
        page_id = page['page']
        image = re.fullmatch(r'\.\./prep/([0-9a-f]+\.jpg)', page['img'])
        if not image or not re.fullmatch(r'[a-z0-9]+', page_id):
            raise ValueError('The sheet has an unexpected image path or page name')
        if {place['id'] for place in page['places']} != key['pages'][page_id]['places'].keys():
            raise ValueError('The sheet questions differ from its key')
        page['img'] = f'support_files/photos/{page_id}.jpg'
        page['fields'] = list(student_page_fields(page['fields']))
        files[page['img']] = (OUT / 'prep' / image[1]).read_bytes()

    def template(filename):
        return (STUDENT_TEMPLATES / filename).read_text(encoding='utf-8').strip()

    for source, target in [('read_me.html', '00_READ_ME_FIRST.html'), ('start_here.html', 'START_HERE.html')]:
        guide = source == 'read_me.html'
        help_group = '' if guide else ' name="review-help"'
        replacements = {
            'WHY': template('why.html').replace('@@HELP_GROUP@@', help_group),
            'HOW': template('how.html').replace('@@HELP_GROUP@@', help_group),
            'RULES': template('rules.html').replace('@@HELP_GROUP@@', help_group)
            .replace('@@OPEN_RULES@@', 'open' if guide else ''),
            'MINUTES': STUDENT_MINUTES,
            'PAGES': str(len(items)),
            'ANSWERS': answers,
        }
        files[target] = re.sub(r'@@([A-Z_]+)@@', lambda m: replacements[m[1]], template(source)).encode()
    for asset in ('review.css', 'review.js'):
        files[f'support_files/{asset}'] = (STUDENT_TEMPLATES / asset).read_bytes()
    assignment = {'items': items, 'build': build, 'filename': answers,
                  'storageKey': f'w46-newspaper-student-{reader}-{build}'}
    files['support_files/pages.js'] = ('window.assignment = ' + json.dumps(assignment) + ';\n').encode()

    out = HANDOFF / 'packets'
    out.mkdir(parents=True, exist_ok=True)
    zip_path = out / f'{name}.zip'
    with tempfile.TemporaryDirectory(dir=HANDOFF) as staging:
        staged_zip = Path(staging) / zip_path.name
        with zipfile.ZipFile(staged_zip, 'w', zipfile.ZIP_DEFLATED) as archive:
            for path, data in files.items():
                info = zipfile.ZipInfo(f'{name}/{path}', date_time=(2026, 12, 5, 0, 0, 0))
                info.compress_type, info.external_attr = zipfile.ZIP_DEFLATED, 0o600 << 16
                archive.writestr(info, data)
        with zipfile.ZipFile(staged_zip) as archive:
            if archive.testzip() is not None or set(archive.namelist()) != {f'{name}/{path}' for path in files}:
                raise ValueError('The packet did not verify')
        handoff = Path(staging) / 'OWNER-HANDOFF.txt'
        handoff.write_text(STUDENT_HANDOFF.format(zip=f'packets/{name}.zip', build=build, pages=len(items),
                                                 minutes=STUDENT_MINUTES, answers=answers, cache=OUT), encoding='utf-8')
        for path, destination in [(staged_zip, zip_path), (handoff, HANDOFF / handoff.name)]:
            path.chmod(0o600)
            os.replace(path, destination)
    return zip_path


def cmd_student_pack(a):
    print(student_pack(a.reader))


# ---------------------------------------------------------------- the committed result: counts only

def _json(name):
    f = OUT / name
    return json.loads(f.read_text()) if f.exists() else None


def review_inputs(selected, cmp, key):
    ordered = sorted(selected, key=lambda r: r['order'])
    ids = [r['id'] for r in ordered]
    drafted = {p['id']: p for p in cmp['pages']}
    if (len(ids) < REVIEW_PAGES or len(set(ids)) != len(ids)
            or len({r['order'] for r in ordered}) != len(ids)
            or len(drafted) != len(cmp['pages'])
            or set(drafted) & set(cmp['missing'])
            or set(ids) != set(drafted) | set(cmp['missing'])
            or set(drafted) != set(key['pages'])
            or any(key[label] != cmp.get(label) for label in ('a', 'b', 'c'))):
        raise ValueError('Selection, comparison and sheet key must describe the same frozen draw')
    scope = ids[:REVIEW_PAGES]
    fingerprint = sh256(json.dumps([ordered, cmp, key], sort_keys=True))
    return scope, drafted, fingerprint


def scoped_fold(selected, cmp, key, answers, exclusions, notes_reviewed):
    scope, drafted, fingerprint = review_inputs(selected, cmp, key)
    if not set(exclusions) <= set(scope):
        raise ValueError('An exclusion is outside the first four selected pages')
    notes = {name: note for name, note in (answers.get('_notes') or {}).items()
             if note and (name == '_sheet' or name.split('/', 1)[0] in scope)}
    needed = {}
    filtered = {'_build': answers.get('_build'), '_notes': notes}
    for pid in scope:
        if pid not in drafted:
            continue
        page = drafted[pid]
        places = key['pages'][pid]['places']
        disputes = {f'd{i}': i for i, s in enumerate(page['spans']) if 'agreed' not in s}
        controls = {f"c{c['span']}_{c['w0']}": c for c in page['controls']}
        names = disputes.keys() | controls.keys()
        if places.keys() != names or slots_changed(places, disputes, controls):
            raise ValueError(f'{pid}: sheet questions differ from the comparison')
        got = answers.get(pid) or {}
        filtered[pid] = {}
        for name in sorted(names):
            value = got.get(name)
            allowed = {'y'} if name in controls else {'1', '2', 'either'}
            if isinstance(value, str) and (value in allowed or value.startswith('=')):
                filtered[pid][name] = value
        needed[pid] = names
    compared = {**cmp, 'pages': [drafted[pid] for pid in scope if pid in drafted]}
    folded = G.fold(compared, key, filtered)
    pending_notes = bool(notes) and not notes_reviewed
    pages = {}
    for pid in scope:
        row = folded.get(pid)
        if row is None:
            status = 'excluded by owner' if pid in exclusions else 'missing draft'
            pages[pid] = {'status': status, 'reviewed': False, 'counts': {}, 'text': None}
            continue
        reviewed = bool(needed[pid]) and needed[pid] <= filtered[pid].keys()
        if pid in exclusions:
            status = 'excluded by owner'
        elif row['drop']:
            status = row['drop']
        elif not reviewed:
            status = 'answers pending'
        elif pending_notes:
            status = 'notes pending'
        elif not row['text'] or not any(w != '[illegible]' for w in row['text'].split()):
            status = 'no scoreable text'
        else:
            status = 'kept'
        pages[pid] = {**row, 'reviewed': reviewed, 'status': status,
                      'text': row['text'] if status == 'kept' else None}
    return {'scope': scope, 'input_sha256': fingerprint, 'notes_pending': pending_notes,
            'sheet_note': notes.get('_sheet'), 'pages': pages}


def slots_changed(places, disputes, controls):
    return (
        any(places[name] not in ({'span': i, 'options': ['a', 'b']},
                                 {'span': i, 'options': ['b', 'a']}) for name, i in disputes.items())
        or any(places[name] != {**{k: c[k] for k in ('span', 'w0', 'w1')}, 'control': True}
               for name, c in controls.items())
    )


def current_rulings(selected, cmp):
    rulings = _json(SCOPED_RULINGS)
    if rulings is None:
        return None
    key = _json('sheet/key.json')
    if cmp is None or key is None:
        raise ValueError('The frozen comparison and sheet key are required to use scoped rulings')
    scope, _, fingerprint = review_inputs(selected, cmp, key)
    if (rulings['scope'] != scope or rulings['input_sha256'] != fingerprint
            or set(rulings['pages']) != set(scope)):
        raise ValueError('Scoped rulings are stale. Fold the matching owner export again.')
    return rulings


def scoring_references(reader):
    """Return whole-page reference text for a reader independent of the two drafters."""
    cmp = _json('compare.json')
    rulings = current_rulings(G.load_pages(), cmp)
    if not rulings or rulings['notes_pending']:
        raise ValueError('A scoped fold and review of owner notes are required before scoring')
    if reader in (cmp['a'], cmp['b']):
        raise ValueError('Drafting routes may be scored only on owner-ruled spans')
    return {pid: row['text'] for pid, row in rulings['pages'].items()
            if row['status'] == 'kept' and row['reviewed'] and row['text']}


def cmd_fold(a):
    cmp, key = _json('compare.json'), _json('sheet/key.json')
    answers = json.loads(Path(a.answers).read_text())
    result = scoped_fold(G.load_pages(), cmp, key, answers, a.exclude, a.notes_reviewed)
    # A single atomic snapshot replaces all prior scope and text on every export.
    with tempfile.TemporaryDirectory(dir=OUT) as staging:
        path = Path(staging) / SCOPED_RULINGS
        path.write_text(json.dumps(result, ensure_ascii=False, indent=1), encoding='utf-8')
        path.chmod(0o600)
        os.replace(path, OUT / SCOPED_RULINGS)
    print(dict(collections.Counter(row['status'] for row in result['pages'].values())))


def report_lines() -> list[str]:
    """segbench-results/newspaper-photo-truth.md from what the cache holds now. Counts only: no path, name, folder
    or collection (the repo is public and the pages are the owner's). A step not run yet is left out or says so."""
    d, size, cmp = _json('draw.json'), _json('size.json'), _json('compare.json')
    cands = candidates()
    kinds = sorter()
    screens = {r['id']: screened(r) for r in cands}
    chosen = [r for r in G.load_pages() if 'screen' in r]      # before `select`, pages.jsonl holds the candidates
    rul = current_rulings(chosen, cmp)
    words = sorted(r['vision_words'] for r in cands)
    src = collections.Counter(r['source'].split(' (')[0] for r in cands)
    L = ['# W46.newspaper-photo-truth: a small truth set of photographed newspapers', '',
         'Owner review of the pipeline doc, 2026-11-17: no photographed newspaper with truth exists (L9 is 15 scans), '
         'so the staged route on photographed newspapers (W46.layout-photo-newspapers) has nothing to be scored on. '
         'Built by `scripts/segbench/newspaper_photo_truth.py`, which runs `owner_set_grow.py`\'s drafting, sheet and '
         'fold; images, drafts and the sheet stay in the bench cache, since the pages are the owner\'s.', '',
         'The earlier 2,000-page draw had 12 pages flagged as newspaper by the sorter. All 12 had the saved photo '
         'flag. The independent saved kind labels were 10 printed, one typewritten and one handwritten. The '
         'original pilot images are in backup and their PDF map is missing, so this draw uses the Clippings pool.',
         '',
         '## The draw', '',
         f"- Pool: {d['pool']:,} corpus PDFs carrying the owner's Finder tag Clippings, outside the numbered workflow "
         'folders and not tagged Red or Purple.',
         f"- Order: sha256 of a fixed salt and the corpus path. Initial caps were {d['folder_max']} per folder and "
         f"{d['collection_max']} per collection. {d['candidates']} candidates from {len(d['collections'])} collections; "
         f"{len(d['failed'])} passed over as unreadable. Images: " + ', '.join(f'{n} {k}' for k, n in src.most_common())
         + '.',
         f"- Apple Vision words a candidate: median {words[len(words) // 2]}, range {words[0]:,}-{words[-1]:,}."]
    if kinds:
        L.append("- Vision OCR's page sorter (recorded, does not select): " + ', '.join(
            f'{n} {k}' for k, n in collections.Counter(kinds.get(r['id'], 'not run') for r in cands).most_common()) + '.')
    if d.get('topup_caps'):
        fcap, ccap = d['topup_caps']
        L.append(f"- The top-up kept the original candidates in order, exhausted the original caps, then "
                 f"added unseen paths up to {fcap} per folder and {ccap} per collection across the full draw.")
    if size:
        p20, a20 = size['at_printed_rate'][str(TARGET)], size['at_all_rate'][str(TARGET)]
        L += ['', '## The owner\'s time, sized before any draft', '',
              f"At the 96's dispute rate between two drafters ({size['disputes_per_kword_96_printed']} disputed spans a "
              f"1,000 words on printed pages, {size['disputes_per_kword_96']} on all) and the candidates' mean of "
              f"{size['vision_words_mean']} Vision words, {TARGET} pages are about {p20['disputes']}-{a20['disputes']} "
              f"disputes and {p20['minutes']}-{a20['minutes']} owner minutes with {G.CONTROLS} controls. An estimate, "
              're-sized from the drafts before the sheet is offered.']
    if any(screens.values()):
        got = collections.Counter(v['source'] for v in screens.values() if v)
        confirmed = sum((screens[r['id']] or {}).get('source') == 'NEWSPAPER' and camera_original(r)
                        for r in cands)
        L += ['', '## The screen and the set', '',
              f"{SCREENER} through the gateway screened {got.total()} pages and returned " + ', '.join(
                  f'{n} {k.lower()}' for k, n in got.most_common()) + '.',
              f'{confirmed} newspaper classifications have matched iPad camera originals with EXIF timestamps.']
        if unscreened := len(cands) - got.total():
            L.append(f'The number of prepared candidates kept local without screening was {unscreened}.')
        if chosen:
            cols = collections.Counter((r['screen'] or {}).get('columns') for r in chosen)
            agree = sum(1 for r in chosen if kinds.get(r['id']) == 'newspaper')
            L.append(f"The set: the first {len(chosen)} of {confirmed} screened newspapers with matched iPad "
                     f"camera originals and EXIF timestamps, in the hashed order (target {TARGET}). "
                     'Columns by the screen: ' + ', '.join(f'{k}: {n}' for k, n in sorted(cols.items(), key=str)) +
                     f". Vision OCR's sorter calls {agree} of them newspaper.")
            if size:
                selected_words = [r['vision_words'] for r in chosen]
                lo = estimate(selected_words, size['disputes_per_kword_96_printed'])
                hi = estimate(selected_words, size['disputes_per_kword_96'])
                L.append(f"The selected pages had {sum(selected_words):,} Vision words. Before drafting, this "
                         f"projected {lo['disputes']}–{hi['disputes']} disputes and {lo['minutes']}–{hi['minutes']} "
                         f"owner minutes with {G.CONTROLS} controls.")
    if cmp:
        s = G.summary(chosen or cands, cmp['pages'], cmp['missing'])
        L += ['', '## The drafts and the sheet', '',
              f"Drafters, blind: {cmp['a']} and {cmp['b']}, through the gateway. {s['pages']} pages drafted by both "
              f"({s['missing']} missing). {s['words']:,} words; {s['disputes']:,} disputed spans covering "
              f"{s['disputed_words']:,} words; {s['pages_without_dispute']} pages with none; {s['controls']} agreed "
              f"controls. Estimated owner time: about {s['owner_minutes']} minutes.",
              "The sheet compares words after omitting standalone separators ignored by the truth comparison. "
              "The original replies are stored unchanged."]
        filtered = set()
        for row in chosen:
            if row['id'] not in cmp['missing']:
                continue
            for label in (cmp['a'], cmp['b']):
                reply = G.draft_path(label, row)
                if reply.exists() and json.loads(reply.read_text())['meta'].get('finish') == 'content_filter':
                    filtered.add(row['id'])
        if filtered:
            L.append(f"The gateway content filter stopped drafts on {len(filtered)} of the missing pages.")
    if (OUT / 'gateway' / 'calls.jsonl').exists():
        L += ['', f'Gateway spend accounted against the item cap: ${G.spent_usd():.4f}.']
    if cmp and chosen:
        scoped = sorted(chosen, key=lambda r: r['order'])[:REVIEW_PAGES]
        drafted = {p['id'] for p in cmp['pages']}
        reviewed = sum(r['reviewed'] for r in rul['pages'].values()) if rul else 0
        kept = sum(r['status'] == 'kept' for r in rul['pages'].values()) if rul else 0
        L += ['', '## The owner’s review scope', '',
              f"{len(chosen)} pages selected, {len(drafted)} drafted by both readers. The owner requested the first "
              f"{REVIEW_PAGES} selected pages in sample order. Of those, "
              f"{sum(r['id'] in drafted for r in scoped)} have both drafts, {reviewed} have all requested answers "
              f"and {kept} are kept for scoring."]
        if not rul:
            L.append('The private owner answer export has yet to be folded.')
    if rul:
        tot = collections.Counter()
        for r in rul['pages'].values():
            tot.update(r['counts'])
        statuses = collections.Counter(r['status'] for r in rul['pages'].values())
        L.append('Page outcomes: ' + ', '.join(f'{n} {k}' for k, n in sorted(statuses.items())) + '.')
        if tot:
            L.append('Answers within scope: ' + ', '.join(f'{k} {n}' for k, n in sorted(tot.items())) + '.')
        if rul['notes_pending']:
            L.append('Owner notes await review before scoring.')
    L += ['', '## Measurement card', '',
          '- **Truth:** two gateway drafters of different families. On each kept page the owner answered every '
          'dispute and control using a blind sheet boxed from Apple Vision’s word positions. '
          'Only kept pages are eligible for independent whole-page scoring.',
          '- **Selection:** the owner\'s Clippings tag and a salted hash order, capped by folder and collection; no '
          f'tested route and no ABBYY text chose a page. {SCREENER} classifies newspaper content, and EXIF on a '
          'matched iPad original provides camera provenance. The sheet lists the content classification and '
          'the owner can drop a page in a note.',
          '- **Comparison:** a route scored on this set is scored with the same scorer and settings as the 96 '
          '(`ocr_panel_score`) and reported beside them, never pooled. A drafter is scored only on owner-ruled spans.',
          f'- **Noise:** at most {REVIEW_PAGES} photographed pages, and fewer if any are missing or excluded. '
          'Use the actual kept count for a failure check. This sample cannot calibrate a general warning rate.',
          '- **Scope:** photographed clippings in the owner’s collections. Report the 15 L9 scans separately.', '']
    return L


def cmd_report(_):
    RESULTS.write_text('\n'.join(report_lines()))
    print(RESULTS)


def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    sub = ap.add_subparsers(dest='cmd', required=True)
    for name, fn in (('pool', cmd_pool), ('vision', cmd_vision), ('size', cmd_size),
                     ('compare', cmd_compare), ('sheet', cmd_sheet),
                     ('models', G.cmd_models), ('report', cmd_report)):
        sub.add_parser(name).set_defaults(fn=fn)
    draw = sub.add_parser('draw')
    draw.add_argument('--candidates', type=int, default=CANDIDATES)
    draw.add_argument('--top-up', action='store_true', help='allow higher caps after the original capped draw')
    draw.set_defaults(fn=cmd_draw)
    select = sub.add_parser('select')
    select.add_argument('--limit', type=int, help='use only this prefix when it has been fully screened')
    select.set_defaults(fn=cmd_select)
    s = sub.add_parser('screen')
    s.add_argument('--limit', type=int)
    s.add_argument('--concurrency', type=int, choices=(1,), default=1)
    s.set_defaults(fn=cmd_screen)
    d = sub.add_parser('draft')
    d.add_argument('--drafter', required=True, choices=sorted(G.DRAFTERS))
    d.add_argument('--limit', type=int)
    d.add_argument('--concurrency', type=int, choices=(1,), default=1)
    d.set_defaults(fn=cmd_draft)
    f = sub.add_parser('fold')
    f.add_argument('answers')
    f.add_argument('--exclude', action='append', default=[], metavar='PAGE', help='Apply an owner exclusion from the notes')
    f.add_argument('--notes-reviewed', action='store_true', help='Confirm scoped page, place and sheet notes have been applied')
    f.set_defaults(fn=cmd_fold)
    p = sub.add_parser('student-pack', help='the frozen sheet as an offline student ZIP under HANDOFF')
    p.add_argument('--reader', default='s1', help='a short label for this student (storage and export name)')
    p.set_defaults(fn=cmd_student_pack)
    a = ap.parse_args()
    a.fn(a)


if __name__ == '__main__':
    main()
