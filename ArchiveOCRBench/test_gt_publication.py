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
