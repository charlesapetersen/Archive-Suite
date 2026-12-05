#!/usr/bin/env python3
"""Extract and exercise every synthetic assignment in fresh offline headless Chrome contexts."""
from __future__ import annotations

import argparse
import io
import json
import os
from pathlib import Path, PurePosixPath
import re
from zipfile import ZipFile

from PIL import Image
from playwright.sync_api import expect, sync_playwright

import seg_general_eval as E
from seg_general_eval_score import comparison
from test_seg_general_eval import fixture, predictions


def unpack(zip_path, folder):
    root = folder / zip_path.stem
    root.mkdir()
    with ZipFile(zip_path) as archive:
        assert archive.testzip() is None
        for file in archive.namelist():
            name = PurePosixPath(file)
            assert not name.is_absolute() and ".." not in name.parts
            data = archive.read(file)
            if name.suffix == ".jpg":
                with Image.open(io.BytesIO(data)) as photo:
                    assert photo.size == (620, 860) and not photo.getexif()
                    r, g, b = photo.getpixel((310, 40))
                    assert g > r + 20 and g > b + 20, "Upright green heading is missing"
            else:
                assert not re.search(rb"/Users/|/private/|file://|private-(?:collection|reader|source|run|kind|adjudicator)",
                                     data), name
        archive.extractall(root)
    return root


def assert_visible_photos(page):
    page.wait_for_function("""() => [...document.querySelectorAll('.viewer img')].every(
        image => image.complete && image.naturalWidth === 620 && image.naturalHeight === 860)""")
    for side in ("left", "right"):
        expect(page.locator(f"#{side}-image")).to_be_in_viewport()
    assert page.locator(".image-error:visible").count() == 0


def interact(page, context, shots):
    expect(page.get_by_text("Historians often work", exact=False)).to_be_visible()
    page.locator("summary", has_text="Why this work matters").click()
    expect(page.get_by_text("Historians often work", exact=False)).to_be_hidden()
    page.locator("summary", has_text="How to do this task").click()
    expect(page.get_by_text("Read the examples", exact=False)).to_be_visible()
    page.locator("summary", has_text="Rules & Examples").click()
    expect(page.get_by_text("Read the examples", exact=False)).to_be_hidden()
    expect(page.get_by_text("Three worked examples")).to_be_attached()
    page.screenshot(path=shots / "rules.png")
    page.get_by_text("Three worked examples").scroll_into_view_if_needed()
    expect(page.get_by_text("Three worked examples")).to_be_in_viewport()
    expect(page.locator("summary", has_text="Rules & Examples")).to_be_in_viewport()
    page.locator("summary", has_text="Rules & Examples").click()
    expect(page.get_by_text("Three worked examples")).to_be_hidden()

    page.click("#timer")
    assert_visible_photos(page)
    for target in ("#progress", "#backup", "#restore", "#timer", "#note", "#zoom", "#left-image", "#right-image"):
        expect(page.locator(target)).to_be_in_viewport()
    assert page.evaluate("document.documentElement.scrollWidth === innerWidth")
    page.screenshot(path=shots / "working.png")
    page.click("#rotate")
    expect(page.locator("#left-image")).to_have_attribute("style", re.compile(r"rotate\(90deg\)"))
    expect(page.locator("#right-image")).to_have_attribute("style", re.compile(r"rotate\(0deg\)"))
    # Restore the original orientation.
    for _ in range(3):
        page.click("#rotate")
    page.click("#zoom-in")
    expect(page.locator("#zoom-level")).to_have_text("135%")
    page.click("#zoom-out")
    expect(page.locator("#zoom-level")).to_have_text("100%")
    page.locator("#zoom").fill("390")
    image = page.locator("#left-image")
    frame = page.locator(".viewer").first.bounding_box()
    x = frame["x"] + frame["width"] / 2 + 37
    y = frame["y"] + frame["height"] / 2 - 31

    def fractions():
        photo = image.bounding_box()
        return ((x - photo["x"]) / photo["width"], (y - photo["y"]) / photo["height"])

    start = fractions()
    page.mouse.move(x, y)
    page.mouse.wheel(0, -100)
    expect(page.locator("#zoom-level")).not_to_have_text("390%")
    assert all(abs(a - b) < .005 for a, b in zip(start, fractions(), strict=True))
    before = image.bounding_box()
    page.mouse.down()
    page.mouse.move(x + 55, y + 35, steps=6)
    page.mouse.up()
    assert abs(image.bounding_box()["x"] - before["x"] - 55) < 2
    assert abs(image.bounding_box()["y"] - before["y"] - 35) < 2
    page.click("#fit")
    expect(page.locator("#zoom-level")).to_have_text("100%")

    touch = context.new_cdp_session(page)
    touch.send("Input.dispatchTouchEvent", {"type": "touchStart", "touchPoints": [
        {"x": x - 25, "y": y, "id": 1}, {"x": x + 25, "y": y, "id": 2}]})
    touch.send("Input.dispatchTouchEvent", {"type": "touchMove", "touchPoints": [
        {"x": x - 65, "y": y, "id": 1}, {"x": x + 65, "y": y, "id": 2}]})
    touch.send("Input.dispatchTouchEvent", {"type": "touchEnd", "touchPoints": []})
    expect(page.locator("#zoom-level")).not_to_have_text("100%")
    page.click("#fit")
    if page.locator("#later").is_enabled():
        right = page.locator("#right-image")
        current = right.get_attribute("src")
        page.click("#later")
        expect(right).not_to_have_attribute("src", current)
        page.click("#later")
        expect(right).to_have_attribute("src", current)

    page.get_by_role("button", name="New Document").click()
    page.click("#undo")
    expect(page.get_by_role("button", name="New Document")).to_have_attribute("aria-pressed", "false")
    note = page.locator("#note")
    progress = page.locator("#progress").inner_text()
    note.press_sequentially("1 2 y n t r 0 - =")
    note.press("ArrowLeft")
    note.press("ArrowDown")
    expect(note).to_have_value("1 2 y n t r 0 - =")
    expect(page.locator("#progress")).to_have_text(progress)
    assert not page.locator('#choices [aria-pressed="true"]').count()
    page.click("#next")
    page.click("#back")
    expect(note).to_have_value("1 2 y n t r 0 - =")
    page.click("#timer")
    expect(page.locator("#timer")).to_have_text("Resume Timer")
    expect(page.locator("#photo-prompt")).to_have_text("Resume the timer to see the photos.")
    paused = page.evaluate("state.runs.map(run => run.active_ms)")
    page.clock.install()
    page.clock.fast_forward(4000)
    assert page.evaluate("state.runs.map(run => run.active_ms)") == paused
    expect(page.locator("#left-image")).to_be_hidden()
    page.click("#timer")
    page.clock.run_for(1100)
    page.evaluate("dispatchEvent(new Event('blur'))")
    expect(page.locator("#timer")).to_have_text("Resume Timer")
    assert page.evaluate("state.runs[0].active_ms") > paused[0] + 1000
    page.reload()
    expect(page.locator("#timer")).to_have_text("Resume Timer")
    expect(note).to_have_value("1 2 y n t r 0 - =")


