#!/usr/bin/env python3
"""$0 tests for gemini_ultra_pack: pack integrity, reply verification and the import into the scorers' caches."""
import json
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import gemini_ultra_pack as G  # noqa: E402


def body(images):
    parts = [{"type": "text", "text": "prompt"}]
    parts += [{"type": "image_url", "image_url": {"url": f"data:image/jpeg;base64,{i}"}} for i in range(images)]
    return {"model": "gemini-3.8-flash", "temperature": 0, "messages": [{"role": "user", "content": parts}]}


def rows():
    out = [{"arm": "dating", "job": ["image", f"o:{i:04x}"], "identity": f"d{i:03d}", "body": body(1)}
           for i in range(G.ARMS["dating"])]
    out += [{"arm": "rotation", "job": [f"p{i}", 90 * (i % 4), 0], "identity": f"r{i:03d}", "body": body(4)}
            for i in range(G.ARMS["rotation"])]
    return out


class PackTests(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp())
        self.pack = self.tmp / "packs" / G.PACK_NAME
        self.rows = rows()
        G.write_pack(self.rows, self.pack)
        self.results = self.tmp / "results"
        (self.results).mkdir()
        (self.results / "probe.json").write_text(json.dumps({"status": "complete", "model": "google/gemini-3.8-flash",
                                                             "route": "test"}))

    def reply(self, row, text, **kw):
        d = self.results / row["arm"]
        d.mkdir(exist_ok=True)
        rec = {"identity": row["identity"], "arm": row["arm"], "job": row["job"],
               "body_sha256": G.fingerprint(row["body"]), "text": text, "model_answered": "gemini-3.8-flash-001",
               "model": "google/gemini-3.8-flash", "route": "test", "finish": "stop", "dropped_params": [], **kw}
        (d / f"{row['identity']}.json").write_text(json.dumps(rec))

    def test_pack_round_trip_and_never_overwrites(self):
        manifest, by_id = G.load_pack(self.pack)
        self.assertEqual(len(by_id), 240)
        self.assertEqual(manifest["arms"]["rotation"]["requests"], 61)
        self.assertTrue((self.pack / "run_gemini_ultra.ipynb").is_file())
        with self.assertRaises(SystemExit):
            G.write_pack(self.rows, self.pack)

    def test_selection_size_is_checked(self):
        with self.assertRaises(ValueError):
            G.check_rows(self.rows[1:])
        bad = [dict(r) for r in self.rows]
        bad[-1] = {**bad[-1], "body": body(3)}
        with self.assertRaises(ValueError):
            G.check_rows(bad)

    def test_tampered_requests_rejected(self):
        p = self.pack / "requests.jsonl"
        p.write_bytes(p.read_bytes().replace(b"prompt", b"prompX", 1))
        with self.assertRaises(ValueError):
            G.load_pack(self.pack)

    def test_verify_counts_and_revisions(self):
        for r in self.rows[:3] + self.rows[-2:]:
            self.reply(r, "B" if r["arm"] == "rotation" else '{"year": 1972}')
        v = G.verify(self.results, self.pack)
        self.assertEqual(v["saved"], {"dating": 3, "rotation": 2})
        self.assertEqual(v["missing"], {"dating": 176, "rotation": 59})
        self.assertEqual(v["revisions"], ["gemini-3.8-flash-001"])
        self.assertEqual(v["problems"], ["dating: 176 replies missing", "rotation: 59 replies missing"])

    def test_verify_flags_mixed_settings_routes_and_revisions(self):
        for r in self.rows:
            self.reply(r, "A")
        self.assertEqual(G.verify(self.results, self.pack)["problems"], [])
        self.reply(self.rows[0], "A", dropped_params=["reasoning_effort"])
        self.reply(self.rows[1], "A", route="other")
        self.reply(self.rows[2], "A", model_answered="gemini-3.8-flash-002", finish="length")
        problems = " | ".join(G.verify(self.results, self.pack)["problems"])
        for want in ("different dropped settings", "route differs", "more than one model revision", "did not finish"):
            self.assertIn(want, problems)

    def test_verify_rejects_foreign_or_changed_replies(self):
        self.reply(self.rows[0], "x")
        rec = json.loads((self.results / "dating" / "d000.json").read_text())
        rec["body_sha256"] = "0" * 64
        (self.results / "dating" / "d000.json").write_text(json.dumps(rec))
        with self.assertRaises(ValueError):
            G.verify(self.results, self.pack)

    def test_verify_requires_a_passed_probe(self):
        (self.results / "probe.json").write_text(json.dumps({"status": "model-unavailable"}))
        with self.assertRaises(ValueError):
            G.verify(self.results, self.pack)

    def test_import_writes_scorer_shapes_once(self):
        dating, rotation = self.rows[0], self.rows[-1]
        self.reply(dating, '{"year": 1972}', finish="stop", seconds=1.5)
        self.reply(rotation, " c. upright")
        cache, answers = self.tmp / "dating", self.tmp / "answers" / "heldout-gw38u-order0.jsonl"
        self.assertEqual(G.import_replies(self.results, self.pack, cache, answers), {"dating": 1, "rotation": 1})
        d = json.loads((cache / "o_0000.json").read_text())
        self.assertEqual((d["id"], d["text"], d["model"]), ("image|o:0000", '{"year": 1972}', "gemini-3.8-flash-001"))
        a = json.loads(answers.read_text())
        self.assertEqual((a["id"], a["turn"], a["found"]), (rotation["job"][0], rotation["job"][1], 180))
        self.assertEqual(G.import_replies(self.results, self.pack, cache, answers), {"dating": 0, "rotation": 0})
        self.assertEqual(len(answers.read_text().splitlines()), 1)

    def test_rotation_parse_matches_the_app(self):
        row = {"job": ["p", 0, 1]}
        self.assertEqual(G.rotation_found(row, "A"), 90)
        self.assertIsNone(G.rotation_found(row, "The answer is A"))
        self.assertIsNone(G.rotation_found(row, None))

    def test_orderings_match_rotation_routes(self):
        sys.path.insert(0, str(G.SEGBENCH))
        try:
            import rotation_routes
        except ImportError as e:  # numpy-free interpreters still check the copy against the source text
            src = (G.SEGBENCH / "rotation_routes.py").read_text()
            self.assertIn("ORDERINGS = ([0, 90, 180, 270], [90, 270, 0, 180], [180, 0, 270, 90])", src, e)
        else:
            self.assertEqual(tuple(map(list, rotation_routes.ORDERINGS)), tuple(map(list, G.ORDERINGS)))

    def test_notebook_cells_parse_and_never_name_another_route(self):
        import ast
        nb = json.loads((G.HERE / "run_gemini_ultra.ipynb").read_text())
        src = "".join("".join(c["source"]) for c in nb["cells"] if c["cell_type"] == "code")
        for c in nb["cells"]:
            if c["cell_type"] == "code":
                ast.parse("".join(c["source"]))
        self.assertIn("from google.colab import ai", src)
        for banned in ("openrouter", "api_key", "aiapi-prod", "x-goog-api-key", "generate_text("):
            self.assertNotIn(banned, src.lower())


if __name__ == "__main__":
    unittest.main()
