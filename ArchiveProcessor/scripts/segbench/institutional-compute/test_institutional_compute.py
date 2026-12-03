"""W41.farmshare-plan offline tests: Slurm-limit parsing, and cluster_ocr.py and cluster_seg.py against a fake vLLM server on
localhost.
No cluster, GPU, corpus or paid API. Run: python3 -m unittest test_institutional_compute (from this directory)."""
import hashlib
import http.server
import io
import json
import os
from pathlib import Path
import subprocess
import shutil
import shlex
import sys
import tempfile
import threading
import time
import unittest
import unittest.mock

sys.path.insert(0, str(Path(__file__).resolve().parent))
import profiles as C  # noqa: E402
import limits as L  # noqa: E402
import cluster_ocr as F  # noqa: E402
import estimate as E  # noqa: E402

HERE = Path(__file__).resolve().parent
try:
    import ocr_panel_score  # noqa: F401
    SCORING = True
except ImportError:
    SCORING = False
try:
    import numpy  # noqa: F401
    NUMPY = True
except ImportError:
    NUMPY = False


class Limits(unittest.TestCase):
    def test_slurm_time_forms(self):
        for s, m in [('30', 30), ('30:15', 30), ('08:00:00', 480), ('1-00:00:00', 1440), ('7-00:00:00', 10080),
                     ('2-12', 3600), ('1-02:30', 1590), ('UNLIMITED', None), ('infinite', None), ('', None)]:
            self.assertEqual(L.minutes(s), m, s)

    # Shaped like the values docs.farmshare.stanford.edu/slurm published (2026-10-15), not cluster output.
    SINFO = 'normal*|(null)|2-00:00:00|20\nbigmem|(null)|2-00:00:00|2\ngpu|gpu:l40s:4(S:0-1)|2-00:00:00|6\n'
    QOS = ('normal||cpu=256,gres/gpu=3|128|1024\ninteractive|1-00:00:00|cpu=16,gres/gpu=1,mem=64G|3|3\n'
           'dev|08:00:00|cpu=8,gres/gpu=1,mem=32G|1|1\nlong|7-00:00:00|cpu=32|4|32\ngpu||gres/gpu=6|4|32\n')

    def test_parse_and_choose(self):
        parts = L.gpu_partitions(self.SINFO)
        self.assertEqual(parts, [('gpu', 4, 2880)])
        q = L.qos_table(self.QOS)
        self.assertEqual(q['gpu'], {'maxwall': None, 'gpus_pu': 6, 'jobs_pu': 4, 'submit_pu': 32})
        s = L.choose(parts, q, {'normal', 'gpu', 'interactive', 'dev'})
        self.assertEqual((s['IC_PARTITION'], s['IC_QOS'], s['IC_MAXGPU_PU'], s['IC_MAXJOBS_PU'], s['IC_MAXWALL_MIN']),
                         ('gpu', 'gpu', 6, 4, 2880))
        # A user not associated with the gpu QOS falls back to what they are allowed.
        s = L.choose(parts, q, {'normal'})
        self.assertEqual((s['IC_QOS'], s['IC_MAXGPU_PU']), ('normal', 3))
        # Slurm would not list the user's QOS: name none rather than guess one sbatch may refuse.
        self.assertEqual(L.choose(parts, q, set())['IC_QOS'], '')

    # What FarmShare itself reported on 2026-10-15: GPU nodes in BOTH `normal` and `gpu`, listed normal first, and
    # `normal` refusing the `gpu` QOS. The first run paired normal + gpu and sbatch said "Invalid qos specification".
    CLUSTER_SINFO = ('normal*|(null)|2-00:00:00|14\nnormal*|gpu:4(S:0-1)|2-00:00:00|6\n'
                     'bigmem|(null)|2-00:00:00|2\ngpu|gpu:4(S:0-1)|2-00:00:00|6\n')
    CLUSTER_QOS = ('normal||cpu=512,gres/gpu=1|128|1024\ninteractive||cpu=16,mem=64G|4|4\n'
                   'dev|08:00:00|cpu=8,mem=32G|1|1\nlong|7-00:00:00|cpu=128|4|32\ngpu||gres/gpu=4|4|32\n')
    CLUSTER_PARTS = ('PartitionName=normal AllowGroups=ALL AllowAccounts=ALL AllowQos=normal,long,interactive,dev '
                     'Default=YES QoS=normal\nPartitionName=bigmem AllowQos=ALL QoS=bigmem\n'
                     'PartitionName=gpu AllowGroups=ALL AllowAccounts=ALL AllowQos=ALL Default=NO QoS=gpu\n')
    CLUSTER_ALLOWED = {'bigmem', 'caddyshack', 'dev', 'gpu', 'interactive', 'long', 'normal'}

    def test_cluster_pairs_the_gpu_qos_with_a_partition_that_allows_it(self):
        parts = L.gpu_partitions(self.CLUSTER_SINFO)
        self.assertEqual(sorted(parts), [('gpu', 4, 2880), ('normal', 4, 2880)])
        allow = L.partition_qos(self.CLUSTER_PARTS)
        self.assertEqual(allow['normal'], {'normal', 'long', 'interactive', 'dev'})
        self.assertIsNone(allow['gpu'])
        s = L.choose(parts, L.qos_table(self.CLUSTER_QOS), self.CLUSTER_ALLOWED, allow)
        self.assertEqual((s['IC_PARTITION'], s['IC_QOS'], s['IC_MAXGPU_PU'], s['IC_MAXJOBS_PU'], s['IC_MAXWALL_MIN']),
                         ('gpu', 'gpu', 4, 4, 2880))
        # Without the gpu QOS the user gets normal's one GPU, on the normal partition that allows it.
        s = L.choose(parts, L.qos_table(self.CLUSTER_QOS), self.CLUSTER_ALLOWED - {'gpu'}, allow)
        self.assertEqual((s['IC_PARTITION'], s['IC_QOS'], s['IC_MAXGPU_PU']), ('normal', 'normal', 1))
        # If only `normal` had GPUs, its allow-list alone must keep the 4-GPU `gpu` QOS off it.
        s = L.choose([('normal', 4, 2880)], L.qos_table(self.CLUSTER_QOS), self.CLUSTER_ALLOWED, allow)
        self.assertEqual((s['IC_PARTITION'], s['IC_QOS']), ('normal', 'normal'))

    def test_no_gpu_partition_is_an_error(self):
        with self.assertRaises(SystemExit):
            L.choose(L.gpu_partitions('normal*|(null)|1:00:00|2\n'), {}, set())


LOOP_LINE = 'the same line again, and again\n'


class Fake(http.server.BaseHTTPRequestHandler):
    """Answers like vLLM's /v1/chat/completions, whole or streamed. The reply is chosen by the image's colour: black
    reads, red runs to the cap every time, yellow is a long page that fits only the panel's 8,192, blue loops until it
    is asked with a repetition penalty, green loops whatever it is asked."""
    seen = []

    def log_message(self, *a):
        pass

    def do_POST(self):
        b = json.loads(self.rfile.read(int(self.headers['Content-Length'])))
        Fake.seen.append(b)
        import base64
        img = base64.b64decode(b['messages'][0]['content'][0]['image_url']['url'].split(',', 1)[1])
        from PIL import Image
        r, g, bl = Image.open(io.BytesIO(img)).getpixel((0, 0))[:3]
        head = 'KIND: printed\nTABLE: no\nTEXT:\n'
        if r > 200 and g > 200:  # yellow
            content, finish = (head + 'a long page', 'stop') if b['max_tokens'] >= 8192 else (head + 'a long pa', 'length')
        elif r > 200:            # red: a reply cut off at max_tokens
            content, finish = head + 'half a pa', 'length'
        elif g > 200 or (bl > 200 and 'repetition_penalty' not in b):
            content, finish = head + LOOP_LINE * 2000, 'length'
        else:
            content, finish = head + 'The quick brown fox', 'stop'
        if not b.get('stream'):
            out = json.dumps({'choices': [{'message': {'content': content}, 'finish_reason': finish}],
                              'usage': {'prompt_tokens': 4873, 'completion_tokens': 9}}).encode()
            self.send_response(200); self.send_header('Content-Type', 'application/json')
            self.send_header('Content-Length', str(len(out))); self.end_headers(); self.wfile.write(out)
            return
        self.send_response(200); self.send_header('Content-Type', 'text/event-stream'); self.end_headers()
        pieces = [content[k:k + 8] for k in range(0, len(content), 8)]
        try:
            for k, piece in enumerate(pieces):
                c = {'delta': {'content': piece}, 'finish_reason': finish if k == len(pieces) - 1 else None}
                self.wfile.write(b'data: ' + json.dumps({'choices': [c]}).encode() + b'\n\n')
            self.wfile.write(b'data: ' + json.dumps({'choices': [], 'usage': {'prompt_tokens': 4873,
                             'completion_tokens': len(pieces)}}).encode() + b'\n\ndata: [DONE]\n\n')
        except (BrokenPipeError, ConnectionResetError):  # the client stopped reading: vLLM aborts the request here
            pass


