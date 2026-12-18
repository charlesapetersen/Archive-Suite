"""Unit tests for the Phase 2 rotation pass driver (a stub stands in for the Vision + LCNet harness)."""

import json
import os
from pathlib import Path
import sqlite3
import stat
import sys
import tempfile
import unittest

from PIL import Image

sys.path.insert(0, str(Path(__file__).resolve().parent))
import phase2_rotation as R

STUB = """#!/usr/bin/env python3
import json, sys
for line in open(sys.argv[2]):
    n, path = line.rstrip("\\n").split("\\t")
    # page 0 of every source: both agree on 90; page 1: Vision abstains
    vision = None if path.endswith("/1.jpg") else 90
    print(json.dumps({"id": n, "vision": vision, "lcnet": 90}))
"""


class Phase2RotationTest(unittest.TestCase):
    def test_run_is_resumable_and_reads_the_matched_jpeg(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = Path(tmp)
            backup = tmp / "backup"
            (backup / "Archival Photos JPEGS").mkdir(parents=True)
            (backup / "Archival Photos").mkdir(parents=True)
            Image.new("RGB", (40, 20), "white").save(backup / "Archival Photos JPEGS/a.jpg")
            Image.new("RGB", (20, 40), "white").save(backup / "Archival Photos/loose.png")
            jpg = backup / "Archival Photos JPEGS/a.jpg"
            png = backup / "Archival Photos/loose.png"
            manifest = {
                "backupRoot": str(backup),
                "sourceRootByTree": {"Archival Photos": str(backup), "Archival Photos JPEGS": str(backup)},
                "entries": [
                    {"action": "convert-pdf", "sourceTree": "Archival Photos", "manifestPath": "Archival Photos/a.pdf",
                     "sha256": "pdfsha", "bytes": 1, "pageCount": 1,
                     "jpeg": {"manifestPath": "Archival Photos JPEGS/a.jpg", "sha256": "jsha", "bytes": jpg.stat().st_size}},
                    {"action": "convert-image", "sourceTree": "Archival Photos", "manifestPath": "Archival Photos/loose.png",
                     "sha256": "psha", "bytes": png.stat().st_size, "pageCount": 1},
                    {"action": "copy-misc", "sourceTree": "Archival Photos", "manifestPath": "x", "sha256": "m",
                     "bytes": 1, "pageCount": 0},
                ],
            }
            mfile = tmp / "m.json"
            mfile.write_text(json.dumps(manifest))
            self.assertEqual([(s, p) for s, p, _, _ in R.page_sources(manifest)], [("jsha", 0), ("psha", 0)])

            tool_dir = tmp / "tool"
            (tool_dir / "PPLCNetDocOri.mlmodelc").mkdir(parents=True)
            stub = tool_dir / "phase2-rotation"
            stub.write_text(STUB)
            stub.chmod(stub.stat().st_mode | stat.S_IXUSR)
            state = tmp / "state"
            state.mkdir(mode=0o700)

            first = R.run(mfile, state, tool_dir, limit=1, batch=1, workers=1)
            self.assertEqual((first["measured"], first["remaining"]), (1, 1))
            second = R.run(mfile, state, tool_dir, limit=None, batch=1, workers=1)
            self.assertEqual((second["measured"], second["remaining"]), (2, 0))
            self.assertEqual(second["agree"], 2)
            self.assertEqual(second["agreedTurns"]["90"], 2)
            self.assertEqual(list((state / "rotation-scratch_NoBackup").iterdir()), [])
            with sqlite3.connect(state / "rotation.sqlite") as db:
                self.assertEqual(sorted(r[0] for r in db.execute("SELECT source_sha FROM pages")), ["jsha", "psha"])

            # A source whose size changed is recorded as an error, not read.
            manifest["entries"][1]["sha256"] = "psha2"
            manifest["entries"][1]["bytes"] = 1
            mfile.write_text(json.dumps(manifest))
            third = R.run(mfile, state, tool_dir, limit=None, batch=4, workers=1)
            self.assertEqual(third["error"], 1)

    def test_stall_keeps_answers_and_retries_once(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = Path(tmp)
            marker = tmp / "first-run"
            stub = tmp / "stub"
            # First run answers page 0, then hangs; the retry answers the rest.
            stub.write_text(f"""#!/usr/bin/env python3
import json, os, sys, time
rows = [l.rstrip("\\n").split("\\t") for l in open(sys.argv[2])]
first = not os.path.exists({str(marker)!r})
open({str(marker)!r}, "a").close()
for n, (i, p) in enumerate(rows):
    if first and n == 1:
        sys.stdout.flush(); time.sleep(30)
    print(json.dumps({{"id": i, "vision": 0, "lcnet": 0}}), flush=True)
""")
            stub.chmod(0o755)
            got = R.detect_with_retry(stub, tmp, tmp, ["0", "1", "2"], ["a", "b", "c"], stall=2)
            self.assertEqual(sorted(got), ["0", "1", "2"])

    def test_decision_rule(self):
        self.assertEqual(R.decision(90, 90, None), {"clockwise": 90, "escalate": False})
        self.assertEqual(R.decision(None, 90, None), {"clockwise": 0, "escalate": True})
        self.assertEqual(R.decision(180, 0, None), {"clockwise": 0, "escalate": True})
        self.assertEqual(R.decision(0, 0, "render: x"), {"clockwise": 0, "escalate": True})


if __name__ == "__main__":
    unittest.main()
