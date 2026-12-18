"""W49.colab-corpus-convert-full Stage 1: settle the escalated rotation pages with a $0 subscription llmSingle call.

A page escalates when Vision and PP-LCNet disagree or Vision abstains (`phase2_rotation.py`). Here each such page is
asked once with the app's comparative llmSingle prompt (LLMRotationDetector, verbatim via rotation_routes.py: four
800 px JPEG q80 candidates of the page, turned 0/90/180/270 clockwise, labelled A-D in the first ordering), through
the owner's Gemini subscription (`agy -p`, Gemini 4 Hydrogen at low effort, below the top tier: owner model ceiling
2026-12-10). No paid route. As in the app, an unusable reply falls back to Vision's answer, else the page stays
unturned. The answer goes to `rotation.sqlite` table `resolved`, which `phase2_kit.py` reads.

    python3 phase2_rotation_resolve.py [--limit N] [--concurrency 3]
"""

from __future__ import annotations

import argparse
from concurrent.futures import ThreadPoolExecutor
from contextlib import closing
import json
import os
from pathlib import Path
import sqlite3
import subprocess
import sys
import tempfile
import time

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
sys.path.insert(0, str(HERE.parent))
from inventory import private_destination
from phase2_kit import RESOLVED_SCHEMA
from phase2_rotation import DEFAULT_STATE, PACK_EDGE, SCHEMA, page_sources
from rotation_routes import CANDIDATE_PX, LABELS, ORDERINGS, PROMPT

MODEL = "gemini-4-hydrogen-low"
ROUTE = f"llmSingle:agy:{MODEL}"


def escalated(state: Path) -> list[tuple[str, int, int | None]]:
    with closing(sqlite3.connect(state / "rotation.sqlite")) as db:
        db.execute(SCHEMA)
        db.execute(RESOLVED_SCHEMA)
        rows = db.execute(
            "SELECT p.source_sha, p.page, p.vision FROM pages p LEFT JOIN resolved r "
            "ON r.source_sha = p.source_sha AND r.page = p.page "
            "WHERE r.source_sha IS NULL AND p.error IS NULL AND (p.vision IS NULL OR p.vision != p.lcnet)"
        ).fetchall()
    return rows


def write_candidates(path: Path, page: int, folder: Path) -> list[Path]:
    """The page as stored, downscaled to 800 px, turned by each correction of the first ordering, as A-D."""
    from PIL import Image
    from pages import pixels

    image = pixels(path, page, max_edge=PACK_EDGE)
    image.thumbnail((CANDIDATE_PX, CANDIDATE_PX), Image.Resampling.LANCZOS)
    out = []
    for label, clockwise in zip(LABELS, ORDERINGS[0]):
        target = folder / f"{label}.jpg"
        image.rotate(-clockwise, expand=True).save(target, format="JPEG", quality=80)
        out.append(target)
    return out


def agy(prompt: str, folder: Path) -> str | None:
    result = subprocess.run(["agy", "-p", prompt, "--model", MODEL, "--output-format", "json"], cwd=folder,
                            capture_output=True, text=True, timeout=300)
    if result.returncode != 0:
        return None
    try:
        reply = json.loads(result.stdout)
    except json.JSONDecodeError:
        return None
    return reply.get("response") if reply.get("status") == "SUCCESS" else None


def ask(files: list[Path], runner=agy) -> int | None:
    prompt = PROMPT + "".join(f"\nImage {label}: {path}" for label, path in zip(LABELS, files))
    text = (runner(prompt, files[0].parent) or "").strip()
    # The app's parse: the reply's first character, upper-cased, must be a label.
    if text and text[0].upper() in LABELS:
        return ORDERINGS[0][LABELS.index(text[0].upper())]
    return None


def resolve(manifest_file: Path, state: Path, *, limit: int | None, concurrency: int, runner=agy) -> dict:
    manifest = json.loads(manifest_file.read_bytes())
    paths = {(sha, page): Path(path) for sha, page, path, _size in page_sources(manifest)}
    todo = [row for row in escalated(state) if (row[0], row[1]) in paths]
    if limit is not None:
        todo = todo[:limit]
    scratch = state / "rotation-scratch_NoBackup"
    scratch.mkdir(mode=0o700, exist_ok=True)

    def one(row):
        sha, page, vision = row
        with tempfile.TemporaryDirectory(dir=scratch) as tmp:
            try:
                files = write_candidates(paths[(sha, page)], page, Path(tmp))
            except Exception as error:
                return sha, page, None, f"render: {type(error).__name__}"
            found = ask(files, runner)
        if found is not None:
            return sha, page, found, ROUTE
        # The app's fallback when the model gives no usable answer: Vision, else unturned.
        return sha, page, vision if vision is not None else 0, f"{ROUTE}:no-answer:vision-fallback"

    counts = {"asked": 0, "answered": 0, "fallback": 0, "renderError": 0}
    with closing(sqlite3.connect(state / "rotation.sqlite")) as db, ThreadPoolExecutor(concurrency) as pool:
        db.execute("PRAGMA synchronous=FULL")
        db.execute(RESOLVED_SCHEMA)
        for sha, page, clockwise, route in pool.map(one, todo):
            counts["asked"] += 1
            if clockwise is None:
                counts["renderError"] += 1
                continue
            counts["answered" if route == ROUTE else "fallback"] += 1
            db.execute("INSERT OR REPLACE INTO resolved VALUES (?, ?, ?, ?, ?)", (sha, page, clockwise, route, time.time()))
            db.commit()
    counts["stillEscalated"] = len(escalated(state))
    return counts


def main() -> None:
    cli = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    cli.add_argument("--state", type=Path, default=DEFAULT_STATE)
    cli.add_argument("--manifest", type=Path, default=None, help="default: STATE/phase2-manifest.json")
    cli.add_argument("--limit", type=int, default=None)
    cli.add_argument("--concurrency", type=int, default=3)
    args = cli.parse_args()
    os.umask(0o077)
    manifest = args.manifest or args.state / "phase2-manifest.json"
    roots = json.loads(manifest.read_bytes())["sourceRootByTree"].values()
    state = private_destination(args.state, *roots)
    print(json.dumps(resolve(manifest, state, limit=args.limit, concurrency=args.concurrency), indent=2))


if __name__ == "__main__":
    main()
