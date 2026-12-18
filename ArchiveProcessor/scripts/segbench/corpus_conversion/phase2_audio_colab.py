"""W49.colab-corpus-convert-full Stage 3 audio on Colab: Whisper large-v3 for the recordings not yet transcribed.

Owner, 2026-12-17: Whisper runs on Colab, not under the Mac's heavy lock. This replaces `phase2_audio.py` (mlx-whisper,
kept as an offline fallback) and uses the same job list and the same transcript files.

  pack    Picks every recording whose `<target>.whisper-large-v3.json` is missing in STAGE3/transcripts, checks the
          source against its inventory SHA-256, and writes it as 16 kHz 16-bit mono FLAC (what both Whisper readers
          decode to anyway, so nothing they use is lost) into the Colab pack folder `<dest>/packs/<name>/audio/`, with `jobs.jsonl`,
          `colab-pack.json` (pack type `whisper-audio`) and the remote runner. Sources are read-only.
  import  Reads `<dest>/results/<name>/*.whisper-large-v3.json` (downloaded by `colab_cli_run.py`), checks each one
          against its pack row, and writes the transcript in `phase2_audio.py`'s schema to STAGE3/transcripts. An
          existing transcript is never overwritten.

    uv run -q --no-project --with pymupdf python phase2_audio_colab.py pack --name w49-whisper-20261217
    python3 ArchiveProcessor/scripts/segbench/colab/colab_cli_run.py run w49-whisper-20261217 --gpu L4 --no-release
    uv run -q --no-project --with pymupdf python phase2_audio_colab.py import --name w49-whisper-20261217
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from inventory import atomic_json, private_destination  # noqa: E402
from phase2_audio import DEFAULT_OUT, DEFAULT_STATE, ROUTE, jobs  # noqa: E402

DEFAULT_DEST = Path.home() / "Library" / "Application Support" / "Archive Suite" / "ArchiveSuite-Colab"
PACK_TYPE = "whisper-audio"


def sha256(path: Path) -> str:
    with open(path, "rb") as fh:
        return hashlib.file_digest(fh, "sha256").hexdigest()


def to_flac(source: Path, dest: Path) -> None:
    tmp = dest.with_suffix(".tmp.flac")
    subprocess.run(["ffmpeg", "-nostdin", "-v", "error", "-y", "-i", str(source), "-vn", "-ac", "1", "-ar", "16000",
                    "-sample_fmt", "s16", "-c:a", "flac", str(tmp)], check=True)
    os.replace(tmp, dest)


def pack(manifest_file: Path, transcripts: Path, pack_dir: Path, *, limit: int | None, convert=to_flac) -> dict:
    manifest = json.loads(manifest_file.read_bytes())
    todo = [j for j in jobs(manifest) if not (transcripts / f"{j['target']}.{ROUTE}.json").is_file()]
    if limit is not None:
        todo = todo[:limit]
    audio_dir = pack_dir / "audio"
    audio_dir.mkdir(mode=0o700, parents=True, exist_ok=True)
    rows, skipped = [], []
    for job in todo:
        source = Path(job["path"])
        if sha256(source) != job["sha256"]:
            skipped.append({"manifestPath": job["manifestPath"], "reason": "source changed since the inventory"})
            continue
        # Byte-identical recordings (the same oral history in both corpus trees) share one FLAC and one reading.
        flac = audio_dir / f"{job['sha256']}.flac"
        if not flac.is_file():
            convert(source, flac)
        rows.append({
            "target": job["target"],
            "documentUUID": job["documentUUID"],
            "manifestPath": job["manifestPath"],
            "sourceSHA256": job["sha256"],
            "audio": f"audio/{flac.name}",
            "audioSHA256": sha256(flac),
            "audioBytes": flac.stat().st_size,
        })
    (pack_dir / "jobs.jsonl").write_text("".join(json.dumps(r) + "\n" for r in rows))
    shutil.copy2(HERE / "whisper_audio_remote.py", pack_dir / "whisper_audio_remote.py")
    atomic_json(pack_dir / "colab-pack.json", {"pack_type": PACK_TYPE, "item": "W49.colab-corpus-convert-full",
                                               "route": ROUTE, "recordings": len(rows),
                                               "uniqueAudio": len({r["audio"] for r in rows})})
    unique = {r["audio"]: r["audioBytes"] for r in rows}
    return {"pack": str(pack_dir), "recordings": len(rows), "uniqueAudio": len(unique), "skipped": skipped,
            "bytes": sum(unique.values())}


def import_results(pack_dir: Path, results_dir: Path, transcripts: Path) -> dict:
    rows = [json.loads(line) for line in (pack_dir / "jobs.jsonl").read_text().splitlines() if line.strip()]
    transcripts.mkdir(mode=0o700, parents=True, exist_ok=True)
    imported = already = missing = 0
    problems = []
    for row in rows:
        dest = transcripts / f"{row['target']}.{ROUTE}.json"
        if dest.is_file():
            already += 1
            continue
        result_file = results_dir / f"{row['target']}.{ROUTE}.json"
        if not result_file.is_file():
            missing += 1
            continue
        result = json.loads(result_file.read_bytes())
        if result.get("target") != row["target"] or result.get("audioSHA256") != row["audioSHA256"]:
            problems.append({"target": row["target"], "reason": "result does not match its pack row"})
            continue
        record = {
            "documentUUID": row["target"],
            "sourceDocumentUUID": row["documentUUID"],
            "sourceManifestPath": row["manifestPath"],
            "sourceSHA256": row["sourceSHA256"],
            "route": ROUTE,
            "model": result["model"],
            "package": result.get("package"),
            "runtime": "colab",
            "input": "16 kHz 16-bit mono FLAC",
            "inputSHA256": row["audioSHA256"],
            "readFor": result.get("readFor"),  # set when a byte-identical copy's reading was reused
            "language": result.get("language"),
            "text": result.get("text", ""),
            "segments": result.get("segments", []),
            "seconds": result.get("seconds"),
            "at": result.get("at"),
        }
        (transcripts / f"{row['target']}.{ROUTE}.txt").write_text(record["text"] + "\n", encoding="utf-8")
        atomic_json(dest, record)
        imported += 1
    return {"imported": imported, "alreadyPresent": already, "missingResults": missing, "problems": problems}


def main() -> None:
    cli = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    cli.add_argument("command", choices=("pack", "import"))
    cli.add_argument("--name", required=True, help="Colab pack name")
    cli.add_argument("--state", type=Path, default=DEFAULT_STATE)
    cli.add_argument("--out", type=Path, default=DEFAULT_OUT, help="Stage 3 folder (transcripts/ inside)")
    cli.add_argument("--dest", type=Path, default=DEFAULT_DEST, help="local ArchiveSuite-Colab root")
    cli.add_argument("--limit", type=int, default=None)
    args = cli.parse_args()
    os.umask(0o077)
    manifest = args.state / "phase2-manifest.json"
    roots = json.loads(manifest.read_bytes())["sourceRootByTree"].values()
    out = private_destination(args.out, *roots)
    pack_dir = args.dest / "packs" / args.name
    if args.command == "pack":
        summary = pack(manifest, out / "transcripts", pack_dir, limit=args.limit)
    else:
        summary = import_results(pack_dir, args.dest / "results" / args.name, out / "transcripts")
    print(json.dumps(summary, indent=2))


if __name__ == "__main__":
    main()
