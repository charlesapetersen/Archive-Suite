#!/usr/bin/python3
"""W40.d2 — a stand-in `claude` CLI for the Local Agent backend, so the review-dialog journey runs for $0 with no key.

The app spawns it as it spawns `claude -p --output-format json …` (`OCR/LocalAgentClient.swift`): the prompt arrives
on stdin and the reply goes to stdout as `{"result": …}`. The replies are fake_gateway.py's: an OCR prompt gets the
app's OCR format with every page classed FAKE_AGENT_CLASS (default `document_start`) and `[rotate_0]`, a tagging
prompt gets the tag JSON, anything else (the probe, dating, item fields) gets `ok`. So every choice the journey's
dialogs show is the stand-in's and every change to it is the test's hand. Each call is one line in FAKE_AGENT_LOG,
when set. The app passes its own environment on, which is how the UI test sets both. It runs in the VM guest only,
reads nothing but stdin and sends nothing anywhere.
"""
import fcntl
import json
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.realpath(__file__)))
from fake_gateway import CYCLE, answer  # noqa: E402

text = sys.stdin.read()
kind, reply = answer(text, os.environ.get('FAKE_AGENT_CLASS', 'document_start'), os.getpid())
dated_ocr = os.environ.get('FAKE_AGENT_DATED_OCR') == '1'
fixture_date = 'March 12, 1978'
if dated_ocr and text.startswith('You are dating a document from a historical archive'):
    kind = 'date'
    reply = json.dumps({'year': 1978, 'lo': 1978, 'hi': 1978, 'date_uncertain': False,
                        'evidence': {'neighbour': 'self', 'quote': fixture_date}})
log = os.environ.get('FAKE_AGENT_LOG')
if log:
    with open(log, 'a+', encoding='utf-8') as f:
        fcntl.flock(f, fcntl.LOCK_EX)
        # The resume journey needs both label candidates and documents in the saved OCR results.
        if kind == 'ocr' and os.environ.get('FAKE_AGENT_CLASS_CYCLE') == '1':
            f.seek(0)
            pages_read = sum(line.startswith('ocr\t') for line in f)
            _, reply = answer(text, CYCLE[pages_read % len(CYCLE)], pages_read + 1)
        f.write(f'{kind}\t{" ".join(text.split())[:90]}\n')
if dated_ocr and kind == 'ocr':
    reply += '\n' + fixture_date
delay_variable = {'ocr': 'FAKE_AGENT_OCR_DELAY', 'tags': 'FAKE_AGENT_METADATA_DELAY',
                  'date': 'FAKE_AGENT_METADATA_DELAY'}.get(kind)
if delay_variable and (delay := os.environ.get(delay_variable, '0')) != '0':
    time.sleep(float(delay))
print(json.dumps({'type': 'result', 'subtype': 'success', 'is_error': False, 'result': reply}))
