"""W46.newspaper-photo-truth offline tests: the hashed order and its caps, the screen's parse, the set's choice, the
owner-time estimate, and that owner_set_grow runs on this item's cache. Synthetic data only; no corpus, no network.
Run (from this directory): /usr/local/bin/python3 -m unittest test_newspaper_photo_truth"""
import json
import tempfile
import unittest
import zipfile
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
                self.assertIn('Only kept pages are eligible', out)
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


class ScopedFold(unittest.TestCase):
    def setUp(self):
        self.rows = [{'id': f'n{i}', 'order': i, 'screen': {'source': 'NEWSPAPER'}}
                     for i in (5, 2, 4, 3, 1)]
        self.comparison = {
            'a': 'drafter A', 'b': 'drafter B', 'c': None, 'missing': ['n3'],
            'pages': [
                {'id': pid, 'a_text': 'one wrong', 'language': ['English', 'English'],
                 'spans': [{'agreed': 'one'}, {'a': 'wrong', 'b': 'two'}],
                 'controls': [{'span': 0, 'w0': 0, 'w1': 1}]}
                for pid in ('n5', 'n4', 'n1', 'n2')
            ],
        }
        self.key = {
            'build': 'frozen', 'a': 'drafter A', 'b': 'drafter B', 'c': None,
            'pages': {p['id']: {
                'a_sha': N.sh256(p['a_text']), 'set': 'news',
                'places': {'c0_0': {'control': True, 'span': 0, 'w0': 0, 'w1': 1},
                           'd1': {'span': 1, 'options': ['a', 'b']}},
            } for p in self.comparison['pages']},
        }
        self.complete = {'c0_0': 'y', 'd1': '2'}

    def test_missing_control_and_invalid_dispute_do_not_export(self):
        answers = {'_build': 'frozen', 'n1': {'d1': '2'}, 'n2': {'c0_0': 'y', 'd1': '0'},
                   'n4': self.complete, 'n5': self.complete}
        result = N.scoped_fold(self.rows, self.comparison, self.key, answers, [], False)
        self.assertEqual(result['scope'], ['n1', 'n2', 'n3', 'n4'])
        pages = result['pages']
        self.assertEqual([r['status'] for r in pages.values()],
                         ['answers pending', 'answers pending', 'missing draft', 'kept'])
        self.assertEqual([r['text'] for r in pages.values()], [None, None, None, 'one two'])
        self.assertEqual(pages['n1']['counts']['control open'], 1)
        self.assertEqual(pages['n2']['counts']['dispute open'], 1)

    def test_notes_and_exclusions_are_applied_before_export(self):
        answers = {'_build': 'frozen', 'n1': self.complete, 'n2': self.complete,
                   '_notes': {'n1': 'private exclusion', 'n2/c0_0': 'private correction'}}
        pending = N.scoped_fold(self.rows, self.comparison, self.key, answers, [], False)
        self.assertTrue(pending['notes_pending'])
        self.assertIsNone(pending['pages']['n2']['text'])
        answers['n2'] = {'c0_0': '=corrected', 'd1': '2'}
        applied = N.scoped_fold(self.rows, self.comparison, self.key, answers, ['n1'], True)
        self.assertEqual(applied['pages']['n1']['status'], 'excluded by owner')
        self.assertIsNone(applied['pages']['n1']['text'])
        self.assertEqual(applied['pages']['n2']['text'], 'corrected two')
        with self.assertRaisesRegex(ValueError, 'outside the first four'):
            N.scoped_fold(self.rows, self.comparison, self.key, answers, ['n5'], True)

    def test_repeat_fold_replaces_previous_scoreable_set_and_rejects_stale_inputs(self):
        with tempfile.TemporaryDirectory() as root, patch.object(N, 'OUT', Path(root)), \
                patch.object(G, 'load_pages', return_value=self.rows), patch('builtins.print'):
            private = Path(root)
            (private / 'sheet').mkdir()
            (private / 'truth').mkdir()
            (private / 'truth/n5.txt').write_text('stale legacy text')
            (private / 'sheet/key.json').write_text(json.dumps(self.key))
            comparison = private / 'compare.json'
            comparison.write_text(json.dumps(self.comparison))
            answers = private / 'sheet/answers.json'
            args = SimpleNamespace(answers=answers, exclude=[], notes_reviewed=False)
            with self.assertRaisesRegex(ValueError, 'required before scoring'):
                N.scoring_references('independent reader')
            answers.write_text(json.dumps({'_build': 'frozen', 'n1': self.complete, 'n2': self.complete}))
            N.cmd_fold(args)
            self.assertEqual(N.scoring_references('independent reader'), {'n1': 'one two', 'n2': 'one two'})
            with self.assertRaisesRegex(ValueError, 'owner-ruled spans'):
                N.scoring_references('drafter A')
            answers.write_text(json.dumps({'_build': 'frozen', 'n2': self.complete, 'n1': {'d1': '2'}}))
            N.cmd_fold(args)
            self.assertEqual(N.scoring_references('independent reader'), {'n2': 'one two'})
            self.comparison['pages'][0]['a_text'] = 'changed draft'
            comparison.write_text(json.dumps(self.comparison))
            with self.assertRaisesRegex(ValueError, 'stale'):
                N.scoring_references('independent reader')

    def test_fold_rejects_mismatched_build_and_question_key(self):
        with self.assertRaisesRegex(SystemExit, 'another build'):
            N.scoped_fold(self.rows, self.comparison, self.key, {'_build': 'other'}, [], False)
        self.key['pages']['n1']['places']['c0_0']['w1'] = 3
        with self.assertRaisesRegex(ValueError, 'sheet questions differ'):
            N.scoped_fold(self.rows, self.comparison, self.key, {'_build': 'frozen'}, [], False)


