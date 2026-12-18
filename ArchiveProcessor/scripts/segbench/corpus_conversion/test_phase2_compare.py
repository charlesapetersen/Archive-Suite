"""Unit tests for the two-reading comparison and the frontier queue ranking."""

import json
from pathlib import Path
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parent))
import phase2_compare as C


def page(sha, src, uuid):
    return {"packedSHA256": sha, "sourceSHA256": src, "page": 0, "documents": [{"documentUUID": uuid}]}


class CompareTest(unittest.TestCase):
    def test_ranking(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = Path(tmp)
            kit, p, c = tmp / "kit", tmp / "p", tmp / "c"
            for d in (kit, p / "_meta", c / "_meta"):
                d.mkdir(parents=True)
            rows = [page("a", "sa", "ua"), page("b", "sb", "ub"), page("h", "sh", "uh"), page("t", "st", "ut"),
                    page("f", "sf", "uf"), page("m", "sm", "um"), {**page("a", "sa2", "ua2")}]
            (kit / "pages-000.jsonl").write_text("".join(json.dumps(r) + "\n" for r in rows))

            def put(out, sha, text, kind):
                (out / f"{sha}.jpg.txt").write_text(text)
                (out / "_meta" / f"{sha}.jpg.json").write_text(json.dumps({"kind": kind}))

            put(p, "a", "identical text here", "printed"); put(c, "a", "identical text here", "printed")
            put(p, "b", "the quick brown fox", "printed"); put(c, "b", "completely other words", "printed")
            put(p, "h", "abcdefghij", "handwritten"); put(c, "h", "abcdefghXX", "handwritten")
            put(p, "t", "abcdefghij", "typed"); put(c, "t", "abcdefghXX", "typed")
            put(p, "m", "only primary", "printed")
            (p / "escalate-0.jsonl").write_text(json.dumps({"image": "f.jpg", "reason": "loop"}) + "\n")
            summary = C.compare(kit, p, c, tmp, threshold=0.85)
            queue = [json.loads(l) for l in (tmp / "frontier-queue.jsonl").read_text().splitlines()]
            self.assertEqual([r["packedSHA256"] for r in queue], ["f", "m", "b", "h", "t", "a"])
            self.assertEqual(queue[0]["reason"], "loop")
            self.assertEqual(queue[-1]["similarity"], 1.0)
            self.assertFalse(queue[-1]["belowThreshold"])
            self.assertEqual(len(queue[-1]["sources"]), 2)  # two source pages render identically
            self.assertEqual(summary["pages"], 6)
            self.assertEqual(summary["belowThreshold"], 5)  # f, m, b, and h/t at 0.8


if __name__ == "__main__":
    unittest.main()
