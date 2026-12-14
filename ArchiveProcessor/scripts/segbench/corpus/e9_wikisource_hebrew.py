"""Reconstruct E9 from pinned book facsimiles and validated Wikisource revisions."""
import argparse
import json
from pathlib import Path
import re
import subprocess
import unicodedata

import mwparserfromhell
from mwparserfromhell.nodes import Comment, Heading, HTMLEntity, Tag, Template, Text, Wikilink

import common as C

BOOKS = {
    'hut': (
        'Hut ameshulash basheharim.pdf',
        'c5597c739f9329ed66e38f51bfde1cc1351982894af1120c71fc9fa7075384b3',
        'Asher Lemel ha-Levi, Hut ha-Meshulash ba-Shearim (Vienna)',
        '1820', 'Two-column printed book', 'HebrewBooks 30619 via Wikimedia Commons',
        {11: 1039516, 12: 1041324, 51: 1041301},
    ),
    'luzzatto': (
        'ויכוח על חכמת הקבלה.pdf',
        '9e1b0ae4e59ff461eda9d6b0dd841e4ca6f7b18ea2de85eb6ac99d4b453003e6',
        'Samuel David Luzzatto, Vikuah al Hokhmat ha-Kabbalah (Gorizia)',
        '1852', 'Printed book', 'Wikimedia Commons facsimile',
        {2: 857388, 3: 1404429},
    ),
    'bostenay': (
        'Bostenay - Meir Leheman.pdf',
        'b752ae227326593516771a62c6dfe6fde008ac362b7420ffcde5637eac95a85f',
        'Marcus Lehmann, Bustenai (Hebrew edition, Vilna)',
        '1872', 'Printed book', 'National Library of Israel via Wikimedia Commons',
        {46: 823311, 47: 822635},
    ),
    'tapuah': (
        'Sefer ha-Tapuah Lemberg 1873.pdf',
        '7ebd12470210642769aba59e45b2bed1372ce316f0ec205a631120948c5d0b36',
        'Sefer ha-Tapuah / Hatapuach, trans. Abraham ben Chasdai and J. Musen (Lemberg)',
        '1873', 'Hebrew–German printed book', 'Teach It to Me facsimile via Wikimedia Commons',
        {1: 2964839, 2: 2964842, 3: 2964843, 4: 2964537, 5: 2964538, 6: 2964539, 21: 2964511},
    ),
    'buber': (
        'Salomon Buber. Sifre de-agadeta al megilat Ester.1886.pdf',
        '6193c4f5ad0e4a8178005317957c09aef8b33038f9d7b5207de1c00be81cd16a',
        'Solomon Buber, Sifre de-Agadeta al Megilat Ester (Vilna)',
        '1886', 'Printed book', 'University of Toronto / Internet Archive via Wikimedia Commons',
        {136: 763704},
    ),
    'dorot': (
        "ספר דורות הראשונים א'.pdf",
        '1aa3db0ef9b3395ecc0b77491f73e62a2aa24c6671c5b2d91ee02de8f8c387e7',
        'Isaac Halevy, Dorot ha-Rishonim, part I, vol. III (Frankfurt am Main)',
        '1906', 'Printed book', 'HebrewBooks facsimile of the 1906 printing via Hebrew Wikisource',
        {6: 3096255, 7: 1454221, 8: 2948360, 9: 2948670, 10: 2948666},
    ),
    'hyman-i': (
        'Aaron Hyman. Toldoth Tannaim veAmoraim. I. 1910.pdf',
        'bb271ae9e12a1a6774dcfe4dd58914aeb9541a5e6c5f2662336f13d2dbad31d4',
        "Aaron Hyman, Toldot Tannaim ve-Amora'im, vol. I (London)",
        '1910', 'Two-column printed book', 'HebrewBooks via Wikimedia Commons',
        {32: 2842368, 33: 974184, 34: 979802, 35: 974186, 36: 974187, 73: 2857508,
         353: 2808707, 407: 2842486, 444: 2811259},
    ),
    'hyman-iii': (
        'Aaron Hyman. Toldoth Tannaim veAmoraim. III. 1910.pdf',
        '4ae5fb323fc7d5d9fe1c7b94f90592db85d70db1f5f060dfed601526e24e8da4',
        "Aaron Hyman, Toldot Tannaim ve-Amora'im, vol. III (London)",
        '1910', 'Two-column printed book', 'HebrewBooks via Wikimedia Commons',
        {251: 2928855},
    ),
    'romanelli': (
        'משא בערב.pdf',
        '1a268a3e6bdf31cf5468e8581c96dd8c96ab772a67b0931c92dea20f156e1225',
        "Samuel Romanelli, Massa ba-Arav (Traklin, Warsaw)",
        '1926', 'Printed book', 'National Library of Israel via Wikimedia Commons',
        {7: 2957095, 9: 857418, 10: 857397, 11: 857398, 15: 857402, 17: 857404,
         18: 857405, 19: 857406, 20: 857408, 21: 857409},
    ),
}
GERMAN_PAGES = {1: 4661195, 2: 4661184, 3: 4661178, 4: 4661179, 5: 4661180, 6: 4661181,
                21: 4661356}
