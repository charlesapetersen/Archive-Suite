"""Collect or score one frozen extension stratum using the signed-in Codex subscription."""
from __future__ import annotations

import argparse
import asyncio
import fcntl
import hashlib
import json
from pathlib import Path
import re
import statistics
import sys
import time

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import common as corpus
import extension_manifest as extension
import ocr_subscription_gpt as sol
from model_sweep_chatgpt import Codex, CollectionStopped
from ocr_panel import PROMPT

RESULTS = Path(__file__).resolve().parents[3] / 'segbench-results' / 'bench-corpus'
RUN = corpus.CACHE / 'extension-v1' / 'routes'
KEY = 'gpt-6.2-sol-low-panel'
WORKERS = 4
E1_PROMPT = """This is one full page of seventeenth-century English letterpress.
Transcribe the main printed text in order, including headings, numbered entries and names
signed in print.
Preserve printed spelling, casing, punctuation and long s (ſ), distinct from f.
Rejoin words split by line wrapping within this page and retain fragments at page edges.
Omit running heads, page numbers, marginal notes, catchwords, printer signatures and imprints.
If a sliver of another leaf appears beside the main page, omit it.
Use [illegible] for unreadable text. Do not translate, modernise, or summarize.

Answer in exactly this form:
KIND: printed
TABLE: no
TEXT:
<the transcription>"""
N10_PROMPT = """Transcribe the main text of this historical Urdu page in Nastaliq.
Read from right to left, proceeding down the page. Include headings and section numbers
inside the main text and any printed form headings in right-to-left order. Omit running
heads, folio numbers, and writing in the outer margins. Keep historical spellings,
numerals and punctuation. Preserve fragments at the page edges. Use [illegible] for
unreadable text. Do not translate, modernise, or add Markdown or commentary.

Answer in exactly this form:
KIND: printed
TABLE: <yes if the page contains a table, otherwise no>
TEXT:
<the transcription>"""
L17_PROMPT = """This is a page from a historical isiXhosa newspaper. Read the text in the newspaper
columns from left to right, completing each column from top to bottom before moving to the next.
Include headlines, notices, and advertisements in the columns, and insert a blank line between columns.
Omit the running title and page number above the columns. Preserve the original spelling, punctuation,
and wording in every language present, including English passages. Rejoin words hyphenated by line
wrapping within each column and retain the partial words at column or page edges. Use [illegible] for
unreadable words. Do not translate, modernise, or summarize. Use no Markdown or commentary.

Answer in exactly this form:
KIND: printed
TABLE: no
TEXT:
<the transcription>"""
L19_PROMPT = """This is one full page from a historical handwritten field diary.
Transcribe the handwriting across the page in reading order. Include the diary's Roman page
heading, dates and legible manuscript additions. The underlying typeset book or newspaper is
scrap paper. Omit its printed words, later foliation, crossed-out words and drawings. If a letter
was retraced, read it once. Preserve original spelling, abbreviations and punctuation. Use
[illegible] for unreadable handwriting. Do not translate, modernise, or summarize. Use no Markdown
or commentary.

Answer in exactly this form:
TEXT:
<the transcription>"""
L21_PROMPT = """This is one full handwritten page from a historical Australian letterbook.
Transcribe the handwriting on this page only. Include dates, headings, addresses, signatures,
short legible crossed-out words, lists and marginal entries. Read the letters in order and keep
any adjacent list of marks, weights and numbers together with its letter. Omit folio numbers,
binding marks and doodles. Preserve the spelling, case, punctuation and line breaks. Use [illegible]
for unreadable words. Do not translate, modernise, or summarize. Use no Markdown or commentary.

Answer in exactly this form:
KIND: handwritten
TABLE: no
TEXT:
<the transcription>"""
L34_PROMPT = """Transcribe this page of a historical Wiradjuri vocabulary with English glosses.
Read the table from top to bottom, giving the left cell before the right cell in each row.
Keep words and their glosses together. Include any headings and notes in their page order.
Omit folio numbers and marks from the binding or adjacent leaf. Preserve historical spellings,
diacritics and punctuation. Mark unreadable words [illegible] and indicate crossed-out writing
in brackets when the words cannot be read. Do not translate, modernize, or summarize.
Use no Markdown or commentary.

Answer in exactly this form:
KIND: handwritten
TABLE: yes
TEXT:
<the transcription>"""
L27_PROMPT = """This is a full page from a Swedish-language book printed in Helsinki in 1923.
Transcribe the main text in reading order, including headings, quotations and verse. Put footnotes
after the body. Omit folios, printer signatures, decorative rules and footnote markers.
Preserve the printed spelling, case and punctuation, including in quotations in other languages.
Join words split by line wrapping within the page and retain fragments at the page edges.
Use [illegible] for unreadable words. Do not translate, modernise or summarize. Use no Markdown or commentary.

Answer in exactly this form:
KIND: printed
TABLE: no
TEXT:
<the transcription>"""
E17_PROMPT = """This is a full printed page from a historical Swahili book.
Transcribe the Swahili body in printed order, including section headings, inset verse and riddles.
Keep the printed spelling, case and punctuation, and retain visible fragments of words split across pages.
Omit running heads, folio numbers and digitization marks.
Use [illegible] for unreadable words. Do not translate, modernise, or summarize. Use no Markdown or commentary.

Answer in exactly this form:
KIND: printed
TABLE: no
TEXT:
<the transcription>"""
E16_PROMPT = """This is a full page from an Indonesian newspaper.
Transcribe the newspaper articles in their printed reading order. Keep each article's heading and body together.
Omit the newspaper masthead, date and page furniture, advertisements, and captions attached to images.
Keep the original spelling, capitalisation and punctuation. Join words hyphenated across a print line break.
Use [illegible] for unreadable words. Do not translate, modernise, or summarize. Use no Markdown or commentary.

Answer in exactly this form:
KIND: printed
TABLE: no
TEXT:
<the transcription>"""


