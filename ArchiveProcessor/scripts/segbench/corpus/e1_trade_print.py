#!/usr/bin/env python3
"""Rebuild the frozen E1 administrative print from pinned IA PDFs and EEBO-TCP XML."""
from argparse import ArgumentParser
from hashlib import file_digest, sha256
import json
from pathlib import Path
import subprocess
import xml.etree.ElementTree as ET


SOURCE = 'ia-eebo-tcp-trade'
IA_PREFIX = 'https://archive.org/details/bim_early-english-books-1641-1700_'
TCP_PREFIX = 'https://raw.githubusercontent.com/textcreationpartnership'
CONVENTION = (
    'Main print in order, including headings and numbered entries, with literal long s. '
    'Join line-wrap hyphens within the page. Omit running heads, folios, marginal notes, '
    'catchwords, printer signatures, imprints, neighboring leaves and later markings.'
)
CONTAMINATION = (
    'Non-canonical administrative print. See the pinned E1 CHURRO-DS audit for source, '
    'English-primary text and held-out image comparisons.'
)
# The PDF indices are one-based. The offset maps them to the ordered, numbered
# TCP body milestones, retaining their sequence even where print folios are wrong.
SOURCES = {
    'A28355': {
        'title': 'John Bland, Trade Revived (1659), ESTC R11152',
        'item': 'trade-revived-or-a-way-_bland-john_1659',
        'revision': 'bbbe59b049fca3d63e68525f5456b29cfed8fe8b',
        'pdf': '1a0493a37a775a1b6dbc5371f75b7c56e3209dbd9c589d20cf6173c1e8d0643b',
        'xml': '04d3e093e96b0fa918f5ed9327c9fa5bda7e207d5fd2aa5facdba363453ced45',
        'offset': 7,
        'pages': (24, 25, 32, 40, 42, 44, 45, 46, 47, 48, 49, 51, 53, 54, 55, 56, 60, 61),
    },
    'A48974': {
        'title': 'London Commissioners for Sewers and Pavements, Order of 13 November (1671), ESTC R39338',
        'item': 'by-the-commissioners-for_london-commissioners-of_1671',
        'revision': '8f4f4298ee89ec6503b5f0f646344b735d454cd7',
        'pdf': '3584d74e67da81a9048a2a2e790ffcf6110afff7f0d90cbe26e002d5daae707b',
        'xml': '506d9c97ec6a49fe0718f9f6222ae3acb2fce844ac5bfb476a7cdc0594aa9c29',
        'offset': 1,
        'pages': (1,),
    },
    'A55526': {
        'title': 'William Potter, Humble Proposalls to the Honorable the Councell for Trade (1651), ESTC R218337',
        'item': 'humble-proposalls-to-the_potter-william_1651',
        'revision': '80c7157f0493791e7f2c6fb23fb4d7d9aadae48f',
        'pdf': '50fee4f255534db588f9621c13824e8e824e123a3643de1475dd3910c37ab891',
        'xml': '4697737cae942042185fd9fcca0f166ee2a26b01061a579c2d24983989734b1f',
        'offset': 7,
        'pages': tuple(range(7, 18)),
    },
    'A58271': {
        'title': 'Reasons of the Decay of the Clothing-Trade (1691), ESTC R33774',
        'item': 'reasons-of-the-decay-of-_1691',
        'revision': '47940bc2558e4fe79d7238fe5b350e0a354d7fb4',
        'pdf': '73cdf5ab2b9f01a9f0c45b19ad2c85dc4315fe4d542386da96f07f631ec63c17',
        'xml': 'e8fdf3f34296daf8b9afeefdf2426fb910427bf90dffe6c22018760a8b4aaa6e',
        'offset': 3,
        'pages': (4, 5, 6, 7, 8, 14, 15),
    },
    'A95508': {
        'title': 'D. T., Considerations on the Trade of Africa (1698), ESTC R230028',
        'item': 'considerations-on-the-tr_t-d_1698',
        'revision': '006275db76ebab66fdc8066db4be319ae893ddf3',
        'pdf': '1aa261d568a1ea197c19a2338b6518d994e1ea0e7cbf504d32d3f8b150f9cf54',
        'xml': 'add35bcb3bef69f899a1161ff7e44c67d1b39718118b1e62536f65c54403e7e5',
        'offset': 1,
        'pages': (1, 2, 3),
    },
}
BLOCKS = {'head', 'p', 'l', 'item', 'row', 'cell', 'label', 'trailer'}
OMIT = {'note', 'fw', 'figure', 'del'}