CONVENTION = (
    'Validated Wikisource text in reading order, right column before left. Preserve published spelling, '
    'points and original textual notes. Omit Wiki apparatus, decoration, stamps and scanning marks. '
    'Score with extension-v1.'
)
CONTAMINATION = (
    'CHURRO-DS pinned release: source IDs, related-language text and dev/test images checked. '
    'See the E9 freeze audit for coverage and matches.'
)
# Printed headers and folios missing or rearranged in the page transcriptions.
HEADERS = {
    'hut-011': 'חוט לפרשת בראשית המשולש', 'hut-012': 'חוט לפרשת בראשית המשולש ב',
    'hut-051': 'חוט לפרשת מקץ המשולש',
    'hyman-i-032': 'אבא. 1', 'hyman-i-033': 'ר׳ אבא. 2', 'hyman-i-034': 'ר׳ אבא. 3',
    'hyman-i-035': 'ר׳ אבא. 4', 'hyman-i-036': 'ר׳ אבא. 5',
    'hyman-i-073': 'ר׳ אבא בר איבו—אבא בר הונא 42',
    'hyman-i-353': 'גניבא—ר׳ דוסא 322', 'hyman-i-407': 'המדורי—רב המנונא א) 376',
    'hyman-i-444': 'חוני הקטן—ר׳ חנינא דברת חוורן 413',
    'hyman-iii-251': 'רבה בר שילא—רבה בר שימי ב) 1084',
    'romanelli-017': 'משא בערב', 'romanelli-018': 'שמואל רומאנילי ד',
    'romanelli-019': 'משא בערב ה', 'romanelli-020': 'שמואל רומאנילי ו',
    'romanelli-021': 'משא בערב ז',
    'bostenay-046': '– 42 –', 'bostenay-047': '– 43 –',
    'dorot-009': 'הורדוס האדומי וממשלתו בארץ יהודה 4',
    'dorot-010': 'הורדוס האדומי וממשלתו בארץ יהודה 5',
}
FORMAT_FIRST = {
    'ג', 'ק', 'קטן', 'גדול', 'קיצור', 'ב', 'רווח בין אותיות', 'שוליים', 'שולייםלמטה', 'SperrSchrift',
}
BLOCK_FIRST = {'מרכז', 'מ', 'צ'}
SKIP_TEMPLATES = {
    'Iwpage', 'Seitenstatus2', 'Zitierempfehlung', 'מיספור עברי', 'מיספור עברי-סוף', 'PRZU',
}
# The linked citations in this revision include page/verse detail added by the wiki.
LUZZATTO_CITATIONS = {
    'ערובין': '(ערובין ס״ה)', 'עבודה זרה': '(עבודה זרה ג׳ וחגיגה י״ב)',
    'מנחות': '(מנחות ק״י)', 'סנהדרין': '(סנהדרין צ״ב)', 'קהלת': '', 'דברים': '',
}


def read_reference(path, title, revision, page_id):
    receipt = json.loads(path.read_bytes())
    pinned, = receipt['revisions']
    if receipt['title'] != title or pinned['revid'] != revision:
        raise ValueError(f'{page_id}: wrong Wikisource page or revision')
    return pinned['slots']['main']['content']


