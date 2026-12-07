#!/usr/bin/env python3
"""Stage the offline student trial ZIP in an existing private directory."""

import argparse
import os
from pathlib import Path
import re
import subprocess
from tempfile import TemporaryDirectory
from zipfile import ZIP_DEFLATED, ZipFile

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "release/student-dogfood"
PACKET = "Archive Suite Student Trial"


def offline_quick_start():
    markdown = (ROOT / "docs/QUICK_START.md").read_text(encoding="utf-8")
    markdown = markdown.replace(
        "[Install Archive Suite and the phone companions](../README.md#install).",
        "[Go to the Mac and phone installation steps](../START_HERE.html#step-1-install).",
    ).replace(
        "[Gettysburg Address sample ZIP](sample-mini-archive.zip?raw=true)",
        "[compressed file of Gettysburg Address practice scans](Practice%20Scans.zip)",
    ).replace(
        "Keep the PDF and its matching\n   `.archivesuite.json` file together. "
        "The small JSON file holds the PDF’s catalogue information.",
        "Keep the searchable document and the small information file beside it together.",
    ).replace(
        "   Reader opens the practice archive in Catalogue Mode. If you previously chose Finder-tag mode\n"
        "   for that folder, select **File ▸ Use Catalogue Companions for This Folder**.",
        "   Reader opens your practice archive and shows its documents.",
    ).replace(
        "On a fresh setup, this uses Apple Vision to recognize text without an account.",
        "On a fresh setup, your Mac recognizes text without an account.",
    ).replace(
        "**Pair the phone** QR code.",
        "**Pair the phone** square code.",
    )
    markdown = markdown.replace("PDF", "document").replace(
        "**Scan QR code**", "**Scan QR code** (scan the square on your Mac)"
    )
    markdown = re.sub(
        r"If you’ve used Processor before, check .*?\n\n",
        "",
        markdown,
        count=1,
        flags=re.DOTALL,
    )
    if "../README.md" in markdown or ".json" in markdown or "sample-mini-archive.zip" in markdown:
        raise ValueError("Update the offline Quick Start links and wording after its source change.")
    article = subprocess.run(
        ["pandoc", "--from=gfm", "--to=html5"], input=markdown, text=True, capture_output=True, check=True
    ).stdout
    return """<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>Archive Suite Quick Start</title>
  <link rel="stylesheet" href="guide.css">
</head>
<body>
<main>
  <p><a href="../START_HERE.html">Back to the trial guide</a></p>
""" + article + """</main>
</body>
</html>
"""


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path, help="an existing private directory outside the checkout")
    directory = parser.parse_args().directory.resolve()
    if not directory.is_dir() or directory.is_relative_to(ROOT):
        parser.error("choose an existing staging directory outside the repository")
    quick_start = offline_quick_start()
    target = directory / f"{PACKET}.zip"
    with TemporaryDirectory(dir=directory) as scratch:
        staged = Path(scratch) / target.name
        with ZipFile(staged, "x", compression=ZIP_DEFLATED) as bundle:
            for name in ("00_READ_ME_FIRST.html", "START_HERE.html", "support_files/guide.css",
                         "support_files/feedback.js"):
                bundle.write(SOURCE / name, f"{PACKET}/{name}")
            bundle.writestr(f"{PACKET}/support_files/Quick Start.html", quick_start)
            bundle.write(ROOT / "docs/sample-mini-archive.zip", f"{PACKET}/support_files/Practice Scans.zip")
        staged.chmod(0o600)
        try:
            os.link(staged, target)
        except FileExistsError:
            parser.error(f"{target.name} already exists. Choose a fresh staging directory.")
    print(target)


if __name__ == "__main__":
    main()