N22_PROMPT = """This is a full scanned page from a historical Gujarati book.
Transcribe the main printed text in Gujarati, preserving the original spelling, punctuation and Gujarati digits.
Keep headings that appear within the main text. Omit running heads, folio numbers, and the scan watermark.
Use [illegible] for unreadable words. Do not translate, modernise, or summarize. Use no Markdown or commentary.

Answer in exactly this form:
KIND: printed
TABLE: no
TEXT:
<the transcription>"""
N14_PROMPT = """This is one full folio side of a historical handwritten Ge’ez manuscript.
Transcribe the main text in Ethiopic script. Read the left column from top to bottom, then the right column.
Include red headings and letters within the main text. Preserve historical spelling, Ethiopic numerals,
word separators and punctuation. Omit marginal notes, folio labels and modern marks.
Use [illegible] for unreadable text. Do not translate, modernise, or summarize. Use no Markdown or commentary.

Answer in exactly this form:
KIND: handwritten
TABLE: no
TEXT:
<the transcription>"""
E11_PROMPT = """This is a full page of historical Western Yiddish printed in Vaybertaytsh.
Read each line from right to left, in top-to-bottom order. Return Unicode Hebrew-script text in logical
reading order. Preserve the printed historical spelling, visible letter marks, punctuation and numerals.
Include running titles, folio numbers, large section markers and the catchword at the foot of the page.
Read an enlarged section marker before the paragraph it introduces. Use [illegible] for unreadable text.
Do not translate, modernise, or summarize. Use no Markdown or commentary.

Answer in exactly this form:
KIND: printed
TABLE: no
TEXT:
<the transcription>"""
L16_PROMPT = """This is a folio side of a historical Nahuatl census or land record. Read the main
handwritten body in order. Include headings, personal names, and counts beside each census entry.
Skip archival seals, folio numbers, marginal annotations, and pictographs. Read what appears on this
side, including any partial words at the page boundaries. Preserve historical spelling, letter
forms, punctuation, and line breaks as closely as you can. Use [illegible] for unreadable text.
Do not supply missing text, translate, modernise, or summarize. Use no Markdown or commentary.

Answer in exactly this form:
KIND: handwritten
TABLE: no
TEXT:
<the transcription>"""
N29_PROMPT = """This is a full page of an 1868 book printed in Malayalam. Transcribe the main text,
including section headings and any printed footnotes, in reading order. Put footnotes after the
main text. Omit folio numbers, printer's marks and the symbols that link footnotes to the text.
Keep the original spelling, Malayalam numerals and punctuation. Join words split by line wrapping
within the page, and retain partial words at the page edges. Use [illegible] for unreadable text.
Do not translate, modernise or summarize. Use no Markdown or commentary.

Answer in exactly this form:
KIND: printed
TABLE: no
TEXT:
<the transcription>"""
N30_PROMPT = """This is a full page from a historical book of folk tales printed in Odia.
Transcribe the main text in Odia, including in-body headings and verse. Put any printed footnotes
after the main text. Omit running headers, page numbers, decorative rules, footnote markers,
and the digitization watermark. Keep the original spelling, punctuation and Odia numerals.
Join words split by line wrapping within the page and retain partial words at the page edges.
Use [illegible] for unreadable words. Do not translate, modernise or summarize. Use no Markdown or commentary.

Answer in exactly this form:
KIND: printed
TABLE: no
TEXT:
<the transcription>"""
N31_PROMPT = """This is a full page from a 1920 historical book printed in Kannada.
Transcribe the main text in reading order, including in-body headings, verse, footnotes and quotations
in whatever language is printed. Omit running headers, page numbers and decorative rules. Keep the
original spelling, punctuation and Kannada numerals. Rejoin words split by a printed line break
within the page and retain partial words at the page edges. Use [illegible] for unreadable words.
Do not translate, modernise or summarize. Use no Markdown or commentary.

Answer in exactly this form:
KIND: printed
TABLE: no
TEXT:
<the transcription>"""
N32_PROMPT = """This is a full page from a historical book printed in Telugu in 1916.
Transcribe the main text in reading order. Include in-body headings, numbered entries and terms
in whatever language is printed. Omit running headers, folio numbers and printer's marks.
Keep the historical spelling, punctuation and printed numerals. Rejoin words split by line
wrapping within the page and retain partial words at page boundaries. Use [illegible] for unreadable
words. Do not translate, modernise or summarize. Use no Markdown or commentary.

Answer in exactly this form:
KIND: printed
TABLE: no
TEXT:
<the transcription>"""
N33_PROMPT = """This is a full page from a historical book printed in Gurmukhi in Lahore in 1896.
Transcribe the main text in Gurmukhi in reading order. Include in-body headings and verse. Omit
running folios, decorative rules, and library marks. Keep historical spelling, punctuation and numerals.
Rejoin words split by line wrapping within the page and retain partial words at page boundaries.
Use [illegible] for unreadable words. Do not translate, modernise, transliterate, or summarize.
Use no Markdown or commentary.

Answer in exactly this form:
KIND: printed
TABLE: no
TEXT:
<the transcription>"""
N34_PROMPT = """This is a full page of a nineteenth-century book printed in Welsh.
Transcribe the main text in reading order, including headings and quotations within the body.
Omit running heads, page numbers, printer's signatures and digitization marks. Preserve
historical Welsh spelling, diacritics, capitalization and punctuation. Rejoin words split by a printed line break within
the page and retain partial words at page boundaries. Use [illegible] for unreadable words.
Do not translate, modernise or summarize. Use no Markdown or commentary.

Answer in exactly this form:
KIND: printed
TABLE: no
TEXT:
<the transcription>"""
N26_PROMPT = """This is a full page from a 1919 book printed in Sahidic Coptic.
Transcribe the Coptic body, reading the left column from top to bottom and then the right column.
Keep Coptic letters, case, punctuation, abbreviations and supralinear marks. Use spaces between
orthographic word groups. Rejoin a group split across a line or column on this page, and retain
any partial group at the page boundary. Omit the page number, folio label, line and verse numbers
outside the body, footnotes and printer marks. Use [illegible] where the print cannot be read.
Do not translate, expand abbreviations or normalize the spelling. Use no Markdown or commentary.

Answer in exactly this form:
KIND: printed
TABLE: no
TEXT:
<the transcription>"""
N35_PROMPT = """This is one page of an early Cyrillic manuscript in Old Church Slavonic.
Transcribe only the main column in reading order. Use early Cyrillic Unicode letters such as ѣ,
ѧ, ѩ, ѫ, ѭ, ꙗ, ꙑ, ꙁ, ѥ, і and ѵ where they occur. Use lowercase throughout.
Preserve the spelling and use a middle dot for a written point.
Use ordinary word spaces, join words broken across lines on this page, and keep partial words at
page boundaries. Use the forms оу for the two-letter uk and ꙋ for the single-letter uk.
Omit supralinear marks, editorial hyphens, marginal writing and later folio numbers.
Keep the letters of abbreviations unexpanded. Use [illegible] for unreadable words.
Do not translate, modernize or fill in missing text. Use no Markdown or commentary.

Answer in exactly this form:
KIND: handwritten
TABLE: no
TEXT:
<the transcription>"""
N36_PROMPT = """This is one full folio side of an early sixth-century Gospel manuscript in Gothic.
Transcribe the main column in reading order using Unicode Gothic letters (𐌰, 𐌱, 𐌲 and so on).
Include gold and silver writing in the main column. Insert ordinary word spaces. Join words
split across lines on this side and retain partial words at the boundaries. Keep the written
spelling and abbreviated letters, and use a middle dot for a written single point. Omit marks
above the letters, the marginal numbers, the arches and canon tables at the foot, and modern
facsimile labels. Use [illegible] where the manuscript cannot be read. Do not supply missing
letters, translate, or transliterate. Use no Markdown or commentary.

Answer in exactly this form:
KIND: handwritten
TABLE: no
TEXT:
<the transcription>"""
N37_PROMPT = """This photograph shows two sides of Balinese palm leaves. Transcribe the body on the upper strip,
then the lower strip, in Unicode Balinese script (Aksara Bali). For each strip read four full lines,
following each line across the central binding hole. Join the four lines of each strip without
adding spaces and put a single newline between strips. Keep original signs, marks and punctuation.
Omit written folio numbers at the far left and the modern printed cards. Use [illegible] for unreadable
passages. Do not translate, transliterate, modernize, or add Markdown or commentary.

Answer in exactly this form:
KIND: handwritten
TABLE: no
TEXT:
<the transcription>"""
N38_PROMPT = """Transcribe this historical Sri Lankan legislative page in the original Sinhala script.
Read in printed order, including the running title, any page number, section numbers,
margin headings beside their associated text, and footnotes. Keep spelling and punctuation.
Use [illegible] where text cannot be read. Do not translate, transliterate, modernize, or
add Markdown or commentary.

Answer in exactly this form:
KIND: printed
TABLE: no
TEXT:
<the transcription>"""
N39_PROMPT = """Transcribe the body of this historical Tagalog print page in reading order.
Include section headings and inset quotations. Omit folio numbers, printer signatures, footnotes
and their callouts, and decorative rules. Preserve the printed spelling, case, punctuation and
diacritics. Join words split by line wrapping within the page and keep fragments at page edges.
Use [illegible] for unreadable words. Do not translate, modernize, or add Markdown or commentary.

Answer in exactly this form:
KIND: printed
TABLE: no
TEXT:
<the transcription>"""
N40_PROMPT = """Transcribe the main handwritten column of this Maghrebi Arabic manuscript page.
Read each line from right to left, in top-to-bottom order. Preserve historical spelling, written
numerals, punctuation, and visible vowel marks. Include headings and verse inside the main column.
Omit marginal notes, folio numbers and the catchword beneath the text. Use [illegible] for unreadable
words. Do not translate, modernise, summarize, or add Markdown or commentary.

Answer in exactly this form:
KIND: handwritten
TABLE: no
TEXT:
<the transcription>"""
N45_PROMPT = """Transcribe the handwritten column on this page of Wolof Ajami poetry.
Read the lines from top to bottom, keeping the original Arabic-script letters, vowel marks and punctuation.
Keep handwritten numerals, catchwords, and Arabic phrases. Omit text on the photograph's color target or ruler.
Keep the original spelling, including distinctive Wolof Ajami letters.
Use [illegible] for unreadable words. Do not transliterate, translate, or add Markdown or commentary.

Answer in exactly this form:
KIND: handwritten
TABLE: no
TEXT:
<the transcription>"""
N12_PROMPT = """Transcribe this historical Vietnamese Quốc ngữ print page in reading order.
Read the body columns from left to right and top to bottom within each column.
Include printed chapter labels and headings. Omit page numbers, running rules,
illustrations, their captions and digitization marks. Preserve original spelling,
punctuation and diacritics.
Join words broken by line wrapping on this page while preserving printed compound
hyphens and fragments at page edges. Use [illegible] for unreadable words.
Do not translate, modernise, or summarize. Use no Markdown or commentary.

Answer in exactly this form:
KIND: printed
TABLE: no
TEXT:
<the transcription>"""

