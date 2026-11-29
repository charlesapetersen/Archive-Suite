"""W41.mac-local-measure and W41.mac-local-hw reports on synthetic scratch readings; no corpus, model or network.
Needs the scorer's packages: uv run --with rapidfuzz --with 'sacrebleu==2.5.1' python -m unittest test_ocr_mac_local
"""
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import ocr_panel as P
import ocr_mac_local as M


class MacLocal(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory(); self.addCleanup(tmp.cleanup)
        root = Path(tmp.name)
        (root / 'truth/truth').mkdir(parents=True)
        pages = ['p001', 'p002', 'p086']  # p086 is agreement-only: never in the penalty
        for p in pages:
            (root / 'truth/truth' / (p + '.txt')).write_text('the quick brown fox')
        jobs = [{'id': p + '-original', 'page': p, 'scale': 'original'} for p in pages]
        rows = [{'page': p, 'kind': 'typewritten'} for p in pages]
        self.patches = [patch.object(P, 'CACHE', root / 'cache'), patch.object(P, 'TRUTH', root / 'truth'),
                        patch.object(P, 'RESULTS', root / 'out'), patch.object(M, 'OUT', root / 'cache/local/k'),
                        patch.object(M, 'REPORT', root / 'out/r.md'), patch.object(M, 'HW_REPORT', root / 'out/hw.md'), patch.object(M, 'GROUPS', root / 'out/ocr-mac-local-groups.csv'), patch.object(P, 'rows', return_value=rows),
                        patch.object(P, 'manifest', return_value={'jobs': jobs}),
                        patch.dict('os.environ', {'OCRLAB': str(root / 'lab')})]
        for p in self.patches:
            p.start(); self.addCleanup(p.stop)
        (root / 'out').mkdir()
        self.root = root

    def reading(self, side, page, text, **meta):
        d = (M.OUT if side == 'local' else P.CACHE / 'responses' / M.HOSTED)
        base = {'wall_s': 10, 'first_token_s': 2, 'prompt_tokens': 100, 'completion_tokens': 20, 'gen_tps': 20,
                'mlx_peak_gb': 7, 'load_s': 5, 'status': 'ok', 'finish': 'stop'}
        P.save(d / (page + '-original.json'), {'meta': {**base, **meta},
               'parsed': None if text is None else {'kind': 'typewritten', 'table': False, 'text': text}})

    def test_penalty_is_paired_and_excludes_agreement_pages(self):
        for p in ('p001', 'p002', 'p086'):
            self.reading('hosted', p, 'the quick brown fox')
        self.reading('local', 'p001', 'the quick brown fox')
        self.reading('local', 'p002', None, status='failed', finish='length', wall_s=40)  # a failure scores as empty
        self.reading('local', 'p086', 'zzz', wall_s=100)
        M.report()
        out = (self.root / 'out/r.md').read_text()
        self.assertIn('4-bit penalty (local − hosted NES): -50.00 points** over 2 pages', out)
        self.assertIn('1 failed (1 hit max_tokens)', out)
        self.assertIn('median 40 s per page. The 3 serial attempts averaged 50.00 s', out)
        self.assertIn('102,000 attempts would take about 59.0 days', out)
        self.assertIn('p002 (typewritten): hosted 100.0 → local 0.0 (local reading failed: length)', out)
        self.assertNotIn('quick brown', out)  # no page text in the public report
        groups = (self.root / 'out/ocr-mac-local-groups.csv').read_text().splitlines()
        self.assertIn('qwen3-vl-8b-mlx4,kind,typewritten,2,1,0.5,', '\n'.join(groups))
        self.assertNotIn('quick brown', '\n'.join(groups))

    def test_format_slip_has_a_lenient_figure(self):
        for p in ('p001', 'p002'):
            self.reading('hosted', p, 'the quick brown fox')
        self.reading('local', 'p001', 'the quick brown fox')
        self.reading('local', 'p002', None, status='failed', finish='stop')
        P.save(M.OUT / 'p002-original.raw.json', {'text': 'KIND: typewritten with notes\nTABLE: no\nTEXT:\nthe quick brown fox'})
        M.report()
        out = (self.root / 'out/r.md').read_text()
        self.assertIn('-50.00 points** over 2 pages', out)  # strict: the panel's parser scores it empty
        self.assertIn('1 local reading(s) ended normally but broke the reply format', out)
        self.assertIn('the penalty is **+0.00 points**', out)

    def test_incomplete_run_says_so(self):
        for p in ('p001', 'p002'):
            self.reading('hosted', p, 'the quick brown fox')
        self.reading('local', 'p001', 'the quick brown fox')
        M.report()
        out = (self.root / 'out/r.md').read_text()
        self.assertIn('Incomplete: 1 of 2 accuracy pages', out)
        self.assertIn('+0.00 points** over 1 pages', out)

    def test_handwriting_models_join_the_groups_csv(self):
        for p in ('p001', 'p002', 'p086'):
            self.reading('hosted', p, 'the quick brown fox')
        self.reading('local', 'p001', 'the quick brown fox')
        lighton = M.out_dir('lightonocr-3-4b-mlx8')
        P.save(lighton / 'p001-original.json', {'meta': {'wall_s': 18, 'first_token_s': 3, 'prompt_tokens': 3086,
               'completion_tokens': 300, 'gen_tps': 30, 'mlx_peak_gb': 6.4, 'load_s': 2, 'status': 'ok', 'finish': 'stop'},
               'parsed': M.parse(M.HW['lightonocr-3-4b-mlx8'], 'the quick brown fox\n')})
        qwen = M.out_dir('qwen3.5-9b-mlx4')
        P.save(qwen / 'p002-original.json', {'meta': {'wall_s': 30, 'first_token_s': 5, 'prompt_tokens': 4000,
               'completion_tokens': 400, 'gen_tps': 20, 'mlx_peak_gb': 8.7, 'load_s': 3, 'status': 'ok', 'finish': 'stop'},
               'parsed': {'kind': 'typewritten', 'table': False, 'text': 'the quick brown'}})
        P.save(P.CACHE / 'responses' / 'qwen3.5-9b' / 'p002-original.json',
               {'meta': {}, 'parsed': {'kind': 'typewritten', 'table': False, 'text': 'the quick brown fox'}})
        M.report()
        out = (self.root / 'out/hw.md').read_text()
        self.assertIn('**Incomplete: 1 of 2 accuracy pages read.**', out)
        self.assertIn('| Mac MLX (lightonocr-3-4b-mlx8) | 1/1 | 100.00 |', out)
        self.assertIn('| hosted bf16 (qwen3.5-9b) | 1/1 | 100.00 |', out)
        self.assertIn('**Mac 4-bit − hosted bf16 NES: -21.05 points** over 1 pages', out)
        self.assertNotIn('quick brown', out)
        groups = (self.root / 'out/ocr-mac-local-groups.csv').read_text()
        self.assertIn('lightonocr-3-4b-mlx8,all,accuracy-96,1,1,1.0,', groups)
        self.assertIn('qwen3.5-9b-mlx4,kind,typewritten,1,1,', groups)
        self.assertIn('qwen3-vl-8b-mlx4,all,accuracy-96,1,1,1.0,', groups)

    def test_hw_card_provenance_and_coverage_survive_regeneration(self):
        from ocr_card import TRUTH_96

        for page in ('p001', 'p002', 'p086'):
            self.reading('local', page, 'the quick brown fox')
            self.reading('hosted', page, 'the quick brown fox')
            source = M.OUT / (page + '-original.json')
            for key, spec in M.HW.items():
                P.save(M.out_dir(key) / source.name, json.loads(source.read_text()))
                if spec['hosted']:
                    P.save(P.CACHE / 'responses' / spec['hosted'] / source.name,
                           json.loads(source.read_text()))
        # Exercise the normal report writer twice, including every model's accuracy/runtime tables.
        reports = []
        for _ in range(2):
            M.report_hw()
            reports.append(M.HW_REPORT.read_text())
            self.assertIn('- **Truth.** ' + TRUTH_96, reports[-1])
            self.assertIn('10 places unresolved', reports[-1])
            self.assertIn('none read the public 895 on the Mac', reports[-1])
            self.assertIn('LightOnOCR-3-4B bf16 on FarmShare', reports[-1])
            self.assertIn('Qwen3.5-9B bf16 on Sherlock vLLM', reports[-1])
            self.assertIn('Xiaomi-OCR-0 and PaddleOCR-VL 1.6 bf16 on Sherlock', reports[-1])
            self.assertIn('Granite has no 895 score: its cluster pilot was refused', reports[-1])
            self.assertIn('not a runtime penalty estimate', reports[-1])
            self.assertNotIn("these routes' 895 figures are Sherlock's", reports[-1])
            for key in M.HW:
                self.assertIn(f'| Mac MLX ({key}) | 2/2 | 100.00 |', reports[-1])
                self.assertIn(f'## Speed and memory: {key}', reports[-1])
            self.assertEqual(reports[-1].count('## Measurement card'), 1)
            self.assertNotIn('quick brown', reports[-1])
        self.assertEqual(*reports)

    def test_plain_reply_is_scored_whole(self):
        spec = M.HW['lightonocr-3-4b-mlx8']
        self.assertEqual(M.parse(spec, '  KIND: x\nsome text\n')['text'], 'KIND: x\nsome text')
        self.assertIsNone(M.parse(spec, '   '))
        self.assertIsNone(M.parse(M.HW['qwen3.5-9b-mlx4'], 'no header at all'))


if __name__ == '__main__':
    unittest.main()