class StudentPack(unittest.TestCase):
    def cache(self, root):
        items = [{
            'page': page, 'img': f'../prep/{image}.jpg', 'turn': 0, 'ask_text': False,
            'fields': [('screened as', 'newspaper, 1 columns (Internal Model)')],
            'places': [{'id': 'd0', 'kind': 'dispute', 'texts': ['to-day', 'today'],
                        'left': 'Read', 'right': 'below', 'box': [.2, .3, .1, .05], 'at': None}],
        } for page, image in [('n1', 'aa'), ('n2', 'bb')]]
        build = N.sh256(json.dumps(items, sort_keys=True))[:12]
        key = {'build': build, 'pages': {p['page']: {'places': {'d0': {}}} for p in items}}
        (root / 'sheet').mkdir()
        (root / 'prep').mkdir()
        (root / 'sheet/index.html').write_text(f"<script>\nconst items={json.dumps(items)};const BUILD='{build}';</script>")
        (root / 'sheet/key.json').write_text(json.dumps(key))
        (root / 'prep/aa.jpg').write_bytes(b'image one')
        (root / 'prep/bb.jpg').write_bytes(b'image two')
        return items, key

    def test_packet_is_self_contained_and_keeps_the_build_and_questions(self):
        with tempfile.TemporaryDirectory() as t, patch.object(N, 'OUT', Path(t)), \
                patch.object(N, 'HANDOFF', Path(t) / 'handoff'):
            root = Path(t)
            items, key = self.cache(root)
            before = {f.name: f.read_bytes() for f in (root / 'sheet').iterdir()}
            path = N.student_pack('s1')
            prefix = 'newspaper-review-s1/'
            with zipfile.ZipFile(path) as z:
                names = {name.removeprefix(prefix) for name in z.namelist()}
                readme = z.read(prefix + '00_READ_ME_FIRST.html').decode()
                html = z.read(prefix + 'START_HERE.html').decode()
                data = z.read(prefix + 'support_files/pages.js').decode()
                packaged = json.loads(data.removeprefix('window.assignment = ').removesuffix(';\n'))
                self.assertEqual(z.read(prefix + 'support_files/photos/n2.jpg'), b'image two')
            self.assertEqual(names, {'00_READ_ME_FIRST.html', 'START_HERE.html', 'support_files/pages.js',
                                     'support_files/review.js', 'support_files/review.css',
                                     'support_files/photos/n1.jpg', 'support_files/photos/n2.jpg'})
            self.assertIn('all 2 pages', readme)
            for text in ('Why this work matters', 'How to do this task', 'Rules &amp; Examples',
                         'Three worked examples', 'Save Backup File', 'Load Previous Backup'):
                self.assertIn(text, readme)
                self.assertIn(text, html)
            self.assertIn('<strong>Unzip', readme)
            self.assertIn('Extract All', readme)
            self.assertNotIn('../', data)
            self.assertNotIn('Internal Model', data)
            self.assertEqual(packaged['build'], key['build'])
            self.assertEqual(packaged['storageKey'], f"w46-newspaper-student-s1-{key['build']}")
            self.assertEqual(packaged['filename'], 'newspaper-photo-truth-answers-s1.json')
            for original, actual in zip(items, packaged['items']):
                self.assertEqual(actual['places'], original['places'])
                self.assertEqual(actual['turn'], original['turn'])
                self.assertEqual(actual['fields'], [['Page type and column count', 'newspaper, 1 column']])
            self.assertEqual({f.name: f.read_bytes() for f in (root / 'sheet').iterdir()}, before)
            self.assertEqual(path.stat().st_mode & 0o777, 0o600)
            self.assertIn(key['build'], (Path(t) / 'handoff/OWNER-HANDOFF.txt').read_text())

    def test_refuses_changed_questions_and_inconsistent_inputs(self):
        for change, message in [('anchor', 'template changed'), ('text', 'same build'), ('stamp', 'same build'),
                                ('page key', 'pages differ'), ('place key', 'questions differ')]:
            with self.subTest(change), tempfile.TemporaryDirectory() as t, patch.object(N, 'OUT', Path(t)), \
                    patch.object(N, 'HANDOFF', Path(t) / 'handoff'):
                root = Path(t)
                _, key = self.cache(root)
                html = root / 'sheet/index.html'
                if change == 'anchor':
                    html.write_text(html.read_text().replace('const items=', 'const renamed='))
                elif change == 'text':
                    html.write_text(html.read_text().replace('to-day', 'tonight', 1))
                elif change == 'stamp':
                    html.write_text(html.read_text().replace(key['build'], '0' * 12))
                elif change == 'page key':
                    del key['pages']['n2']
                elif change == 'place key':
                    del key['pages']['n1']['places']['d0']
                (root / 'sheet/key.json').write_text(json.dumps(key))
                with self.assertRaisesRegex(ValueError, message):
                    N.student_pack()
                self.assertFalse(N.HANDOFF.exists())
        with self.assertRaisesRegex(ValueError, 'short lower-case'):
            N.student_pack('../x')

    def test_missing_image_does_not_replace_an_existing_packet(self):
        with tempfile.TemporaryDirectory() as t, patch.object(N, 'OUT', Path(t)), \
                patch.object(N, 'HANDOFF', Path(t) / 'handoff'):
            self.cache(Path(t))
            path = N.student_pack()
            original = path.read_bytes()
            (Path(t) / 'prep/bb.jpg').unlink()
            with self.assertRaises(FileNotFoundError):
                N.student_pack()
            self.assertEqual(path.read_bytes(), original)


if __name__ == '__main__':
    unittest.main()