E2_PROMPT = """This is one full page of historical English letterpress. Transcribe the printed
text in reading order, including headings, notices, list entries, printed signatures,
and the imprint. Read each newspaper column from top to bottom before moving to the next.
For a table, transcribe all printed cells from left to right, completing each row in order.
Preserve spelling and punctuation. Write the historical long s as ordinary s.
Join words hyphenated only by a line break. Omit later handwriting, library markings,
and scan targets. Use [illegible] for unreadable text. Use no Markdown or commentary.

Answer in exactly this form:
KIND: printed
TABLE: <yes if the page contains a table, otherwise no>
TEXT:
<the transcription>"""

L14_PROMPT = """Transcribe this printed Hawaiian-language page from the Fornander Collection.
Read the body and section headings in printed order. Omit running titles, page numbers,
footnotes, printer signatures and digitization marks. Keep spelling and punctuation as printed.
Join words split by typographic hyphenation within the page. Keep visible fragments of words
split across pages, including a printed hyphen at the end of the page.
Use [illegible] for unreadable words. Do not translate, modernize, or add Markdown or commentary.

Answer in exactly this form:
KIND: printed
TABLE: no
TEXT:
<the transcription>"""

PROMPTS = {'E1': E1_PROMPT, 'E2': E2_PROMPT, 'L14': L14_PROMPT,
           'E11': E11_PROMPT, 'E16': E16_PROMPT, 'E17': E17_PROMPT, 'L16': L16_PROMPT,
           'L17': L17_PROMPT, 'L19': L19_PROMPT, 'L21': L21_PROMPT, 'L27': L27_PROMPT, 'L34': L34_PROMPT,
           'N10': N10_PROMPT, 'N12': N12_PROMPT, 'N14': N14_PROMPT, 'N22': N22_PROMPT, 'N26': N26_PROMPT,
           'N29': N29_PROMPT, 'N30': N30_PROMPT,
           'N31': N31_PROMPT, 'N32': N32_PROMPT, 'N33': N33_PROMPT, 'N34': N34_PROMPT,
           'N35': N35_PROMPT, 'N36': N36_PROMPT, 'N37': N37_PROMPT, 'N38': N38_PROMPT,
           'N39': N39_PROMPT, 'N40': N40_PROMPT, 'N45': N45_PROMPT}
