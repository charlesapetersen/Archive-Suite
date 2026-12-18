#!/usr/bin/env python3
"""Offline tests for the shared stratum freeze helpers (W52.bench-corpus-shared-helpers).

python3 test_freeze_helpers.py — no network: http_fetch gets a fake opener, PDFs and JPEGs are made here."""
from hashlib import sha256
import io
import json
from pathlib import Path
import shutil
import tempfile
import unittest
from unittest import mock
from urllib.error import HTTPError, URLError

from PIL import Image

import common as C
import extension_manifest as E
import gt_integrity as gt


def jpeg(w=60, h=90, colour='white'):
    out = io.BytesIO()
    Image.new('RGB', (w, h), colour).save(out, 'JPEG')
    return out.getvalue()


class Reply(io.BytesIO):
    def __enter__(self):
        return self

    def __exit__(self, *exc):
        return False


def opener(table, calls=None):
    """A urlopen stand-in: table maps URL -> bytes, an exception, or a list consumed one per call."""
    def open_(request, timeout=None):
        url = request.full_url
        if calls is not None:
            calls.append((url, request.get_header('User-agent'), timeout))
        value = table[url]
        if isinstance(value, list):
            value = value.pop(0)
        if isinstance(value, Exception):
            raise value
        return Reply(value)
    return open_


def http_error(url, code):
    return HTTPError(url, code, 'x', {}, io.BytesIO())


PAGE = '''<?xml version="1.0" encoding="UTF-8"?>
<PcGts xmlns="http://schema.primaresearch.org/PAGE/gts/pagecontent/2019-07-15">
 <Page imageFilename="p.jpg" imageWidth="600" imageHeight="900">
  <TextRegion id="r1" custom="readingOrder {index:0;} structure {type:MainZone;}">
   <TextLine id="l2"><Coords points="0,200 10,200"/><Baseline points="0,210 100,214"/>
    <TextEquiv><Unicode>lower  line</Unicode></TextEquiv></TextLine>
   <TextLine id="l1"><Baseline points="0,100 100,100"/><TextEquiv><Unicode>upper line é</Unicode></TextEquiv></TextLine>
  </TextRegion>
  <TextRegion id="r2" type="marginalia">
   <TextLine id="l3"><Coords points="0,50 10,60"/><TextEquiv><Unicode>note {page}</Unicode></TextEquiv></TextLine>
   <TextLine id="l4"><TextEquiv><Unicode></Unicode></TextEquiv></TextLine>
  </TextRegion>
 </Page>
</PcGts>'''


class HttpTests(unittest.TestCase):
    def test_retries_transient_then_returns(self):
        url, sleeps, calls = 'https://ex.org/a', [], []
        table = {url: [http_error(url, 503), URLError('reset'), b'ok']}
        self.assertEqual(C.http_fetch(url, opener=opener(table, calls), sleep=sleeps.append), b'ok')
        self.assertEqual(sleeps, [5, 10])
        self.assertEqual(calls[0][1], C.USER_AGENT)

    def test_permanent_error_raises_at_once_and_404_can_be_missing(self):
        url, sleeps = 'https://ex.org/b', []
        for code in (403, 404):
            with self.assertRaises(HTTPError) as raised:
                C.http_fetch(url, opener=opener({url: [http_error(url, code)]}), sleep=sleeps.append)
            raised.exception.close()
        self.assertEqual(sleeps, [])
        self.assertIsNone(C.http_fetch(url, missing_ok=True, opener=opener({url: [http_error(url, 404)]})))

    def test_gives_up_after_retries(self):
        url = 'https://ex.org/c'
        with self.assertRaises(URLError):
            C.http_fetch(url, retries=3, opener=opener({url: [URLError('x')] * 3}), sleep=lambda s: None)

    def test_download_checks_pin_and_reuses_a_good_copy(self):
        url, data = 'https://ex.org/f.pdf', b'%PDF fixture'
        with tempfile.TemporaryDirectory() as tmp:
            dest = Path(tmp) / 'sub' / 'f.pdf'
            with self.assertRaises(ValueError):
                C.http_download(url, dest, sha256_pin='0' * 64, opener=opener({url: data}))
            self.assertFalse(dest.exists())
            pin = sha256(data).hexdigest()
            C.http_download(url, dest, sha256_pin=pin, opener=opener({url: data}))
            self.assertEqual(dest.read_bytes(), data)
            C.http_download(url, dest, sha256_pin=pin, opener=opener({}))  # no fetch: KeyError if it tried
            dest.write_bytes(b'stale')
            C.http_download(url, dest, sha256_pin=pin, opener=opener({url: data}))
            self.assertEqual(dest.read_bytes(), data)