def check_timed(page, shots):
    expect(page.locator("#check")).to_be_visible()
    expect(page.locator("#evidence")).to_contain_text("Suggested answer")
    page.screenshot(path=shots / "timed.png")
    page.click("#check")
    expect(page.locator("#evidence")).to_contain_text("Please check this pair.")
    page.click("#keep")
    after = page.locator("#progress").inner_text()
    page.click("#undo")
    assert page.locator("#progress").inner_text() != after
    while page.locator("#back").is_enabled():
        page.click("#back")


def restore_backup(make_context, root, saved, expected):
    context, page = make_context(root)
    page.goto((root / "START_HERE.html").as_uri())
    expect(page.locator("#timer")).to_have_text("Start Timer")
    with page.expect_file_chooser() as chooser:
        page.click("#restore")
    chooser.value.set_files(saved)
    expect(page.locator("#progress")).to_contain_text("All pairs answered")
    expect(page.locator("#timer")).to_have_text("Resume Timer")
    restored = page.evaluate("state")
    restored["updated"] = expected["updated"]
    assert restored == expected
    page.locator("#backup-file").set_input_files({
        "name": "invalid.json", "mimeType": "application/json", "buffer": b'{"packet":"wrong"}'})
    expect(page.locator("#save-status")).to_contain_text("Choose a backup for this review")
    expect(page.locator("#progress")).to_contain_text("All pairs answered")
    context.close()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, required=True)
    args = parser.parse_args()
    os.umask(0o077)
    parent = args.out.parent.resolve()
    assert not any((root / ".git").exists() for root in [parent, *parent.parents])
    out = args.out.resolve()
    out.mkdir(mode=0o700)
    shots = out / "screenshots"
    shots.mkdir()
    work = E.private(out)
    panel = E.freeze(work, fixture(work), rehearsal=True)
    E.stage(work, panel, "reference", E.jobs(panel, "reference"))
    outside, errors = [], []
    counts = {}

    with sync_playwright() as playwright:
        browser = playwright.chromium.launch(channel="chrome", headless=True, chromium_sandbox=False,
                                            args=["--host-resolver-rules=MAP * ~NOTFOUND"])

        def make_context(root):
            context = browser.new_context(viewport={"width": 1280, "height": 800}, offline=True,
                                          has_touch=True, accept_downloads=True)
            prefix = root.as_uri() + "/"
            def allow(route):
                if route.request.url.startswith(prefix):
                    route.continue_()
                else:
                    outside.append(route.request.url)
                    route.abort()
            context.route("**/*", allow)
            page = context.new_page()
            page.on("pageerror", lambda error: errors.append(str(error)))
            return context, page

        def exercise(phase):
            archives = sorted((work / phase).glob("*.zip"))
            extracted = out / f"{phase}-extracted"
            extracted.mkdir()
            returns = out / f"{phase}-answers"
            returns.mkdir()
            pairs_seen = photos_seen = 0
            for index, archive in enumerate(archives):
                root = unpack(archive, extracted)
                for page_name in ("00_READ_ME_FIRST.html", "START_HERE.html"):
                    html = (root / page_name).read_text()
                    for href in re.findall(r'(?:href|src)="([^"]+)"', html):
                        assert (root / href).is_file(), href
                context, page = make_context(root)
                page.goto((root / "00_READ_ME_FIRST.html").as_uri())
                expect(page.get_by_text("Historians often work", exact=False)).to_be_visible()
                expect(page.get_by_text("Unzip the whole folder", exact=False)).to_be_visible()
                if phase == "reference" and index == 0:
                    page.screenshot(path=shots / "read-me-first.png")
                page.get_by_role("link", name="Open the review sheet").click()
                expect(page).to_have_url((root / "START_HERE.html").as_uri())
                assignment = page.evaluate("assignment")
                roles = {key for run in assignment["runs"] for item in run for key in item}
                assert roles == {"photos", "left"} | ({"readings"} if phase == "adjudication" else
                                                     {"suggestion", "check"} if phase == "timed" else set())
                paths = {name for run in assignment["runs"] for item in run for name in item["photos"]}
                page.evaluate("""async paths => {
                    await Promise.all(paths.map(async path => {
                        const image = new Image();
                        image.src = path;
                        await image.decode();
                        if (image.naturalWidth !== 620 || image.naturalHeight !== 860) throw new Error(path);
                    }));
                }""", list(paths))
                photos_seen += len(paths)
                if phase == "reference" and index == 0:
                    interact(page, context, shots)
                page.click("#timer")
                if phase == "timed" and index == 0:
                    check_timed(page, shots)
                if phase == "adjudication":
                    expect(page.locator("#evidence")).to_contain_text("Earlier choices")
                    page.screenshot(path=shots / "adjudication.png")
                assert_visible_photos(page)
                remaining = sum(map(len, assignment["runs"]))
                for pair in range(remaining):
                    assert_visible_photos(page)
                    label = "Not Sure / Hard to Read" if phase == "reference" and pair == 0 else (
                        "New Document" if pair % 2 == 0 else "Continuation")
                    page.get_by_role("button", name=label).click()
                    if pair < remaining - 1:
                        page.click("#next")
                pairs_seen += remaining
                expect(page.locator("#progress")).to_contain_text("All pairs answered")
                expect(page.locator("#save-status")).to_contain_text("Saved automatically at ")
                with page.expect_download() as download:
                    page.click("#backup")
                assert download.value.suggested_filename == assignment["filename"]
                saved = returns / assignment["filename"]
                download.value.save_as(saved)
                expected = E.read(saved)
                assert all(run["active_ms"] > 0 for run in expected["runs"])
                context.close()
                restore_backup(make_context, root, saved, expected)
            counts[phase] = {"zips": len(archives), "pairs": pairs_seen, "jpeg_loads": photos_seen}
            return returns

        reference = exercise("reference")
        E.adjudicate(work, panel, reference)
        adjudication = exercise("adjudication")
        folded = E.read(work / "adjudication" / "reference-returns.json")
        E.write(work / "locked.json", E.lock(work, panel, folded, adjudication))
        E.timed(work, panel, predictions(panel))
        report = comparison(work, panel, exercise("timed"), "browser")
        assert report["total"]["incumbent"]["after"]["gaps"] == 20

        root = next((out / "reference-extracted").iterdir())
        context, page = make_context(root)
        context.add_init_script("Storage.prototype.setItem = () => { throw new Error('Saving blocked'); }")
        page.goto((root / "START_HERE.html").as_uri())
        page.click("#timer")
        page.locator("#note").fill("The backup still works.")
        expect(page.locator("#save-status")).to_contain_text("Use Save Backup File")
        with page.expect_download() as download:
            page.click("#backup")
        assert "The backup still works." in download.value.path().read_text()
        context.close()
        browser.close()

    assert not outside and not errors, (outside, errors)
    print(json.dumps({"offline": True, "outside_requests": len(outside), "counts": counts,
                      "restored_all_returns": True, "folded_all_returns": True}, indent=2))


if __name__ == "__main__":
    main()