SETTINGS = {'E1': 'Early modern English main text prompt, low effort',
            'E2': 'English letterpress notices and reports prompt, low effort',
            'L14': 'Historical Hawaiian body text prompt, low effort',
            'E11': 'Western Yiddish print prompt, low effort', 'E16': 'Newspaper articles prompt, low effort',
            'E17': 'Historical Swahili body text prompt, low effort',
            'L27': 'Historical Swedish body text and footnotes prompt, low effort',
            'L16': 'Nahuatl census and land records prompt, low effort',
            'L17': 'isiXhosa newspaper column prompt, low effort',
            'L19': 'Handwritten diary overtext prompt, low effort',
            'L21': 'Australian handwritten letterbook prompt, low effort',
            'L34': 'Handwritten Wiradjuri vocabulary table prompt, low effort',
            'N10': 'Historical Urdu Nastaliq main text prompt, low effort',
            'N12': 'Historical Vietnamese survey column prompt, low effort',
            'N14': 'Ge’ez manuscript prompt, low effort',
            'N22': 'Gujarati body text prompt, low effort',
            'N26': 'Sahidic Coptic body columns prompt, low effort',
            'N29': 'Malayalam body text and footnotes prompt, low effort',
            'N30': 'Odia body text and footnotes prompt, low effort',
            'N31': 'Kannada body text and quotations prompt, low effort',
            'N32': 'Telugu body text and headings prompt, low effort',
            'N33': 'Gurmukhi body text and verse prompt, low effort',
            'N34': 'Welsh body text and headings prompt, low effort',
            'N35': 'Old Church Slavonic main column prompt, low effort',
            'N36': 'Gothic manuscript main column prompt, low effort',
            'N37': 'Balinese palm-leaf body text prompt, low effort',
            'N38': 'Sinhala legislative page prompt, low effort',
            'N39': 'Historical Tagalog civic history prompt, low effort',
            'N40': 'Maghrebi Arabic main column prompt, low effort',
            'N45': 'Wolof Ajami manuscript prompt, low effort'}
