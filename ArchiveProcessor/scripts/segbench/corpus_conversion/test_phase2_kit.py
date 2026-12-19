"""Unit tests for the Phase 2 Sherlock kit builder."""

import json
from pathlib import Path
import sqlite3
import sys
import tarfile
import tempfile
import unittest

from PIL import Image

sys.path.insert(0, str(Path(__file__).resolve().parent))
import phase2_kit as K
import phase2_rotation as R


class Phase2KitTest(unittest.TestCase):
    def _fixture(self, tmp: Path):
        backup = tmp / "backup"
        (backup / "Archival Photos").mkdir(parents=True)
        entries = []
        for n, colour in enumerate(("white", "black", "red")):
            path = backup / f"Archival Photos/{n}.png"
            Image.new("RGB", (60, 30), colour).save(path)
            entries.append({"action": "convert-image", "sourceTree": "Archival Photos",
                            "manifestPath": f"Archival Photos/{n}.png", "sha256": f"s{n}",
                            "bytes": path.stat().st_size, "pageCount": 1, "documentUUID": f"u{n}",
                            "derivedRelativePath": f"{n}.pdf", "sourceGroup": "ap-loose-image", "itemType": "item"})
        # A second entry reading the same source page shares its kit row.
        entries.append({**entries[0], "documentUUID": "u0b", "derivedRelativePath": "0b.pdf"})
        manifest = {"backupRoot": str(backup), "sourceRootByTree": {"Archival Photos": str(backup)},
                    "entries": entries}
        mfile = tmp / "m.json"
        mfile.write_text(json.dumps(manifest))
        state = tmp / "state"
        state.mkdir(mode=0o700)
        with sqlite3.connect(state / "rotation.sqlite") as db:
            db.execute(R.SCHEMA)
            db.executemany("INSERT INTO pages VALUES (?, ?, ?, ?, ?, 0)",
                           [("s0", 0, 90, 90, None), ("s1", 0, None, 0, None), ("s2", 0, 0, 0, None)])
        return mfile, state

    def test_build_refuses_unresolved_then_packs_resumably(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = Path(tmp)
            mfile, state = self._fixture(tmp)
            kit = tmp / "kit"
            with self.assertRaises(SystemExit):
                K.build(mfile, state, kit, shard_bytes=1, workers=1, allow_unresolved=False)
            with sqlite3.connect(state / "rotation.sqlite") as db:
                db.execute(K.RESOLVED_SCHEMA)
                db.execute("INSERT INTO resolved VALUES ('s1', 0, 180, 'llmSingle:test', 0)")
            first = K.build(mfile, state, kit, shard_bytes=1, workers=1, allow_unresolved=False, limit=1)
            self.assertEqual(first["pages"], 1)
            result = K.build(mfile, state, kit, shard_bytes=1, workers=1, allow_unresolved=False)
            self.assertEqual(result["pages"], 3)
            self.assertEqual(len(result["shards"]), 3)
            self.assertEqual(result["byRotationRoute"], {"vision+lcnet": 2, "llmSingle:test": 1})
            self.assertEqual(result["turned"], 2)
            self.assertTrue(K.verify(kit)["ok"])
            import hashlib
            for shard in result["shards"]:
                self.assertEqual(shard["sha256"], hashlib.sha256((kit / shard["tar"]).read_bytes()).hexdigest())
            rows = [json.loads(l) for p in sorted(kit.glob("pages-*.jsonl")) for l in p.read_text().splitlines()]
            r0 = next(r for r in rows if r["sourceSHA256"] == "s0")
            self.assertEqual(sorted(d["documentUUID"] for d in r0["documents"]), ["u0", "u0b"])
            with tarfile.open(kit / r0["shard"]) as tar:
                data = tar.extractfile(f"{r0['packedSHA256']}.jpg").read()
            image = Image.open(__import__("io").BytesIO(data))
            self.assertEqual(image.size, (30, 60))  # turned 90 degrees
            self.assertEqual(list(kit.glob("*.partial")), [])

            # The small Sherlock pack, and its submit script's dry run (the engine's only mode).
            import os, subprocess
            pack = tmp / "w49-pack"
            made = K.assemble_pack(kit, pack)
            self.assertEqual(made["pages"], 3)
            self.assertTrue((pack / "code/institutional-compute/cluster_ocr.py").is_file())
            env = {**os.environ, "ARCHIVE_UNATTENDED": "1", "W49_SHARDS": "4"}
            refused = subprocess.run(["bash", pack / "support/corpus-phase2/submit.sh", pack], env=env,
                                     capture_output=True, text=True)
            self.assertNotEqual(refused.returncode, 0)
            dry = subprocess.run(["bash", pack / "support/corpus-phase2/submit.sh", pack, "--dry-run"], env=env,
                                 capture_output=True, text=True)
            self.assertEqual(dry.returncode, 0, dry.stderr)
            self.assertIn("pack ok: 3 shards", dry.stdout)
            self.assertIn("--array=0-3", dry.stderr)
            self.assertIn("qwen3.5-9b", dry.stderr)
            self.assertIn("afterany", dry.stderr)
            with self.assertRaises(SystemExit):
                K.assemble_pack(kit, pack)

    def test_build_records_render_error_but_refuses_detector_stall(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = Path(tmp)
            backup = tmp / "backup"
            (backup / "Archival Photos").mkdir(parents=True)
            empty = backup / "Archival Photos/empty.jpg"
            empty.write_bytes(b"")
            good = backup / "Archival Photos/good.png"
            Image.new("RGB", (40, 20), "white").save(good)
            manifest = {
                "backupRoot": str(backup),
                "sourceRootByTree": {"Archival Photos": str(backup)},
                "entries": [
                    {"action": "convert-image", "sourceTree": "Archival Photos",
                     "manifestPath": "Archival Photos/empty.jpg", "sha256": "sempty",
                     "bytes": 0, "pageCount": 1, "documentUUID": "uempty",
                     "derivedRelativePath": "empty.pdf", "sourceGroup": "ap-loose-image", "itemType": "item"},
                    {"action": "convert-image", "sourceTree": "Archival Photos",
                     "manifestPath": "Archival Photos/good.png", "sha256": "sgood",
                     "bytes": good.stat().st_size, "pageCount": 1, "documentUUID": "ugood",
                     "derivedRelativePath": "good.pdf", "sourceGroup": "ap-loose-image", "itemType": "item"},
                ],
            }
            mfile = tmp / "m.json"
            mfile.write_text(json.dumps(manifest))
            state = tmp / "state"
            state.mkdir(mode=0o700)
            with sqlite3.connect(state / "rotation.sqlite") as db:
                db.execute(R.SCHEMA)
                db.executemany("INSERT INTO pages VALUES (?, ?, ?, ?, ?, 0)",
                               [("sempty", 0, None, None, "detector stalled or gave no answer"),
                                ("sgood", 0, 0, 0, None)])
            kit = tmp / "kit"
            # Transient detector stall must still block the build.
            with self.assertRaises(SystemExit):
                K.build(mfile, state, kit, shard_bytes=10_000_000, workers=1, allow_unresolved=False)

            # Permanent render error (e.g. genuinely 0-byte image) is recorded cleanly as an error row.
            with sqlite3.connect(state / "rotation.sqlite") as db:
                db.execute("UPDATE pages SET error = ? WHERE source_sha = 'sempty'",
                           ("render: UnidentifiedImageError: cannot identify image file",))
            result = K.build(mfile, state, kit, shard_bytes=10_000_000, workers=1, allow_unresolved=False)
            self.assertEqual(result["pages"], 2)
            self.assertEqual(result["members"], 1)
            self.assertEqual(result["errors"], 1)
            self.assertEqual(result["byRotationRoute"], {"vision+lcnet": 1, "rotation-render-error": 1})
            self.assertTrue(K.verify(kit)["ok"])

            # A transient I/O render error must block immediately even if rotation recorded it.
            kit2 = tmp / "kit2"
            with sqlite3.connect(state / "rotation.sqlite") as db:
                db.execute("UPDATE pages SET vision = NULL, lcnet = NULL, error = ? WHERE source_sha = 'sgood'",
                           ("render: OSError: transient EIO",))
            with self.assertRaises(SystemExit) as ctx:
                K.build(mfile, state, kit2, shard_bytes=10_000_000, workers=1, allow_unresolved=False)
            self.assertIn("no rotation decision", str(ctx.exception))
            self.assertEqual(K.finished_shards(kit2), [])

            # Even a permanent-class rotation render error must block if the page actually renders now.
            with sqlite3.connect(state / "rotation.sqlite") as db:
                db.execute("UPDATE pages SET error = ? WHERE source_sha = 'sgood'",
                           ("render: UnidentifiedImageError: stale error",))
            with self.assertRaises(SystemExit) as ctx:
                K.build(mfile, state, kit2, shard_bytes=10_000_000, workers=1, allow_unresolved=False)
            self.assertIn("--retry-errors", str(ctx.exception))
            self.assertEqual(K.finished_shards(kit2), [])


if __name__ == "__main__":
    unittest.main()
