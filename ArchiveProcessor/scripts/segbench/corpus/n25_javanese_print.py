"""Reconstruct N25 from two pinned Commons PDFs and validated Wikisumber pages."""
import argparse
from pathlib import Path
import subprocess
from urllib.parse import parse_qs, urlsplit

from bs4 import BeautifulSoup, Comment, NavigableString, Tag
from PIL import Image

import common as corpus


WIKISUMBER = 'https://jv.wikisource.org/wiki/Special:PermanentLink/'
COMMONS = 'https://commons.wikimedia.org/wiki/Special:PermanentLink/'
EDITIONS = (
    ('dong', 'dongeng-kucing-setiwelan', 'Dongeng Kucing Setiwelan', '1922',
     'ꦢꦺꦴꦔꦺꦁ꧇ꦏꦸꦕꦶꦁꦱꦼꦠꦶꦮꦼꦭ꧀ꦭꦤ꧀.pdf', '1130014779',
     'ee91844990ae14918a0aabc6eb7af644a1981d25b2541ff0f4aa8a8bdcf11047',
     7, (56167, 56224, 56319, 54926, 56312, 56313, 56314, 56318, 56317, 55959, 56320,
         56321, 55008, 56322, 56331, 56142, 55972, 56328, 56327, 56326, 54931)),
    ('pam', 'pamawas-wosing-kawusanan', 'Pamawas Wosing Kawusanan', '1927',
     'ꦥꦩꦮꦱ꧀ꦮꦺꦴꦱ꧀ꦱꦶꦁ꧇ꦏꦮꦸꦱꦤꦤ꧀.pdf', '1014711471',
     '1b31420301bdade745d8b2caf620364351e360a394d1a8c9068b9eb1145b79eb',
     5, (55172, 56100, 56103, 56293, 56106, 56294, 56099, 56098, 56096, 56095,
         56017, 56019, 56022, 56335, 56109, 56296, 56111, 56112, 56114)),
)
CONVENTION = ('Validated Wikisumber page text in Javanese script, including any transcribed folios. '
              'Flatten styling, omit illustration images and strip layout-only zero-width spaces.')


def ordered_text(node):
    if isinstance(node, Comment):
        return ''
    if isinstance(node, NavigableString):
        return str(node)
    if not isinstance(node, Tag):
        return ''
    if node.name == 'br':
        return '\n'
    if node.name == 'tr':
        cells = node.find_all(['th', 'td'], recursive=False)
        return '\n' + ' '.join(' '.join(ordered_text(cell).split()) for cell in cells) + '\n'
    contents = ''.join(map(ordered_text, node.children))
    if node.name in {'div', 'p', 'section', 'h2', 'h3', 'h4', 'li'}:
        return '\n' + contents + '\n'
    return contents


def reference(path, filename, number, revision):
    doc = BeautifulSoup(path.read_bytes(), 'html.parser')
    permalink = parse_qs(urlsplit(doc.select_one('#t-permalink a')['href']).query)
    if permalink != {'title': [f'Kaca:{filename}/{number}'], 'oldid': [str(revision)]}:
        raise ValueError(f'{path.name}: expected the pinned page revision')
    if 'quality4' not in doc.select_one('.prp-page-qualityheader')['class']:
        raise ValueError(f'{path.name}: reference must be validated')
    body = doc.select_one('.pagetext')
    # Parsoid has a deduplicated stylesheet link directly before body text on Pamawas page 5.
    # The HTML parser can nest that text inside the link, so keep any parsed children.
    for stylesheet in body.select('link'):
        stylesheet.unwrap()
    for decorative in body.select('style, script, img, .mw-editsection'):
        decorative.decompose()
    text = ordered_text(body).replace('\u200b', '')
    lines = [' '.join(line.split()) for line in text.splitlines()]
    text = '\n'.join(line for line in lines if line) + '\n'
    if sum('\ua984' <= char <= '\ua9cd' for char in text) < 100:
        raise ValueError(f'{path.name}: expected a substantive Javanese-script reference')
    return text


def stage(source, output):
    output.mkdir(parents=True, exist_ok=True)
    rows = []
    for key, source_id, title, date, filename, file_revision, pdf_sha, first, revisions in EDITIONS:
        pdf = source / f'{key}.pdf'
        if corpus.sha256(pdf) != pdf_sha:
            raise ValueError(f'{pdf.name}: PDF SHA-256 differs from the pinned scan')
        rendered = output / key
        subprocess.run(['pdftoppm', '-f', str(first), '-l', str(first + len(revisions) - 1),
                        '-scale-to', '1700', '-png', str(pdf), str(rendered)], check=True)
        for page, revision in enumerate(revisions, first):
            page_id = f'{key}-{page:02}'
            html = source / f'{page_id}.html'
            text = reference(html, filename, page, revision)
            stem = output / f'{source_id}__{page_id}'
            image, truth = stem.with_suffix('.png'), stem.with_suffix('.txt')
            (output / f'{key}-{page:02}.png').replace(image)
            truth.write_text(text, encoding='utf-8')
            with Image.open(image) as scan:
                width, height = scan.size
            item_url = COMMONS + file_revision
            rows.append(dict(
                source=source_id, page_id=page_id, stratum='N25', collection=title, item_url=item_url,
                reference_url=WIKISUMBER + str(revision), source_page=page, source_pdf_sha256=pdf_sha,
                era=date, language='Javanese', script='Java', kind='Printed books', convention=CONVENTION,
                licence=f'{title} ({date}), anonymous. Public-domain facsimile via Wikimedia Commons '
                        f'(file revision {file_revision}); Wikisumber contributors, CC BY-SA 4.0.',
                licence_permits_images=True, publish_image=False, over_cap=False,
                contamination='Public editions and references. See the N25 freeze audit for CHURRO-DS coverage.',
                image_sha256=corpus.sha256(image), truth_sha256=corpus.sha256(truth),
                truth_chars=len(text.strip()), width=width, height=height,
            ))
    corpus.write_jsonl(output / 'source-pairs.jsonl', rows)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('source', type=Path)
    parser.add_argument('output', type=Path)
    stage(**vars(parser.parse_args()))