ETHIOPIC_PUNCTUATION = re.compile(r'[\u1360-\u1368]+')
ETHIOPIC_LINE_WRAP = re.compile(r'(?<=[\u1200-\u135a])[^\S\n]*\n[^\S\n]*(?=[\u1200-\u135a])')


def extension_pages(stratum, root=None, manifest=RESULTS / extension.NAME):
    root = root if root is not None else extension.kept_root() / stratum
    for row in extension.read(manifest, corpus.read_jsonl(RESULTS / 'manifest.jsonl')):
        if row['stratum'] == stratum:
            stem = f"{row['source']}__{row['page_id']}"
            is_jpeg = stratum in ('E1', 'E2', 'E3', 'E5', 'E11', 'E13', 'E16', 'E18', 'L15', 'L16', 'L19', 'L34',
                                   'N10', 'N14', 'N22', 'N40', 'N48')
            suffix = '.jpg' if is_jpeg else '.png'
            yield row, root / f'{stem}{suffix}', root / f'{stem}.txt'


def frozen_pages(stratum, root=None, manifest=RESULTS / extension.NAME):
    rows = list(extension_pages(stratum, root, manifest))
    # extension.read already requires the complete reviewed digest for every selected draw.
    if len(rows) < extension.gt.MIN_PAGES or len({(row['source'], row['page_id']) for row, _, _ in rows}) != len(rows):
        raise SystemExit(f'Expected a full draw of distinct frozen {stratum} pages.')
    for row, image, truth in rows:
        for path, key in ((image, 'image_sha256'), (truth, 'truth_sha256')):
            if hashlib.sha256(path.read_bytes()).hexdigest() != row[key]:
                raise SystemExit(f'Frozen {stratum} {key} differs for {row["page_id"]}.')
    return rows


