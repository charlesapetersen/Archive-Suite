"""W49.colab-corpus-convert-full Stage 1 rotation pass (§9.16): Apple Vision + PP-LCNet agreement on every page.

Each convert page is rendered as stored (the matched JPEG original when there is one, as Phase 1 and the packer
read it) to a 2048 px JPEG in a scratch batch folder, and the app's two free detectors read it through
`phase2-rotation-headless.swift`: RotationDetector (Vision text direction, may abstain) and RotationLCNet (the
bundled PP-LCNet Core ML model). Where both give the same correction the page is turned by it; otherwise the page
escalates (segbench-results/rotation-routes.md) to the frontier step and stays unturned until it answers.

Results are keyed by the source file's SHA-256 and the page index, so a re-run of the inventory keeps them. The
store is `STATE/rotation.sqlite`; each batch commits, so an interrupted run resumes where it stopped. Sources are
read-only; the scratch batch folder is deleted after each batch.

    python3 phase2_rotation.py build              # compile the model and the harness into the tool folder
    python3 phase2_rotation.py run [--limit N]    # under the heavy lock
    python3 phase2_rotation.py summary
"""

from __future__ import annotations

import argparse
from concurrent.futures import ProcessPoolExecutor
from contextlib import closing
import json
import os
from pathlib import Path
import shutil
import sqlite3
import subprocess
import sys
import tempfile
import time

sys.path.insert(0, str(Path(__file__).resolve().parent))
from inventory import atomic_json, private_destination

HERE = Path(__file__).resolve().parent
APP = HERE.parents[2] / "macOS" / "Sources" / "ArchiveProcessor"
DEFAULT_STATE = Path("/Volumes/Archive Test/W49.colab-corpus-convert-full/stage1")
DEFAULT_TOOL_DIR = Path.home() / "Library/Caches/ArchiveSuiteRehearsal/W49.colab-corpus-convert-full/rotation-tool"
PACK_EDGE = 2048
SCHEMA = """CREATE TABLE IF NOT EXISTS pages (
    source_sha TEXT NOT NULL, page INTEGER NOT NULL, vision INTEGER, lcnet INTEGER, error TEXT,
    at REAL NOT NULL, PRIMARY KEY (source_sha, page))"""


def build(tool_dir: Path) -> dict:
    tool_dir.mkdir(parents=True, exist_ok=True)
    subprocess.run(["xcrun", "coremlcompiler", "compile", str(APP / "Resources/PPLCNetDocOri.mlpackage"),
                    str(tool_dir)], check=True, stdout=subprocess.DEVNULL)
    sources = [APP / "OCR" / name for name in
               ("VisionQueue.swift", "RotationDetector.swift", "RotationLCNet.swift", "PageVisionCache.swift")]
    subprocess.run(["swiftc", "-parse-as-library", "-O", *map(str, sources),
                    str(HERE / "phase2-rotation-headless.swift"), "-o", str(tool_dir / "phase2-rotation")],
                   check=True)
    return {"tool": str(tool_dir / "phase2-rotation"), "model": str(tool_dir / "PPLCNetDocOri.mlmodelc")}


def page_sources(manifest: dict):
    """Yield (source_sha, page, path) for every convert page, reading the matched JPEG where there is one."""
    roots = manifest["sourceRootByTree"]
    for entry in manifest["entries"]:
        if entry["action"] not in ("convert-pdf", "convert-image"):
            continue
        if "jpeg" in entry:
            item, root = entry["jpeg"], Path(manifest["backupRoot"])
        else:
            item, root = entry, Path(roots[entry["sourceTree"]])
        path = root / item["manifestPath"]
        for page in range(entry["pageCount"]):
            yield item["sha256"], page, str(path), item["bytes"]


def render(job: tuple[str, int, str, int, str]) -> str | None:
    """Render one page to its scratch JPEG; return an error string instead of raising."""
    from pages import pixels

    _sha, page, path, size, out = job
    try:
        source = Path(path)
        if source.is_symlink() or source.stat().st_size != size:
            return "source changed since the inventory"
        pixels(source, page, max_edge=PACK_EDGE).save(out, format="JPEG", quality=85)
        return None
    except Exception as error:  # a damaged page is recorded, not fatal
        return f"render: {type(error).__name__}: {error}"[:300]