def page_references(path):
    body = ET.parse(path).getroot().find('.//{*}body')
    pages = []
    parts = []
    end_hyphen = object()

    def visit(node):
        nonlocal parts
        tag = node.tag.rsplit('}', 1)[-1]
        if tag == 'pb':
            parts = []
            pages.append((node, parts))
            return
        if tag in OMIT:
            return
        if tag == 'gap':
            parts.append(' [illegible] ')
            return
        if tag == 'g' and node.get('ref') == 'char:EOLhyphen':
            parts.append(end_hyphen)
        if tag in BLOCKS:
            parts.append(' ')
        if node.text:
            parts.append(node.text)
        for child in node:
            visit(child)
            if child.tail:
                parts.append(child.tail)
        if tag in BLOCKS:
            parts.append(' ')

    visit(body)
    numbered = [(node, parts) for node, parts in pages if node.get('n', '').isdecimal()]
    if not numbered and len(pages) != 1:
        raise ValueError(f'{path} has no usable page milestones.')
    for node, parts in numbered or pages:
        # TCP marks a printed line-ending hyphen separately. Keep it at the
        # edge of a page and omit it within joined words.
        last_content = max((i for i, part in enumerate(parts)
                            if part is end_hyphen or part.strip()), default=-1)
        text = ''.join(('-' if i == last_content else '') if part is end_hyphen else part
                       for i, part in enumerate(parts))
        yield node.get('n', 'unnumbered'), node.get('facs'), ' '.join(text.split())


def digest(path):
    with path.open('rb') as stream:
        return file_digest(stream, 'sha256').hexdigest()


def freeze(sources, stage):
    pages = stage / 'pages'
    pages.mkdir(parents=True, exist_ok=True)
    rows = []
    for tcp, source in SOURCES.items():
        pdf = sources / f'{tcp}.pdf'
        xml = sources / f'{tcp}.xml'
        for filename, key in ((pdf, 'pdf'), (xml, 'xml')):
            if digest(filename) != source[key]:
                raise ValueError(f'{filename} differs from the pinned source.')
        edition = IA_PREFIX + source['item']
        references = list(page_references(xml))
        for count, index in enumerate(source['pages']):
            folio, frame, text = references[index - source['offset']]
            if len(text) < 500 or 'ſ' not in text or '[illegible]' in text:
                raise ValueError(f'{tcp} PDF page {index} has an incomplete reference.')
            page_id = f'{tcp.lower()}-pdf{index:03d}'
            stem = pages / f'{SOURCE}__{page_id}'
            subprocess.run(['pdftoppm', '-f', str(index), '-l', str(index), '-singlefile',
                            '-scale-to', '1800', '-jpeg', '-jpegopt', 'quality=90',
                            str(pdf), str(stem)], check=True)
            reference = (text + '\n').encode('utf-8')
            stem.with_suffix('.txt').write_bytes(reference)
            rows.append(dict(
                stratum='E1', source=SOURCE, page_id=page_id, collection=source['title'],
                item_url=f'{edition}/page/n{index - 1}', edition_url=edition,
                work_url=f'https://name.umdl.umich.edu/{tcp}',
                publication_city='London', publication_country='GB',
                licence='Public domain letterpress facsimile (Internet Archive); EEBO-TCP keyboarded text CC0 1.0.',
                source_pdf_sha256=source['pdf'],
                reference_url=f"{TCP_PREFIX}/{tcp}/{source['revision']}/{tcp}.xml",
                reference_xml_sha256=source['xml'], source_pdf_page=index,
                printed_folio=folio, reference_frame=frame,
                language='English', script='Latn', era='Early Modern (1651–1698)',
                kind='Letterpress print (long s)', convention=CONVENTION, contamination=CONTAMINATION,
                licence_permits_images=True, publish_image=False, over_cap=count >= 10,
                image_sha256=digest(stem.with_suffix('.jpg')), truth_sha256=sha256(reference).hexdigest(),
                truth_chars=len(text),
            ))
    manifest = stage / 'e1-manifest.jsonl'
    with manifest.open('w', encoding='utf-8') as stream:
        for row in rows:
            stream.write(json.dumps(row, ensure_ascii=False, sort_keys=True) + '\n')
    return manifest


if __name__ == '__main__':
    parser = ArgumentParser(description=__doc__)
    parser.add_argument('sources', type=Path)
    parser.add_argument('stage', type=Path)
    args = parser.parse_args()
    print(freeze(args.sources, args.stage))
