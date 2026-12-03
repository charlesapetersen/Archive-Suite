"""W47.wh-seg-kit-c3: offline tests of the c3 kit's window selection, prompts and targets. No corpus, model or OCR.
Run: python3 -m unittest test_seg_kit_c3_data (from this directory)."""
from collections import Counter
import json
import unittest

import seg_kit_c3_data as K


def row(box, start, split="train", coll="A/x", shas=None, n=7):
    nums = list(range(start, start + n))
    shas = shas or [f"{box}-{k}" for k in nums]
    return {"box": box, "window": nums, "prior_split": split,
            "pages": [{"n": k, "pdf": f"{coll}/{box}/{k:05d}.pdf", "jpeg": f"j/{box}/{k}.jpg", "sha256": s,
                       "kind": "document"} for k, s in zip(nums, shas)]}


class Selection(unittest.TestCase):
    def test_dedup_repeated_run_and_copied_folder(self):
        a = row("f1", 1)
        b = row("f1", 1, shas=[p["sha256"] for p in a["pages"]])   # the same run again
        b["window"] = [w + 100 for w in b["window"]]
        copy = row("f2", 1, shas=[p["sha256"] for p in a["pages"]][:3] + ["u1", "u2", "u3", "u4"])
        kept, why = K.dedup([a, b, copy, row("f3", 1)])
        self.assertEqual(why, {"repeated run": 1, "copied folder": 1})
        self.assertEqual([r["box"] for r in kept], ["f1", "f3"])

    def test_quotas_sqrt_balance(self):
        q = K.quotas({"big": 10000, "mid": 400, "small": 9}, 600)
        self.assertLessEqual(sum(q.values()), 600)
        self.assertEqual(q["small"], 9)
        self.assertLess(q["big"] / 10000, q["mid"] / 400)
        self.assertEqual(K.quotas({"a": 3, "b": 4}, 100), {"a": 3, "b": 4})

    def test_spread_even(self):
        self.assertEqual(K.spread(list(range(10)), 5), [1, 3, 5, 7, 9])
        self.assertEqual(K.spread([1, 2], 5), [1, 2])

    def test_select_keeps_holdout_out_and_mixes_text(self):
        rows = [row(f"b{i}", s, coll="Big/x") for i in range(4) for s in range(1, 400, 4)]
        rows += [row(f"s{i}", 1, coll="Small/y") for i in range(5)]
        rows += [row("h", 1, split="holdout", coll="Held/z")]
        sel, held, rep = K.select(rows, 120, 0.75)
        self.assertEqual(len(sel), 120)
        self.assertEqual([r["box"] for r in held], ["h"])
        self.assertNotIn("Held/z", {r["collection"] for r in sel})
        self.assertEqual(Counter(r["collection"] for r in sel)["Small/y"], 5)
        share = rep["text"]["vision"] / len(sel)
        self.assertTrue(0.6 < share < 0.9, share)
        self.assertEqual(sel, K.select(rows, 120, 0.75)[0])     # deterministic

    def test_copy_of_a_held_out_page_dropped(self):
        held = row("h", 1, split="holdout", coll="Held/z")
        leak = row("t", 1, coll="T/x", shas=["h-3"] + [f"t{k}" for k in range(6)])
        sel, _, rep = K.select([held, leak, row("u", 1, coll="T/x")], 10, 0.75)
        self.assertEqual([r["box"] for r in sel], ["u"])
        self.assertEqual(rep["deduplicated"]["copy of a held-out page"], 1)

    def test_holdout_collection_in_pool_refused(self):
        with self.assertRaises(ValueError):
            K.select([row("a", 1, coll="C/x"), row("b", 1, split="holdout", coll="C/x")], 10, 0.75)


