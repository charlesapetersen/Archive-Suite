"""Pre-publication inventory and reference checks, also run by the suite health gate."""
from collections import Counter
import json
import unittest

import build


class PublicationTests(unittest.TestCase):
    def test_reviewed_corpus_matches_site_and_scores(self):
        ext = build.extension_manifest
        baseline = [json.loads(line) for line in (build.PUBLIC / 'manifest.jsonl').read_text().splitlines()]
        rows = ext.read(build.PUBLIC / ext.NAME, baseline, complete=True)
        expected = Counter(row['stratum'] for row in rows)
        self.assertTrue(all(n >= 20 for n in expected.values()))
        panel = json.loads((build.HERE / 'data/panel-data.json').read_text())['public']
        self.assertEqual(panel['extension_coverage'], ext.coverage(rows))
        scores = [r for path in sorted(build.PUBLIC.glob('ext-*.json'))
                  for r in json.loads(path.read_text())['rows'] if r.get('eligibility') != 'recall-diagnostic']
        self.assertEqual(panel['extension_scores'], scores)
        for score in scores:
            self.assertIn(score['stratum'], expected)
            self.assertEqual(score['pages'], expected[score['stratum']])
        mapped = Counter()
        for item in panel['world_era']['items']:
            if item['corpus'] == 'extension':
                mapped[item.get('parent_stratum') or item['id']] += item['pages']
        self.assertEqual(mapped, expected)

    def test_readmitted_print_scores_cover_the_exact_pages(self):
        manifest = build.PUBLIC / build.extension_manifest.NAME
        rows = [json.loads(line) for line in manifest.read_text().splitlines()]
        other = json.loads((build.PUBLIC / 'ext-clean-print.json').read_text())
        for sid in ('L13', 'L14', 'N23', 'E2', 'E4', 'E5'):
            draw = [r for r in rows if r['stratum'] == sid]
            sol = json.loads((build.PUBLIC / f'ext-{sid.lower()}-gpt-6.2-sol.json').read_text())
            routes = [(sol['rows'][0], sol['pages']['gpt-6.2-sol-low-panel'])]
            for summary in other['rows']:
                if summary['stratum'] == sid:
                    route = ('hydrogen' if 'Hydrogen' in summary['reader'] else
                             'vision-named' if 'de-DE' in summary['setting'] else 'vision-auto')
                    routes.append((summary, other['pages'][f'{sid}/{route}']))
            self.check_scores(sid, draw, routes)

    def test_second_batch_scores_every_retained_page_including_capped_reads(self):
        rows = [json.loads(line) for line in (build.PUBLIC / build.extension_manifest.NAME).read_text().splitlines()]
        other = json.loads((build.PUBLIC / 'ext-clean-print-b2.json').read_text())
        expected = set()
        for sid in ('E6', 'E7', 'E8', 'E9', 'E12', 'L10'):
            draw = [r for r in rows if r['stratum'] == sid]
            sol = json.loads((build.PUBLIC / f'ext-{sid.lower()}-gpt-6.2-sol.json').read_text())
            routes = [(sol['rows'][0], sol['pages']['gpt-6.2-sol-low-panel'])]
            keys = ['hydrogen']
            if sid in ('E7', 'E8', 'E9'):
                keys.append('paddle')
            if sid in ('E6', 'E7', 'L10'):
                keys.extend(['lightonocr3-4b', 'ovisocr3', 'vision-named'])
            if sid != 'E12':
                keys.append('vision-auto')
            summaries = [s for s in other['rows'] if s['stratum'] == sid]
            self.assertEqual(len(summaries), len(keys))
            for key, summary in zip(keys, summaries):
                name = f'{sid}/{key}'
                expected.add(name)
                scores = other['pages'][name]
                if key == 'paddle':
                    self.assertEqual(summary['reader'], 'PaddleOCR-VL 1.6 bf16 (Mac, MLX)')
                    self.assertEqual(summary['with_text'], 5 if sid == 'E9' else len(draw))
                routes.append((summary, scores))
            self.check_scores(sid, draw, routes)
        self.assertEqual(set(other['pages']), expected)

    def test_cached_paddle_scores_cover_the_24_active_draws(self):
        rows = [json.loads(line) for line in (build.PUBLIC / build.extension_manifest.NAME).read_text().splitlines()]
        report = json.loads((build.PUBLIC / 'ext-paddle-cached-mlx.json').read_text())
        expected = set('E2 E3 E4 E5 E6 E11 E12 E13 E15 E16 E17 E18 L10 L13 L14 L15 L16 L34 '
                       'N14 N15 N22 N23 N25 N48'.split())
        self.assertCountEqual([row['stratum'] for row in report['rows']], expected)
        self.assertEqual(set(report['pages']), expected)
        self.assertEqual(sum(row['pages'] for row in report['rows']), 910)
        for summary in report['rows']:
            sid = summary['stratum']
            draw = [row for row in rows if row['stratum'] == sid]
            page_scores = report['pages'][sid]
            self.assertCountEqual([(r['source'], r['page_id']) for r in draw],
                                  [(r['source'], r['page']) for r in page_scores])
            self.check_scores(sid, draw, [(summary, page_scores)])
            self.assertEqual(report['diagnostics'][sid]['capped'], summary['pages'] - summary['with_text'])

    def test_third_batch_scores_exact_rebuilt_draws(self):
        rows = [json.loads(line) for line in (build.PUBLIC / build.extension_manifest.NAME).read_text().splitlines()]
        report = json.loads((build.PUBLIC / 'ext-clean-print-b3.json').read_text())
        floors = {'N8': 37, 'N9': 40, 'N16': 40, 'N20': 36}
        self.assertEqual(sum(row['pages'] for row in report['rows']), 387)
        self.assertEqual({row['stratum'] for row in report['rows']}, set(floors))
        for sid, count in floors.items():
            draw = [row for row in rows if row['stratum'] == sid]
            self.assertEqual(len(draw), count)
            self.assertTrue(all(row.get('reference_source_sha256') for row in draw))
            scores = [scores for key, scores in report['pages'].items() if key.split('/')[0] == sid]
            summaries = [summary for summary in report['rows'] if summary['stratum'] == sid]
            self.assertTrue(scores)
            self.check_scores(sid, draw, zip(summaries, scores, strict=True))

    def check_scores(self, sid, draw, routes):
        for summary, scores in routes:
            with self.subTest(draw=sid, reader=summary['reader'], setting=summary['setting']):
                self.assertEqual(summary['stratum'], sid)
                self.assertCountEqual([r['page_id'] for r in draw], [r['page'] for r in scores])
                if all('truth_chars' in r for r in draw):
                    self.assertEqual(summary['truth_chars'], sum(r['truth_chars'] for r in draw))
                else:
                    self.assertGreater(summary['truth_chars'], 0)
                self.assertEqual(summary['with_text'], sum(r['ok'] for r in scores))
                for metric in ('nes', 'word_f1'):
                    self.assertTrue(all(r[metric] == 0 for r in scores if not r['ok']))
                    self.assertAlmostEqual(summary[metric], sum(r[metric] for r in scores) / len(draw))

    def test_hybrid_gt_tiers_and_review_evidence(self):
        strata = build.gt_integrity.review_record()['strata']
        # Every reviewed stratum must carry non-empty review_evidence.
        missing = [sid for sid, entry in strata.items() if not entry.get('review_evidence', '').strip()]
        self.assertEqual(missing, [])
        # Single-proofreader level-3 and mixed proofread/validated Wikisource strata are Tier 2.
        # Dynamically require every stratum with any level-3 page in manifest-ext-v1.jsonl to be Tier 2,
        # plus the non-manifest-tagged Tier 2 strata recorded during the Pass 24 audit.
        manifest_rows = [json.loads(line) for line in (build.PUBLIC / build.extension_manifest.NAME).read_text().splitlines()]
        manifest_q3_strata = set()
        for row in manifest_rows:
            for key in ('reference_quality', 'quality', 'proofreading_level'):
                val = row.get(key)
                if val is not None and str(val).strip() in ('3', 'q3'):
                    manifest_q3_strata.add(row['stratum'])
        expected_tier2 = manifest_q3_strata | {'N16', 'N20', 'N23', 'N37'}
        actual_tier2 = {sid for sid, entry in strata.items() if entry['gt_origin'] == 'external-human-unreviewed'}
        self.assertTrue(expected_tier2.issubset(actual_tier2), f'missing Tier 2: {sorted(expected_tier2 - actual_tier2)}')
        # N50 stays Tier 1 under the Hybrid rule (peer-reviewed dataset paper + RTF cross-check).
        self.assertEqual(strata['N50']['gt_origin'], 'external-human-verified')
        self.assertIn('peer-reviewed', strata['N50']['review_evidence'])
        # Built world_era items carry matching gt_origin and gt_tier for every extension stratum.
        panel = json.loads((build.HERE / 'data/panel-data.json').read_text())['public']
        for item in panel['world_era']['items']:
            if item['corpus'] == 'extension':
                sid = item.get('parent_stratum') or item['id']
                expected_origin = strata[sid]['gt_origin']
                self.assertEqual(item['gt_origin'], expected_origin, sid)
                self.assertEqual(
                    item['gt_tier'],
                    'Tier 2' if expected_origin == 'external-human-unreviewed' else 'Tier 1',
                    sid,
                )
                if expected_origin == 'external-human-unreviewed':
                    self.assertIn('Tier 2', item['note'], sid)
