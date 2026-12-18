"""W49.colab-corpus-convert-full Stage 3 audio: Whisper large-v3 transcripts of every recording in the manifest (§9.6, §9.13).

Reads the Stage 1 manifest's `transcription` field. Each recording is transcribed once from its best source: a
Jerry Brown MP3 whose WAV master was found is read from the WAV (the WAV's own `transcribe-audio-master` entry),
and every other recording from itself. Runs on this Mac with mlx-whisper (`mlx-community/whisper-large-v3-mlx`),
one file at a time, under the heavy lock. The Gemini audio reading the plan adds for the Jerry Brown tapes is a
separate step.

Each transcript is written as `STATE/transcripts/<documentUUID>.whisper-large-v3.json` (segments with times, the
detected language, the source's path and SHA-256, model and package version) plus a `.txt`; a finished file is
never redone, so an interrupted run resumes. Sources are read-only.

    python3 ops/autonomous/heavy-run.py run -- uv run -q --no-project --with mlx-whisper python phase2_audio.py [--limit N]
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import sys
import time

sys.path.insert(0, str(Path(__file__).resolve().parent))
from inventory import atomic_json, private_destination

DEFAULT_STATE = Path("/Volumes/Archive Test/W49.colab-corpus-convert-full/stage1")
DEFAULT_OUT = Path("/Volumes/Archive Test/W49.colab-corpus-convert-full/stage3")
WHISPER_REPO = "mlx-community/whisper-large-v3-mlx"
ROUTE = "whisper-large-v3"


def jobs(manifest: dict) -> list[dict]:
    """One job per recording, from its best source (a linked WAV master replaces its MP3)."""
    roots = manifest["sourceRootByTree"]
    out = []
    for entry in manifest["entries"]:
        spec = entry.get("transcription")
        if not spec or ROUTE not in spec["routes"] or spec["source"] == "wav-master":
            continue
        out.append({
            "documentUUID": entry["documentUUID"],
            "target": entry.get("transcriptTarget", {}).get("documentUUID", entry["documentUUID"]),
            "path": str(Path(roots[entry["sourceTree"]]) / entry["manifestPath"]),
            "manifestPath": entry["manifestPath"],
            "sha256": entry["sha256"],
            "bytes": entry["bytes"],
            "routes": spec["routes"],
        })
    return out


def whisper(path: str) -> dict:
    import mlx_whisper

    return mlx_whisper.transcribe(path, path_or_hf_repo=WHISPER_REPO, condition_on_previous_text=False)


def run(manifest_file: Path, out: Path, *, limit: int | None, transcribe=whisper) -> dict:
    manifest = json.loads(manifest_file.read_bytes())
    folder = out / "transcripts"
    folder.mkdir(mode=0o700, parents=True, exist_ok=True)
    todo = [j for j in jobs(manifest) if not (folder / f"{j['target']}.{ROUTE}.json").is_file()]
    if limit is not None:
        todo = todo[:limit]
    try:
        from importlib.metadata import version
        package = f"mlx-whisper {version('mlx-whisper')}"
    except Exception:
        package = None
    done = failed = 0
    for job in todo:
        source = Path(job["path"])
        with open(source, "rb") as fh:
            if hashlib.file_digest(fh, "sha256").hexdigest() != job["sha256"]:
                print(json.dumps({"skipped": job["manifestPath"], "reason": "source changed since the inventory"}))
                failed += 1
                continue
        started = time.time()
        try:
            result = transcribe(str(source))
        except Exception as error:  # one bad recording does not stop the rest
            print(json.dumps({"failed": job["manifestPath"], "error": f"{type(error).__name__}: {error}"[:300]}))
            failed += 1
            continue
        record = {
            "documentUUID": job["target"],
            "sourceDocumentUUID": job["documentUUID"],
            "sourceManifestPath": job["manifestPath"],
            "sourceSHA256": job["sha256"],
            "route": ROUTE,
            "model": WHISPER_REPO,
            "package": package,
            "language": result.get("language"),
            "text": result.get("text", "").strip(),
            "segments": [{"start": round(s["start"], 2), "end": round(s["end"], 2), "text": s["text"].strip()}
                         for s in result.get("segments", [])],
            "seconds": round(time.time() - started, 1),
            "at": time.strftime("%Y-%m-%dT%H:%M:%S%z"),
        }
        (folder / f"{job['target']}.{ROUTE}.txt").write_text(record["text"] + "\n", encoding="utf-8")
        atomic_json(folder / f"{job['target']}.{ROUTE}.json", record)
        done += 1
        print(json.dumps({"done": job["manifestPath"], "seconds": record["seconds"], "language": record["language"]}),
              flush=True)
    remaining = sum(1 for j in jobs(manifest) if not (folder / f"{j['target']}.{ROUTE}.json").is_file())
    return {"transcribed": done, "failed": failed, "remaining": remaining}


def main() -> None:
    cli = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    cli.add_argument("--state", type=Path, default=DEFAULT_STATE)
    cli.add_argument("--manifest", type=Path, default=None, help="default: STATE/phase2-manifest.json")
    cli.add_argument("--out", type=Path, default=DEFAULT_OUT)
    cli.add_argument("--limit", type=int, default=None)
    args = cli.parse_args()
    os.umask(0o077)
    manifest = args.manifest or args.state / "phase2-manifest.json"
    roots = json.loads(manifest.read_bytes())["sourceRootByTree"].values()
    out = private_destination(args.out, *roots)
    print(json.dumps(run(manifest, out, limit=args.limit), indent=2))


if __name__ == "__main__":
    main()
