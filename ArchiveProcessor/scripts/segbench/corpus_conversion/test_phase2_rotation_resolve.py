"""Unit tests for settling escalated rotation pages (a stub stands in for the subscription CLI)."""

import json
from pathlib import Path
import sqlite3
import sys
import tempfile
import unittest

from PIL import Image

sys.path.insert(0, str(Path(__file__).resolve().parent))
import phase2_rotation as R
import phase2_rotation_resolve as S


class ResolveTest(unittest.TestCase):
    def test_answers_fallback_and_parse(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = Path(tmp)
            backup = tmp / "b"
            (backup / "Archival Photos").mkdir(parents=True)
            entries = []
            for n in range(3):
                p = backup / f"Archival Photos/{n}.png"
                Image.new("RGB", (40, 20), "white").save(p)
                entries.append({"action": "convert-image", "sourceTree": "Archival Photos",
                                "manifestPath": f"Archival Photos/{n}.png", "sha256": f"s{n}",
                                "bytes": p.stat().st_size, "pageCount": 1})
            mfile = tmp / "m.json"
            mfile.write_text(json.dumps({"backupRoot": str(backup),
                                         "sourceRootByTree": {"Archival Photos": str(backup)}, "entries": entries}))
            state = tmp / "state"
            state.mkdir(mode=0o700)
            with sqlite3.connect(state / "rotation.sqlite") as db:
                db.execute(R.SCHEMA)
                db.executemany("INSERT INTO pages VALUES (?, 0, ?, ?, NULL, 0)",
                               [("s0", 90, 0), ("s1", None, 270), ("s2", 0, 0)])
            seen = []

            def runner(prompt, folder):
                seen.append(prompt)
                return "C" if "s0" not in prompt and len(seen) == 1 else "I cannot tell"

            # s2 agrees, so only s0 and s1 are asked; with one worker the first asked answers C (180).
            counts = S.resolve(mfile, state, limit=None, concurrency=1, runner=runner)
            self.assertEqual(counts, {"asked": 2, "answered": 1, "fallback": 1, "renderError": 0, "stillEscalated": 0})
            self.assertTrue(seen[0].startswith(S.PROMPT))
            self.assertIn("Image D: ", seen[0])
            with sqlite3.connect(state / "rotation.sqlite") as db:
                got = dict(((s, (c, r)) for s, c, r in db.execute("SELECT source_sha, clockwise, route FROM resolved")))
            answered = [k for k, v in got.items() if v[1] == S.ROUTE]
            self.assertEqual(len(answered), 1)
            self.assertEqual(got[answered[0]][0], 180)
            fallback = [k for k in got if k not in answered][0]
            self.assertEqual(got[fallback][0], {"s0": 90, "s1": 0}[fallback])  # Vision's answer, else unturned

    def test_parse_maps_labels_to_clockwise(self):
        files = [Path(f"/x/{l}.jpg") for l in "ABCD"]
        self.assertEqual(S.ask(files, lambda p, f: "B"), 90)
        self.assertEqual(S.ask(files, lambda p, f: "d\n"), 270)
        self.assertIsNone(S.ask(files, lambda p, f: None))


if __name__ == "__main__":
    unittest.main()
