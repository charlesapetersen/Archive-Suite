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
            for summary, scores in routes:
                with self.subTest(draw=sid, reader=summary['reader'], setting=summary['setting']):
                    self.assertEqual(summary['stratum'], sid)
                    self.assertCountEqual([r['page_id'] for r in draw], [r['page'] for r in scores])
                    self.assertEqual(summary['truth_chars'], sum(r['truth_chars'] for r in draw))
                    self.assertEqual(summary['with_text'], sum(r['ok'] for r in scores))
                    for metric in ('nes', 'word_f1'):
                        self.assertAlmostEqual(summary[metric], sum(r[metric] for r in scores) / len(draw))
