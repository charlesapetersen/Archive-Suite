"""Unit tests for the Gemini audio step (stubs for ffmpeg, ffprobe and the subscription CLI)."""

import json
from pathlib import Path
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parent))
import phase2_audio_gemini as G


class GeminiAudioTest(unittest.TestCase):
    def test_chunks_resume_and_continuity(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = Path(tmp)
            entries = [
                {"documentUUID": "uwav", "sourceTree": "C", "manifestPath": "jb.wav", "sha256": "w",
                 "transcriptTarget": {"documentUUID": "ump3"},
                 "transcription": {"routes": ["whisper-large-v3", "gemini-audio"], "source": "self"}},
                {"documentUUID": "ump3", "sourceTree": "C", "manifestPath": "jb.mp3", "sha256": "m",
                 "transcription": {"routes": ["whisper-large-v3", "gemini-audio"], "source": "wav-master"}},
                {"documentUUID": "uo", "sourceTree": "C", "manifestPath": "o.m4a", "sha256": "o",
                 "transcription": {"routes": ["whisper-large-v3"], "source": "self"}},
            ]
            mfile = tmp / "m.json"
            mfile.write_text(json.dumps({"sourceRootByTree": {"C": str(tmp)}, "entries": entries}))
            prompts, calls = [], {"n": 0}

            def ask(prompt, folder):
                calls["n"] += 1
                prompts.append(prompt)
                if calls["n"] == 2:
                    return None  # the subscription fails mid-recording
                return "NO-SPEECH" if "part 3 of 3" in prompt else f"text {calls['n']}"

            cut = lambda path, start, seconds, target: target.write_bytes(b"flac")
            length = lambda path: 2 * G.CHUNK_SECONDS + 30  # three parts
            first = G.run(mfile, tmp / "out", limit=None, ask=ask, cutter=cut, length=length)
            self.assertEqual(first, {"finished": 0, "stopped": 1, "remaining": 1})
            second = G.run(mfile, tmp / "out", limit=None, ask=ask, cutter=cut, length=length)
            self.assertEqual(second, {"finished": 1, "stopped": 0, "remaining": 0})
            rec = json.loads((tmp / "out/transcripts/ump3.gemini-audio.json").read_text())
            self.assertEqual([c["part"] for c in rec["chunks"]], [1, 2, 3])
            self.assertEqual(rec["chunks"][2]["text"], "")
            self.assertEqual(rec["sourceManifestPath"], "jb.wav")
            self.assertIn("previous part ended with:\ntext 1", prompts[2])
            self.assertFalse((tmp / "out/transcripts/ump3.gemini-audio.partial.json").exists())
            self.assertEqual(list((tmp / "out/audio-scratch_NoBackup").iterdir()), [])


if __name__ == "__main__":
    unittest.main()
