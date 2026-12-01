"""W46.newspaper-photo-truth offline tests: the hashed order and its caps, the screen's parse, the set's choice, the
owner-time estimate, and that owner_set_grow runs on this item's cache. Synthetic data only; no corpus, no network.
Run (from this directory): /usr/local/bin/python3 -m unittest test_newspaper_photo_truth"""
import json
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import Mock, patch

import newspaper_photo_truth as N
import owner_set_grow as G


class Draw(unittest.TestCase):
    def test_order_is_the_salted_hash_and_stable(self):
        paths = [f'C{i % 3}/f{i % 5}/{i:03d}.pdf' for i in range(40)]
        self.assertEqual(N.hashed_order(paths), N.hashed_order(list(reversed(paths))))
        self.assertEqual(N.hashed_order(paths)[0], min(paths, key=lambda p: N.sh256(N.SALT + p)))

    def test_caps_count_only_pages_that_were_taken(self):
        order = ['A/x/1.pdf', 'A/x/2.pdf', 'A/x/3.pdf', 'A/y/1.pdf', 'B/z/1.pdf', 'A/y/2.pdf']
        gen = N.capped(order, folder_max=1, collection_max=2)
        got, ok = [], None
        try:
            while True:
                p = gen.send(ok) if ok is not None else next(gen)
                ok = p != 'A/x/1.pdf'            # the first one is unreadable: it does not use up A/x's place
                if ok:
                    got.append(p)
        except StopIteration:
            pass
        self.assertEqual(got, ['A/x/2.pdf', 'A/y/1.pdf', 'B/z/1.pdf'])   # A/x/3: folder full; A/y/2: collection full

    def test_collection_is_the_top_level_folder(self):
        self.assertEqual(N.collection('Hoover Institute/Zschau/IMG 1.pdf'), 'Hoover Institute')

    def test_topup_preserves_original_draw_and_counts_it_against_the_higher_caps(self):
        order = ['A/x/1.pdf', 'A/x/2.pdf', 'A/x/3.pdf', 'A/y/1.pdf', 'A/z/1.pdf', 'B/x/1.pdf']
        self.assertEqual(list(N.capped(order, 1, 2, topup=(2, 3))),
                         ['A/x/1.pdf', 'A/y/1.pdf', 'B/x/1.pdf', 'A/x/2.pdf'])


class Screen(unittest.TestCase):
    def test_parse(self):
        self.assertEqual(N.parse_screen('SOURCE: NEWSPAPER\nCOLUMNS: 6'), {'source': 'NEWSPAPER', 'columns': 6})
        self.assertEqual(N.parse_screen('**SOURCE:** magazine\nCOLUMNS: **3**'), {'source': 'MAGAZINE', 'columns': 3})
        self.assertEqual(N.parse_screen('SOURCE: OTHER'), {'source': 'OTHER', 'columns': None})
        self.assertIsNone(N.parse_screen('It is a newspaper.'))
        self.assertIsNone(N.parse_screen(None))

    def test_choose_takes_camera_original_newspapers_in_draw_order_up_to_target(self):
        rows = [{'id': f'n{i}', 'order': o} for i, o in enumerate([5, 1, 3, 2, 4])]
        screens = {'n0': {'source': 'NEWSPAPER'}, 'n1': {'source': 'MAGAZINE'}, 'n2': {'source': 'NEWSPAPER'},
                   'n3': {'source': 'NEWSPAPER'}, 'n4': None}
        photos = {'n0', 'n1', 'n2', 'n4'}
        self.assertEqual([r['id'] for r in N.choose(rows, screens, photos, target=2)], ['n2', 'n0'])

    def test_screen_stops_before_sending_the_next_image_if_the_reply_fails(self):
        gateway = Mock()
        gateway.call.return_value = {
            'meta': {'http': 422, 'finish': None, 'cost': 0},
            'raw': None,
        }
        rows = [{'id': 'n001'}, {'id': 'n002'}]
        with patch.object(N, 'candidates', return_value=rows), patch.object(G, 'gateway', return_value=gateway), \
                patch.object(G, 'draft_image_bytes', return_value=b'image'):
            with self.assertRaisesRegex(SystemExit, r'n001: incomplete reply \(HTTP 422\)'):
                N.cmd_screen(SimpleNamespace(limit=None))
        gateway.call.assert_called_once()


class Size(unittest.TestCase):
    def test_rate_and_estimate(self):
        rows = [{'kind': {'a': 'printed', 'b': 'printed'}, 'n_disputes': 10, 'words': {'a': 900, 'b': 1100}},
                {'kind': {'a': 'typewritten', 'b': 'printed'}, 'n_disputes': 30, 'words': {'a': 1000, 'b': 1000}}]
        self.assertAlmostEqual(N.dispute_rate(rows, 'printed'), 10.0)
        self.assertAlmostEqual(N.dispute_rate(rows), 20.0)
        e = N.estimate([2000, 2000], 10.0, controls=0)
        self.assertEqual((e['pages'], e['words'], e['disputes']), (2, 4000, 40))
        self.assertEqual(e['minutes'], round(G.owner_minutes(2, 40, 0, 0)))