class IiifTests(unittest.TestCase):
    V2 = {'sequences': [{'canvases': [
        {'@id': 'https://ex.org/c/1', 'label': '1r', 'width': 600, 'height': 900,
         'images': [{'resource': {'@id': 'https://ex.org/i/1/full/full/0/default.jpg',
                                  'service': {'@id': 'https://ex.org/i/1/'}}}]}]}]}
    V3 = {'items': [{'id': 'https://ex.org/c/2', 'label': {'none': ['2v']}, 'width': 10, 'height': 20,
                     'items': [{'items': [{'body': {'id': 'https://ex.org/i/2/full/max/0/default.jpg',
                                                    'service': [{'id': 'https://ex.org/i/2'}]}}]}]}]}

    def test_canvases_from_both_versions(self):
        (c2,), (c3,) = C.iiif_canvases(self.V2), C.iiif_canvases(self.V3)
        self.assertEqual((c2['id'], c2['label'], c2['service'], c2['width']), ('https://ex.org/c/1', '1r',
                                                                                'https://ex.org/i/1', 600))
        self.assertEqual((c3['label'], c3['service'], c3['height']), ('2v', 'https://ex.org/i/2', 20))

    def test_url_and_cached_fetch(self):
        self.assertEqual(C.iiif_url('https://ex.org/i/1/', size='1800,'),
                         'https://ex.org/i/1/full/1800,/0/default.jpg')
        url = 'https://ex.org/i/1/full/max/0/default.jpg'
        calls = []
        with tempfile.TemporaryDirectory() as tmp:
            dest = Path(tmp) / 'p.jpg'
            for _ in range(2):
                self.assertEqual(C.iiif_fetch('https://ex.org/i/1', dest, opener=opener({url: b'img'}, calls),
                                              timeout=9), b'img')
        self.assertEqual([(u, t) for u, _, t in calls], [(url, 9)])


class PageXmlTests(unittest.TestCase):
    def test_lines_regions_baselines(self):
        page = C.pagexml_parse(PAGE.encode())
        self.assertEqual((page.width, page.height), (600, 900))
        self.assertEqual([ln.line for ln in page.lines], ['l2', 'l1', 'l3', 'l4'])
        self.assertEqual([ln.region_type for ln in page.lines], ['MainZone', 'MainZone', 'marginalia', 'marginalia'])
        self.assertEqual(page.lines[0].text, 'lower line')
        self.assertEqual(page.lines[0].baseline, [(0, 210), (100, 214)])
        self.assertEqual(page.lines[0].y, 212)
        self.assertEqual(page.lines[2].y, 55)  # Coords when there is no baseline

    def test_text_orders_filters_and_normalizes(self):
        page = C.pagexml_parse(PAGE.encode())
        self.assertEqual(page.text(), 'lower line\nupper line é\nnote {page}')
        self.assertEqual(page.text(order='baseline', regions={'MainZone'}), 'upper line é\nlower line')
        self.assertIn('é', page.text(normalize=None))
        with self.assertRaises(ValueError):
            page.text(order='sideways')
        with self.assertRaises(ValueError):
            C.pagexml_parse(b'<PcGts/>')


