"""Unit tests for the Stage 3 Whisper driver (a stub stands in for mlx-whisper)."""

import hashlib
import json
from pathlib import Path
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parent))
import phase2_audio as A


class AudioTest(unittest.TestCase):
    def test_wav_master_replaces_its_mp3_and_runs_resume(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = Path(tmp)
            (tmp / "ap").mkdir(); (tmp / "cold").mkdir()
            files = {"ap/a.mp3": b"mp3-a", "ap/jb.mp3": b"mp3-jb", "cold/jb.wav": b"wav-jb"}
            for rel, data in files.items():
                (tmp / rel).write_bytes(data)
            sha = {rel: hashlib.sha256(d).hexdigest() for rel, d in files.items()}
            entries = [
                {"documentUUID": "ua", "sourceTree": "AP", "manifestPath": "ap/a.mp3", "sha256": sha["ap/a.mp3"],
                 "bytes": 5, "transcription": {"routes": ["whisper-large-v3"], "source": "self"}},
                {"documentUUID": "ujb", "sourceTree": "AP", "manifestPath": "ap/jb.mp3", "sha256": sha["ap/jb.mp3"],
                 "bytes": 6, "transcription": {"routes": ["whisper-large-v3", "gemini-audio"], "source": "wav-master"}},
                {"documentUUID": "uwav", "sourceTree": "COLD", "manifestPath": "cold/jb.wav", "sha256": sha["cold/jb.wav"],
                 "bytes": 6, "transcriptTarget": {"documentUUID": "ujb"},
                 "transcription": {"routes": ["whisper-large-v3", "gemini-audio"], "source": "self"}},
                {"documentUUID": "ux", "sourceTree": "AP", "manifestPath": "ap/x.pdf", "sha256": "x", "bytes": 1},
            ]
            mfile = tmp / "m.json"
            mfile.write_text(json.dumps({"sourceRootByTree": {"AP": str(tmp), "COLD": str(tmp)}, "entries": entries}))
            read = []

            def fake(path):
                read.append(Path(path).name)
                return {"language": "en", "text": f" words of {Path(path).name} ",
                        "segments": [{"start": 0.0, "end": 1.234, "text": " words "}]}

            first = A.run(mfile, tmp / "out", limit=1, transcribe=fake)
            self.assertEqual((first["transcribed"], first["remaining"]), (1, 1))
            second = A.run(mfile, tmp / "out", limit=None, transcribe=fake)
            self.assertEqual((second["transcribed"], second["remaining"]), (1, 0))
            self.assertEqual(sorted(read), ["a.mp3", "jb.wav"])  # the MP3 with a master is never read
            rec = json.loads((tmp / "out/transcripts/ujb.whisper-large-v3.json").read_text())
            self.assertEqual(rec["sourceManifestPath"], "cold/jb.wav")
            self.assertEqual(rec["text"], "words of jb.wav")
            self.assertEqual(rec["segments"][0]["end"], 1.23)
            self.assertTrue((tmp / "out/transcripts/ua.whisper-large-v3.txt").is_file())


if __name__ == "__main__":
    unittest.main()
