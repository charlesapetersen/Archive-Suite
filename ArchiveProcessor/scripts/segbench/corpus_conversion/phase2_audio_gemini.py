"""W49.colab-corpus-convert-full Stage 3 audio: Gemini's reading of the Jerry Brown tapes (§9.13), beside Whisper's.

The 1982 tapes are poor, so the plan reads the 17 WAV masters and `M0827_12A.mp3` twice: Whisper large-v3
(`phase2_audio.py`) and native Gemini audio, in 12-minute chunks with speaker labels, each chunk given the end of
the previous chunk's transcript for continuity. Gemini runs through the owner's subscription (`agy -p`, Gemini 4
Hydrogen at low effort; $0, below the top tier). Each chunk is cut with ffmpeg to 16 kHz mono FLAC in a scratch
folder that is deleted afterwards; sources are read-only.

Output: `OUT/transcripts/<documentUUID>.gemini-audio.json` (chunks with start time, text, model) plus a `.txt`.
Chunks already read are kept in a `.partial.json` beside it, so an interrupted run resumes mid-recording.

    python3 phase2_audio_gemini.py [--limit N]
"""

from __future__ import annotations

import argparse
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time

sys.path.insert(0, str(Path(__file__).resolve().parent))
from inventory import atomic_json, private_destination
from phase2_audio import DEFAULT_OUT, DEFAULT_STATE

ROUTE = "gemini-audio"
MODEL = "gemini-4-hydrogen-low"
CHUNK_SECONDS = 720
CONTEXT_CHARS = 600
PROMPT = (
    "This is part {n} of {total} of a 1982 audio recording from the Jerry Brown papers (USC), starting at {start} "
    "into the tape. The audio quality is poor. Transcribe the speech verbatim in the file {path}. Label speakers "
    "(use names only when the recording makes them clear, otherwise Speaker 1, Speaker 2, ...), start a new line at "
    "each change of speaker, and write [inaudible] where words cannot be made out. Do not summarise, translate or "
    "add commentary. If there is no speech, reply exactly NO-SPEECH.{context}"
)


def jobs(manifest: dict) -> list[dict]:
    roots = manifest["sourceRootByTree"]
    out = []
    for entry in manifest["entries"]:
        spec = entry.get("transcription")
        if not spec or ROUTE not in spec["routes"] or spec["source"] == "wav-master":
            continue
        out.append({"documentUUID": entry["documentUUID"],
                    "target": entry.get("transcriptTarget", {}).get("documentUUID", entry["documentUUID"]),
                    "path": str(Path(roots[entry["sourceTree"]]) / entry["manifestPath"]),
                    "manifestPath": entry["manifestPath"], "sha256": entry["sha256"]})
    return out


def duration(path: str) -> float:
    out = subprocess.run(["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", path],
                         check=True, capture_output=True, text=True).stdout
    return float(out.strip())


def cut(path: str, start: float, seconds: float, target: Path) -> None:
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-ss", str(start), "-t", str(seconds), "-i", path,
                    "-ac", "1", "-ar", "16000", str(target)], check=True)


def agy(prompt: str, folder: Path) -> str | None:
    result = subprocess.run(["agy", "-p", prompt, "--model", MODEL, "--output-format", "json"], cwd=folder,
                            capture_output=True, text=True, timeout=900)
    if result.returncode != 0:
        return None
    try:
        reply = json.loads(result.stdout)
    except json.JSONDecodeError:
        return None
    return reply.get("response") if reply.get("status") == "SUCCESS" else None


def clock(seconds: float) -> str:
    s = int(seconds)
    return f"{s // 3600}:{s // 60 % 60:02d}:{s % 60:02d}"


def run(manifest_file: Path, out: Path, *, limit: int | None, ask=agy, cutter=cut, length=duration) -> dict:
    manifest = json.loads(manifest_file.read_bytes())
    folder = out / "transcripts"
    folder.mkdir(mode=0o700, parents=True, exist_ok=True)
    scratch = out / "audio-scratch_NoBackup"
    scratch.mkdir(mode=0o700, exist_ok=True)
    todo = [j for j in jobs(manifest) if not (folder / f"{j['target']}.{ROUTE}.json").is_file()]
    if limit is not None:
        todo = todo[:limit]
    finished = failed = 0
    for job in todo:
        partial_file = folder / f"{job['target']}.{ROUTE}.partial.json"
        chunks = json.loads(partial_file.read_text(encoding="utf-8"))["chunks"] if partial_file.is_file() else []
        total_seconds = length(job["path"])
        starts = [i * CHUNK_SECONDS for i in range(int(total_seconds // CHUNK_SECONDS) + 1)
                  if i * CHUNK_SECONDS < total_seconds - 1]
        ok = True
        for n, start in enumerate(starts, 1):
            if n <= len(chunks):
                continue
            context = ""
            if chunks and chunks[-1]["text"]:
                context = ("\n\nFor continuity, the previous part ended with:\n" + chunks[-1]["text"][-CONTEXT_CHARS:])
            with tempfile.TemporaryDirectory(dir=scratch) as tmp:
                piece = Path(tmp) / f"part-{n:02d}.flac"
                cutter(job["path"], start, CHUNK_SECONDS, piece)
                text = ask(PROMPT.format(n=n, total=len(starts), start=clock(start), path=piece, context=context),
                           Path(tmp))
            if text is None:
                ok = False
                break
            text = text.strip()
            chunks.append({"part": n, "start": start, "text": "" if text == "NO-SPEECH" else text,
                           "at": time.strftime("%Y-%m-%dT%H:%M:%S%z")})
            atomic_json(partial_file, {"chunks": chunks})
        if not ok:
            failed += 1
            print(json.dumps({"stopped": job["manifestPath"], "after": len(chunks), "of": len(starts)}), flush=True)
            continue
        record = {"documentUUID": job["target"], "sourceDocumentUUID": job["documentUUID"],
                  "sourceManifestPath": job["manifestPath"], "sourceSHA256": job["sha256"], "route": ROUTE,
                  "model": MODEL, "via": "agy -p (Gemini subscription)", "chunkSeconds": CHUNK_SECONDS,
                  "durationSeconds": round(total_seconds, 1), "chunks": chunks}
        text = "\n\n".join(f"[{clock(c['start'])}]\n{c['text']}" for c in chunks if c["text"])
        (folder / f"{job['target']}.{ROUTE}.txt").write_text(text + "\n", encoding="utf-8")
        atomic_json(folder / f"{job['target']}.{ROUTE}.json", record)
        partial_file.unlink(missing_ok=True)
        finished += 1
        print(json.dumps({"done": job["manifestPath"], "parts": len(chunks)}), flush=True)
    remaining = sum(1 for j in jobs(manifest) if not (folder / f"{j['target']}.{ROUTE}.json").is_file())
    return {"finished": finished, "stopped": failed, "remaining": remaining}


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