def receipt(cache, row, image):
    return cache / f'{image.stem}.json', {'sha256': row['image_sha256']}


async def run(rows, stratum, cache):
    prompt = PROMPTS.get(stratum, PROMPT)
    cache.mkdir(parents=True, exist_ok=True, mode=0o700)
    with (cache / 'collect.lock').open('a+') as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise CollectionStopped(f'A {stratum} Sol collector is already running.') from None
        pending = []
        for row, image, _ in rows:
            dest, job = receipt(cache, row, image)
            if dest.is_file():
                sol.saved_reply(dest, sol.fingerprint(prompt, job))
            else:
                pending.append((job, (dest, image)))
        print(f'{len(rows) - len(pending)}/{len(rows)} {stratum} receipts verified.', flush=True)
        if not pending:
            return
        env = sol.subscribe()

        def read(job, paths):
            dest, image = paths
            try:
                duration = sol.collect_image(dest, job, image, prompt, env, included_only=True, scratch=cache)
            except SystemExit as error:
                raise CollectionStopped(str(error)) from None
            print(f'{dest.stem}: saved reply, {duration:.1f} s', flush=True)

        started = time.monotonic()
        async with Codex() as guard:
            await guard.verify_models((sol.MODEL,))
            for start in range(0, len(pending), WORKERS):
                limits = await guard.rpc('account/rateLimits/read', {})
                snapshots = [limits['rateLimits'], *(limits.get('rateLimitsByLimitId') or {}).values()]
                if any(window['usedPercent'] >= 75
                       for snapshot in snapshots for key in ('primary', 'secondary')
                       if (window := snapshot.get(key)) and window['windowDurationMins'] == 10080
                       and (window.get('resetsAt') or float('inf')) > time.time()):
                    raise CollectionStopped(f'{stratum} Sol paused at the 75% weekly usage guard.')
                await sol.collect_batch(guard, read, pending[start:start + WORKERS], WORKERS)
        print(f'{stratum} collection finished in {time.monotonic() - started:.1f} s.', flush=True)


