#!/usr/bin/env python3
"""W46.newspaper-photo-truth-student-pack: a headless proof of the student ZIP, read only on the item cache.

Extracts the ZIP into a scratch folder and opens its index.html from there in Chrome's headless mode with an isolated
profile (never the owner's browser, never a window). Checks that every page image loads from the packet, that nothing
is fetched from outside it, that an answer saves and exports under the student's name with the frozen build, that
Restore loads that export into a fresh browser, and that the export passes the scoped fold's checks against the
frozen key (in memory: nothing is written to the cache).

  NEWSPAPER_PHOTO_TRUTH_CACHE=~/Library/Caches/ArchiveSuiteRehearsal/newspaper-photo-truth/extended \\
  uv run --with playwright --with pillow --with rapidfuzz --with 'sacrebleu==2.5.1' --with regex --with numpy \\
      --with levenshtein python prove_newspaper_student_pack.py --out /tmp/np-student-proof
"""
import argparse
import json
import zipfile
from pathlib import Path

from playwright.sync_api import sync_playwright

import newspaper_photo_truth as N
import owner_set_grow as G


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--out', required=True)
    ap.add_argument('--reader', default='s1')
    a = ap.parse_args()
    out = Path(a.out)
    name = f'newspaper-review-{a.reader}'
    with zipfile.ZipFile(N.HANDOFF / 'packets' / f'{name}.zip') as z:
        z.extractall(out)
    sheet = (out / name / 'index.html').resolve()
    key = json.loads((N.OUT / 'sheet' / 'key.json').read_text())
    with sync_playwright() as p:
        browser = p.chromium.launch(channel='chrome', headless=True)
        ctx = browser.new_context(accept_downloads=True)
        page = ctx.new_page()
        outside = []
        page.on('request', lambda r: outside.append(r.url) if not r.url.startswith(sheet.parent.as_uri()) else None)
        page.goto(sheet.as_uri())
        page.wait_for_selector('#im')
        pages, boxes = page.evaluate('items.length'), 0
        for i in range(pages):
            page.evaluate(f'pi={i};cur=0;show()')
            page.wait_for_function("document.getElementById('im').complete")
            assert page.evaluate("document.getElementById('im').naturalWidth") > 0, f'page {i} image did not load'
            boxed = page.evaluate('items[pi].places.filter(x=>x.box).length')
            page.wait_for_function(f"document.querySelectorAll('#wrap .bx').length == {boxed}", timeout=5000)
            drawn = page.evaluate("document.querySelectorAll('#wrap .bx').length")
            boxes += drawn
        page.evaluate('pi=0;cur=0;show()')
        page.keyboard.press('+')
        zoomed = page.inner_text('#zl')
        page.keyboard.press('0')
        assert zoomed != '100%' and page.inner_text('#zl') == '100%', zoomed
        page.keyboard.press('1')
        first = page.evaluate('items[0].page')
        place = page.evaluate('items[0].places[0].id')
        with page.expect_download() as dl:
            page.click('#exp')
        export = out / dl.value.suggested_filename
        dl.value.save_as(export)
        answers = json.loads(export.read_text())
        assert export.name == f'newspaper-photo-truth-answers-{a.reader}.json', export.name
        assert answers['_build'] == key['build'] and answers[first][place] in ('1', '2', 'y'), answers.get(first)
        fresh = browser.new_context().new_page()
        fresh.goto(sheet.as_uri())
        fresh.wait_for_selector('#im')
        assert fresh.evaluate('Object.keys(A).filter(k=>k[0]!="_").length') == 0
        with fresh.expect_navigation():
            fresh.set_input_files('#impf', str(export))
        assert fresh.evaluate(f'A[{first!r}][{place!r}]') == answers[first][place]
        browser.close()
    assert not outside, outside
    rulings = N.scoped_fold(G.load_pages(), json.loads((N.OUT / 'compare.json').read_text()), key, answers, [], False)
    print(json.dumps({'pages': pages, 'images_loaded': pages, 'boxes_drawn': boxes, 'zoom': zoomed, 'outside_requests': 0, 'export': export.name,
                      'build': answers['_build'], 'restored': True,
                      'fold_statuses': sorted({r['status'] for r in rulings['pages'].values()})}))


if __name__ == '__main__':
    main()