class PromptAndTarget(unittest.TestCase):
    def test_c3_prompt_has_article_rule_and_vision_text(self):
        from magazine_rule import RULE10_G1, RULE10_G2
        r = row("f", 1, n=3)
        p = K.prompt_of(r, ["ALPHA LINE", None, "GAMMA"])
        self.assertIn(RULE10_G2, p)
        self.assertNotIn(RULE10_G1, p)
        self.assertIn("ALPHA LINE", p)
        self.assertIn("(no text found)", p)

    def test_target_key_order_and_real_cues(self):
        reply = ('```json\n{"boundaries":[{"confidence":0.9,"cue":"new  letterhead","decision":"new","between":[1,2]},'
                 '{"between":[2,3],"decision":"continue","cue":"page 2 of letter","confidence":0.8}],'
                 '"pages":[{"kind":"document","page":1},{"page":2,"kind":"document"},{"page":3,"kind":"folder"}]}\n```')
        t = K.target(reply, [1, 2, 3])
        self.assertEqual(t, '{"pages": [{"page": 1, "kind": "document"}, {"page": 2, "kind": "document"}, '
                            '{"page": 3, "kind": "folder"}], "boundaries": [{"between": [1, 2], "decision": "new", '
                            '"cue": "new letterhead", "confidence": 0.9}, {"between": [2, 3], "decision": "continue", '
                            '"cue": "page 2 of letter", "confidence": 0.8}]}')
        self.assertEqual(list(json.loads(t)["boundaries"][0]), ["between", "decision", "cue", "confidence"])

    def test_target_refuses_blank_cue_or_missing_gap(self):
        ok = {"page": 1, "kind": "document"}, {"page": 2, "kind": "document"}
        blank = json.dumps({"pages": ok, "boundaries": [{"between": [1, 2], "decision": "new", "cue": " ",
                                                         "confidence": 0.7}]})
        with self.assertRaises(ValueError):
            K.target(blank, [1, 2])
        with self.assertRaises(ValueError):
            K.target(json.dumps({"pages": ok, "boundaries": []}), [1, 2])


def reply(decisions, nums, kind="document"):
    return json.dumps({"pages": [{"page": n, "kind": kind} for n in nums],
                       "boundaries": [{"between": [n, n + 1], "decision": d, "cue": f"cue {n}", "confidence": 0.9}
                                      for n, d in zip(nums, decisions)]})


class RelabelRule(unittest.TestCase):
    NUMS = [1, 2, 3, 4, 5]

    def test_agree_article_split_and_mask(self):
        c3 = reply(["new", "new", "continue", "new"], self.NUMS)
        c1 = reply(["new", "continue", "continue", "new"], self.NUMS)
        tags = ["new", "cont", "new", "cont"]          # gap 3|4: c3 continue vs tag new; 4|5: new vs cont, c1 new
        text, mask, why = K.labelled_target(c3, c1, tags, ["folder"] + ["document"] * 4, self.NUMS)
        self.assertEqual(why, {"agrees with the tag": 1, "article split": 1, "masked": 2})
        obj = json.loads(text)
        self.assertEqual(obj["pages"][0]["kind"], "folder")
        masked = [json.loads(text[lo:hi]) for lo, hi in mask]
        self.assertEqual([g["between"] for g in masked], [[3, 4], [4, 5]])
        # the same text target() writes when the kinds agree
        same, _, _ = K.labelled_target(c3, c1, tags, ["document"] * 5, self.NUMS)
        self.assertEqual(same, K.target(c3, self.NUMS))

    def test_no_usable_c1_masks_the_article_split(self):
        c3 = reply(["new", "new", "continue", "new"], self.NUMS)
        for c1 in (None, "not json"):
            _, _, why = K.labelled_target(c3, c1, ["new", "cont", "new", "cont"], ["document"] * 5, self.NUMS)
            self.assertEqual(why, {"agrees with the tag": 1, "masked": 3})

    def test_mask_ranges_cover_whole_objects(self):
        c3 = reply(["continue"] * 4, self.NUMS)
        text, mask, why = K.labelled_target(c3, c3, ["new"] * 4, ["document"] * 5, self.NUMS)
        self.assertEqual(why, {"masked": 4})
        for lo, hi in mask:
            self.assertEqual((text[lo], text[hi - 1]), ("{", "}"))


if __name__ == "__main__":
    unittest.main()