def report(rows, stratum, cache):
    import ocr_panel_score as score

    stem = f'ext-{stratum.lower()}-gpt-6.2-sol'
    prompt = PROMPTS.get(stratum, PROMPT)
    scored, receipts = [], []
    for row, image, truth in rows:
        dest, job = receipt(cache, row, image)
        if not dest.is_file():
            raise SystemExit(f'Complete the {len(rows)}-page cache before publishing an aggregate.')
        reply = sol.saved_reply(dest, sol.fingerprint(prompt, job))
        receipts.append(reply)
        if stratum == 'L19':
            # The diary prompt requests transcription only, without classification headers.
            raw = (reply.get('raw') or '').strip()
            text = raw.removeprefix('TEXT:').strip() if raw.startswith('TEXT:') else ''
        else:
            text = (sol.gateway.G.parsed(reply) or {}).get('text') or ''
        joined = ''.join(text.split())
        page = row['page_id']
        reference = truth.read_text()
        metrics = score.score(reference, text, 'extension-v1')
        if stratum == 'N14':
            # Ethiopic word separators can replace whitespace, and a written line can split a word.
            word_metrics = score.score(ETHIOPIC_PUNCTUATION.sub(' ', reference),
                                       ETHIOPIC_PUNCTUATION.sub(' ', ETHIOPIC_LINE_WRAP.sub('', text)),
                                       'extension-v1')
            for field in ('word_f1', 'words', 'hyp_words', 'missed', 'added'):
                metrics[field] = word_metrics[field]
        scored.append({'page': page, 'ok': bool(text), 'chars': len(joined),
                       'terms': 0,
                       **metrics})
    result = score.aggregate(scored)
    times = [reply['seconds'] for reply in receipts]
    setting = SETTINGS.get(stratum, 'Panel prompt, low effort')
    row = {'stratum': stratum, 'reader': 'GPT-6.2 Sol (Codex subscription)',
           'setting': setting, 'pages': result['n'], 'with_text': result['ok'],
           'nes': result['nes'], 'word_f1': result['word_f1'],
           'chars_read': sum(page['chars'] for page in scored),
           'truth_chars': sum(row['truth_chars'] for row, _, _ in rows),
           'terms_found': 0, 'terms': 0}
    speed = {'read': len(receipts), 'failed': len(rows) - result['ok'], 'median_s': statistics.median(times),
             'total_min': round(sum(times) / 60, 1),
             'output_tokens': sum((reply['usage'] or {}).get('output_tokens', 0) for reply in receipts)}
    fields = ('page', 'ok', 'chars', 'nes', 'word_f1', 'terms')
    out = {'report': f'bench-corpus/{stem}.md', 'rows': [row], 'speed': speed,
           'pages': {KEY: [{field: page[field] for field in fields} for page in scored]}}
    (RESULTS / f'{stem}.json').write_text(json.dumps(out, indent=1) + '\n')
    print(json.dumps({'row': row, 'speed': speed}))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('command', choices=('run', 'report'))
    parser.add_argument('--stratum',
                        required=True, choices=sorted(extension.gt.review_record()['strata']))
    parser.add_argument('--stage-root', type=Path, help='Use pages/ and receipts/ in a scratch directory.')
    args = parser.parse_args()
    if sol.MODEL != 'gpt-6.2-sol' or sol.EFFORT != 'low':
        raise SystemExit('This runner requires exact gpt-6.2-sol with low effort.')
    rows = frozen_pages(args.stratum, args.stage_root / 'pages' if args.stage_root else None)
    cache = args.stage_root / 'receipts' if args.stage_root else RUN / KEY / args.stratum
    try:
        if args.command == 'run':
            asyncio.run(run(rows, args.stratum, cache))
        else:
            report(rows, args.stratum, cache)
    except CollectionStopped as error:
        raise SystemExit(str(error)) from None