class Driver(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.httpd = http.server.ThreadingHTTPServer(('127.0.0.1', 0), Fake)
        threading.Thread(target=cls.httpd.serve_forever, daemon=True).start()
        cls.url = f'http://127.0.0.1:{cls.httpd.server_port}'

    @classmethod
    def tearDownClass(cls):
        cls.httpd.shutdown()

    def setUp(self):
        Fake.seen.clear()
        self.tmp = Path(tempfile.mkdtemp(prefix='fs-ocr-test-'))

    def image(self, path, colour, size=(3000, 2000)):
        from PIL import Image
        path.parent.mkdir(parents=True, exist_ok=True)
        Image.new('RGB', size, colour).save(path)

    def bulk(self, *extra):
        cmd = [sys.executable, str(HERE / 'cluster_ocr.py'), 'bulk', '--cluster', 'Test Cluster', '--url', self.url, '--model', 'm',
               '--in', str(self.tmp / 'in'), '--out', str(self.tmp / 'out'), '--concurrency', '2', *extra]
        return subprocess.run(cmd, capture_output=True, text=True, timeout=120)

    def test_request_is_the_panel_request(self):
        F.Server(self.url, 'm', F.P.MAX_TOKENS, True).read(F.jpeg(self.mk('a.png', (0, 0, 0)), F.P.SIDE))
        b = Fake.seen[0]
        self.assertEqual(b['messages'][0]['content'][1]['text'], F.P.PROMPT)
        self.assertEqual((b['temperature'], b['max_tokens']), (0, 8192))
        self.assertEqual(b['chat_template_kwargs'], {'enable_thinking': False})

    def mk(self, name, colour, size=(3000, 2000)):
        p = self.tmp / 'in' / name; self.image(p, colour, size); return p

    def test_image_capped_like_the_panel(self):
        from PIL import Image
        im = Image.open(io.BytesIO(F.jpeg(self.mk('big.png', (0, 0, 0), (4800, 3000)), 2400)))
        self.assertEqual((im.format, im.size), ('JPEG', (2400, 1500)))
        im = Image.open(io.BytesIO(F.jpeg(self.mk('small.png', (0, 0, 0), (800, 600)), 2400)))
        self.assertEqual(im.size, (800, 600))  # never upscaled

    def test_bulk_writes_text_logs_failures_and_resumes(self):
        self.mk('box1/a.jpg', (0, 0, 0)); self.mk('box1/b.png', (0, 0, 0)); self.mk('c.jpg', (255, 0, 0))
        (self.tmp / 'in' / 'notes.txt').write_text('not an image')
        r = self.bulk()
        self.assertEqual(r.returncode, 0, r.stderr)
        out = self.tmp / 'out'
        self.assertEqual((out / 'box1/a.jpg.txt').read_text(), 'The quick brown fox')
        self.assertTrue((out / 'box1/b.png.txt').exists())
        self.assertFalse((out / 'c.jpg.txt').exists())      # cut off at max_tokens: a failure, not text
        fails = [json.loads(x) for x in (out / 'failed-0.jsonl').read_text().splitlines()]
        self.assertEqual([(f['image'], f['attempts']) for f in fails], [('c.jpg', 2)])
        side = json.loads((out / '_meta/box1/a.jpg.json').read_text())
        self.assertEqual(side['kind'], 'printed')
        # W41.app-farmshare-import matches by the input's bytes and records the reader.
        self.assertEqual(side['sha256'], hashlib.sha256((self.tmp / 'in/box1/a.jpg').read_bytes()).hexdigest())
        self.assertEqual(side['model'], 'm')
        self.assertEqual(side['cluster'], 'Test Cluster')
        self.assertTrue({'preset', 'vllm_args', 'job'} <= side.keys())
        self.assertEqual(list(out.rglob('*.tmp*')), [])
        n = len(Fake.seen)
        r = self.bulk()                                      # rerun: the escalated page is not asked again
        self.assertEqual(len(Fake.seen) - n, 0, r.stdout)
        self.assertIn('3 already done or escalated, 0 to read', r.stdout)
        r = self.bulk('--retry-escalated')                   # unless asked: read, and retried, once more
        self.assertEqual(len(Fake.seen) - n, 2, r.stdout)

    def test_bulk_resume_refuses_other_cluster_and_missing_provenance(self):
        self.mk('a.jpg', (0, 0, 0))
        self.assertEqual(self.bulk().returncode, 0)
        n = len(Fake.seen)
        r = self.bulk('--cluster', 'Another University')
        self.assertNotEqual(r.returncode, 0)
        self.assertIn('incompatible cluster/input/model provenance', r.stderr)
        self.assertEqual(len(Fake.seen), n)
        side = self.tmp / 'out/_meta/a.jpg.json'
        metadata = json.loads(side.read_text()); del metadata['cluster']; side.write_text(json.dumps(metadata))
        r = self.bulk()
        self.assertNotEqual(r.returncode, 0)
        self.assertEqual(len(Fake.seen), n)

    def test_bulk_request_streams_at_the_lower_cap(self):
        self.mk('a.jpg', (0, 0, 0))
        self.assertEqual(self.bulk().returncode, 0)
        b = Fake.seen[0]
        self.assertEqual((b['temperature'], b['max_tokens'], b['stream']), (0, F.BULK_MAX_TOKENS, True))
        self.assertNotIn('repetition_penalty', b)
        self.assertEqual((self.tmp / 'out/a.jpg.txt').read_text(), 'The quick brown fox')
        side = json.loads((self.tmp / 'out/_meta/a.jpg.json').read_text())
        self.assertEqual((side['status'], side['completion_tokens']), ('ok', 7))  # usage from the stream's last event
        self.bulk('--no-guard', '--retry-escalated')         # nothing left; --no-guard is the panel's request
        self.mk('b.jpg', (0, 0, 0)); self.bulk('--no-guard')
        self.assertEqual((Fake.seen[-1]['max_tokens'], Fake.seen[-1].get('stream')), (8192, None))

    def test_guard_stops_a_loop_retries_once_and_escalates_what_still_fails(self):
        self.mk('loop-then-reads.jpg', (0, 0, 255)); self.mk('loops.jpg', (0, 255, 0))
        self.mk('long.jpg', (255, 255, 0)); self.mk('capped.jpg', (255, 0, 0)); self.mk('fine.jpg', (0, 0, 0))
        r = self.bulk()
        self.assertEqual(r.returncode, 0, r.stderr)
        out = self.tmp / 'out'
        self.assertEqual((out / 'loop-then-reads.jpg.txt').read_text(), 'The quick brown fox')
        self.assertEqual((out / 'long.jpg.txt').read_text(), 'a long page')   # the retry's 8,192 fits it
        side = json.loads((out / '_meta/loop-then-reads.jpg.json').read_text())
        self.assertEqual((side['attempts'], side['first']['status'], side['retry']),
                         (2, 'loop', {'repetition_penalty': 1.05, 'max_tokens': 8192}))
        self.assertEqual(side['first']['loop_period'], len(LOOP_LINE))
        self.assertEqual(json.loads((out / '_meta/long.jpg.json').read_text())['first']['finish'], 'length')
        self.assertNotIn('attempts', json.loads((out / '_meta/fine.jpg.json').read_text()))
        esc = {e['image']: e for e in map(json.loads, (out / 'escalate-0.jsonl').read_text().splitlines())}
        self.assertEqual({k: (e['reason'], e['attempts']) for k, e in esc.items()},
                         {'loops.jpg': ('loop', 2), 'capped.jpg': ('cap', 2)})
        self.assertEqual(esc['loops.jpg']['model'], 'm')
        fails = {f['image']: f for f in map(json.loads, (out / 'failed-0.jsonl').read_text().splitlines())}
        self.assertLess(fails['loops.jpg']['chars'], 3000)   # stopped early, not at the reply's 62,000 characters
        retried = [b for b in Fake.seen if 'repetition_penalty' in b]
        self.assertEqual(len(retried), 4)                    # one retry each for the two loops, the long and the capped
        log = self.tmp / 'shard.out'; log.write_text(r.stdout)
        r = subprocess.run([sys.executable, str(HERE / 'bulk_summary.py'), str(out), '1', 'm', str(log)],
                           capture_output=True, text=True, timeout=60)
        self.assertEqual(r.returncode, 0, r.stderr)
        s = json.loads((out / 'summary.json').read_text())
        self.assertEqual((s['pages'], s['ok'], s['retried'], s['recovered_by_retry'], s['escalated']),
                         (5, 3, 4, 2, {'loop': 1, 'cap': 1}))

    def test_loop_period_finds_loops_and_leaves_repetitive_pages(self):
        self.assertEqual(F.loop_period('KIND: printed\n' + 'abc def\n' * 300), len('abc def '))
        self.assertEqual(F.loop_period('x\n' + 'one line\n  wrapped  differently\n' * 100), len('one line wrapped differently '))
        self.assertIsNone(F.loop_period('abc def\n' * 100))        # 800 characters: under LOOP_MIN_CHARS
        self.assertIsNone(F.loop_period(' '.join(str(k) + '.' for k in range(1000, 1600))))  # counting: the cap's job
        self.assertIsNone(F.loop_period('The quick brown fox jumps. ' * 5 + 'over the lazy dog ' * 30))
        self.assertEqual([F.failure_reason(m) for m in ({'status': 'ok'}, {'status': 'error'}, {'status': 'loop'},
                          {'status': 'unparsed', 'finish': 'length'}, {'status': 'unparsed', 'finish': 'stop'},
                          {'status': 'rejected'}, {'status': 'unreadable'})],
                         [None, None, 'loop', 'cap', 'error', 'error', 'error'])

    def test_guard_check_replays_saved_replies(self):
        d = self.tmp / 'runs/replies'
        F.atomic_write(d / 'p1.json', json.dumps({'reply': {'raw': 'KIND: printed\nTEXT:\nfine'}, 'meta': {'finish': 'stop'}}).encode())
        F.atomic_write(d / 'p2.json', json.dumps({'reply': {'raw': LOOP_LINE * 500}, 'meta': {'finish': 'length'}}).encode())
        F.atomic_write(self.tmp / 'runs/x.raw.json', json.dumps({'choices': [{'message': {'content': 'x ' * 9},
                                                                              'finish_reason': 'length'}]}).encode())
        r = subprocess.run([sys.executable, str(HERE / 'cluster_ocr.py'), 'guard-check', str(self.tmp / 'runs')],
                           capture_output=True, text=True, timeout=60)
        self.assertEqual(r.returncode, 0, r.stderr)
        j = json.loads(r.stdout)
        self.assertEqual((j['answered'], j['answered_fired'], j['capped'], j['capped_caught']), (1, 0, 2, 1))
        self.assertNotIn('again', r.stdout)                  # names and counts only, never the text
        F.atomic_write(d / 'p3.json', json.dumps({'reply': {'raw': LOOP_LINE * 500}, 'meta': {'finish': 'stop'}}).encode())
        r = subprocess.run([sys.executable, str(HERE / 'cluster_ocr.py'), 'guard-check', str(self.tmp / 'runs')],
                           capture_output=True, text=True, timeout=60)
        self.assertEqual(r.returncode, 1)                    # a fire on an answered reply fails the check

    def test_bulk_shards_partition_the_input(self):
        for k in range(5):
            self.mk(f'p{k}.jpg', (0, 0, 0))
        for i in range(2):
            self.assertEqual(self.bulk('--shard', f'{i}/2').returncode, 0)
        self.assertEqual(len(list((self.tmp / 'out').glob('p*.txt'))), 5)
        self.assertEqual(len(Fake.seen), 5)                  # no page read twice across shards

    def test_same_stem_different_format_both_read(self):
        self.mk('a.jpg', (0, 0, 0)); self.mk('a.png', (0, 0, 0))
        self.assertEqual(self.bulk().returncode, 0)
        self.assertEqual(sorted(p.name for p in (self.tmp / 'out').glob('a.*.txt')), ['a.jpg.txt', 'a.png.txt'])

    def test_unreadable_image_is_that_page_failure_only(self):
        self.mk('good.jpg', (0, 0, 0))
        (self.tmp / 'in' / 'broken.jpg').write_bytes(b'not a jpeg')
        r = self.bulk()
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertTrue((self.tmp / 'out' / 'good.jpg.txt').exists())
        fails = [json.loads(x) for x in (self.tmp / 'out' / 'failed-0.jsonl').read_text().splitlines()]
        self.assertEqual([(f['image'], f['status']) for f in fails], [('broken.jpg', 'unreadable')])

    def test_dead_server_stops_and_asks_for_a_resubmit(self):
        for k in range(20):
            self.mk(f'p{k:02}.jpg', (0, 0, 0))
        import socket
        with socket.socket() as sk:                          # a port nobody listens on: every read is 'error'
            sk.bind(('127.0.0.1', 0)); port = sk.getsockname()[1]
        r = subprocess.run([sys.executable, str(HERE / 'cluster_ocr.py'), 'bulk', '--cluster', 'Test Cluster', '--url', f'http://127.0.0.1:{port}',
                            '--model', 'm', '--in', str(self.tmp / 'in'), '--out', str(self.tmp / 'out'),
                            '--concurrency', '1'], capture_output=True, text=True, timeout=120)
        self.assertEqual(r.returncode, 75, r.stdout + r.stderr)
        self.assertEqual(json.loads(r.stdout.strip().splitlines()[-1])['left'], 20)
        self.assertEqual(len((self.tmp / 'out' / 'failed-0.jsonl').read_text().splitlines()), F.DEAD_SERVER)
        self.assertEqual(self.bulk().returncode, 0)           # server back: the rerun reads all 20
        self.assertEqual(len(list((self.tmp / 'out').glob('p*.jpg.txt'))), 20)

    def test_bulk_deadline_stops_and_exits_75(self):
        self.mk('a.jpg', (0, 0, 0))
        r = self.bulk('--deadline', '1')
        self.assertEqual(r.returncode, 75)
        self.assertEqual(len(Fake.seen), 0)

    def test_bulk_refuses_output_inside_input(self):
        self.mk('a.jpg', (0, 0, 0))
        r = subprocess.run([sys.executable, str(HERE / 'cluster_ocr.py'), 'bulk', '--cluster', 'Test Cluster', '--url', self.url, '--model', 'm',
                            '--in', str(self.tmp / 'in'), '--out', str(self.tmp / 'in' / 'out')],
                           capture_output=True, text=True, timeout=60)
        self.assertNotEqual(r.returncode, 0)
        self.assertIn('outside --in', r.stderr)

    @unittest.skipUnless(SCORING, 'needs rapidfuzz, regex + sacrebleu (ocr-panel-requirements.txt)')
    def test_truth_mode_scores_a_synthetic_pack(self):
        import hashlib
        pack = self.tmp / 'pack'
        jobs = []
        for page, colour in (('p001', (0, 0, 0)), ('p086', (0, 0, 0)), ('p002', (255, 0, 0))):
            b = F.jpeg(self.mk(page + '.png', colour, (900, 1200)), 2400)
            F.atomic_write(pack / 'images' / (page + '.jpg'), b)
            F.atomic_write(pack / 'truth' / (page + '.txt'), b'The quick brown fox')
            jobs.append({'page': page, 'scale': 'original', 'id': page + '-original',
                         'sha256': hashlib.sha256(b).hexdigest()})
        (pack / 'pages.tsv').write_text('\t'.join(F.STRATA) + '\n' + ''.join(
            f'{j["page"]}\tprinted\t\t\t{"yes" if j["page"] == "p001" else ""}\t\n' for j in jobs))
        (pack / 'pack.json').write_text(json.dumps({'prompt_sha256': hashlib.sha256(F.P.PROMPT.encode()).hexdigest(),
                                                    'jobs': jobs, 'agreement': ['p086']}))
        r = subprocess.run([sys.executable, str(HERE / 'cluster_ocr.py'), 'truth', '--url', self.url, '--model', 'm',
                            '--pack', str(pack), '--out', str(self.tmp / 'runs'), '--label', 't'],
                           capture_output=True, text=True, timeout=120, env={**os.environ})
        self.assertEqual(r.returncode, 0, r.stderr)
        s = json.loads((self.tmp / 'runs/t/summary.json').read_text())
        self.assertEqual((s['accuracy_96']['n'], s['accuracy_96']['ok'], s['agreement_3']['n']), (2, 1, 1))
        self.assertAlmostEqual(s['clippings']['nes'], 1.0)
        self.assertAlmostEqual(s['accuracy_96']['nes'], 0.5)  # the cut-off page scores as empty, as on the panel
        self.assertEqual(s['throughput']['pages'], 3)

    def test_truth_mode_refuses_a_changed_image(self):
        import hashlib
        pack = self.tmp / 'pack'
        F.atomic_write(pack / 'images/p001.jpg', b'x')
        (pack / 'pages.tsv').write_text('\t'.join(F.STRATA) + '\n')
        (pack / 'pack.json').write_text(json.dumps({'prompt_sha256': hashlib.sha256(F.P.PROMPT.encode()).hexdigest(),
            'jobs': [{'page': 'p001', 'sha256': '0' * 64}], 'agreement': []}))
        r = subprocess.run([sys.executable, str(HERE / 'cluster_ocr.py'), 'truth', '--url', self.url, '--model', 'm',
                            '--pack', str(pack), '--out', str(self.tmp / 'runs'), '--label', 't'],
                           capture_output=True, text=True, timeout=60)
        self.assertIn('differs from the frozen panel input', r.stderr)
        self.assertEqual(Fake.seen, [])


try:
    import newspaper_ocr  # noqa: F401
    import news_layout as NL
    LAYOUT = True
except ImportError:
    LAYOUT = False

# A crop's top-left colour picks GLM-OCR's reply: black and blue are text (green wrapped in a code fence, as GLM-OCR
# sometimes does), red is a request the server fails, so the library retries it and then gives up.
GLM = {(0, 0, 0): 'Column one', (0, 0, 255): 'Column two', (0, 255, 0): '```markdown\nColumn three\n```'}


class FakeGlm(http.server.BaseHTTPRequestHandler):
    seen, delay = [], 0.0

    def log_message(self, *a):
        pass

    def do_POST(self):
        b = json.loads(self.rfile.read(int(self.headers['Content-Length'])))
        FakeGlm.seen.append(b)
        import base64
        from PIL import Image
        img = Image.open(io.BytesIO(base64.b64decode(b['messages'][0]['content'][0]['image_url']['url'].split(',', 1)[1])))
        text = GLM.get(tuple(255 if v > 127 else 0 for v in img.getpixel((0, 0))[:3]))  # JPEG shifts colours a little
        time.sleep(FakeGlm.delay)
        if text is None:
            self.send_response(500); self.send_header('Content-Length', '0'); self.end_headers(); return
        out = json.dumps({'choices': [{'message': {'content': text}, 'finish_reason': 'stop'}]}).encode()
        self.send_response(200); self.send_header('Content-Type', 'application/json')
        self.send_header('Content-Length', str(len(out))); self.end_headers(); self.wfile.write(out)


class ColumnDetector:
    """Stands in for DocLayout-YOLO: one region per vertical third of the page (none on an all-white page)."""
    def __init__(self, fail=False):
        self.fail = fail

    def detect(self, image):
        from newspaper_ocr.models import BBox, PageLayout, Region
        if self.fail:
            raise RuntimeError('CUDA out of memory')
        w, h = image.size
        rs = []
        if image.getextrema() != ((255, 255),) * 3:
            for i in range(3):
                bb = BBox(i * w // 3 + 5, 5, (i + 1) * w // 3 - 5, h - 5)
                rs.append(Region(bbox=bb, image=image.crop((bb.x0, bb.y0, bb.x1, bb.y1)), label='plain_text',
                                 confidence=0.9))
        return PageLayout(image=image, regions=rs, width=w, height=h)


@unittest.skipUnless(LAYOUT, 'needs newspaper-ocr (setup.sh --layout; offline: pip install --no-deps newspaper-ocr==0.11.0 '
                     'plus pillow numpy httpx opencv-python-headless onnxruntime torch torchvision)')
class Layout(unittest.TestCase):
    """news_layout.py with the real newspaper-ocr Pipeline and GLM-OCR client; only the detector and server are fake."""
    @classmethod
    def setUpClass(cls):
        cls.httpd = http.server.ThreadingHTTPServer(('127.0.0.1', 0), FakeGlm)
        threading.Thread(target=cls.httpd.serve_forever, daemon=True).start()
        cls.url = f'http://127.0.0.1:{cls.httpd.server_port}'

    @classmethod
    def tearDownClass(cls):
        cls.httpd.shutdown()

    def setUp(self):
        FakeGlm.seen.clear(); FakeGlm.delay = 0.0
        self.tmp = Path(tempfile.mkdtemp(prefix='fs-layout-test-'))

    def page(self, colours, path=None):
        from PIL import Image
        im = Image.new('RGB', (900, 1200), 'white')
        for i, c in enumerate(colours):
            im.paste(Image.new('RGB', (300, 1200), c), (i * 300, 0))
        if path:
            path.parent.mkdir(parents=True, exist_ok=True); im.save(path)
        return im

    def reader(self, url=None, **kw):
        return NL.LayoutReader(NL.build_pipeline(url or self.url, 'zai-org/GLM-OCR', detector=ColumnDetector(**kw)))

    def test_regions_read_at_once_in_reading_order_with_the_librarys_request(self):
        FakeGlm.delay = 0.6
        t0 = time.time()
        reply, meta = self.reader().read(self.page([(0, 0, 0), (0, 0, 255), (0, 255, 0)]))
        self.assertLess(time.time() - t0, 1.5)                # three 0.6 s regions together, not one after another
        self.assertEqual(reply['parsed']['text'], 'Column one\n\nColumn two\n\nColumn three')  # fence stripped
        self.assertEqual((meta['status'], meta['regions'], meta['region_status']), ('ok', 3, {'ok': 3}))
        b = FakeGlm.seen[0]
        self.assertEqual((b['model'], b['messages'][0]['content'][1]['text']), ('zai-org/GLM-OCR', 'Text Recognition:'))

    def test_page_status_tells_a_gone_server_from_a_bad_page(self):
        reply, meta = self.reader().read(self.page([(0, 0, 0), (255, 0, 0), (0, 0, 255)]))
        self.assertEqual((meta['status'], meta['region_status']), ('partial', {'ok': 2, 'error': 1}))
        self.assertIsNone(reply['parsed'])                     # not written as done: a rerun reads it again
        self.assertEqual(len(FakeGlm.seen), 2 + 3)             # the failing region was tried three times
        import socket
        with socket.socket() as sk:
            sk.bind(('127.0.0.1', 0)); port = sk.getsockname()[1]
        _, meta = self.reader(f'http://127.0.0.1:{port}').read(self.page([(0, 0, 0)] * 3))
        self.assertEqual(meta['status'], 'error')              # counts toward cluster_ocr's dead-server stop
        _, meta = self.reader().read(self.page([]))
        self.assertEqual((meta['status'], meta['regions']), ('empty', 0))
        reply, meta = self.reader(fail=True).read(self.page([(0, 0, 0)]))
        self.assertEqual((reply, meta['status']), (None, 'failed')); self.assertIn('out of memory', meta['error'])

    def test_bulk_layout_writes_done_pages_and_rereads_only_the_partial_one(self):
        self.page([(0, 0, 0), (0, 0, 255), (0, 255, 0)], self.tmp / 'in/1890/p1.jpg')
        self.page([(0, 0, 0), (255, 0, 0), (0, 0, 255)], self.tmp / 'in/1890/p2.png')
        real = NL.build_pipeline

        def bulk(*extra):
            argv = ['cluster_ocr.py', 'bulk', '--cluster', 'Test Cluster', '--layout', '--url', self.url, '--model', 'zai-org/GLM-OCR',
                    '--in', str(self.tmp / 'in'), '--out', str(self.tmp / 'out'), *extra]
            with unittest.mock.patch.object(sys, 'argv', argv), \
                    unittest.mock.patch.object(NL, 'build_pipeline', lambda u, m: real(u, m, detector=ColumnDetector())):
                with self.assertRaises(SystemExit) as e:
                    F.main()
            return e.exception.code

        self.assertEqual(bulk(), 0)
        out = self.tmp / 'out'
        self.assertEqual((out / '1890/p1.jpg.txt').read_text(), 'Column one\n\nColumn two\n\nColumn three')
        self.assertFalse((out / '1890/p2.png.txt').exists())
        fails = [json.loads(x) for x in (out / 'failed-0.jsonl').read_text().splitlines()]
        self.assertEqual([(f['image'], f['status']) for f in fails], [('1890/p2.png', 'partial')])
        side = json.loads((out / '_meta/1890/p1.jpg.json').read_text())
        self.assertEqual((side['kind'], side['regions']), ('newspaper', 3))
        self.assertEqual((side['cluster'], side['model']), ('Test Cluster', 'zai-org/GLM-OCR'))
        self.assertTrue(json.loads((out / 'throughput.jsonl').read_text().splitlines()[-1])['layout'])
        n = len(FakeGlm.seen)
        self.assertEqual(bulk(), 0)
        self.assertEqual(len(FakeGlm.seen), n)               # partial page is held for explicit escalation retry
        self.assertEqual(bulk('--retry-escalated'), 0)
        self.assertEqual(len(FakeGlm.seen) - n, 2 + 3)          # only p2's three regions (one tried three times)


class Estimate(unittest.TestCase):
    def test_table_has_every_candidate_and_ranges_are_ordered(self):
        t = E.table()
        for name in E.CANDIDATES:
            self.assertIn(name, t)
        for c in E.CANDIDATES.values():
            fast = E.seconds_per_page(c, E.PHOTO, 0.40, 0.80, True)
            slow = E.seconds_per_page(c, E.PHOTO, 0.20, 0.60, False)
            self.assertLess(fast, slow)


SHERLOCK_ENV = {'SCRATCH': '/scratch/users/someone', 'GROUP_HOME': '/home/groups/somegroup', 'USER': 'someone'}
FAKE_APPTAINER = r"""#!/bin/bash
# Stands in for apptainer: records its argv, applies --env, then runs the command after the image here.
printf '%s\n' "$*" >> "$IC_APPTAINER_LOG"
[ "$1" = -s ] && shift; [ "$1" = exec ] && shift
while [ "${1:-}" = --nv ] || [ "${1:-}" = --bind ] || [ "${1:-}" = --env ]; do
  case "$1" in --nv) shift;; --bind) shift 2;; --env) export "$2"; shift 2;; esac
done
shift   # the image
exec "$@"
"""

# What setup.sh asks of the image: venv creation runs for real; pip and the import check are recorded, never networked.
INSIDE_IMAGE = r"""case "$*" in
  *"-m pip freeze"*) echo vllm==0.31.0; echo torch==2.13.0; exit 0;;
  *"-m pip install"*|*" -c import vllm"*) printf 'inner %s\n' "$*" >> "$IC_APPTAINER_LOG"; exit 0;;
esac
exec "$@"
"""


def fake_apptainer(bin_dir, body=FAKE_APPTAINER):
    path = Path(bin_dir) / 'apptainer'; path.write_text(body); path.chmod(0o755)
    return path


class Profiles(unittest.TestCase):
    def test_profiles_keep_identity_scheduler_runtime_and_paths_together(self):
        farm = C.load('farmshare'); other = C.load('example-university')
        self.assertEqual((farm['CLUSTER_NAME'], farm['IC_GPU_MEMORY_GB']), ('FarmShare', 48))
        self.assertEqual((other['IC_ACCOUNT'], other['IC_GPU_GRES_TYPE'], other['IC_MAXWALL_MIN']),
                         ('humanities', 'h100', 720))
        self.assertEqual((other['IC_GPU_MEMORY_GB'], other['IC_CUDA_MODE']), (80, 'modules'))
        self.assertIn('cuda/13.0', other['IC_MODULES'])
        self.assertTrue(Path(other['IC_SCRATCH']).is_absolute())
        self.assertTrue(Path(other['IC_STORAGE']).is_absolute())

    def test_rejects_other_schedulers_and_unsafe_scheduler_identifiers(self):
        original = json.loads((HERE / 'profiles/example-university.json').read_text())
        with tempfile.TemporaryDirectory() as d:
            path = Path(d) / 'profile.json'
            for field, value in [('scheduler', 'pbs'), ('name', ''), ('name', 'Cluster\nforged')]:
                data = dict(original); data[field] = value; path.write_text(json.dumps(data))
                with self.assertRaises(ValueError): C.load(path)
            for modules in ('cuda/13.0', ['--force'], ['cuda/13.0;echo']):
                data = json.loads(json.dumps(original)); data['runtime']['modules'] = modules
                path.write_text(json.dumps(data))
                with self.assertRaises(ValueError): C.load(path)
            original['slurm']['account'] = 'a; touch /tmp/should-not-exist'
            path.write_text(json.dumps(original))
            with self.assertRaises(ValueError): C.load(path)

    def test_live_caps_constrain_the_profile_without_switching_partition(self):
        profile = C.load('farmshare')
        result = L.constrain(profile, [('gpu', 2, 480)], L.qos_table(Limits.CLUSTER_QOS),
                             Limits.CLUSTER_ALLOWED, {'gpu': None})
        self.assertEqual(result['IC_GPUS_PER_NODE'], 2)
        self.assertEqual(result['IC_MAXWALL_MIN'], 480)
        self.assertEqual(result['IC_MAXGPU_PU'], 4)
        with self.assertRaises(ValueError):
            L.constrain(profile, [('normal', 4, 480)], {}, set(), {})
        with self.assertRaises(ValueError):
            L.constrain(profile, [('gpu', 4, 480)], L.qos_table(Limits.CLUSTER_QOS), {'normal'}, {})

    def test_dry_run_both_profiles_without_setup_or_external_commands(self):
        with tempfile.TemporaryDirectory(prefix='institutional compute ') as d:
            kit = Path(d) / 'kit with spaces'; shutil.copytree(HERE, kit)
            # Deliberately no setup files, GPU, modules or sbatch. A dry-run must remain purely local.
            for name in ('compute.env', 'limits.env'):
                path = kit / name
                if path.exists(): path.unlink()
            before = sorted(str(p.relative_to(kit)) for p in kit.rglob('*'))
            for profile in ('farmshare', 'example-university'):
                result = subprocess.run(['bash', str(kit / 'submit.sh'), '--profile', profile, 'news', 'auto',
                                         '--hours', '30', '--dry-run'], capture_output=True, text=True)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertIn('sbatch', result.stdout)
                self.assertIn('Qwen/Qwen3.6-27B-FP8', result.stdout)
                self.assertIn('48 GB/card' if profile == 'farmshare' else '80 GB/card', result.stdout)
                if profile == 'example-university':
                    self.assertIn('--account=humanities', result.stdout)
                    self.assertIn('--gres=gpu:h100:1', result.stdout)
                    self.assertIn('--time=720', result.stdout)
                    self.assertIn('--qos=research', result.stdout)
            after = sorted(str(p.relative_to(kit)) for p in kit.rglob('*') if '__pycache__' not in p.parts)
            self.assertEqual(after, [p for p in before if '__pycache__' not in Path(p).parts])
            # Fresh 24 GB profile selects the small default. Oversized explicit presets/shards refuse.
            data = json.loads((kit / 'profiles/example-university.json').read_text())
            data['gpu']['memory_gb'] = 24; data['gpu']['per_node'] = 1
            (kit / 'profiles/small.json').write_text(json.dumps(data))
            result = subprocess.run(['bash', str(kit / 'submit.sh'), '--profile', 'small', 'news', 'auto', '--dry-run'],
                                    capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn('Qwen/Qwen3-VL-8B-Instruct', result.stdout)
            result = subprocess.run(['bash', str(kit / 'submit.sh'), '--profile', 'small', 'news',
                                     'qwen3.6-27b', '--dry-run'], capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn('needs 2 GPUs', result.stderr)

    def test_real_submission_matches_dry_run_and_requires_unchanged_setup_profile(self):
        with tempfile.TemporaryDirectory(prefix='cluster submit ') as d:
            kit = Path(d) / 'kit'; shutil.copytree(HERE, kit)
            profile = kit / 'profiles/example-university.json'
            data = json.loads(profile.read_text())
            data['paths'] = {'scratch': str(Path(d) / 'scratch with spaces'), 'storage': str(Path(d) / 'storage')}
            profile.write_text(json.dumps(data))
            config = C.load(profile)
            config.update({'IC_PY': sys.executable, 'IC_VLLM': '/not-used-in-submit'})
            (kit / 'compute.env').write_text(C.shell(config))
            caps = {k: config[k] for k in ('IC_GPUS_PER_NODE', 'IC_MAXGPU_PU', 'IC_MAXJOBS_PU',
                                         'IC_MAXSUBMIT_PU', 'IC_MAXWALL_MIN')}
            (kit / 'limits.env').write_text(C.shell(caps))
            fake_bin = Path(d) / 'bin'; fake_bin.mkdir()
            executable = fake_bin / 'sbatch'
            executable.write_text("#!/bin/bash\nprintf '%s\\0' \"$@\" > \"$IC_CAPTURE\"\n")
            executable.chmod(0o755)
            capture = Path(d) / 'capture'
            env = dict(os.environ, PATH=str(fake_bin) + os.pathsep + os.environ['PATH'], IC_CAPTURE=str(capture))
            inp = Path(d) / 'input'; inp.mkdir()
            out = Path(d) / 'new output'
            cmd = ['bash', str(kit / 'submit.sh'), '--profile', str(profile), 'bulk', 'auto',
                   '--in', str(inp), '--out', str(out), '--shards', '1']
            dry = subprocess.run(cmd + ['--dry-run'], env=env, capture_output=True, text=True)
            self.assertEqual(dry.returncode, 0, dry.stderr)
            self.assertFalse(out.exists()); self.assertFalse(capture.exists())
            real = subprocess.run(cmd, env=env, capture_output=True, text=True)
            self.assertEqual(real.returncode, 0, real.stderr)
            argv = capture.read_bytes().decode().split('\0')[:-1]
            self.assertEqual(argv, shlex.split(dry.stdout.splitlines()[-1])[1:])
            overlap_cmd = cmd.copy(); overlap_cmd[overlap_cmd.index('--out') + 1] = str(inp / 'forbidden output')
            overlap = subprocess.run(overlap_cmd, env=env, capture_output=True, text=True)
            self.assertNotEqual(overlap.returncode, 0)
            self.assertIn('outside --in', overlap.stderr)
            self.assertFalse((inp / 'forbidden output').exists())
            data['name'] = 'Renamed after submission'; profile.write_text(json.dumps(data))
            changed = subprocess.run(cmd, env=env, capture_output=True, text=True)
            self.assertNotEqual(changed.returncode, 0)
            self.assertIn('profile revision', changed.stderr)

    def test_layout_setup_loads_profile_modules_before_python(self):
        with tempfile.TemporaryDirectory(prefix='cluster layout setup ') as d:
            kit = Path(d) / 'kit'; shutil.copytree(HERE, kit)
            root = Path(d) / 'runtime'; root.mkdir()
            fake_bin = Path(d) / 'bin'; fake_bin.mkdir()
            module = fake_bin / 'module'
            module.write_text('#!/bin/bash\nprintf "%s\\n" "$*" >> "$IC_MODULE_LOG"\n')
            module.chmod(0o755)
            python = fake_bin / 'cluster-python'
            python.write_text('#!/bin/bash\n[ -s "$IC_MODULE_LOG" ] || exit 91\n'
                              'if [ "$*" = "-m pip freeze" ]; then echo "vllm==0.31.0"; fi\n')
            python.chmod(0o755)
            (kit / 'compute.env').write_text(C.shell({'IC_ROOT': root, 'IC_PY': python,
                                                     'IC_MODULES': 'python/3.12 cuda/13.0'}))
            env = dict(os.environ, PATH=str(fake_bin) + os.pathsep + os.environ['PATH'],
                       IC_MODULE_LOG=str(Path(d) / 'modules'))
            result = subprocess.run(['bash', str(kit / 'setup.sh'), '--layout'], env=env,
                                    capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(Path(env['IC_MODULE_LOG']).read_text().splitlines(),
                             ['load python/3.12', 'load cuda/13.0'])

    def test_sherlock_profile_asks_by_count_and_feature_and_runs_in_the_image(self):
        with unittest.mock.patch.dict(os.environ, SHERLOCK_ENV):
            sh = C.load('sherlock')
        self.assertEqual((sh['CLUSTER_NAME'], sh['IC_PARTITION'], sh['IC_QOS'], sh['IC_ACCOUNT']),
                         ('Stanford Sherlock', 'gpu', '', ''))
        self.assertEqual((sh['IC_GPU_REQUEST'], sh['IC_GPU_CONSTRAINT'], sh['IC_GPU_GRES_TYPE']),
                         ('gpus', 'GPU_MEM:48GB|GPU_MEM:80GB', ''))
        # The constraint's smallest card sets the memory budget; the gpu QOS's figures (sherlock-access.md).
        self.assertEqual((sh['IC_GPU_MEMORY_GB'], sh['IC_MAXGPU_PU'], sh['IC_MAXSUBMIT_PU'], sh['IC_MAXWALL_MIN']),
                         (48, 16, 100, 2880))
        self.assertEqual(sh['IC_CUDA_MODE'], 'container')
        self.assertEqual(sh['IC_CONTAINER'], '/home/groups/somegroup/someone/images/vllm-0.31.0-cu129.sif')
        self.assertEqual(sh['IC_CONTAINER_BINDS'], '/scratch/users/someone,/home/groups/somegroup')
        self.assertEqual(sh['IC_CONTAINER_PYTHONPATH'], '/home/groups/somegroup/someone/images/pyshim')
        # Environments in $GROUP_HOME, job I/O in purged $SCRATCH (Sherlock's rules).
        self.assertEqual(sh['IC_ENVIRONMENTS'], '/home/groups/somegroup/someone/envs/institutional-compute')
        self.assertEqual(sh['IC_ROOT'], '/scratch/users/someone/institutional-compute')
        self.assertEqual(sh['IC_CPU_PARTITION'], 'normal')
        # The other profiles keep the gres request, no container and environments on scratch.
        farm = C.load('farmshare')
        self.assertEqual((farm['IC_GPU_REQUEST'], farm['IC_GPU_CONSTRAINT'], farm['IC_CONTAINER']), ('gres', '', ''))
        self.assertEqual(farm['IC_ENVIRONMENTS'], farm['IC_ROOT'])

    def test_rejects_unsafe_constraints_and_incomplete_container_settings(self):
        original = json.loads((HERE / 'profiles/sherlock.json').read_text())
        bad = [('gpu', 'constraint', 'GPU_MEM:48GB;touch /tmp/x'), ('gpu', 'constraint', '[GPU_MEM:48GB*2]'),
               ('gpu', 'request', 'gpu-count'), ('gpu', 'gres_type', 'l40s'),
               ('runtime', 'container', ''), ('runtime', 'container', 'relative/image.sif'),
               ('runtime', 'container_binds', ['/a,/b']), ('runtime', 'container_binds', '/scratch'),
               ('runtime', 'container_pythonpath', ['/a:/b']), ('paths', 'environments', 'relative')]
        with tempfile.TemporaryDirectory() as d, unittest.mock.patch.dict(os.environ, SHERLOCK_ENV):
            path = Path(d) / 'profile.json'
            path.write_text(json.dumps(original)); C.load(path)
            for section, field, value in bad:
                data = json.loads(json.dumps(original)); data[section][field] = value
                path.write_text(json.dumps(data))
                with self.assertRaises(ValueError, msg=f'{section}.{field}={value!r}'): C.load(path)
            data = json.loads(json.dumps(original)); data['runtime']['cuda_mode'] = 'modules'
            path.write_text(json.dumps(data))
            with self.assertRaises(ValueError): C.load(path)   # container settings without container mode

    def test_sherlock_dry_run_requests_gpus_by_feature_without_gres_qos_or_account(self):
        with tempfile.TemporaryDirectory(prefix='sherlock dry run ') as d:
            kit = Path(d) / 'kit'; shutil.copytree(HERE, kit)
            for name in ('compute.env', 'limits.env'):
                (kit / name).unlink(missing_ok=True)
            env = dict(os.environ, **SHERLOCK_ENV)
            result = subprocess.run(['bash', str(kit / 'submit.sh'), '--profile', 'sherlock', 'news', 'auto',
                                     '--dry-run'], env=env, capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn('cluster=Stanford Sherlock', result.stdout)
            self.assertIn('48 GB/card', result.stdout)
            argv = shlex.split(result.stdout.splitlines()[-1])
            self.assertIn('--partition=gpu', argv)
            self.assertIn('--gpus=1', argv)
            self.assertIn('--constraint=GPU_MEM:48GB|GPU_MEM:80GB', argv)
            self.assertFalse([a for a in argv if a.startswith(('--gres', '--qos', '--account'))], argv)

    def test_container_setup_builds_the_venv_over_the_image_in_environments(self):
        with tempfile.TemporaryDirectory(prefix='container setup ') as d:
            d = Path(d); kit = d / 'kit'; shutil.copytree(HERE, kit)
            for name in ('compute.env', 'limits.env'):
                (kit / name).unlink(missing_ok=True)
            image = d / 'images' / 'vllm.sif'; image.parent.mkdir(); image.write_text('not an image')
            data = json.loads((HERE / 'profiles/sherlock.json').read_text())
            data['runtime'].update(container=str(image), container_binds=[str(d)], container_pythonpath=[str(d / 'shim')])
            data['paths'] = {'scratch': str(d / 'scratch'), 'storage': str(d / 'storage'),
                             'environments': str(d / 'envs')}
            (d / 'scratch').mkdir()
            profile = d / 'sherlock-test.json'; profile.write_text(json.dumps(data))
            fake = d / 'bin'; fake.mkdir()
            (fake / 'sinfo').write_text("#!/bin/bash\necho 'gpu|gpu:4|2-00:00:00|8'\necho 'normal*|(null)|2-00:00:00|100'\n")
            (fake / 'sinfo').chmod(0o755)
            fake_apptainer(fake, FAKE_APPTAINER.replace('exec "$@"', INSIDE_IMAGE))
            log = d / 'apptainer.log'
            env = dict(os.environ, PATH=str(fake) + os.pathsep + os.environ['PATH'], IC_APPTAINER_LOG=str(log))
            result = subprocess.run(['bash', str(kit / 'setup.sh'), '--profile', str(profile)], env=env,
                                    capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            venv = d / 'envs' / 'venv'
            self.assertTrue((venv / 'pyvenv.cfg').is_file())
            self.assertIn('include-system-site-packages = true', (venv / 'pyvenv.cfg').read_text())
            self.assertFalse((d / 'scratch' / 'institutional-compute' / 'venv').exists())
            self.assertEqual((d / 'envs' / 'image-pins.txt').read_text(), 'vllm==0.31.0\ntorch==2.13.0\n')
            calls = log.read_text()
            self.assertIn(f'-m pip install -q -c {d / "envs" / "image-pins.txt"} huggingface_hub[cli] -r', calls)
            self.assertIn(f'--bind {d} --env PYTHONPATH={d / "shim"} {image}', calls)
            env_file = (kit / 'compute.env').read_text()
            self.assertIn(f"export IC_PY={shlex.quote(str(kit / 'bin' / 'container-python'))}", env_file)
            self.assertIn(f"export IC_VLLM={shlex.quote(str(kit / 'bin' / 'container-vllm'))}", env_file)
            self.assertIn(f"export IC_CONTAINER_PYTHON={shlex.quote(str(venv / 'bin' / 'python'))}", env_file)
            self.assertIn("export IC_GPU_REQUEST=gpus", env_file)
            caps = (kit / 'limits.env').read_text()   # no QOS named: the partition's node size and the profile's caps
            self.assertIn('export IC_GPUS_PER_NODE=4', caps); self.assertIn('export IC_MAXGPU_PU=16', caps)
            # Training and the layout venv are not containerised: they refuse rather than build on the host.
            for script in ('setup-train.sh', 'setup-layout.sh'):
                r = subprocess.run(['bash', '-c', f'source compute.env; bash {script}'], cwd=kit, env=env,
                                   capture_output=True, text=True)
                self.assertEqual(r.returncode, 2, r.stderr)
                self.assertIn('not containerised', r.stderr)

    def test_memory_budgets_select_power_of_two_tensor_parallel_sizes(self):
        result = subprocess.run(['bash', '-c', f'source "{HERE}/models.sh"; '
            'for m in 24 48 80; do IC_GPU_MEMORY_GB=$m; preset auto; echo "$m|$IC_MODEL|$IC_GPUS"; '
            'preset qwen3.5-122b-a10b; echo "$m|$IC_GPUS"; done'], capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.splitlines(), [
            '24|Qwen/Qwen3-VL-8B-Instruct|1', '24|8',
            '48|Qwen/Qwen3.6-27B-FP8|1', '48|4',
            '80|Qwen/Qwen3.6-27B-FP8|1', '80|4'])


class Shell(unittest.TestCase):
    def test_scripts_parse_and_presets_resolve(self):
        for f in ('setup.sh', 'download.sh', 'job.sbatch', 'submit.sh', 'models.sh', 'runtime.sh', 'scheduler.sh',
                  'setup-layout.sh', 'setup-train.sh', 'train.sbatch', 'wave.sbatch'):
            self.assertEqual(subprocess.run(['bash', '-n', str(HERE / f)]).returncode, 0, f)
        out = subprocess.run(['bash', '-c', f'source "{HERE}/models.sh"; preset qwen3.6-27b-dyn; echo "$IC_VLLM_ARGS"; '
                              'preset qwen3.6-27b; echo "$IC_MODEL|$IC_VLLM_ARGS"; preset nope; '
                              'IC_MAX_LEN=12288 preset qwen3.6-35b-a3b'],
                             capture_output=True, text=True)
        first, second = out.stdout.splitlines()[:2]
        self.assertIn('--quantization fp8', first)
        self.assertTrue(second.startswith('Qwen/Qwen3.6-27B-FP8|'))
        self.assertNotIn('--quantization', second)          # the fallback's flag does not leak into the next preset
        self.assertIn('{"image":1}', second)
        self.assertIn('unknown preset', out.stderr)
        self.assertIn('below prompt + max_tokens', out.stderr)
        self.assertIn('--max-model-len 16384', second)
        out = subprocess.run(['bash', '-c', f'source "{HERE}/models.sh"; IC_MAX_LEN=32768 preset glm-ocr; '
                              'echo "$IC_LAYOUT|$IC_DET_FILE|$IC_VLLM_ARGS"; preset qwen3.6-27b; echo "$IC_LAYOUT|$IC_DET_REPO"'],
                             capture_output=True, text=True)
        glm, after = out.stdout.splitlines()
        self.assertTrue(glm.startswith('1|doclayout_yolo_docstructbench_imgsz1280_2501.pt|'), glm)
        for flag in ('--max-model-len 16384', '--kv-cache-dtype auto', '--gpu-memory-utilization 0.80',
                     '--speculative-config {"method":"mtp","num_speculative_tokens":1}'):
            self.assertIn(flag, glm)
        self.assertEqual(after, '0|')                          # the layout route does not leak into the next preset


def seg_answer(nums, conf=0.9):
    return json.dumps({'pages': [{'page': n, 'kind': 'document'} for n in nums],
                       'boundaries': [{'between': [n, n + 1], 'decision': 'continue', 'confidence': conf, 'cue': 'same'}
                                      for n in nums[:-1]]})


class FakeSeg(http.server.BaseHTTPRequestHandler):
    """vLLM's /v1/chat/completions for segmentation windows. Window 1-3's first answer is unparseable, window 4-6
    never parses, and a window starting at page 7 is refused (400), so the retry, failure and stop paths all run."""
    seen = []

    def log_message(self, *a):
        pass

    def do_POST(self):
        b = json.loads(self.rfile.read(int(self.headers['Content-Length'])))
        FakeSeg.seen.append(b)
        prompt = b['messages'][0]['content'][-1]['text']
        nums = json.loads(prompt)
        if nums[0] == 7:
            self.send_response(400); self.send_header('Content-Length', '4'); self.end_headers(); self.wfile.write(b'nope')
            return
        bad = nums[0] == 4 or (nums[0] == 1 and b['max_tokens'] == 1500)
        out = json.dumps({'choices': [{'message': {'content': '<think>x</think>not json' if bad else seg_answer(nums)},
                                       'finish_reason': 'stop'}],
                          'usage': {'prompt_tokens': 5000, 'completion_tokens': 200}}).encode()
        self.send_response(200); self.send_header('Content-Type', 'application/json')
        self.send_header('Content-Length', str(len(out))); self.end_headers(); self.wfile.write(out)


@unittest.skipUnless(NUMPY, 'cluster_seg imports the bench (numpy)')
class Seg(unittest.TestCase):
    """cluster_seg.py run on a synthetic pack (the prompt is the window's page list, so the fake can answer it).

    Needs a Python with numpy (cluster_seg imports the bench); under a plain `python3` the class is skipped, so run
    it with the lab venv's Python."""

    @classmethod
    def setUpClass(cls):
        cls.httpd = http.server.ThreadingHTTPServer(('127.0.0.1', 0), FakeSeg)
        threading.Thread(target=cls.httpd.serve_forever, daemon=True).start()
        cls.url = f'http://127.0.0.1:{cls.httpd.server_port}'

    @classmethod
    def tearDownClass(cls):
        cls.httpd.shutdown()

    def setUp(self):
        FakeSeg.seen.clear()
        self.tmp = Path(tempfile.mkdtemp(prefix='fs-seg-test-'))

    def pack(self, windows, model='Qwen/Qwen3.5-27B-FP8'):
        from PIL import Image
        pack = self.tmp / 'pack'
        pages = sorted({n for w in windows for n in w})
        for n in pages:
            (pack / 'images' / 'Deaver').mkdir(parents=True, exist_ok=True)
            Image.new('RGB', (64, 48), (n, 0, 0)).save(pack / 'images' / 'Deaver' / f'{n}.jpg', quality=90)
        (pack / 'windows.jsonl').write_text(''.join(json.dumps({'box': 'Deaver', 'window': w, 'cache_key': f'k{w[0]}',
                                                                'prompt': json.dumps(w)}) + '\n' for w in windows))
        (pack / 'pack.json').write_text(json.dumps({'key': 'fs-qwen3.5-27b', 'model': model, 'box': 'Deaver',
                                                    'pages': len(pages), 'windows': len(windows)}))
        return pack

    def run_seg(self, pack, model='Qwen/Qwen3.5-27B-FP8'):
        cmd = [sys.executable, str(HERE / 'cluster_seg.py'), 'run', '--pack', str(pack), '--out', str(self.tmp / 'out'),
               '--label', 'L', '--url', self.url, '--model', model, '--concurrency', '2']
        return subprocess.run(cmd, capture_output=True, text=True, timeout=120)

    def answers(self):
        return {r['cache_key']: r for r in map(json.loads, (self.tmp / 'out/L/answers.jsonl').read_text().splitlines())}

    def test_request_is_the_seg_large_request_without_openrouter_fields(self):
        out = self.run_seg(self.pack([[10, 11, 12]]))
        self.assertEqual(out.returncode, 0, out.stderr)
        b = FakeSeg.seen[0]
        self.assertEqual(b['model'], 'Qwen/Qwen3.5-27B-FP8')
        self.assertEqual((b['temperature'], b['max_tokens']), (0, 1500))
        self.assertEqual(b['chat_template_kwargs'], {'enable_thinking': False})
        for k in ('provider', 'reasoning', 'usage'):
            self.assertNotIn(k, b)
        parts = b['messages'][0]['content']
        self.assertEqual([p['type'] for p in parts], ['image_url'] * 3 + ['text'])
        import base64
        sent = [base64.b64decode(p['image_url']['url'].split(',', 1)[1]) for p in parts[:3]]
        self.assertEqual(sent, [(self.tmp / f'pack/images/Deaver/{n}.jpg').read_bytes() for n in (10, 11, 12)])
        r = self.answers()['k10']
        self.assertEqual((r['status'], r['attempt'], r['prompt_tokens']), ('ok', 0, 5000))
        s = json.loads(next((self.tmp / 'out/L').glob('summary-*.json')).read_text())
        self.assertEqual((s['ok'], s['failed'], s['left'], s['rejected']), (1, 0, 0, []))
        self.assertGreater(s['pages_per_hour_per_gpu'], 0)

    def test_retry_at_twice_the_limit_then_failed_then_resume(self):
        pack = self.pack([[1, 2, 3], [4, 5, 6], [10, 11]])
        out = self.run_seg(pack)
        self.assertEqual(out.returncode, 0, out.stderr)
        a = self.answers()
        self.assertEqual((a['k1']['status'], a['k1']['attempt']), ('ok', 1))      # the retry at 3,000 tokens parsed
        self.assertEqual(a['k4']['status'], 'failed')                            # neither parsed: votes 0.5 later
        self.assertNotIn('<think>', a['k4']['result'])
        self.assertEqual(sorted(b['max_tokens'] for b in FakeSeg.seen if json.loads(b['messages'][0]['content'][-1]['text'])[0] == 4),
                         [1500, 3000])
        FakeSeg.seen.clear()
        out = self.run_seg(pack)                                                 # everything answered: nothing sent
        self.assertEqual((out.returncode, FakeSeg.seen), (0, []))

    def test_refused_request_stops_the_run_and_is_not_an_answer(self):
        out = self.run_seg(self.pack([[7, 8, 9]]))
        self.assertEqual(out.returncode, 1, out.stderr)
        self.assertFalse((self.tmp / 'out/L/answers.jsonl').exists())

    def test_test_boxes_need_the_committed_teacher_freeze(self):
        import cluster_seg as S
        R = S.R
        args = lambda **k: type('A', (), {'out': str(self.tmp / 'p'), 'box': None, 'final': False, **k})  # noqa: E731
        with self.assertRaisesRegex(SystemExit, 'not development'):
            S.cmd_pack(args(box=['Stanton']))
        saved, saved_students, saved_joint = R.TEACHER_FROZEN, R.STUDENTS_FROZEN, R.JOINT_FROZEN
        try:                                                 # every freeze frozen_keys reads, redirected
            R.STUDENTS_FROZEN = saved_students.with_name('seg-students-absent.json')
            R.JOINT_FROZEN = saved_joint.with_name('seg-date-model-frozen-absent.json')
            R.TEACHER_FROZEN = saved.with_name('seg-teacher-absent.json')
            with self.assertRaisesRegex(SystemExit, 'no freeze'):
                S.cmd_pack(args(final=True))
            R.TEACHER_FROZEN = saved.with_name(f'seg-teacher-untracked-{os.getpid()}.json')
            R.TEACHER_FROZEN.write_text(json.dumps({'teacher': S.KEY}))
            with self.assertRaisesRegex(SystemExit, 'not committed'):
                S.cmd_pack(args(final=True))
        finally:
            if R.TEACHER_FROZEN != saved:
                R.TEACHER_FROZEN.unlink(missing_ok=True)
            R.TEACHER_FROZEN, R.STUDENTS_FROZEN, R.JOINT_FROZEN = saved, saved_students, saved_joint
        self.assertFalse((self.tmp / 'p').exists())          # refused before a single image was written

    def test_pack_for_another_model_is_refused(self):
        out = self.run_seg(self.pack([[10, 11]], model='Qwen/Qwen3.6-27B-FP8'))
        self.assertNotEqual(out.returncode, 0)
        self.assertIn('the pack is for', out.stderr)
        self.assertEqual(FakeSeg.seen, [])

    def test_seg_preset_takes_seven_images(self):
        out = subprocess.run(['bash', '-c', f'source "{HERE}/models.sh"; IC_MM_IMAGES=7 preset qwen3.5-27b; '
                              'echo "$IC_VLLM_ARGS"; unset IC_MM_IMAGES; preset qwen3.5-27b; echo "$IC_VLLM_ARGS"'],
                             capture_output=True, text=True)
        seg, ocr = out.stdout.splitlines()
        self.assertIn('--limit-mm-per-prompt {"image":7}', seg)
        self.assertIn('--limit-mm-per-prompt {"image":1}', ocr)



class NewsLayout(unittest.TestCase):
    """cluster_news_layout.py with a stand-in pipeline: one file per page where NewsBench's score.py looks, failures kept."""

    def test_writes_each_page_and_records_failures(self):
        import cluster_news_layout as N

        class Pipe:
            def ocr(self, path):
                if 'bad' in path:
                    raise RuntimeError('detector fell over')
                if 'blank' in path:
                    return '  \n'
                return 'text of ' + Path(path).stem

        with tempfile.TemporaryDirectory() as d:
            nb = Path(d) / 'newsbench'
            (nb / 'images').mkdir(parents=True)
            for stem in ('a', 'b', 'bad', 'blank'):
                (nb / 'images' / f'{stem}.jpg').write_bytes(b'x')
            orig = N.build_pipeline
            N.build_pipeline = lambda *a: Pipe()
            try:
                args = type('A', (), {'newsbench': str(nb), 'out': str(Path(d) / 'runs'), 'label': 'L', 'reader': 'openai',
                                      'base_url': 'http://x/v1', 'model': 'M', 'workers': 2})()
                s = N.run_detector(args, 'paddlex', sorted((nb / 'images').glob('*.jpg')))
            finally:
                N.build_pipeline = orig
            self.assertEqual((s['pages'], s['ok'], s['empty']), (4, 2, 1))
            txt = nb / 'ocr-results' / 'L-paddlex'
            self.assertEqual((txt / 'a.txt').read_text(), 'text of a')
            self.assertEqual((txt / 'bad.txt').read_text(), '')          # scored as an empty reading
            timing = json.loads((Path(d) / 'runs' / 'L-paddlex' / 'timing.json').read_text())
            status = {p['page']: p['status'] for p in timing['per_page']}
            self.assertTrue(status['bad'].startswith('error: RuntimeError'))
            self.assertEqual(status['blank'], 'empty')
            self.assertNotIn('text of', json.dumps(timing))               # no transcript text in what comes back


FAKE_SLURM = r"""#!/bin/bash
# A pretend Slurm for the wave tests: sbatch records the job (argv, cwd, exported env) and queues it; the test runs it.
d="$FAKE_SLURM"; tool="$(basename "$0")"
case "$tool" in
  sbatch)
    script="${@: -1}"
    if [ -n "${FAKE_FAIL:-}" ] && [ "$(basename "$script")" = "$FAKE_FAIL" ]; then echo 'sbatch: error: invalid partition' >&2; exit 1; fi
    n=$(cat "$d/next"); echo $((n + 1)) > "$d/next"
    printf '%s\0' "$@" > "$d/$n.argv"; pwd > "$d/$n.cwd"; env -0 > "$d/$n.env"; echo "$n" >> "$d/queue"
    echo "$n" ;;
  squeue)
    ids=""; while [ $# -gt 0 ]; do [ "$1" = -j ] && ids="$2"; shift; done
    if [ -n "$ids" ]; then tr ',' '\n' <<<"$ids" | grep -Fx -f "$d/queue" || true; else cat "$d/queue"; fi ;;
  scontrol|scancel) echo "$*" >> "$d/$tool" ;;
  nvidia-smi) echo 'name, memory.total [MiB], driver_version'; echo 'Fake GPU, 81920 MiB, 0' ;;
  nvcc) echo 'Cuda compilation tools, release 13.0' ;;
esac
"""

FAKE_VLLM = r"""#!/usr/bin/env python3
# `vllm serve MODEL --host H --port P ...`: the tests' Fake reader, with vLLM's /health.
import http.server, sys
sys.path.insert(0, sys.argv[-1])
import test_institutional_compute as T
class H(T.Fake):
    def do_GET(self):
        self.send_response(200 if self.path == '/health' else 404); self.end_headers()
port = int(sys.argv[sys.argv.index('--port') + 1])
http.server.ThreadingHTTPServer(('127.0.0.1', port), H).serve_forever()
"""


class Wave(unittest.TestCase):
    """wave.py against a pretend Slurm: the chain's submission, and its jobs run for real against the fake reader."""

    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp(prefix='ic wave '))
        bench = self.tmp / 'segbench'; bench.mkdir()
        for f in HERE.parent.glob('*.py'):   # cluster_ocr imports the panel from the folder above
            (bench / f.name).symlink_to(f)
        self.kit = bench / 'institutional-compute'
        shutil.copytree(HERE, self.kit, ignore=shutil.ignore_patterns('__pycache__', '*.env'))
        self.profile = self.kit / 'profiles/test.json'
        data = json.loads((self.kit / 'profiles/example-university.json').read_text())
        data['paths'] = {'scratch': str(self.tmp / 'scratch'), 'storage': str(self.tmp / 'storage')}
        data['runtime'] = {'modules': [], 'cuda_mode': 'modules', 'cuda_home': ''}
        data['slurm'].update(max_submitted_jobs=12, max_running_jobs=4, max_gpus_per_user=4)
        self.profile.write_text(json.dumps(data))
        cfg = C.load(self.profile)
        self.root = Path(cfg['IC_ROOT'])
        self.slurm = self.tmp / 'slurm'; self.slurm.mkdir(); (self.slurm / 'next').write_text('7001')
        (self.slurm / 'queue').write_text('')
        fake_bin = self.tmp / 'bin'; fake_bin.mkdir()
        (fake_bin / 'fake-slurm').write_text(FAKE_SLURM)
        for tool in ('sbatch', 'squeue', 'scontrol', 'scancel', 'nvidia-smi', 'nvcc'):
            (fake_bin / tool).symlink_to(fake_bin / 'fake-slurm')
        (fake_bin / 'fake-slurm').chmod(0o755)
        vllm = fake_bin / 'vllm'; vllm.write_text(FAKE_VLLM.replace('sys.argv[-1]', repr(str(HERE)))); vllm.chmod(0o755)
        cfg.update({'IC_PY': sys.executable, 'IC_VLLM': str(vllm), 'HF_HOME': str(self.tmp / 'hf')})
        (self.kit / 'compute.env').write_text(C.shell(cfg))
        (self.kit / 'limits.env').write_text(C.shell({k: cfg[k] for k in (
            'IC_GPUS_PER_NODE', 'IC_MAXGPU_PU', 'IC_MAXJOBS_PU', 'IC_MAXSUBMIT_PU', 'IC_MAXWALL_MIN')}))
        self.env = dict(os.environ, PATH=f'{fake_bin}{os.pathsep}{os.environ["PATH"]}', FAKE_SLURM=str(self.slurm),
                        USER='tester')
        for k in [k for k in self.env if k.startswith(('IC_', 'SLURM_'))]:
            del self.env[k]

    def tearDown(self):
        shutil.rmtree(self.tmp, ignore_errors=True)

    def images(self, folder, colours):
        from PIL import Image
        for name, colour in colours.items():
            (folder / name).parent.mkdir(parents=True, exist_ok=True)
            Image.new('RGB', (600, 800), colour).save(folder / name)

    def wave(self, jobs):
        path = self.tmp / 'wave.json'; path.write_text(json.dumps({'wave': 'w1', 'jobs': jobs})); return path

    def submit(self, wave, *extra, env=None):
        return subprocess.run([sys.executable, str(self.kit / 'wave.py'), 'submit', str(wave), '--profile',
                               str(self.profile), *extra], env=env or self.env, capture_output=True, text=True, timeout=60)

    def job(self, n):
        argv = (self.slurm / f'{n}.argv').read_bytes().decode().split('\0')[:-1]
        env = dict(x.split('=', 1) for x in (self.slurm / f'{n}.env').read_bytes().decode().split('\0') if '=' in x)
        return argv, env

    def run_job(self, n, task=None, **override):
        """What Slurm would do with job n: run its script with the environment sbatch exported."""
        argv, env = self.job(n)
        env.update(SLURM_JOB_ID=str(n), **override)
        if task is not None:
            env['SLURM_ARRAY_TASK_ID'] = str(task)
        queue = [x for x in (self.slurm / 'queue').read_text().split() if x != str(n)]
        (self.slurm / 'queue').write_text(''.join(x + '\n' for x in queue))
        cwd = (self.slurm / f'{n}.cwd').read_text().strip()
        return subprocess.run(['bash', str(Path(cwd) / argv[-1])], cwd=cwd, env=env, capture_output=True, text=True,
                              timeout=120)

    def test_example_wave_is_valid_and_dry_run_needs_nothing(self):
        import wave as W
        data = W.load_wave(HERE / 'waves/example.json', '/scratch/x/institutional-compute')
        self.assertEqual(data['jobs'][0]['pack'], '/scratch/x/ic-truthpack')
        for bad in ({'id': 'a', 'mode': 'news-layout', 'preset': 'auto'},
                    {'id': 'a', 'mode': 'bulk', 'preset': 'auto', 'in': '/x', 'env': {'IC_LIMIT': '9'}},
                    {'id': 'a', 'mode': 'bulk', 'preset': 'auto', 'in': 'relative'},
                    {'id': 'a', 'mode': 'truth', 'preset': 'auto'},
                    {'id': 'a b', 'mode': 'truth', 'preset': 'auto', 'pack': '/x'}):
            with self.assertRaises(ValueError, msg=bad):
                W.load_wave(self.wave([bad]), '/r')
        inp = self.tmp / 'pages'; self.images(inp, {'a.png': (0, 0, 0)})
        for f in ('compute.env', 'limits.env'):
            (self.kit / f).unlink()
        wave = self.wave([{'id': 'b', 'mode': 'bulk', 'preset': 'auto', 'in': str(inp), 'shards': 2},
                          {'id': 'later', 'mode': 'bulk', 'preset': 'auto', 'in': str(self.tmp / 'not yet')}])
        r = self.submit(wave, '--dry-run')
        self.assertEqual(r.returncode, 3, r.stderr)          # one job not ready
        self.assertIn('later: not ready', r.stdout)
        lines = {l.split(':')[0].strip(): l for l in r.stdout.splitlines() if l.startswith('  ')}
        self.assertIn('--hold', lines['pilot']); self.assertIn('--array=0-0', lines['pilot'])
        self.assertIn(r'--dependency=afterok:\<pilot\>', lines['full']); self.assertIn('--array=0-1', lines['full'])
        self.assertIn('--partition=general', lines['score']); self.assertNotIn('--gres', lines['score'])
        self.assertEqual(sorted(self.slurm.iterdir()), [self.slurm / 'next', self.slurm / 'queue'])
        self.assertFalse(self.root.exists())

    def test_chain_runs_pilot_then_full_with_a_requeued_shard_then_score(self):
        inp = self.tmp / 'pages'
        self.images(inp, {f'box/p{k}.png': (0, 0, 0) for k in range(6)})
        wave = self.wave([{'id': 'b', 'mode': 'bulk', 'preset': 'auto', 'in': str(inp), 'shards': 2,
                           'score': ['python3', '-c', 'import json, pathlib, sys; full, res = map(pathlib.Path, sys.argv[1:]); '
                                     '(res / "count.json").write_text(json.dumps({"txt": len(list(full.rglob("*.txt"))), '
                                     '"dir": sys.argv[1]}))', '{full}', '{results}']}])
        r = self.submit(wave)
        self.assertEqual(r.returncode, 0, r.stderr + r.stdout)
        pilot, full, score = 7001, 7002, 7003
        self.assertIn('--hold', self.job(pilot)[0])
        self.assertIn(f'--dependency=afterok:{pilot}', self.job(full)[0])
        self.assertIn(f'--dependency=afterany:{full}', self.job(score)[0])
        self.assertEqual((self.slurm / 'scontrol').read_text(), f'release {pilot}\n')
        self.assertEqual(self.job(pilot)[1]['IC_LIMIT'], '3'); self.assertEqual(self.job(full)[1]['IC_LIMIT'], '')
        again = self.submit(wave)                             # a second submit never doubles a chain
        self.assertIn('already submitted', again.stdout); self.assertFalse((self.slurm / f'{score + 1}.argv').exists())

        jd = self.root / 'waves/w1/b'
        r = self.run_job(pilot, 0)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertIn('pilot gate: 3 of 3 items read', r.stdout)
        self.assertEqual(len(list((jd / 'bulk/pilot').rglob('*.txt'))), 3)
        self.assertTrue((jd / 'state/pilot-0').read_text().startswith('rc=0'))
        self.assertEqual(self.run_job(full, 0).returncode, 0)
        # Shard 1 runs out of time: it queues itself again, and the score job waits for the new job.
        r = self.run_job(full, 1, IC_BULK_ARGS='--deadline 1')
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        requeued = score + 1
        self.assertIn(f'requeued {requeued}', (jd / 'state/full-1').read_text())
        r = self.run_job(score)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        rescore = requeued + 1
        self.assertIn(f'--dependency=afterany:{requeued}', self.job(rescore)[0])
        self.assertIn('--partition=general', self.job(rescore)[0])
        self.assertFalse((self.root / 'waves/w1/results/b/status.json').exists())
        self.assertEqual(self.run_job(requeued, 1, IC_BULK_ARGS='').returncode, 0)
        r = self.run_job(rescore)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        res = self.root / 'waves/w1/results/b'
        status = json.loads((res / 'status.json').read_text())
        self.assertEqual(status['status'], 'ok', status)
        self.assertEqual(len(list((jd / 'bulk/full').rglob('*.txt'))), 6)
        count = json.loads((res / 'count.json').read_text())   # the job's own score command ran, on the full run
        self.assertEqual((count['txt'], count['dir']), (6, str(jd / 'bulk/full')))
        self.assertTrue((res / 'full/throughput.jsonl').exists())
        self.assertEqual([p for p in res.rglob('*') if p.suffix == '.txt' or '_meta' in p.parts], [])
        st = subprocess.run([sys.executable, str(self.kit / 'wave.py'), 'status', str(wave), '--profile', str(self.profile)],
                            env=self.env, capture_output=True, text=True)
        self.assertIn('b: ok', st.stdout)

    def test_failed_pilot_cancels_the_chain_and_reports(self):
        inp = self.tmp / 'pages'
        self.images(inp, {'a.png': (0, 0, 0), 'b.png': (255, 0, 0), 'c.png': (0, 0, 0), 'd.png': (0, 0, 0)})
        r = self.submit(self.wave([{'id': 'b', 'mode': 'bulk', 'preset': 'auto', 'in': str(inp)}]))
        self.assertEqual(r.returncode, 0, r.stderr + r.stdout)
        r = self.run_job(7001, 0)                             # b.png is cut off at max_tokens: not read
        self.assertNotEqual(r.returncode, 0)
        self.assertEqual((self.slurm / 'scancel').read_text(), '7002 7003\n')
        status = json.loads((self.root / 'waves/w1/results/b/status.json').read_text())
        self.assertEqual(status['status'], 'pilot-failed')
        self.assertEqual(status['reason'], 'pilot gate: 2 of 3 items read; pilot job exit 1')
        self.assertTrue((self.root / 'waves/w1/results/b/pilot/failed-0.jsonl').exists())

    def test_pilot_whose_server_dies_at_start_up_still_cancels_and_reports(self):
        inp = self.tmp / 'pages'; self.images(inp, {'a.png': (0, 0, 0)})
        self.submit(self.wave([{'id': 'b', 'mode': 'bulk', 'preset': 'auto', 'in': str(inp)}]))
        r = self.run_job(7001, 0, IC_VLLM='/usr/bin/false')   # vLLM gone before the trap's kill
        self.assertNotEqual(r.returncode, 0)
        self.assertEqual((self.slurm / 'scancel').read_text(), '7002 7003\n')
        status = json.loads((self.root / 'waves/w1/results/b/status.json').read_text())
        self.assertEqual(status['status'], 'pilot-failed')
        self.assertTrue((self.root / 'waves/w1/b/state/pilot-0').read_text().startswith('rc=1'))

    def test_leftover_job_folder_is_never_reused(self):
        inp = self.tmp / 'pages'; self.images(inp, {'a.png': (0, 0, 0)})
        wave = self.wave([{'id': 'b', 'mode': 'bulk', 'preset': 'auto', 'in': str(inp)}])
        (self.root / 'waves/w1/b/state').mkdir(parents=True)
        (self.root / 'waves/w1/b/state/full-0').write_text('rc=0 job=1 \n')
        r = self.submit(wave)
        self.assertEqual(r.returncode, 3)
        self.assertIn('left from an earlier chain', r.stdout)
        self.assertFalse((self.slurm / '7001.argv').exists())

    def test_score_rounds_follow_the_jobs_own_chain_limit(self):
        inp = self.tmp / 'pages'; self.images(inp, {'a.png': (0, 0, 0)})
        self.submit(self.wave([{'id': 'b', 'mode': 'bulk', 'preset': 'auto', 'in': str(inp),
                                'env': {'IC_CHAIN_MAX': '60'}}]))
        self.assertEqual(self.job(7003)[1]['IC_CHAIN_MAX'], '60')
        jd = self.root / 'waves/w1/b'
        (jd / 'state/full-0').write_text('rc=0 job=7002 requeued 7999\n')
        (self.slurm / 'queue').write_text('7999\n')
        r = self.run_job(7003, IC_SCORE_ROUND='40')          # beyond the default 31 rounds, inside 61
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertIn('--dependency=afterany:7999', self.job(7004)[0])
        (self.slurm / 'queue').write_text('')                 # gone without reporting
        self.assertNotEqual(self.run_job(7004).returncode, 0)
        status = json.loads((self.root / 'waves/w1/results/b/status.json').read_text())
        self.assertIn('left the queue without reporting', status['reason'])

    def test_full_run_failure_is_reported_by_the_score_job(self):
        inp = self.tmp / 'pages'; self.images(inp, {'a.png': (0, 0, 0)})
        self.submit(self.wave([{'id': 'b', 'mode': 'bulk', 'preset': 'auto', 'in': str(inp)}]))
        jd = self.root / 'waves/w1/b'
        (jd / 'state/full-0').write_text('rc=1 job=7002 \n')    # the full run crashed
        self.assertNotEqual(self.run_job(7003).returncode, 0)
        status = json.loads((self.root / 'waves/w1/results/b/status.json').read_text())
        self.assertEqual((status['status'], status['reason']), ('failed', 'shard 0: exit 1'))

    def test_refused_score_job_leaves_nothing_queued_and_limits_hold_back_jobs(self):
        inp = self.tmp / 'pages'; self.images(inp, {'a.png': (0, 0, 0)})
        wave = self.wave([{'id': 'x', 'mode': 'bulk', 'preset': 'auto', 'in': str(inp)}])
        r = self.submit(wave, env=dict(self.env, FAKE_FAIL='wave.sbatch'))
        self.assertEqual(r.returncode, 3)
        self.assertIn('invalid partition', r.stderr)
        self.assertEqual((self.slurm / 'scancel').read_text(), '7001 7002\n')
        self.assertFalse((self.slurm / 'scontrol').exists())  # the held pilot was never released
        self.assertFalse((self.root / 'waves/w1/x/chain.json').exists())
        (self.slurm / 'queue').write_text(''.join(f'{k}\n' for k in range(9)))   # 9 of 12 places taken
        wave = self.wave([{'id': 'y', 'mode': 'bulk', 'preset': 'auto', 'in': str(inp), 'shards': 2}])
        r = self.submit(wave)
        self.assertEqual(r.returncode, 3)
        self.assertIn('needs 4 queue places and 3 are free', r.stdout)


class Check(unittest.TestCase):
    """W46.kit-gate: train_seg.py check scores answers on the held-out gaps and the anchor and writes the manifest."""

    @staticmethod
    def answer(col, nums, new):
        bounds = [{"between": [a, b], "decision": "new" if (a in new) else "continue", "cue": "x",
                   "confidence": 0.95 if a % 2 else 0.6} for a, b in zip(nums, nums[1:])]
        res = {"pages": [{"page": n, "kind": "document"} for n in nums], "boundaries": bounds}
        return json.dumps({"collection": col, "window": nums, "status": "ok", "result": json.dumps(res)}) + "\n"

    FILL = 270          # filler held-out gaps both runs get right: past train_seg.MIN_KNOWN_GAPS (267)

    @classmethod
    def filler(cls, n):
        """n extra held-out gaps, all tagged "cont", in folders of ten (F0, F1, ...): their labels, and the answers a
        run that gets every one right gives."""
        labels, text = [], ""
        for f in range((n + 9) // 10):
            k = min(10, n - 10 * f)
            labels += [{"folder_id": f"F{f}", "n": m, "split": "holdout", "tag": "cont"} for m in range(1, k + 1)]
            text += cls.answer(f"F{f}", list(range(1, k + 2)), set())
        return labels, text

    def run_check(self, tmp, cand_new, anchor_new, *extra, unsure=(), fill=FILL, runs=2, second=None, py=None, env=None,
                  out=True):
        """Shipped and ``runs`` candidate runs; ``second`` gives run 2's (held, anchor) calls when they differ."""
        truth = {"box": "Anchor", "pages": [{"n": n, "label": "New" if n in (1, 3, 5) else "Cont"} for n in range(1, 7)],
                 "unsure": [{"id": f"u{n}", "left": n - 1, "right": n} for n in unsure]}
        (tmp / "anchor.json").write_text(json.dumps(truth))
        labels = [{"folder_id": "f1", "n": n, "split": "holdout", "tag": "new" if n == 2 else "cont"} for n in (1, 2, 3)]
        labels.append({"folder_id": "f2", "n": 1, "split": "train", "tag": "new"})
        flabels, ftext = self.filler(fill)
        (tmp / "labels.jsonl").write_text("".join(json.dumps(g) + "\n" for g in labels + flabels))
        specs = [("shipped", {2}, {2, 4})] + [(f"cand{i + 1}", *((second if i and second else (cand_new, anchor_new))))
                                              for i in range(runs)]
        for name, held, anchor in specs:
            d = tmp / name
            d.mkdir(exist_ok=True)
            (d / "answers.jsonl").write_text(self.answer("f1", [1, 2, 3, 4], held) + ftext
                                             + (self.answer("Anchor", list(range(1, 7)), anchor) if anchor is not None else ""))
        cand = [x for i in range(runs) for x in ("--run", f"cand={tmp / f'cand{i + 1}'}")]
        return subprocess.run([*(py or [sys.executable]), str(HERE / "train_seg.py"), "check", "--run", f"shipped={tmp / 'shipped'}",
                               *cand, "--candidate", "cand", "--anchor-truth",
                               str(tmp / "anchor.json"), "--labels", str(tmp / "labels.jsonl"),
                               *(("--out", str(tmp / "m.json")) if out else ()), *extra],
                              capture_output=True, text=True, env=env)

    @staticmethod
    def fake_build(folder, tensors, bits=8):
        """An MLX build's files as `mac` leaves them: config.json and a safetensors file whose header names the
        tensors (shape only; the data is zeros of the right length)."""
        import struct
        folder.mkdir(parents=True)
        (folder / "config.json").write_text(json.dumps({"quantization": {"group_size": 64, "bits": bits}}))
        size = {"U32": 4, "BF16": 2, "F16": 2}
        head, off = {}, 0
        for k, (dtype, shape) in tensors.items():
            n = size[dtype]
            for d in shape:
                n *= d
            head[k] = {"dtype": dtype, "shape": shape, "data_offsets": [off, off + n]}
            off += n
        h = json.dumps(head).encode()
        (folder / "model.safetensors").write_bytes(struct.pack("<Q", len(h)) + h + bytes(off))

    def test_manifest_goes_beside_the_mac_build_and_takes_its_figures(self):
        # W46.kit-mac-build: with --weights naming the build and no --out, check writes archive-seg-manifest.json in
        # it, fills `mac` from archive-seg-mac.json there, and hashes the weights without the two kit files, so the
        # hash is the same before and after (and matches the shipped manifest's on the real build).
        import train_seg
        with tempfile.TemporaryDirectory() as t:
            tmp = Path(t); build = tmp / "build"
            self.fake_build(build, {"l.weight": ("U32", [64, 16]), "l.scales": ("BF16", [64, 2]),
                                    "l.biases": ("BF16", [64, 2]), "norm.weight": ("BF16", [64])})
            before = train_seg.sha256_of(build)
            fig = {"build": "8-bit MLX", "seconds_per_page": 6.7, "peak_memory_gb": 4.2}
            (build / train_seg.MAC_FIGURES).write_text(json.dumps(fig))
            r = self.run_check(tmp, {2}, {2, 4}, "--weights", str(build), out=False)
            self.assertEqual(r.returncode, 0, r.stderr)
            m = json.loads((build / train_seg.MANIFEST).read_text())
            self.assertEqual(m["mac"], fig)
            self.assertEqual(m["weights_sha256"], before)
            self.assertEqual(train_seg.sha256_of(build), before)
            # 64 x 16 uint32 at 8 bits hold 64 x 64 weights; scales and biases are overhead, the norm is 64 more.
            self.assertEqual(train_seg.safetensors_params(build), 64 * 64 + 64)
            r = self.run_check(tmp, {2}, {2, 4}, out=False)
            self.assertNotEqual(r.returncode, 0)
            self.assertIn("--out is needed", r.stderr)

    def test_mac_figures_leave_the_first_window_untimed(self):
        import train_seg
        recs = [{"window": [1], "status": "ok", "wall_s": 60.0, "peak_gb": 3.9},
                {"window": [2], "status": "ok", "wall_s": 20.0, "peak_gb": 4.2},
                {"window": [3], "status": "failed", "wall_s": 40.0, "peak_gb": 4.1}]
        f = train_seg.mac_figures(recs, 2.0, 51, 149, "8-bit MLX", 2.5 * 2**30, "18 GB M3 Pro", "pack")
        self.assertEqual(f["seconds_per_window"], 30.0)               # the 60 s first window is not timed
        self.assertEqual(f["seconds_per_page"], round(30 * 51 / 149, 1))
        self.assertEqual((f["peak_memory_gb"], f["download_gb"], f["windows_unparsed"]), (4.2, 2.5, 1))

    @unittest.skipUnless(NUMPY, 'the scorer imports the bench (numpy)')
    def test_the_gate_scores_inside_the_container(self):
        """W46.kit-sherlock-profile: on a container profile the gate's scorer is IC_PY, bin/container-python, which runs
        the venv over the image inside it. The same answers give the same verdict and figures as a direct run."""
        with tempfile.TemporaryDirectory() as t:
            tmp = Path(t); fake = tmp / 'bin'; fake.mkdir(); fake_apptainer(fake)
            direct = self.run_check(tmp, {2}, {4})
            self.assertEqual(direct.returncode, 1, direct.stderr)
            want = json.loads((tmp / "m.json").read_text()); (tmp / "m.json").unlink()
            log = tmp / 'apptainer.log'
            env = dict(os.environ, PATH=str(fake) + os.pathsep + os.environ['PATH'], IC_APPTAINER_LOG=str(log),
                       IC_CONTAINER='/groups/g/images/vllm.sif', IC_CONTAINER_BINDS='/scratch/u,/groups/g',
                       IC_CONTAINER_PYTHONPATH='/groups/g/images/pyshim', IC_CONTAINER_PYTHON=sys.executable)
            inside = self.run_check(tmp, {2}, {4}, py=[str(HERE / 'bin' / 'container-python')], env=env)
            self.assertEqual(inside.returncode, 1, inside.stderr)
            got = json.loads((tmp / "m.json").read_text())
            for m in (want, got):
                m.pop("made")
            self.assertEqual(got, want)
            self.assertTrue(log.read_text().startswith('-s exec --nv --bind /scratch/u,/groups/g --env '
                                                       'PYTHONPATH=/groups/g/images/pyshim /groups/g/images/vllm.sif '
                                                       f'{sys.executable} {HERE / "train_seg.py"} check '))

    def test_manifest_scores_and_gate(self):
        with tempfile.TemporaryDirectory() as t:
            tmp = Path(t)
            r = self.run_check(tmp, {2}, {2, 4})
            self.assertEqual(r.returncode, 0, r.stderr)
            m = json.loads((tmp / "m.json").read_text())
            self.assertEqual(m["prompt_id"], "c1")
            self.assertEqual(m["heldout"]["tags"]["expected_gaps"], 3 + self.FILL)  # held-out only, never the train split
            self.assertEqual(m["heldout"]["tags"]["accuracy"], 100.0)
            self.assertEqual(m["anchor"]["pages_exact"], 100.0)
            self.assertEqual(m["anchor"]["documents"], 3)
            self.assertTrue(m["gate"]["passed"])
            # Wrong on every held-out gap, and on the anchor's two boundaries: the gate fails, exit 1, with reasons.
            r = self.run_check(tmp, {1, 3}, set(), fill=0)
            self.assertEqual(r.returncode, 1)
            m = json.loads((tmp / "m.json").read_text())
            self.assertEqual(m["heldout"]["tags"]["accuracy"], 0.0)
            self.assertEqual(m["heldout"]["tags"]["difference"], -100.0)
            self.assertEqual(m["anchor"]["pages_exact"], 0.0)
            self.assertFalse(m["gate"]["passed"])
            self.assertIn("trail the shipped model", " ".join(m["gate"]["reasons"]))

    def test_anchor_leaves_unsure_gaps_and_their_documents_out(self):
        # W46.seg-unsure-mask: gap 2|3 is unsure. The candidate calls it "continue", against the stored truth; that
        # is no error, and the two documents beside it (pages 1-4) are not scored, so only 5-6 remains resolved.
        with tempfile.TemporaryDirectory() as t:
            tmp = Path(t)
            r = self.run_check(tmp, {2}, {4}, unsure=(3,))
            self.assertEqual(r.returncode, 0, r.stderr)
            a = json.loads((tmp / "m.json").read_text())["anchor"]
            self.assertEqual((a["gap_accuracy"], a["unscored_gaps"]), (100.0, 1))
            self.assertEqual((a["documents"], a["pages"], a["unresolved_pages"], a["pages_exact"]), (1, 2, 4, 100.0))
            self.assertEqual(a["difference_from_shipped"], 0.0)   # the shipped model is scored on the same documents
            r = self.run_check(tmp, {2}, {4})                     # unmasked, the same answers are an error
            a = json.loads((tmp / "m.json").read_text())["anchor"]
            self.assertEqual((a["gap_accuracy"], a["unscored_gaps"], a["documents"]), (80.0, 0, 3))

    def coverage_check(self, tmp, cand, shipped, fill=0):
        """W46.kit-gate-coverage's synthetic set: a complete three-page anchor (New, Cont, New) that both runs get
        right, and two expected held-out gaps, H1|2 (new) and H2|3 (cont), in folders H1 and H2. ``cand`` and
        ``shipped`` give each run's held-out calls as {folder: "new"|"continue"}; a folder left out is unanswered,
        and ``shipped`` None means no shipped run at all. The candidate has two identical scored runs, and ``fill``
        filler gaps every run gets right (`filler`)."""
        truth = {"box": "Anchor", "pages": [{"n": n, "label": l} for n, l in ((1, "New"), (2, "Cont"), (3, "New"))]}
        (tmp / "anchor.json").write_text(json.dumps(truth))
        labels = [{"folder_id": "H1", "n": 1, "split": "holdout", "tag": "new"},
                  {"folder_id": "H2", "n": 2, "split": "holdout", "tag": "cont"}]
        flabels, ftext = self.filler(fill)
        (tmp / "labels.jsonl").write_text("".join(json.dumps(g) + "\n" for g in labels + flabels))
        runs = [("cand", cand), ("cand2", cand)] + ([("shipped", shipped)] if shipped is not None else [])
        for name, calls in runs:
            d = tmp / name
            d.mkdir(exist_ok=True)
            text = self.answer("Anchor", [1, 2, 3], {2}) + ftext
            for col, n in (("H1", 1), ("H2", 2)):
                if col in calls:
                    text += self.answer(col, [n, n + 1], {n} if calls[col] == "new" else set())
            (d / "answers.jsonl").write_text(text)
        r = subprocess.run([sys.executable, str(HERE / "train_seg.py"), "check",
                            *[x for name, _ in runs for x in ("--run", f"{name.removesuffix('2')}={tmp / name}")],
                            "--candidate", "cand",
                            "--anchor-truth", str(tmp / "anchor.json"), "--labels", str(tmp / "labels.jsonl"),
                            "--out", str(tmp / "m.json")], capture_output=True, text=True)
        return r, json.loads((tmp / "m.json").read_text())

    def test_missing_reference_or_heldout_answers_fail_the_gate(self):
        # The three cases measure-reviews/2026-10-31-2.md P2-1 saw pass: the candidate answers H1 only (rightly).
        right = {"H1": "new", "H2": "continue"}
        with tempfile.TemporaryDirectory() as t:
            tmp = Path(t)
            r, m = self.coverage_check(tmp, {"H1": "new"}, None)            # no shipped run
            self.assertEqual(r.returncode, 1, r.stdout)
            self.assertFalse(m["gate"]["passed"])
            self.assertIn("no shipped reference", " ".join(m["gate"]["reasons"]))
            h = m["heldout"]["tags"]
            self.assertEqual((h["expected_gaps"], h["answered_gaps"], h["missing_gaps"]), (2, 1, 1))
            self.assertEqual((h["accuracy"], h["accuracy_answered"]), (50.0, 100.0))   # strict beside answered-only
        with tempfile.TemporaryDirectory() as t:
            r, m = self.coverage_check(Path(t), {"H1": "new"}, {"H2": "continue"})   # no shared held-out gap
            self.assertEqual(r.returncode, 1, r.stdout)
            h = m["heldout"]["tags"]
            # The shipped model answered H2 only; the candidate's missing H2 is paired, counted wrong, and it trails.
            self.assertEqual((h["paired_gaps"], h["paired_missing_gaps"], h["reference_missing_gaps"]), (1, 1, 1))
            self.assertIsNone(h["difference_answered"])
            self.assertEqual(h["difference"], -100.0)
            self.assertIn("trail the shipped model", " ".join(m["gate"]["reasons"]))
        with tempfile.TemporaryDirectory() as t:
            r, m = self.coverage_check(Path(t), {"H1": "new"}, right)              # candidate 1/2, shipped 2/2
            self.assertEqual(r.returncode, 1, r.stdout)
            h = m["heldout"]["tags"]
            self.assertEqual((h["paired_gaps"], h["difference"], h["difference_answered"]), (2, -50.0, 0.0))
            self.assertLessEqual(h["difference_interval"][0], -3)
            self.assertFalse(m["gate"]["passed"])
        with tempfile.TemporaryDirectory() as t:
            r, m = self.coverage_check(Path(t), {}, {"H1": "new"})                 # the candidate answered nothing
            self.assertEqual(r.returncode, 1, r.stdout)
            self.assertIn("answered none of the 2", " ".join(m["gate"]["reasons"]))
        with tempfile.TemporaryDirectory() as t:
            r, m = self.coverage_check(Path(t), {"H1": "new"}, {})                 # the shipped run answered none
            self.assertEqual(r.returncode, 1, r.stdout)
            self.assertIn("no paired held-out comparison", " ".join(m["gate"]["reasons"]))

    def test_complete_paired_comparison_passes(self):
        right = {"H1": "new", "H2": "continue"}
        with tempfile.TemporaryDirectory() as t:
            r, m = self.coverage_check(Path(t), right, right, fill=self.FILL)
            self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
            h = m["heldout"]["tags"]
            n = 2 + self.FILL
            self.assertEqual((h["expected_gaps"], h["answered_gaps"], h["missing_gaps"], h["paired_gaps"]), (n, n, 0, n))
            self.assertEqual((h["accuracy"], h["difference"], h["difference_interval"]), (100.0, 0.0, [0.0, 0.0]))
            self.assertEqual(m["anchor"]["difference_from_shipped"], 0.0)
            self.assertTrue(m["gate"]["passed"])
            self.assertEqual(m["gate"]["reasons"], [])

    def test_tiny_support_passes_labelled_small(self):
        # W46.kit-gate-rule's case: a candidate that matches the shipped run on every gap, in both runs, with a perfect
        # anchor, on 2 paired gaps. It was refused below 267 known gaps; since the owner's call 15 (2026-11-19,
        # W47.wh-kit-minimums) it passes, labelled "small held-out set" with its interval and counts.
        right = {"H1": "new", "H2": "continue"}
        with tempfile.TemporaryDirectory() as t:
            r, m = self.coverage_check(Path(t), right, right)
            self.assertEqual(r.returncode, 0, r.stdout)
            self.assertEqual(m["heldout"]["tags"]["difference_interval"], [0.0, 0.0])
            self.assertTrue(m["gate"]["passed"])
            self.assertEqual(m["gate"]["reasons"], [])
            self.assertEqual(m["gate"]["label"], "small held-out set")
            self.assertEqual(m["gate"]["labels"], [
                f"run {i}: small held-out set: difference 0.0 points, interval [0.0, 0.0], on 2 known gaps in 2 "
                "documents and 2 folders (2 known held-out gaps (tags, paired with the shipped run), under the 267 the "
                "3-point interval needs, so the interval is wider than the test assumes; 2 held-out documents (tags, "
                "paired with the shipped run), under the 10 the interval needs: it resamples documents, and with fewer "
                "it is too narrow, so a candidate 3.5 points worse passes too often)" for i in (1, 2)])
            self.assertIn("label: run 1: small held-out set", r.stderr)
            self.assertIn('labelled "small held-out set"', m["gate"]["rule"])
        with tempfile.TemporaryDirectory() as t:
            r, m = self.coverage_check(Path(t), right, right, fill=264)    # 266 paired gaps, one short
            self.assertEqual(r.returncode, 0, r.stdout)
            self.assertEqual(m["gate"]["label"], "small held-out set")
            self.assertIn("266 known held-out gaps", " ".join(m["gate"]["labels"]))
            self.assertNotIn("held-out documents", " ".join(m["gate"]["labels"]))   # 28 documents: gaps alone
        with tempfile.TemporaryDirectory() as t:
            r, m = self.coverage_check(Path(t), right, right, fill=265)    # exactly 267: no label
            self.assertEqual(r.returncode, 0, r.stdout)
            self.assertEqual((m["gate"]["label"], m["gate"]["labels"]), (None, []))
        with tempfile.TemporaryDirectory() as t:
            # A small set is labelled, not excused: a candidate that trails still fails, and carries the label too.
            r, m = self.coverage_check(Path(t), {"H1": "continue", "H2": "continue"}, right)
            self.assertEqual(r.returncode, 1, r.stdout)
            self.assertIn("trail the shipped model", " ".join(m["gate"]["reasons"]))
            self.assertEqual(m["gate"]["label"], "small held-out set")

    def one_folder_check(self, tmp, n, wrong, doc=3):
        """W46.kit-gate-groups: a held-out set of one folder, B, of n gaps, a document starting at every ``doc``-th
        gap (0 for one document); the shipped run is right on every gap, both candidate runs wrong on ``wrong``."""
        truth = {"box": "Anchor", "pages": [{"n": n, "label": l} for n, l in ((1, "New"), (2, "Cont"), (3, "New"))]}
        (tmp / "anchor.json").write_text(json.dumps(truth))
        new = {m for m in range(1, n + 1) if doc and m % doc == 1}
        (tmp / "labels.jsonl").write_text("".join(json.dumps(
            {"folder_id": "B", "n": m, "split": "holdout", "tag": "new" if m in new else "cont"}) + "\n"
            for m in range(1, n + 1)))
        for name, calls in (("shipped", new), ("cand", new ^ set(wrong)), ("cand2", new ^ set(wrong))):
            d = tmp / name
            d.mkdir(exist_ok=True)
            (d / "answers.jsonl").write_text(self.answer("Anchor", [1, 2, 3], {2}) + "".join(
                self.answer("B", list(range(s, min(s + 10, n + 1) + 1)), calls) for s in range(1, n + 1, 10)))
        r = subprocess.run([sys.executable, str(HERE / "train_seg.py"), "check",
                            *[x for name in ("cand", "cand2", "shipped") for x in
                              ("--run", f"{name.removesuffix('2')}={tmp / name}")], "--candidate", "cand",
                            "--anchor-truth", str(tmp / "anchor.json"), "--labels", str(tmp / "labels.jsonl"),
                            "--out", str(tmp / "m.json")], capture_output=True, text=True)
        return r, json.loads((tmp / "m.json").read_text())

    def test_one_folder_held_out_set_has_a_real_interval(self):
        # Measurement review pass 12, P12-1: folders alone were resampled, so one folder gave the point, and a
        # candidate 2.9 points worse on 276 gaps passed at [-2.9, -2.9]. Its documents are resampled now.
        with tempfile.TemporaryDirectory() as t:
            r, m = self.one_folder_check(Path(t), 276, range(5, 276, 34))      # 8 wrong of 276: -2.9
            self.assertEqual(r.returncode, 1, r.stdout)
            h = m["heldout"]["tags"]
            self.assertEqual((h["paired_gaps"], h["paired_folders"], h["paired_documents"], h["difference"]),
                             (276, 1, 92, -2.9))
            lo, hi = h["difference_interval"]
            self.assertLess(lo, -3)
            self.assertGreater(hi - lo, 2)
            self.assertIn("trail the shipped model", " ".join(m["gate"]["reasons"]))
        with tempfile.TemporaryDirectory() as t:
            r, m = self.one_folder_check(Path(t), 276, ())                     # one folder is not refused as such
            self.assertEqual(r.returncode, 0, r.stdout)

    def test_one_held_out_document_is_labelled(self):
        # Refused until call 15 (W47.wh-kit-minimums); now labelled, and the label says the interval cannot vary.
        with tempfile.TemporaryDirectory() as t:
            r, m = self.one_folder_check(Path(t), 276, (), doc=0)
            self.assertEqual(r.returncode, 0, r.stdout)
            self.assertEqual(m["heldout"]["tags"]["paired_documents"], 1)
            self.assertEqual(m["gate"]["reasons"], [])
            self.assertEqual(m["gate"]["labels"], [
                f"run {i}: small held-out set: difference 0.0 points, interval [0.0, 0.0], on 276 known gaps in 1 "
                "documents and 1 folders (1 held-out document (tags, paired with the shipped run), under the 10 the "
                "interval needs: it resamples documents, and with fewer it is too narrow, so a candidate 3.5 points "
                "worse passes too often; with one document the interval cannot vary and is the point figure)"
                for i in (1, 2)])

    def test_few_held_out_documents_are_labelled(self):
        # Measurement review pass 13, P13-2: two documents were accepted, and with two the draw has three outcomes, so
        # a candidate truly 3.5 points worse passed about a fifth of the time. 280 gaps, 10 of them wrong (-3.6).
        # Under 10 documents the gate labels the model (call 15) instead of refusing it; this one trails, so it fails.
        wrong = range(14, 281, 28)
        for doc, docs, small in ((140, 2, True), (94, 3, True), (28, 10, False)):
            with tempfile.TemporaryDirectory() as t:
                r, m = self.one_folder_check(Path(t), 280, wrong, doc=doc)
                h = m["heldout"]
                self.assertEqual((h["tags"]["paired_documents"], h["tags"]["difference"]), (docs, -3.57))
                self.assertEqual((h["gate_folders"], h["gate_documents"], h["gate_gaps"]), (1, docs, 280))
                self.assertEqual(r.returncode, 1, r.stdout)
                self.assertNotIn("too few", " ".join(m["gate"]["reasons"]))
                self.assertEqual(f"{docs} held-out documents" in " ".join(m["gate"]["labels"]), small, m["gate"])
                self.assertEqual(m["gate"]["label"], "small held-out set" if small else None)
        with tempfile.TemporaryDirectory() as t:    # ten documents, none wrong: passes with no label
            r, m = self.one_folder_check(Path(t), 280, (), doc=28)
            self.assertEqual(r.returncode, 0, r.stdout)
            self.assertIsNone(m["gate"]["label"])
            self.assertIn("267 known gaps or 10 documents", m["gate"]["rule"])
        with tempfile.TemporaryDirectory() as t:    # three documents, none wrong: passes, labelled
            r, m = self.one_folder_check(Path(t), 280, (), doc=94)
            self.assertEqual(r.returncode, 0, r.stdout)
            self.assertTrue(m["gate"]["passed"])
            self.assertEqual(m["gate"]["label"], "small held-out set")

    # The corpus held-out set the shipped kit is checked on: 22 folders, (gaps, documents) each (corpus_pairs.py).
    CORPUS_HOLDOUT = ((8, 1), (8, 1), (11, 7), (20, 5), (28, 10), (52, 16), (53, 19), (61, 27), (70, 24), (71, 10),
                      (72, 26), (115, 59), (125, 47), (128, 16), (131, 22), (190, 32), (395, 61), (420, 76),
                      (475, 123), (770, 166), (1867, 490), (2207, 792))

    def test_corpus_held_out_set_keeps_its_verdict(self):
        # On the 22-folder set, documents inside folders leave the gate's verdict where the folder bootstrap had it:
        # a candidate 1 point worse passes, 4 points worse fails. Each folder as one document is the folder bootstrap.
        import random
        import train_seg as T
        for every, passes in ((100, True), (25, False)):
            groups, i = {}, 0
            for f, (n, docs) in enumerate(self.CORPUS_HOLDOUT):
                gaps = []
                for _ in range(n):
                    gaps.append((i % every != 0, True))
                    i += 1
                size = -(-n // docs)
                groups[f"F{f}"] = [gaps[k:k + size] for k in range(0, n, size)]
            folders = {k: [[x for d in v for x in d]] for k, v in groups.items()}
            for g in (groups, folders):
                h = T.gap_score(g, random.Random(T.CHECK_SEED), True)
                self.assertEqual(h["paired_folders"], 22)
                self.assertGreaterEqual(h["paired_documents"], 22)    # past MIN_DOCUMENTS either way
                self.assertGreaterEqual(h["paired_documents"], T.MIN_DOCUMENTS)
                self.assertEqual(h["difference_interval"][0] > -T.GATE_POINTS, passes, (every, h))

    def test_two_scored_runs_each_passing(self):
        with tempfile.TemporaryDirectory() as t:
            tmp = Path(t)
            r = self.run_check(tmp, {2}, {2, 4}, runs=1)
            self.assertEqual(r.returncode, 1)
            m = json.loads((tmp / "m.json").read_text())
            self.assertEqual(m["scored_runs"], 1)
            self.assertEqual(len(m["gate"]["reasons"]), 1)
            self.assertIn("1 scored run; the gate needs 2", m["gate"]["reasons"][0])
            # Run 1 passes; run 2 misses an anchor boundary, so it alone fails the gate.
            r = self.run_check(tmp, {2}, {2, 4}, second=({2}, {2}))
            self.assertEqual(r.returncode, 1)
            m = json.loads((tmp / "m.json").read_text())
            self.assertEqual(m["scored_runs"], 2)
            self.assertEqual(m["compared"]["cand"][0]["gate_reasons"], [])
            self.assertEqual(len(m["gate"]["reasons"]), 1)
            self.assertTrue(m["gate"]["reasons"][0].startswith("run 2: on the anchor"), m["gate"]["reasons"])
            # The same directories given twice are one run, refused outright.
            d = str(tmp / "cand1")
            r = subprocess.run([sys.executable, str(HERE / "train_seg.py"), "check", "--run", f"shipped={tmp / 'shipped'}",
                                "--run", f"cand={d}", "--run", f"cand={d}", "--candidate", "cand", "--anchor-truth",
                                str(tmp / "anchor.json"), "--out", str(tmp / "m2.json")], capture_output=True, text=True)
            self.assertNotEqual(r.returncode, 0)
            self.assertIn("given twice", r.stderr)
            self.assertFalse((tmp / "m2.json").exists())

    def test_anchor_margin(self):
        # Held-out identical to the shipped run; on the anchor the candidate misses the 4|5 boundary, so pages 3-6
        # leave the exact document: 33.33% against 100%, past the 3.2-point margin. The held-out interval passes.
        with tempfile.TemporaryDirectory() as t:
            tmp = Path(t)
            r = self.run_check(tmp, {2}, {2})
            self.assertEqual(r.returncode, 1)
            m = json.loads((tmp / "m.json").read_text())
            self.assertEqual(m["anchor"]["difference_from_shipped"], -66.67)
            self.assertEqual(m["heldout"]["tags"]["difference_interval"], [0.0, 0.0])
            self.assertEqual(len(m["gate"]["reasons"]), 2)
            self.assertTrue(all("3.2 or more below it" in x for x in m["gate"]["reasons"]))
            # The shipped run without anchor answers: no paired anchor comparison, a reason, not a pass.
            (tmp / "shipped/answers.jsonl").write_text(self.answer("f1", [1, 2, 3, 4], {2}) + self.filler(self.FILL)[1])
            r = subprocess.run([sys.executable, str(HERE / "train_seg.py"), "check", "--run", f"shipped={tmp / 'shipped'}",
                                "--run", f"cand={tmp / 'cand1'}", "--run", f"cand={tmp / 'cand2'}", "--candidate", "cand",
                                "--anchor-truth", str(tmp / "anchor.json"), "--labels", str(tmp / "labels.jsonl"),
                                "--out", str(tmp / "m.json")], capture_output=True, text=True)
            self.assertEqual(r.returncode, 1)
            self.assertIn("no paired anchor comparison", " ".join(json.loads((tmp / "m.json").read_text())["gate"]["reasons"]))

    def test_rulings_below_the_support_fall_back_to_the_tags(self):
        with tempfile.TemporaryDirectory() as t:
            tmp = Path(t)
            (tmp / "ruled.csv").write_text("f1,1,same\nf1,2,new\nf1,3,same\n")
            r = self.run_check(tmp, {2}, {2, 4}, "--ruled", str(tmp / "ruled.csv"))
            self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
            m = json.loads((tmp / "m.json").read_text())
            self.assertEqual((m["heldout"]["gate_scored_on"], m["heldout"]["owner_ruled"]["expected_gaps"]), ("tags", 3))
            # With no tags to fall back on, the three rulings are scored: a small held-out set, labelled (call 15).
            labels = [json.loads(l) for l in (tmp / "labels.jsonl").read_text().splitlines()]
            (tmp / "labels.jsonl").write_text("".join(json.dumps({**g, "tag": None}) + "\n" for g in labels))
            r = subprocess.run([sys.executable, str(HERE / "train_seg.py"), "check", "--run", f"shipped={tmp / 'shipped'}",
                                "--run", f"cand={tmp / 'cand1'}", "--run", f"cand={tmp / 'cand2'}", "--candidate", "cand",
                                "--anchor-truth", str(tmp / "anchor.json"), "--labels", str(tmp / "labels.jsonl"),
                                "--ruled", str(tmp / "ruled.csv"), "--out", str(tmp / "m.json")],
                               capture_output=True, text=True)
            self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
            m = json.loads((tmp / "m.json").read_text())
            self.assertEqual(m["heldout"]["gate_scored_on"], "owner_ruled")
            self.assertEqual(m["gate"]["label"], "small held-out set")
            self.assertIn("3 known held-out gaps (owner-ruled", " ".join(m["gate"]["labels"]))

    def test_data_trains_only_whole_agreed_training_windows(self):
        # The kit's first step: a training window whose every gap the rule keeps, never a held-out one.
        with tempfile.TemporaryDirectory() as t:
            tmp = Path(t)
            (tmp / "pack").mkdir()
            wins = [("A", [1, 2, 3], "k1"), ("A", [3, 4, 5], "k2"), ("B", [1, 2, 3], "k3")]
            (tmp / "pack/windows.jsonl").write_text("".join(json.dumps(
                {"box": b, "window": w, "cache_key": k, "prompt": "P", "prompt_notext": "N"}) + "\n" for b, w, k in wins))
            (tmp / "meta.jsonl").write_text("".join(json.dumps(
                {"folder_id": b, "pages": [{"n": n} for n in w], "split": "holdout" if b == "B" else "train",
                 "text": "none" if k == "k2" else "abbyy"}) + "\n" for b, w, k in wins))
            labels = [("A", 1, "new"), ("A", 2, "cont"), ("A", 3, "cont"), ("A", 4, None), ("B", 1, "new"), ("B", 2, "new")]
            (tmp / "labels.jsonl").write_text("".join(json.dumps(
                {"folder_id": f, "n": n, "label_agree": lab, "label_start-trust": lab or "cont"}) + "\n" for f, n, lab in labels))
            (tmp / "answers.jsonl").write_text("".join(json.dumps(
                {"cache_key": k, "status": "ok", "result": f" R{k} "}) + "\n" for k in ("k1", "k2", "k3")) + "not json\n")
            args = ["data", "--pack", str(tmp / "pack"), "--answers", str(tmp / "answers.jsonl"), "--labels",
                    str(tmp / "labels.jsonl"), "--windows", str(tmp / "meta.jsonl")]
            r = subprocess.run([sys.executable, str(HERE / "train_seg.py"), *args, "--out", str(tmp / "agree")],
                               capture_output=True, text=True)
            self.assertEqual(r.returncode, 0, r.stderr)
            rows = [json.loads(l) for l in (tmp / "agree/train.jsonl").read_text().splitlines()]
            self.assertEqual([(x["window"], x["prompt"], x["target"]) for x in rows], [([1, 2, 3], "P", "Rk1")])
            dropped = json.loads((tmp / "agree/data.json").read_text())["dropped"]
            self.assertEqual((dropped["held out"], dropped["a gap disagrees"]), (1, 1))
            # Start-trust keeps gap 4, so the no-text window trains too, with the no-text prompt.
            r = subprocess.run([sys.executable, str(HERE / "train_seg.py"), *args, "--rule", "start-trust",
                                "--out", str(tmp / "st")], capture_output=True, text=True)
            rows = sorted((json.loads(l) for l in (tmp / "st/train.jsonl").read_text().splitlines()), key=lambda x: x["window"])
            self.assertEqual([(x["window"], x["prompt"]) for x in rows], [([1, 2, 3], "P"), ([3, 4, 5], "N")])

    def test_shipped_manifest_meets_the_apps_check(self):
        # LocalSegmenter.refusal's conditions: this kit version, prompt c1, an anchor with a pages-exact score.
        m = json.loads((HERE.parent.parent.parent / "segbench-results/seg-kit-manifest-shipped.json").read_text())
        self.assertEqual((m["kit_version"], m["prompt_id"]), ("seg-kit-1", "c1"))
        self.assertIsInstance(m["anchor"]["pages_exact"], float)

    def test_no_anchor_answers_no_anchor_score(self):
        with tempfile.TemporaryDirectory() as t:
            tmp = Path(t)
            r = self.run_check(tmp, {2}, None)
            self.assertEqual(r.returncode, 1)
            m = json.loads((tmp / "m.json").read_text())
            self.assertIsNone(m["anchor"])
            self.assertIn("no anchor score", " ".join(m["gate"]["reasons"]))

    def test_manifest_states_the_licence(self):
        # W46.kit-licence-statement: the base's licence when the kit knows the base, --licence over it, else none.
        with tempfile.TemporaryDirectory() as t:
            tmp = Path(t)
            lic = lambda *extra: (self.run_check(tmp, {2}, {2, 4}, *extra),
                                  json.loads((tmp / "m.json").read_text())["licence"])
            r, got = lic("--base-build", "Qwen/Qwen3.5-2B")
            self.assertEqual(r.returncode, 0, r.stderr)
            self.assertEqual(got, "Apache-2.0, its base model's (Qwen/Qwen3.5-2B)")
            self.assertEqual(lic("--base-build", "Qwen/Qwen3.5-2B", "--licence", "CC BY-NC 4.0")[1], "CC BY-NC 4.0")
            r, got = lic("--base-build", "some-other-base")
            self.assertIsNone(got)
            self.assertIn("states no licence", r.stderr)


class TrainSegLoraTargets(unittest.TestCase):
    """W47.wh-seg-kit-c3: LoRA adapts attention in all 24 Qwen3.5 layers (18 Gated DeltaNet, 6 full) and every MLP."""

    LINEAR = ("in_proj_qkv", "in_proj_z", "in_proj_a", "in_proj_b", "out_proj")
    FULL = ("q_proj", "k_proj", "v_proj", "o_proj")

    def names(self):
        out = ["model.visual.blocks.0.mlp.linear_fc1.weight", "model.visual.blocks.0.attn.proj.weight",
               "mtp.layers.0.mlp.down_proj.weight", "lm_head.weight"]
        for i in range(24):
            p = f"model.language_model.layers.{i}."
            if i % 4 == 3:
                out += [p + f"self_attn.{k}.weight" for k in self.FULL] + [p + "self_attn.q_norm.weight"]
            else:
                out += [p + f"linear_attn.{k}.weight" for k in self.LINEAR] + [p + "linear_attn.A_log",
                                                                                p + "linear_attn.conv1d.weight"]
            out += [p + f"mlp.{k}.weight" for k in ("gate_proj", "up_proj", "down_proj")]
        return out

    def test_every_layer_adapts_attention_and_mlp(self):
        import train_seg as T
        layers = T.lora_layers(self.names())
        self.assertEqual(sorted(layers), list(range(24)))
        for i, kinds in layers.items():
            self.assertEqual(kinds, {"self_attn" if i % 4 == 3 else "linear_attn", "mlp"}, i)

    def test_projections_only(self):
        import re
        import train_seg as T
        hits = {n for n in self.names() if re.fullmatch(T.LORA_TARGETS, n.removesuffix(".weight"))}
        self.assertEqual(len(hits), 18 * 5 + 6 * 4 + 24 * 3)
        self.assertFalse(any("visual" in n or "mtp" in n or "norm" in n or "conv1d" in n for n in hits))

    def test_old_targets_missed_deltanet(self):
        import train_seg as T
        old = r".*language_model.*\.(q_proj|k_proj|v_proj|o_proj|gate_proj|up_proj|down_proj)$"
        layers = T.lora_layers(self.names(), old)
        self.assertEqual(sum("linear_attn" in k or "self_attn" in k for k in layers.values()), 6)


if __name__ == '__main__':
    unittest.main()
