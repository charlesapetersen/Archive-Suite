"""Regression cases for extension admission. No network, models or cache needed."""
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

import common
import extension_manifest as manifest
import gt_integrity as gt
import sample


class GroundTruthTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.baseline = common.read_jsonl(gt.RESULTS / 'manifest.jsonl')
        cls.rows = common.read_jsonl(gt.RESULTS / manifest.NAME)
        cls.draw = [row for row in cls.rows if row['stratum'] == 'E1']

    def test_all_reviewed_sources_and_draws(self):
        gt.verify_sources()
        manifest.validate(self.rows, self.baseline, complete=True)
        self.assertEqual(len(self.baseline), 895)

    def test_no_directory_or_embedded_corrections_even_if_repinned(self):
        for source in ("parser.add_argument('references', type=Path)",
                       "parser.add_argument('--gt-dir')",
                       "def stage(scans, references, output): return (references / f'{pid}.txt').read_text()",
                       "text = (args.refs / 'one.txt').read_bytes()",
                       "SCAN_CORRECTIONS = {'page': ('old', 'new')}"):
            with self.subTest(source=source), self.assertRaisesRegex(ValueError, 'local'):
                gt.check_builder(source, 'builder.py')

    def test_renamed_or_indirect_reader_needs_review(self):
        with TemporaryDirectory() as tmp, patch.object(gt, 'review_record', return_value={'modules': {}}):
            p = Path(tmp) / 'helper.py'
            p.write_text("def stage(folder): return open(folder.joinpath('input.dat')).read()")
            with self.assertRaisesRegex(ValueError, 'helper.py'):
                gt.verify_scripts(Path(tmp))

    def test_readme_rejects_disclosures_even_across_lines_and_heading_levels(self):
        for claim in ('image‑checked', 'agent-authored', 'scan-corrected', 'checked against\nthe scans',
                      'corrected differences', 'cache/references', 'local-cache `references`',
                      'Codex **transcribed**', 'GT in the references directory'):
            with self.subTest(claim=claim), self.assertRaisesRegex(ValueError, 'local or scan-edited'):
                gt.verify_readme('## Example\n\n#### Method\n' + claim)

    def test_minimum_applies_per_stratum_not_per_language_or_kind(self):
        for n in (1, 3, 5, 8, 9, 19):
            with self.subTest(n=n), self.assertRaisesRegex(ValueError, 'at least 20'):
                gt.verify_draws(self.draw[:n] + [r for r in self.rows if r['stratum'] == 'N25'])
        # A sufficiently large but unknown draw still has no reviewed origin.
        with self.assertRaisesRegex(ValueError, 'gt_origin'):
            gt.verify_draws([r | {'stratum': 'E999'} for r in self.draw[:20]])

    def test_relabelled_or_rehashed_local_text_cannot_pass_as_external(self):
        for field, value in [('reference_url', 'file:///tmp/ref.txt'),
                             ('reference_url', 'https://raw.githubusercontent.com/forged'),
                             ('truth_sha256', '0' * 64), ('source', 'local'),
                             ('gt_origin', 'external-human-verified'), ('page_id', 'another-page')]:
            with self.subTest(field=field), self.assertRaises(ValueError):
                manifest.validate([self.draw[0] | {field: value}, *self.draw[1:]], self.baseline)
        reviewed = gt.review_record()
        reviewed['strata']['E1']['gt_origin'] = 'agent-corrected'
        with patch.object(gt, 'review_record', return_value=reviewed), self.assertRaisesRegex(ValueError, 'gt_origin'):
            gt.verify_draws(self.draw)

    def test_obscure_source_unreviewed_tier_is_accepted(self):
        reviewed = gt.review_record()
        reviewed['strata']['E1']['gt_origin'] = 'external-human-unreviewed'
        with patch.object(gt, 'review_record', return_value=reviewed):
            gt.verify_draws(self.draw)

    def test_refreeze_preserves_all_reviewed_metadata(self):
        with TemporaryDirectory() as tmp, patch.object(sample, 'RESULTS', Path(tmp)):
            root = Path(tmp)
            common.write_jsonl(root / 'manifest.jsonl', self.baseline)
            dest = root / manifest.NAME
            common.write_jsonl(dest, self.rows)
            sample.cmd_freeze_extension(dest)
            self.assertEqual(common.read_jsonl(dest), self.rows)

    def test_freeze_rejects_local_replacement_before_writing(self):
        with TemporaryDirectory() as tmp, patch.object(sample, 'RESULTS', Path(tmp)):
            root = Path(tmp)
            common.write_jsonl(root / 'manifest.jsonl', self.baseline)
            text = root / 'substitute.txt'
            text.write_text('locally invented')
            rows = []
            for i, row in enumerate(self.draw):
                image = root / f'{i}.jpg'
                image.write_bytes(str(i).encode())
                rows.append(row | {'image': str(image), 'truth': str(text)})
            common.write_jsonl(root / 'candidate.jsonl', rows)
            with self.assertRaisesRegex(ValueError, 'reviewed ground truth'):
                sample.cmd_freeze_extension(root / 'candidate.jsonl')
            self.assertFalse((root / manifest.NAME).exists())

    def test_minimum_accepts_twenty_reviewed_pages(self):
        subset = self.draw[:20]
        reviewed = gt.review_record()
        reviewed['strata']['E1']['sha256'] = gt.draw_digest(subset)
        with patch.object(gt, 'review_record', return_value=reviewed):
            manifest.validate(subset, self.baseline)

    def test_snapshot_may_select_only_whole_reviewed_draws(self):
        gt.verify_draws(self.draw[::-1])
        for partial in ([], self.draw[:20], self.draw[:-1], self.draw + self.draw):
            with self.assertRaises(ValueError):
                gt.verify_draws(partial)
        with self.assertRaisesRegex(ValueError, 'missing reviewed strata'):
            gt.verify_draws(self.draw, complete=True)

    def test_clean_print_draws_exclude_disputed_pages(self):
        excluded = {
            'L13': 'issue-i-006 issue-ii-053 issue-ii-055 issue-iii-085 issue-iv-121',
            'L14': 'p301 p303 p323 p325 p425 p427 p465 p467 p503 p505',
            'N23': 'scan-18 scan-19 scan-22',
            'E2': 'rbpe-1490150a-001',
            'E4': 'sieyes-002 sieyes-009 alhaiza-037 alhaiza-132 vigoni-045',
            'E5': ('liebig-017 liebig-088 liebig-108 liebig-128 liebig-137 liebig-148 '
                   'wegener-053 wegener-068 wegener-077 wegener-113 wegener-130 wegener-157 wegener-173'),
        }
        for sid, count in dict(L13=35, L14=35, N23=37, E2=39, E4=35, E5=27).items():
            with self.subTest(sid=sid):
                draw = [row for row in self.rows if row['stratum'] == sid]
                self.assertEqual(len({row['page_id'] for row in draw}), count)
                self.assertTrue(set(excluded[sid].split()).isdisjoint(row['page_id'] for row in draw))
                with self.assertRaisesRegex(ValueError, 'reviewed ground truth'):
                    gt.verify_draws(draw[:-1])

    def test_mixed_draw_rejects_wrong_publisher_even_with_new_digest(self):
        draw = [row.copy() for row in self.rows if row['stratum'] == 'E4']
        french = next(row for row in draw if row['language'] == 'French')
        french['reference_url'] = french['reference_url'].replace('fr.wikisource', 'it.wikisource')
        reviewed = gt.review_record()
        reviewed['strata']['E4']['sha256'] = gt.draw_digest(draw)
        with patch.object(gt, 'review_record', return_value=reviewed), self.assertRaisesRegex(ValueError, 'URL'):
            gt.verify_draws(draw)

    def test_second_print_batch_binds_publisher_revisions_and_excludes_disputed_leaves(self):
        draws = {
            'E6': (30, 'ar', 'money-005 money-007 money-014 money-015 money-024 money-026 '
                             'money-032 money-033 money-035 opinions-024'),
            'E7': (33, 'ru', 'isis-006 isis-019 isis-063 isis-115 isis-117 sea-004 sea-006'),
            'E8': (35, 'el', 'axiotis-002 axiotis-057 karyotakis-055 karyotakis-072 karyotakis-105'),
            'E9': (35, 'he', 'hyman-i-073 hyman-iii-251 luzzatto-003 romanelli-020 romanelli-021'),
            'E12': (32, 'zh', 'issue-01-09 issue-02-02 issue-02-05 issue-02-06 issue-02-07 '
                              'issue-02-08 issue-11-05 issue-11-09'),
            'L10': (40, 'pl', ''),
        }
        for sid, (count, language, excluded) in draws.items():
            with self.subTest(sid=sid):
                draw = [r for r in self.rows if r['stratum'] == sid]
                self.assertEqual(len({r['page_id'] for r in draw}), count)
                self.assertTrue(set(excluded.split()).isdisjoint(r['page_id'] for r in draw))
                for row in draw:
                    self.assertRegex(row['reference_url'],
                                     rf'^https://{language}\.wikisource\.org/wiki/Special:PermanentLink/\d+$')
                    self.assertGreater(row['source_page'], 0)
                    self.assertRegex(row.get('source_pdf_sha256') or row['source_djvu_sha256'], r'^[a-f0-9]{64}$')
                with self.assertRaisesRegex(ValueError, 'reviewed ground truth'):
                    gt.verify_draws(draw[:-1])
        bilingual = [r for r in self.rows if r['stratum'] == 'E9' and r['page_id'].startswith('tapuah-')]
        self.assertEqual(len(bilingual), 7)
        for row in bilingual:
            self.assertRegex(row['german_reference_url'], r'^https://de\.wikisource\.org/wiki/Special:PermanentLink/\d+$')
