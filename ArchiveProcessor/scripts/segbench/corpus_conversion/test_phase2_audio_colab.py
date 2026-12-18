"""Unit tests for the Colab Whisper pack, its remote runner and the import (stubs stand in for ffmpeg and Whisper)."""

import hashlib
import json
from pathlib import Path
import shutil
import sys
import tempfile
import unittest
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent))
import phase2_audio_colab as C
import whisper_audio_remote as R


class ColabAudioTest(unittest.TestCase):
    def test_pack_run_import_reads_each_recording_once(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = Path(tmp)
            (tmp / "ap").mkdir(); (tmp / "jp").mkdir()
            files = {"ap/a.mp3": b"mp3-a", "jp/a.mp3": b"mp3-a", "ap/b.m4a": b"m4a-b", "ap/done.mp3": b"done"}
            for rel, data in files.items():
                (tmp / rel).write_bytes(data)
            sha = {rel: hashlib.sha256(d).hexdigest() for rel, d in files.items()}
            spec = {"routes": ["whisper-large-v3"], "source": "self"}
            entries = [{"documentUUID": f"u{i}", "sourceTree": "AP", "manifestPath": rel, "sha256": sha[rel],
                        "bytes": len(files[rel]), "transcription": spec} for i, rel in enumerate(files)]
            mfile = tmp / "m.json"
            mfile.write_text(json.dumps({"sourceRootByTree": {"AP": str(tmp)}, "entries": entries}))
            transcripts = tmp / "stage3/transcripts"
            transcripts.mkdir(parents=True)
            (transcripts / "u3.whisper-large-v3.json").write_text("{}")  # already transcribed: not packed
            pack_dir = tmp / "packs/p"

            summary = C.pack(mfile, transcripts, pack_dir, limit=None,
                             convert=lambda src, dst: shutil.copyfile(src, dst))
            self.assertEqual((summary["recordings"], summary["uniqueAudio"]), (3, 2))
            self.assertEqual(json.loads((pack_dir / "colab-pack.json").read_text())["pack_type"], "whisper-audio")
            self.assertTrue((pack_dir / "whisper_audio_remote.py").is_file())

            read = []

            def fake(path):
                read.append(Path(path).name)
                return {"language": "en", "text": " hello ", "segments": [{"start": 0, "end": 1.239, "text": " hello "}]}

            out = tmp / "results/p"
            with mock.patch.object(R, "load_faster", return_value=(fake, "m", "pkg 1")), \
                    mock.patch.object(sys, "argv", ["x", "--pack", str(pack_dir), "--out", str(out)]):
                self.assertEqual(R.main(), 0)
            self.assertEqual(len(read), 2)  # the shared recording is read once
            status = json.loads((out / "status.json").read_text())
            self.assertEqual((status["state"], status["done"], status["errors"]), ("done", 3, 0))

            # Corrupt one result's audio hash: the import refuses it and keeps the rest.
            bad = out / "u2.whisper-large-v3.json"
            rec = json.loads(bad.read_text()); rec["audioSHA256"] = "0" * 64; bad.write_text(json.dumps(rec))
            result = C.import_results(pack_dir, out, transcripts)
            self.assertEqual((result["imported"], len(result["problems"])), (2, 1))
            shared = [json.loads((transcripts / f"u{i}.whisper-large-v3.json").read_text()) for i in (0, 1)]
            self.assertEqual({s["sourceManifestPath"] for s in shared}, {"ap/a.mp3", "jp/a.mp3"})
            self.assertEqual(sorted(s["readFor"] is None for s in shared), [False, True])
            self.assertEqual(shared[0]["segments"][0]["end"], 1.24)
            self.assertEqual(json.loads((transcripts / "u3.whisper-large-v3.json").read_text()), {})  # untouched
            again = C.import_results(pack_dir, out, transcripts)
            self.assertEqual((again["imported"], again["alreadyPresent"]), (0, 2))


if __name__ == "__main__":
    unittest.main()
