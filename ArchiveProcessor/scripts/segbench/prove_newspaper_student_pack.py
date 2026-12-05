#!/usr/bin/env python3
"""Verify the private student ZIP offline in fresh headless Chrome contexts.

Run from the repository root, with the frozen cache and an unused private scratch path:
  NEWSPAPER_PHOTO_TRUTH_CACHE=~/Library/Caches/ArchiveSuiteRehearsal/newspaper-photo-truth/extended \
  uv run --with playwright --with pillow --with rapidfuzz --with 'sacrebleu==2.5.1' --with regex --with numpy \
      --with levenshtein python ArchiveProcessor/scripts/segbench/prove_newspaper_student_pack.py --out /tmp/news-proof

The scratch directory contains private screenshots and a test download. Review the images
there and keep them outside the repository. The fold check is in memory.
"""
import argparse
import io
import json
import os
import re
import zipfile
from pathlib import Path

from PIL import Image, ImageOps
from playwright.sync_api import expect, sync_playwright

import newspaper_photo_truth as N
import owner_set_grow as G


def extract(packet, out):
    with zipfile.ZipFile(packet) as archive:
        assert archive.testzip() is None
        assert all(not Path(name).is_absolute() and '..' not in Path(name).parts for name in archive.namelist())
        archive.extractall(out)
    root = out / packet.stem
    for file in root.rglob('*'):
        if file.suffix in {'.js', '.html', '.css'}:
            assert not re.search(r'/Users/|/private/|file://', file.read_text()), file.name
    assert not list(root.rglob('key.json'))
    return root


def choose_page(page, index):
    page.locator('#page-select').select_option(index=index)
    expect(page.locator('#progress')).to_contain_text(f'Page {index + 1} of ')