def extract_truth(raw, page_id):
    raw = raw.replace('</noinclude>==', '</noinclude>\n==')
    code = mwparserfromhell.parse(raw)
    statuses = [node for node in code.filter_tags() if str(node.tag) == 'pagequality']
    if len(statuses) != 1 or str(statuses[0].get('level').value) != '4':
        raise ValueError(f'{page_id}: expected a validated Wikisource revision')

    footnotes = []

    def render(code):
        return ''.join(render_node(node) for node in code.nodes)

    def render_node(node):
        if isinstance(node, Text):
            return str(node)
        if isinstance(node, Comment):
            return ''
        if isinstance(node, HTMLEntity):
            return node.normalize()
        if isinstance(node, Heading):
            return '\n' + render(node.title) + '\n'
        if isinstance(node, Wikilink):
            return render(node.text if node.text is not None else node.title)
        if isinstance(node, Tag):
            tag = str(node.tag)
            if tag in {'noinclude', 'pagequality', 'section', 'קטע', 'references'}:
                return ''
            if tag == 'span' and node.has('style') and 'float:' in str(node.get('style').value):
                return render(node.contents) + ' '
            if tag in {'b', 'i', 'em', 'small', 'big', 'span', 'dd'}:
                return render(node.contents)
            if tag in {'div', 'center'}:
                return '\n' + render(node.contents) + '\n'
            if tag in {'br', 'hr'}:
                return '\n'
        if isinstance(node, Template):
            name = str(node.name).strip()

            def param(key):
                return render(node.get(key).value).strip()

            if name in FORMAT_FIRST:
                return param(1)
            if name in BLOCK_FIRST:
                return '\n' + param(1) + '\n'
            if name == 'כו':
                return '\n'.join(render(p.value).strip() for p in node.params) + '\n'
            if name in {'מח', 'דף ויקיפדיה'}:
                return param(2)
            if name == 'נוסח':
                return param('דפוס!')
            if name == 'מ"מ' and page_id == 'luzzatto-003':
                return LUZZATTO_CITATIONS[param(1)]
            if name == 'ממ זהר' and page_id == 'luzzatto-003':
                return '(חלק ג׳ דף ל״א)'
            if name == 'הערה':
                if page_id in {'romanelli-020', 'romanelli-021'}:
                    footnotes.append(param(1))
                    return '(*)'
                return ''
            if name == 'LineCenterSize':
                return '\n' + param(3) + '\n'
            if name in {'ש', 'Linie'}:
                return '\n'
            if name in SKIP_TEMPLATES:
                return ''
        raise ValueError(f'{page_id}: unsupported reference markup {node!s}')

    text = render(code).replace('<noinclude>', '')
    if footnotes:
        text += '\n' + '\n'.join(f'*) {note}' for note in footnotes)
    if page_id == 'hyman-i-073':
        text = 'פג:, ' + text.lstrip()
    # The wiki editor's bidi controls are display markup. Retain the characters in logical order.
    text = ''.join(c for c in text if unicodedata.category(c) != 'Cf')
    lines = [' '.join(line.split()) for line in text.splitlines() if line.strip()]
    text = '\n'.join(re.sub(r'\s+([,.;:!?])', r'\1', line) for line in lines)
    if page_id.startswith('romanelli-'):
        text = re.sub(r'([,.;:!?])(?=[א-ת])', r'\1 ', text)
        text = text.replace('אחד), מבלתי', 'אחד, (מבלתי')
    return text


def restore(inputs, output):
    output.mkdir(parents=True, exist_ok=True)
    rows = []
    for key, (filename, checksum, collection, year, kind, credit, pages) in BOOKS.items():
        facsimile = inputs / (key + '.pdf')
        if C.sha256(facsimile) != checksum:
            raise ValueError(f'{facsimile}: differs from the audited facsimile')
        for leaf, revision in pages.items():
            page_id = f'{key}-{leaf:03}'
            raw = read_reference(inputs / f'{page_id}.wiki.json', f'עמוד:{filename}/{leaf}', revision, page_id)
            text = extract_truth(raw, page_id)
            if len(re.findall(r'[א-ת]', text)) < 80:
                raise ValueError(f'{page_id}: missing Hebrew text')
            heading = HEADERS.get(page_id)
            item_url = f'https://he.wikisource.org/wiki/Special:PermanentLink/{revision}'
            licence = f'Scan: {credit} (public domain). Transcription: Hebrew Wikisource contributors (CC BY-SA 4.0).'
            convention = CONVENTION
            if key == 'tapuah':
                de_rev = GERMAN_PAGES[leaf]
                raw_de = read_reference(inputs / f'{page_id}.de.wiki.json', f'Seite:{filename}/{leaf}', de_rev, page_id)
                text += '\n' + extract_truth(raw_de, page_id)
                heading = f'–{leaf + 1}–' if leaf != 1 else None
                licence += ' German transcription: German Wikisource contributors (CC BY-SA 4.0).'
                convention += (
                    f' Hebrew block first, then the German block from https://de.wikisource.org/wiki/'
                    f'Special:PermanentLink/{de_rev}.'
                )
            if heading:
                text = heading + '\n' + text
            truth = output / f'{page_id}.txt'
            truth.write_text(unicodedata.normalize('NFC', text) + '\n', encoding='utf-8')
            image = output / f'{page_id}.png'
            subprocess.run(['pdftoppm', '-f', str(leaf), '-l', str(leaf), '-png', '-singlefile',
                            '-scale-to-x', '1280', '-scale-to-y', '-1', str(facsimile),
                            str(image.with_suffix(''))], check=True)
            rows.append(dict(
                source='he-wikisource-verified-print', stratum='E9', page_id=page_id,
                collection=collection, item_url=item_url, language='Hebrew', script='Hebr', era=year,
                kind=kind, licence=licence, convention=convention, contamination=CONTAMINATION,
                publish_image=True, over_cap=False, image=str(image.resolve()), truth=str(truth.resolve()),
            ))
    C.write_jsonl(output / 'draw.jsonl', rows)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('inputs', type=Path, help='cached book facsimiles and pinned Wikisource revisions')
    parser.add_argument('output', type=Path, help='cache directory for scans, text references and the draw')
    args = parser.parse_args()
    restore(args.inputs, args.output)