class Wiring(unittest.TestCase):
    def test_owner_set_grow_runs_on_this_cache_and_cap(self):
        self.assertEqual(G.OUT, N.OUT)
        self.assertEqual(G.CAP, N.CAP)
        self.assertLessEqual(N.CAP, 7.0)
        self.assertEqual(G.image({'key': 'k'}), N.OUT / 'prep' / 'k.jpg')

    def test_compare_removes_only_standalone_tokens_ignored_by_the_word_scorer(self):
        raw = {'text': 'Head • [illegible] | “body,” ☐ body|word — End', 'kind': 'printed'}
        with patch.object(G, 'draft', return_value=raw):
            got = N.draft_for_comparison('reader', {'id': 'n001'})
        self.assertEqual(got['text'], 'Head [illegible] “body,” body|word — End')
        self.assertEqual(got['kind'], 'printed')
        self.assertIn('☐', raw['text'])

    def test_filtered_draft_is_preserved_without_resending_or_reviewing_it(self):
        gateway = Mock()
        gateway.spent.return_value = 0
        row = {'id': 'n001'}
        label = 'gpt5.6-luna-gw'
        reply = {'meta': {'finish': 'content_filter'}, 'raw': None}
        with tempfile.TemporaryDirectory() as root, patch.object(G, 'OUT', Path(root)):
            path = G.draft_path(label, row)
            path.parent.mkdir(parents=True)
            path.write_text(json.dumps(reply))
            with patch.object(G, 'gateway', return_value=gateway), patch.object(G, 'load_pages', return_value=[row]), \
                    patch.object(G, 'draft_image_bytes', return_value=b'image'), patch('builtins.print'):
                N.cmd_draft(SimpleNamespace(drafter='gpt-5.6-luna', limit=1, concurrency=1))
            gateway.call.assert_not_called()
            self.assertIsNone(N.draft_for_comparison(label, row))
            self.assertEqual(json.loads(path.read_text()), reply)


class Report(unittest.TestCase):
    def test_counts_only_and_pending_steps(self):
        old = N.OUT
        with tempfile.TemporaryDirectory() as t:
            N.OUT = G.OUT = Path(t)
            try:
                rows = [{'id': f'n{i:03d}', 'set': 'news', 'key': f'k{i}', 'folder': 'Secret Coll/Folder X',
                         'name': f'Private Name {i}.pdf', 'source': 'original (exact name)', 'vision_words': w,
                         'order': i} for i, w in enumerate([300, 500, 900], 1)]
                text = ''.join(json.dumps(r) + '\n' for r in rows)
                (N.OUT / 'candidates.jsonl').write_text(text)
                (N.OUT / 'pages.jsonl').write_text(text)
                (N.OUT / 'draw.json').write_text(json.dumps({'pool': 6285, 'candidates': 3, 'failed': [],
                    'folder_max': 3, 'collection_max': 8, 'collections': {'Secret Coll': 3}}))
                (N.OUT / 'sorter.tsv').write_text('id\tvision_kind\nn001\tnewspaper\nn002\tphotograph\n')
                out = '\n'.join(N.report_lines())
                self.assertIn('6,285', out)
                self.assertIn('median 500, range 300-900', out)
                self.assertIn('1 newspaper', out)
                self.assertIn('not made yet', out)
                self.assertIn('## Measurement card', out)
                self.assertNotIn('## The screen', out)
                for leak in ('Secret', 'Folder X', 'Private Name'):
                    self.assertNotIn(leak, out)
                (N.OUT / 'screen').mkdir()
                (N.OUT / 'prep').mkdir()
                for r in rows[:2]:
                    (N.OUT / 'prep' / f"{r['key']}.json").write_text(json.dumps({
                        'source': 'original', 'camera': 'Apple iPad', 'taken': '2020:01:01 00:00:00'}))
                (N.OUT / 'prep' / 'k3.json').write_text(json.dumps({'source': 'pdf image (no original)'}))
                for r, a in zip(rows[:2], ('SOURCE: NEWSPAPER\nCOLUMNS: 5', 'SOURCE: OTHER')):
                    N.screen_path(r).write_text(json.dumps({'raw': a}))
                with patch('builtins.print'):
                    N.cmd_select(SimpleNamespace(limit=2))
                self.assertEqual([r['id'] for r in G.load_pages()], ['n001'])
                self.assertIn('kept local without screening was 1', '\n'.join(N.report_lines()))
                N.screen_path(rows[2]).write_text(json.dumps({'raw': 'SOURCE: NEWSPAPER'}))
                out = '\n'.join(N.report_lines())
                self.assertIn('2 newspaper, 1 other', out)
                self.assertIn('the first 1 of 1 screened newspapers', out)
                self.assertIn("sorter calls 1 of them newspaper", out)
            finally:
                N.OUT = G.OUT = old


if __name__ == '__main__':
    unittest.main()
