"""Offline tests for freezing, keeping and scoring extension pages."""
import contextlib
import csv
import tempfile
import unittest
from pathlib import Path
from unittest import mock

from PIL import Image

import common as C
import extension_manifest as E
import routes as R
import sample as S


class ExtensionTests(unittest.TestCase):
    def setUp(self):
        owned = self.enterContext(contextlib.ExitStack())
        root = Path(owned.enter_context(tempfile.TemporaryDirectory()))
        # The synthetic one-page round trip exercises storage without admitting
        # fixture text to the independent production source registry.
        owned.enter_context(mock.patch.object(E.gt, 'verify_draws'))
        self.draw = root / 'draw.jsonl'
        self.baseline = root / 'manifest.jsonl'
        self.extension = root / E.NAME
        self.old_index = root / 'index.jsonl'
        self.run = root / 'run'
        owned.enter_context(mock.patch.multiple(C, CACHE=root / 'cache', FROZEN=root))
        owned.enter_context(mock.patch.object(S, 'RESULTS', root))
        owned.enter_context(mock.patch.multiple(R, RESULTS=root, MANIFEST=self.extension, INDEX=self.old_index,
                                                RUN=self.run))
        owned.enter_context(mock.patch.object(R.P, 'CACHE', self.run))

        image = root / 'scan.png'
        Image.new('RGB', (8, 8), 'white').save(image)
        truth = root / 'transcription.txt'
        truth.write_text('A ſample page\n', encoding='utf-8')
        self.row = dict(source='sample', page_id='1', collection='Fixture', stratum='E1', language='English',
                        script='Latn', era='17th century', kind='print', licence='CC0-1.0',
                        item_url='https://example.org/page/1', convention='Full page', contamination='low',
                        publish_image=True, over_cap=False, image=str(image), truth=str(truth))
        C.write_jsonl(self.draw, [self.row])
        C.write_jsonl(self.baseline, [dict(source='sample', page_id='0', stratum='L8', image_sha256='a' * 64)])
        C.write_jsonl(self.old_index, [])

    def test_offline_extension_round_trip_leaves_baseline_inputs_and_results_alone(self):
        baseline_paths = [self.baseline, self.old_index]
        for name in ('routes.csv', 'routes-pages.csv', 'routes-paired.json'):
            path = R.RESULTS / name
            path.write_text('frozen results\n')
            baseline_paths.append(path)
        before = [p.read_bytes() for p in baseline_paths]

        edition = 'https://example.org/book'
        C.write_jsonl(self.draw, [self.row | {'edition_url': edition, 'publication_city': 'London'}])
        S.cmd_freeze_extension(self.draw)
        (row,) = E.read(self.extension, C.read_jsonl(self.baseline))
        self.assertEqual(E.coverage([row]), [{key: self.row[key] for key in E.AXES} | {'pages': 1}])
        self.assertFalse(row['publish_image'])
        self.assertNotIn('truth', row)
        self.assertNotIn('image', row)
        self.assertEqual(row['edition_url'], edition)
        self.assertEqual(row['publication_city'], 'London')
        S.cmd_keep_extension(self.draw)
        S.cmd_keep_extension(self.draw)
        (kept,) = R.frozen()
        self.assertEqual(C.sha256(Path(kept['image'])), row['image_sha256'])
        R.prepare()
        reply = self.run / 'vision' / 'sample__1.txt'
        reply.parent.mkdir()
        reply.write_text('A ſample page\n', encoding='utf-8')
        R.report()
        with (self.run / 'routes.csv').open(newline='') as f:
            score = next(csv.DictReader(f))
        self.assertEqual((score['route'], score['stratum'], int(score['n']), float(score['nes'])),
                         ('apple-vision', 'E1', 1, 1.0))
        self.assertIn('Latn,English,17th century,print', (self.run / 'routes-pages.csv').read_text())
        self.assertEqual([p.read_bytes() for p in baseline_paths], before)
        reply.write_text('A sample page\n', encoding='utf-8')
        R.report()
        with (self.run / 'routes.csv').open(newline='') as f:
            self.assertLess(float(next(csv.DictReader(f))['nes']), 1.0)

        Path(kept['truth']).write_text('Changed after freezing\n', encoding='utf-8')
        with self.assertRaisesRegex(SystemExit, 'differs from the frozen checksum'):
            R.frozen()

    def test_rejects_metadata_gaps_and_image_overlap_before_writing(self):
        for row, diagnostic in (({**self.row, 'language': ''}, 'language'),
                                ({**self.row, 'stratum': 'L8'}, 'extension stratum')):
            C.write_jsonl(self.draw, [row])
            with self.assertRaisesRegex(ValueError, diagnostic):
                S.cmd_freeze_extension(self.draw)
            self.assertFalse(self.extension.exists())
        C.write_jsonl(self.draw, [self.row, {**self.row, 'page_id': '2'}])
        with self.assertRaisesRegex(ValueError, 'duplicate image SHA-256'):
            S.cmd_freeze_extension(self.draw)
        C.write_jsonl(self.draw, [self.row])
        baseline = C.read_jsonl(self.baseline)
        baseline[0]['image_sha256'] = C.sha256(Path(self.row['image']))
        C.write_jsonl(self.baseline, baseline)
        with self.assertRaisesRegex(ValueError, 'duplicate image SHA-256'):
            S.cmd_freeze_extension(self.draw)
        self.assertFalse(self.extension.exists())

    def test_refuses_to_change_frozen_pages_or_keep_altered_inputs(self):
        S.cmd_freeze_extension(self.draw)
        before = self.extension.read_bytes()
        Path(self.row['truth']).write_text('Altered input\n', encoding='utf-8')
        with self.assertRaisesRegex(SystemExit, 'already frozen'):
            S.cmd_freeze_extension(self.draw)
        with self.assertRaisesRegex(SystemExit, 'cached truth differs'):
            S.cmd_keep_extension(self.draw)
        self.assertFalse((E.kept_root() / 'index.jsonl').exists())
        self.assertEqual(self.extension.read_bytes(), before)

    def test_rejects_shared_sources_and_page_hashes_across_strata(self):
        first = dict(self.row, publish_image=False, image_sha256='b' * 64, truth_sha256='c' * 64)
        second = dict(first, source='other-scan', collection='Other catalogue title', stratum='E2',
                      item_url='https://example.org/page/2', image_sha256='d' * 64, truth_sha256='e' * 64)
        cases = (
            ({'item_url': 'https://archive.org/details/book/page/n6'},
             {'item_url': 'https://archive.org/details/book/page/n8'}, 'edition URL'),
            ({'work_url': 'https://example.org/book#p6'},
             {'edition_url': 'https://example.org/book#p8'}, 'edition URL'),
            ({}, {'source': first['source'], 'page_id': '2', 'collection': first['collection']}, 'source work'),
            ({'source_pdf_sha256': 'f' * 64}, {'source_pdf_sha256': 'f' * 64}, 'source PDF SHA-256'),
            ({}, {'image_sha256': first['image_sha256']}, 'image SHA-256'),
            ({}, {'truth_sha256': first['truth_sha256']}, 'truth SHA-256'),
        )
        for first_fields, second_fields, diagnostic in cases:
            with self.subTest(diagnostic=diagnostic):
                rows = [first | first_fields, second | second_fields]
                with self.assertRaisesRegex(ValueError, diagnostic):
                    E.validate(rows, [])
                with self.assertRaisesRegex(ValueError, diagnostic):
                    E.validate(rows[1:], rows[:1])

    def test_shared_edition_allows_distinct_leaves_at_one_location(self):
        first = dict(self.row, publish_image=False, image_sha256='b' * 64, truth_sha256='c' * 64,
                     edition_url='https://example.org/book', publication_city='London')
        second = dict(first, page_id='2', item_url='https://example.org/page/2', image_sha256='d' * 64)
        self.assertEqual(E.validate([first, second], []), [first, second])
        with self.assertRaisesRegex(ValueError, 'publication_city'):
            E.validate([first, second | {'publication_city': 'Zanzibar'}], [])


class PublishedManifestTests(unittest.TestCase):
    def test_checked_in_extension_has_unique_source_placements(self):
        self.assertTrue(E.read(S.RESULTS / E.NAME, C.read_jsonl(S.RESULTS / 'manifest.jsonl'), complete=True))


if __name__ == '__main__':
    unittest.main()