def check_images(page, out, frozen):
    """Check every box against the image's rendered geometry and save an upright-page contact sheet."""
    columns, width, height = 5, 180, 150
    contact = Image.new('RGB', (columns * width, ((len(frozen) + columns - 1) // columns) * height), '#313836')
    boxed = 0
    for index, item in enumerate(frozen):
        if index:
            page.click('#next-page')
        expect(page.locator('#progress')).to_contain_text(f'Page {index + 1} of ')
        page.wait_for_function("document.querySelector('#page-image').complete && document.querySelector('#page-image').naturalWidth > 0")
        assert page.evaluate('turn()') == item['turn']
        layer = page.locator('#photo-layer').bounding_box()
        viewport = page.locator('#viewer').bounding_box()
        assert layer['width'] <= viewport['width'] and layer['height'] <= viewport['height']
        shot = page.locator('#viewer').screenshot()
        thumb = ImageOps.contain(Image.open(io.BytesIO(shot)), (width - 6, height - 6))
        contact.paste(thumb, (index % columns * width + (width - thumb.width) // 2,
                              index // columns * height + (height - thumb.height) // 2))
        boxes = page.evaluate("""() => {
          const results = [];
          for (let index = 0; index < currentPage().places.length; index++) {
            questionIndex = index;
            drawHighlight();
            const outline = $('highlight');
            if (outline.hidden) {
              results.push(null);
            } else {
              const {left, top, width, height} = outline.style;
              results.push([left, top, width, height].map(value => parseFloat(value) / 100));
            }
          }
          goToQuestion(0);
          return results;
        }""")
        for geometry, place in zip(boxes, item['places'], strict=True):
            if place['box'] is None:
                assert geometry is None
            else:
                assert all(abs(x - y) < .00001 for x, y in zip(geometry, place['box'], strict=True)), (geometry, place['box'])
                boxed += 1
    contact.save(out / 'upright-pages.png')
    return boxed


def check_view(page, ctx, out):
    viewer = page.locator('#viewer')
    layer = page.locator('#photo-layer')
    box = page.locator('#highlight')
    zoom = page.locator('#zoom-level')
    expect(box).to_be_visible()
    page.click('#boxes')
    expect(box).to_be_hidden()
    expect(page.locator('#boxes')).to_have_text('Show Boxes')
    page.click('#boxes')
    expect(box).to_be_visible()
    assert box.evaluate("box => getComputedStyle(box).backgroundColor") == 'rgba(0, 0, 0, 0)'
    page.click('#zoom-place')
    expect(zoom).not_to_have_text('100%')
    page.screenshot(path=out / 'highlighted-area.png')
    page.click('#fit')
    expect(zoom).to_have_text('100%')
    page.click('#zoom-in')
    expect(zoom).to_have_text('135%')
    page.click('#zoom-out')
    expect(zoom).to_have_text('100%')

    page.locator('#zoom').fill('450')
    expect(zoom).to_have_text('450%')
    shadow = box.evaluate("box => getComputedStyle(box).boxShadow")
    assert 0 < float(re.search(r' ([0-9.]+)px,', shadow)[1]) * 4.5 < 3
    rect = viewer.bounding_box()
    x, y = rect['x'] + rect['width'] / 2 + 46, rect['y'] + rect['height'] / 2 - 38

    def fractions():
        image = layer.bounding_box()
        return ((x - image['x']) / image['width'], (y - image['y']) / image['height'])

    page.mouse.move(x, y)
    start = fractions()
    page.mouse.wheel(0, -130)
    expect(zoom).not_to_have_text('450%')
    assert all(abs(a - b) < .003 for a, b in zip(start, fractions()))
    before = layer.bounding_box()
    page.mouse.down()
    page.mouse.move(x + 65, y + 40, steps=12)
    page.mouse.up()
    moved = layer.bounding_box()
    assert abs(moved['x'] - before['x'] - 65) < 2 and abs(moved['y'] - before['y'] - 40) < 2
    page.click('#fit')

    touch = ctx.new_cdp_session(page)
    touch.send('Input.dispatchTouchEvent', {'type': 'touchStart', 'touchPoints': [
        {'x': x - 25, 'y': y, 'id': 1}, {'x': x + 25, 'y': y, 'id': 2}]})
    touch.send('Input.dispatchTouchEvent', {'type': 'touchMove', 'touchPoints': [
        {'x': x - 65, 'y': y, 'id': 1}, {'x': x + 65, 'y': y, 'id': 2}]})
    touch.send('Input.dispatchTouchEvent', {'type': 'touchEnd', 'touchPoints': []})
    expect(zoom).not_to_have_text('100%')
    page.click('#fit')

    angle = page.evaluate('turn()')
    pos = box.bounding_box()
    image = layer.bounding_box()
    page.click('#rotate')
    assert page.evaluate('turn()') == (angle + 90) % 360
    rotated, new_image = box.bounding_box(), layer.bounding_box()
    previous_x = (pos['x'] + pos['width'] / 2 - image['x']) / image['width']
    previous_y = (pos['y'] + pos['height'] / 2 - image['y']) / image['height']
    new_x = (rotated['x'] + rotated['width'] / 2 - new_image['x']) / new_image['width']
    new_y = (rotated['y'] + rotated['height'] / 2 - new_image['y']) / new_image['height']
    assert abs(new_x - (1 - previous_y)) < .003 and abs(new_y - previous_x) < .003
    for _ in range(3):
        page.click('#rotate')
    assert page.evaluate('turn()') == angle


def check_answers(page, out, filename):
    choose_page(page, 0)
    expect(page.locator('#progress')).to_contain_text('Page 1 of ')
    page.click('#next-question')
    page.click('#previous-question')
    expect(page.locator('#question h2')).to_contain_text('Question 1 of ')
    if page.get_by_role('button', name='Not Sure / Hard to Read').is_visible():
        page.get_by_role('button', name='Not Sure / Hard to Read').click()
        page.click('#undo')
    expect(page.locator('#question h2')).to_contain_text('Question 1 of ')
    assert page.evaluate('!hasAnswer(currentPage(), currentPlace().id)')
    note = page.locator('#question-note')
    note.press_sequentially('1 2 y n t r 0 - =')
    note.press('ArrowLeft')
    note.press('ArrowDown')
    expect(note).to_have_value('1 2 y n t r 0 - =')
    assert page.evaluate('questionIndex === 0 && !hasAnswer(currentPage(), currentPlace().id)')
    page.locator('#page-note-panel summary').click()
    page.fill('#page-note', 'Test page note')
    page.get_by_role('button', name='Type the Words').click()
    page.locator('#typed-answer').press_sequentially('Test news- paper')
    page.locator('#typed-answer').press('Enter')
    page.locator('#typed-answer').press_sequentially('[illegible]')
    page.get_by_role('button', name='Save Typed Words').click()
    page.click('#previous-question')
    expect(page.locator('#question')).to_contain_text('Test news- paper')
    expect(note).to_have_value('1 2 y n t r 0 - =')
    page.click('#unanswered')
    expect(page.locator('#question h2')).to_contain_text('Question 2 of ')
    # Finish a single page with test choices so the fold exercises a complete page.
    for _ in range(1, page.evaluate('currentPage().places.length')):
        choice = page.locator('.choices button').first
        choice.click()
    expect(page.locator('#progress')).to_contain_text('0 questions left')
    expect(page.locator('#save-status')).to_contain_text('Saved automatically at ')
    page.reload()
    expect(page.locator('#progress')).to_contain_text('0 questions left')
    page.locator('#page-note-panel summary').click()
    expect(page.locator('#page-note')).to_have_value('Test page note')
    with page.expect_download() as download:
        page.get_by_role('button', name='Save Backup File').click()
    assert download.value.suggested_filename == filename
    export = out / filename
    download.value.save_as(export)

    with page.expect_file_chooser() as chooser:
        page.get_by_role('button', name='Load Previous Backup').click()
    page.once('dialog', lambda dialog: dialog.dismiss())
    chooser.value.set_files(export)
    expect(page.locator('#progress')).to_contain_text('0 questions left')
    page.set_input_files('#backup-file', {'name': 'wrong.json', 'mimeType': 'application/json', 'buffer': b'{"_build":"other"}'})
    expect(page.locator('#save-status')).to_have_text('Choose a backup for this newspaper review.')
    return export


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--out', required=True, type=Path)
    parser.add_argument('--reader', default='s1')
    args = parser.parse_args()
    out = args.out.resolve()
    assert not out.is_relative_to(N.HERE.parents[2]), 'Keep this proof outside the repository'
    out.mkdir(mode=0o700)
    packet = N.HANDOFF / 'packets' / f'newspaper-review-{args.reader}.zip'
    root = extract(packet, out)
    guide = (root / '00_READ_ME_FIRST.html').as_uri()
    sheet = (root / 'START_HERE.html').as_uri()
    key = json.loads((N.OUT / 'sheet/key.json').read_text())
    source = (N.OUT / 'sheet/index.html').read_text().split('\nconst items=', 1)[1]
    frozen, _ = json.JSONDecoder().raw_decode(source)
    seen, outside, errors = set(), [], []
    with sync_playwright() as playwright:
        browser = playwright.chromium.launch(channel='chrome', headless=True, chromium_sandbox=False,
                                            args=['--host-resolver-rules=MAP * ~NOTFOUND'],
                                            ignore_default_args=['--hide-scrollbars'])
        def fresh_context():
            context = browser.new_context(viewport={'width': 1280, 'height': 800}, offline=True, has_touch=True, accept_downloads=True)
            context.route('**/*', lambda route: route.continue_()
                          if route.request.url.startswith(root.as_uri() + '/') else route.abort())
            def track(request):
                if request.url.startswith(root.as_uri() + '/'):
                    seen.add(request.url)
                else:
                    outside.append(request.url)
            context.on('request', track)
            context.on('weberror', lambda error: errors.append(str(error.error)))
            return context

        ctx = fresh_context()
        page = ctx.new_page()
        page.goto(guide)
        expect(page.get_by_text('Historians search old newspapers', exact=False)).to_be_visible()
        expect(page.get_by_text('Three worked examples')).to_be_visible()
        page.screenshot(path=out / 'read-me-first.png', full_page=True)
        page.get_by_role('link', name='Open the review sheet').click()
        expect(page).to_have_url(sheet)
        expect(page.get_by_text('Historians search old newspapers', exact=False)).to_be_visible()
        page.locator('.help summary', has_text='Why this work matters').click()
        expect(page.get_by_text('Historians search old newspapers', exact=False)).to_be_hidden()
        page.locator('.help summary', has_text='How to do this task').click()
        expect(page.get_by_text('Check the highlighted words', exact=False)).to_be_visible()
        page.locator('.help summary', has_text='Rules & Examples').click()
        expect(page.get_by_text('Check the highlighted words', exact=False)).to_be_hidden()
        examples = page.get_by_text('Three worked examples')
        expect(examples).to_be_visible()
        page.screenshot(path=out / 'rules-open.png')
        examples.scroll_into_view_if_needed()
        expect(examples).to_be_in_viewport()
        expect(page.locator('.help summary', has_text='Rules & Examples')).to_be_in_viewport()
        page.locator('.help summary', has_text='Rules & Examples').click()
        expect(page.get_by_text('Three worked examples')).to_be_hidden()
        expect(page.locator('#backup')).to_be_in_viewport()
        expect(page.locator('#restore')).to_be_in_viewport()

        assignment = page.evaluate('window.assignment')
        assert assignment['build'] == key['build']
        for original, shipped in zip(frozen, assignment['items'], strict=True):
            assert {k: v for k, v in original.items() if k not in {'img', 'fields'}} == {
                k: v for k, v in shipped.items() if k not in {'img', 'fields'}}
            assert (root / shipped['img']).read_bytes() == (N.OUT / 'prep' / Path(original['img']).name).read_bytes()
        boxed = check_images(page, out, frozen)
        choose_page(page, 0)
        page.wait_for_function("document.querySelector('#page-image').complete")
        page.screenshot(path=out / 'working-layout.png')
        check_view(page, ctx, out)
        choose_page(page, max(range(len(frozen)), key=lambda index: len(frozen[index]['places'])))
        page.wait_for_function("document.querySelector('#page-image').complete")
        page.screenshot(path=out / 'dense-page.png')
        export = check_answers(page, out, assignment['filename'])
        returned = json.loads(export.read_text())
        assert returned['_build'] == key['build']
        assert 'Test page note' in returned['_notes'].values()

        fresh = fresh_context().new_page()
        fresh.goto(sheet)
        assert fresh.evaluate("items.every(page => !(page.page in answers))")
        fresh.set_input_files('#backup-file', export)
        expect(fresh.locator('#progress')).to_contain_text('0 questions left')
        assert fresh.evaluate('answers') == returned
        legacy = {k: v for k, v in returned.items() if k != '_position'}
        legacy_page = fresh_context().new_page()
        legacy_page.goto(sheet)
        legacy_page.set_input_files('#backup-file', {
            'name': 'previous.json', 'mimeType': 'application/json', 'buffer': json.dumps(legacy).encode(),
        })
        expect(legacy_page.locator('#progress')).to_contain_text('0 questions left')
        assert legacy_page.evaluate('questionIndex') == 0

        blocked_context = fresh_context()
        blocked_context.add_init_script("Storage.prototype.setItem = () => { throw new Error('Saving blocked'); };")
        blocked = blocked_context.new_page()
        blocked.goto(sheet)
        blocked.fill('#question-note', 'Test note with saving blocked')
        expect(blocked.locator('#save-status')).to_contain_text('Use Save Backup File')
        with blocked.expect_download() as fallback:
            blocked.click('#backup')
        assert 'Test note with saving blocked' in fallback.value.path().read_text()
        browser.close()

    assert not errors and not outside
    assert seen == {file.as_uri() for file in root.rglob('*') if file.is_file()}
    cmp = json.loads((N.OUT / 'compare.json').read_text())
    rulings = N.scoped_fold(G.load_pages(), cmp, key, returned, [], True)
    assert rulings['pages'][frozen[0]['page']]['status'] == 'kept'
    print(json.dumps({'pages': len(frozen), 'questions': sum(len(item['places']) for item in frozen), 'boxes': boxed,
                      'outside_requests': 0, 'build': returned['_build'], 'export': export.name,
                      'restored': True, 'fold_complete_page': True}))


if __name__ == '__main__':
    os.umask(0o077)
    main()