# Vision's text recognizer can stall inside the OS (seen 2026-12-17: a semaphore wait in VNCRImageReaderDetector,
# 0% CPU for minutes). The harness prints each page as it finishes, so a long silence means a stall.
STALL_SECONDS = 120


def detect(tool: Path, model: Path, listing: Path, *, stall: float = STALL_SECONDS) -> dict[str, tuple]:
    """The harness's answers; on a stall the harness is killed and the answers so far are returned."""
    import queue
    import threading

    proc = subprocess.Popen([str(tool), str(model), str(listing)], stdout=subprocess.PIPE,
                            stderr=subprocess.DEVNULL, text=True)
    lines: queue.Queue = queue.Queue()

    def pump():
        for line in proc.stdout:
            lines.put(line)
        lines.put(None)

    threading.Thread(target=pump, daemon=True).start()
    out = {}
    while True:
        try:
            line = lines.get(timeout=stall)
        except queue.Empty:
            proc.kill()
            break
        if line is None:
            break
        row = json.loads(line)
        out[row["id"]] = (row["vision"], row["lcnet"])
    proc.wait()
    return out


def detect_with_retry(tool: Path, model: Path, folder: Path, names: list[str], paths: list[str],
                      *, stall: float = STALL_SECONDS) -> dict[str, tuple]:
    """Ask the harness; the pages a stall left unanswered get one fresh harness before they count as failed."""
    answers: dict[str, tuple] = {}
    pending = list(zip(names, paths))
    for attempt in range(2):
        if not pending:
            break
        listing = folder / f"list-{attempt}.tsv"
        listing.write_text("".join(f"{n}\t{p}\n" for n, p in pending), encoding="utf-8")
        answers.update(detect(tool, model, listing, stall=stall))
        pending = [(n, p) for n, p in pending if n not in answers]
    return answers


def run(manifest_file: Path, state: Path, tool_dir: Path, *, limit: int | None, batch: int, workers: int,
        retry_errors: bool = False, stall: float = STALL_SECONDS) -> dict:
    tool, model = tool_dir / "phase2-rotation", tool_dir / "PPLCNetDocOri.mlmodelc"
    if not tool.is_file() or not model.is_dir():
        raise SystemExit("run `phase2_rotation.py build` first")
    manifest = json.loads(manifest_file.read_bytes())
    scratch_root = state / "rotation-scratch_NoBackup"
    scratch_root.mkdir(mode=0o700, exist_ok=True)
    for stale in scratch_root.iterdir():  # batch folders left by an interrupted run
        shutil.rmtree(stale)
    with closing(sqlite3.connect(state / "rotation.sqlite")) as db:
        db.execute("PRAGMA synchronous=FULL")
        db.execute(SCHEMA)
        if retry_errors:
            db.execute("DELETE FROM pages WHERE error IS NOT NULL")
            db.commit()
        done = set(db.execute("SELECT source_sha, page FROM pages"))
        todo, seen = [], set()
        for sha, page, path, size in page_sources(manifest):
            if (sha, page) in done or (sha, page) in seen:
                continue
            seen.add((sha, page))
            todo.append((sha, page, path, size))
        if limit is not None:
            todo = todo[:limit]
        started, written = time.time(), 0
        with ProcessPoolExecutor(max_workers=workers) as pool:
            def submit(chunk):
                folder = Path(tempfile.mkdtemp(dir=scratch_root))
                jobs = [(*item, str(folder / f"{n}.jpg")) for n, item in enumerate(chunk)]
                return folder, jobs, pool.map(render, jobs, chunksize=4)

            chunks = [todo[i:i + batch] for i in range(0, len(todo), batch)]
            pending = submit(chunks[0]) if chunks else None
            for k in range(len(chunks)):
                folder, jobs, futures = pending
                errors = list(futures)
                # Render the next batch while the detectors read this one.
                pending = submit(chunks[k + 1]) if k + 1 < len(chunks) else None
                ready = [(str(n), job[4]) for n, (job, err) in enumerate(zip(jobs, errors)) if err is None]
                answers = detect_with_retry(tool, model, folder, [n for n, _ in ready], [p for _, p in ready],
                                            stall=stall) if ready else {}
                now = time.time()
                rows = []
                for n, (job, err) in enumerate(zip(jobs, errors)):
                    if err is None and str(n) not in answers:
                        err = "detector stalled or gave no answer"
                    vision, lcnet = answers.get(str(n), (None, None))
                    rows.append((job[0], job[1], vision, lcnet, err, now))
                db.executemany("INSERT OR REPLACE INTO pages VALUES (?, ?, ?, ?, ?, ?)", rows)
                db.commit()
                shutil.rmtree(folder)
                written += len(rows)
                rate = written / max(1e-9, time.time() - started)
                print(json.dumps({"batch": k + 1, "of": len(chunks), "pages": written, "pagesPerSecond": round(rate, 2)}),
                      flush=True)
    result = summary(manifest_file, state)
    return result