class PdfAndImageTests(unittest.TestCase):
    @unittest.skipUnless(shutil.which('pdfimages'), 'poppler pdfimages not installed')
    def test_pdf_extract_jpegs_returns_embedded_bytes(self):
        with tempfile.TemporaryDirectory() as tmp:
            pdf = Path(tmp) / 'two.pdf'
            first = Image.open(io.BytesIO(jpeg(40, 60, 'red')))
            first.save(pdf, 'PDF', save_all=True, append_images=[Image.open(io.BytesIO(jpeg(50, 70, 'blue')))])
            (data,) = C.pdf_extract_jpegs(pdf, 2)
            self.assertEqual(C.verify_image(data), (50, 70))
            with self.assertRaises(ValueError):
                C.pdf_extract_jpegs(pdf, 1, count=2)

    def test_verify_image(self):
        data = jpeg(600, 900)
        self.assertEqual(C.verify_image(data, width=600, portrait=True, aspect=600 / 900, min_side=500), (600, 900))
        for bad in (dict(fmt='PNG'), dict(width=601), dict(portrait=False), dict(aspect=1.0),
                    dict(max_side=800), dict(min_side=700)):
            with self.subTest(**bad), self.assertRaises(ValueError):
                C.verify_image(data, **bad)
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / 'cut.jpg'
            path.write_bytes(data[:len(data) // 2])
            with self.assertRaises(OSError):  # truncated scans fail on decode, not later at scoring
                C.verify_image(path)


class SampleTests(unittest.TestCase):
    def test_even_sample(self):
        items = list(range(71))
        self.assertEqual(E.even_sample(items, 4), [8, 26, 44, 62])
        self.assertEqual(E.even_sample(range(136), 40, ends=True)[:3], [0, 3, 7])
        self.assertEqual(E.even_sample(range(136), 40, ends=True)[-1], 135)
        self.assertEqual(E.even_sample(items, 71), items)
        self.assertEqual(len(set(E.even_sample(items, 69))), 69)
        self.assertEqual(E.even_sample(items, 0), [])
        with self.assertRaises(ValueError):
            E.even_sample(items, 72)


FIELDS = dict(stratum='N99', source='fixture-src', collection='Fixture edition', language='Arabic', script='Arab',
              era='19th century', kind='Handwritten manuscript', item_url='https://ex.org/item', licence='CC0-1.0',
              convention='Main column, top to bottom.', contamination='Fixture only.')


class StageTests(unittest.TestCase):
    def setUp(self):
        self.out = Path(self.enterContext(tempfile.TemporaryDirectory()))

    def test_stage_writes_pairs_rows_and_hashes(self):
        pages = [E.StagedPage(f'p{i:02d}', jpeg(60 + i, 90), f'line é {i}\n\n', {'source_page': i})
                 for i in range(3)]
        rows = E.stage_stratum(self.out, pages, fields={**FIELDS, 'publish_image': True}, min_pages=3,
                               image_checks=dict(portrait=True))
        self.assertEqual([r['page_id'] for r in rows], ['p00', 'p01', 'p02'])
        img = self.out / 'pages' / 'fixture-src__p01.jpg'
        txt = img.with_suffix('.txt')
        self.assertEqual(txt.read_text(encoding='utf-8'), 'line é 1\n')
        r = rows[1]
        self.assertEqual((r['width'], r['height'], r['source_page'], r['truth_chars']), (61, 90, 1, 8))
        self.assertIs(r['publish_image'], False)
        self.assertEqual(r['image_sha256'], C.sha256(img))
        self.assertEqual(r['truth_sha256'], C.sha256(txt))
        self.assertEqual(C.read_jsonl(self.out / 'source-pairs.jsonl'), rows)

    def test_stage_refuses_bad_drawings(self):
        page = lambda pid='p1', **kw: E.StagedPage(pid, kw.pop('image', jpeg()), kw.pop('truth', 'x'), kw)
        cases = {
            'too few': ([page()], {}),
            'missing field': ([page(language='')], {'min_pages': 1}),
            'twice': ([page(), page()], {'min_pages': 1}),
            'empty truth': ([page(truth='\n')], {'min_pages': 1}),
            'bad image': ([page(image=b'not an image')], {'min_pages': 1}),
        }
        for name, (pages, kw) in cases.items():
            with self.subTest(name), self.assertRaises((ValueError, OSError)):
                E.stage_stratum(self.out, pages, fields=FIELDS, **kw)

    def test_verify_checks_the_reviewed_pin(self):
        pages = [E.StagedPage('p1', jpeg(), 'x')]
        with mock.patch.object(E.gt, 'verify_draws') as verify:
            E.stage_stratum(self.out, pages, fields=FIELDS, min_pages=1, verify=True)
        verify.assert_called_once()
        with self.assertRaises(ValueError):  # N99 has no gt_review.json entry
            E.stage_stratum(self.out, pages, fields=FIELDS, min_pages=1, verify=True)


# A whole freeze in the short form the helpers allow: a pinned IIIF manuscript with published PAGE XML.
MANIFEST_URL = 'https://ex.org/iiif/ms/manifest'
XML_URL = 'https://ex.org/gt/{n:04d}.xml'


def freeze_fixture(raw, out, opener):
    """Fetch, read and stage every 2nd of 40 canvases. A real script adds its pins, licence and CLI."""
    canvases = C.iiif_canvases(json.loads(C.http_download(MANIFEST_URL, raw / 'manifest.json',
                                                          opener=opener).read_bytes()))
    pages = []
    for canvas in E.even_sample(canvases, 20):
        n = int(canvas['label'])
        page = C.pagexml_parse(C.http_download(XML_URL.format(n=n), raw / f'{n:04d}.xml',
                                               opener=opener).read_bytes())
        image = C.iiif_fetch(canvas['service'], raw / f'{n:04d}.jpg', size='600,', opener=opener)
        pages.append(E.StagedPage(f'f{n:03d}', image, page.text(order='baseline', regions={'MainZone'}),
                                  {'source_page': n, 'iiif_canvas': canvas['id'],
                                   'source_pagexml_sha256': C.sha256(raw / f'{n:04d}.xml')}))
    return E.stage_stratum(out, pages, fields=FIELDS,
                           image_checks=dict(width=600, aspect=page.width / page.height))


class EndToEndTests(unittest.TestCase):
    def test_short_freeze_script(self):
        table = {MANIFEST_URL: json.dumps({'sequences': [{'canvases': [
            {'@id': f'https://ex.org/c/{n}', 'label': str(n), 'images': [{'resource': {
                'service': {'@id': f'https://ex.org/img/{n}'}}}]} for n in range(1, 41)]}]}).encode()}
        for n in range(1, 41):
            table[XML_URL.format(n=n)] = PAGE.replace('{page}', str(n)).encode()
            table[f'https://ex.org/img/{n}/full/600,/0/default.jpg'] = jpeg(600, 900, (n, n, n))
        with tempfile.TemporaryDirectory() as tmp:
            raw = Path(tmp) / 'raw'
            rows = freeze_fixture(raw, Path(tmp) / 'out', opener(table))
            again = freeze_fixture(raw, Path(tmp) / 'out2', opener({}))  # the second run reads only the cache
        self.assertEqual(len(rows), 20)
        self.assertEqual(rows[0]['source_page'], 2)
        self.assertEqual(gt.draw_digest(rows), gt.draw_digest(again))  # deterministic from the cache
        self.assertTrue(all(r['truth_chars'] == len('upper line é\nlower line') for r in rows))


if __name__ == '__main__':
    unittest.main()