def summary(manifest_file: Path, state: Path) -> dict:
    manifest = json.loads(manifest_file.read_bytes())
    wanted = {(sha, page) for sha, page, _path, _size in page_sources(manifest)}
    counts = {"agree": 0, "turned": 0, "escalate": 0, "visionAbstained": 0, "error": 0}
    turns = {0: 0, 90: 0, 180: 0, 270: 0}
    found = 0
    with closing(sqlite3.connect(state / "rotation.sqlite")) as db:
        db.execute(SCHEMA)
        for sha, page, vision, lcnet, error in db.execute("SELECT source_sha, page, vision, lcnet, error FROM pages"):
            if (sha, page) not in wanted:
                continue
            found += 1
            if error:
                counts["error"] += 1
            elif vision is not None and vision == lcnet:
                counts["agree"] += 1
                turns[vision] += 1
                counts["turned"] += vision != 0
            else:
                counts["escalate"] += 1
                counts["visionAbstained"] += vision is None
    result = {"pages": len(wanted), "measured": found, "remaining": len(wanted) - found, **counts,
              "agreedTurns": {str(k): v for k, v in turns.items()}}
    atomic_json(state / "rotation-summary.json", result)
    return result


def decision(vision: int | None, lcnet: int | None, error: str | None) -> dict:
    """The agreement rule for one page: a clockwise correction, or an escalation that leaves it unturned."""
    if error is None and vision is not None and vision == lcnet:
        return {"clockwise": vision, "escalate": False}
    return {"clockwise": 0, "escalate": True}


def main() -> None:
    cli = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    cli.add_argument("command", choices=("build", "run", "summary"))
    cli.add_argument("--state", type=Path, default=DEFAULT_STATE)
    cli.add_argument("--manifest", type=Path, default=None, help="default: STATE/phase2-manifest.json")
    cli.add_argument("--tool-dir", type=Path, default=DEFAULT_TOOL_DIR)
    cli.add_argument("--limit", type=int, default=None)
    cli.add_argument("--batch", type=int, default=256)
    cli.add_argument("--workers", type=int, default=3)
    cli.add_argument("--retry-errors", action="store_true", help="measure again the pages recorded with an error")
    args = cli.parse_args()
    os.umask(0o077)
    if args.command == "build":
        print(json.dumps(build(args.tool_dir), indent=2))
        return
    manifest = args.manifest or args.state / "phase2-manifest.json"
    roots = json.loads(manifest.read_bytes())["sourceRootByTree"].values()
    state = private_destination(args.state, *roots)
    if args.command == "run":
        print(json.dumps(run(manifest, state, args.tool_dir, limit=args.limit, batch=args.batch,
                             workers=args.workers, retry_errors=args.retry_errors), indent=2))
    else:
        print(json.dumps(summary(manifest, state), indent=2))


if __name__ == "__main__":
    main()
