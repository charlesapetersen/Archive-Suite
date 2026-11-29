"""Frozen-manifest and full-context masking checks for W46.seg-general-data."""
from argparse import Namespace
import importlib.util
import json
import os
from pathlib import Path
import sys
import tempfile
import unittest

import seg_general_data as general
from method_window import parse_answer

sys.path.insert(0, str(Path(__file__).resolve().parent / "institutional-compute"))
import train_seg


def window(folder, collection, start=1, split="train"):
    return {"folder_id": folder, "split": split, "text": "none",
            "pages": [{"n": n, "pdf": f"Archive/{collection}/Box/{n}.pdf",
                       "jpeg": f"{folder}/{n}.jpg", "label": "New" if n % 2 == 0 else "Cont"}
                      for n in range(start, start + 7)]}


def labels(w, disputed=()):
    return [{"folder_id": w["folder_id"], "n": left["n"], "left": left["pdf"], "right": right["pdf"],
             "split": w["split"], "p_new": 0.95, "keep": left["n"] not in disputed,
             "label_agree": None if left["n"] in disputed else "new", "label_start-trust": "new"}
            for left, right in zip(w["pages"], w["pages"][1:])]


def response(w):
    folder, nums = general.window_key(w)
    reply, _ = general.target({"window": nums, "pages": [{**p, "kind": "document"} for p in w["pages"]],
                               "agree": ["new"] * 6, "p_new": [0.95] * 6}, "strict-all")
    return {"collection": folder, "window": nums, "status": "ok", "result": reply, "cache_key": folder}


class ComparisonPack(unittest.TestCase):
    def test_holdout_promotion_partial_windows_and_duplicate_screen(self):
        old = window("old", "Original")
        promoted = window("promoted", "Former", split="holdout")
        overlapping = window("overlap", "Evaluation, Réserve")
        duplicate = window("duplicate", "Different Name")
        windows = [old, promoted, overlapping, duplicate]
        fingerprints = {p["jpeg"]: p["jpeg"] for w in windows for p in w["pages"]}
        fingerprints["duplicate/7.jpg"] = fingerprints["duplicate/6.jpg"] = "reserved-jpeg"
        blocked, audit = general.screen(windows, fingerprints, {
            "reserve": {"aliases": ["Archive/Evaluation Reserve"], "sha256": ["reserved-jpeg"],
                        "role": "screen", "shipped_trained_on": False}})
        self.assertEqual(len(blocked), 2)
        self.assertEqual(audit["evaluation"]["reserve"]["windows_with_identical_jpeg"], 1)
        self.assertEqual(audit["evaluation"]["reserve"]["windows_in_named_collection"], 1)
        self.assertEqual(audit["duplicate_source_copies"], 1)

        rows, report = general.build_rows(windows, labels(old) + labels(promoted, {2, 6}) + labels(overlapping)
                                          + labels(duplicate), list(map(response, windows)),
                                          ["Archive/Former", "Archive/No Windows"], blocked, fingerprints)
        self.assertEqual(report["former_holdout_collections_by_arm"]["masked-all"], 1)
        self.assertEqual(report["former_holdout_with_windows"], 1)
        self.assertEqual(report["distinct_gaps"]["masked-all"], 10)
        by_box = {row["box"]: row for row in rows}
        self.assertEqual(by_box["old"]["arms"], list(general.ARMS))
        self.assertEqual(by_box["promoted"]["arms"], ["masked-all", "permissive-all"])
        row = by_box["promoted"]
        target, ranges = general.target(row, "masked-all")
        self.assertEqual([target[lo:hi] for lo, hi in ranges], ["null", "null"])
        self.assertEqual(len(json.loads(target)["pages"]), 7)
        self.assertEqual([p and p["between"] for p in json.loads(target)["boundaries"]],
                         [[1, 2], None, [3, 4], [4, 5], [5, 6], None])
        target, ranges = general.target(row, "permissive-all")
        self.assertEqual(ranges, [])
        self.assertEqual(len(parse_answer(target, row["window"])["boundaries"]), 6)

    @unittest.skipUnless(importlib.util.find_spec("torch"), "requires torch")
    def test_internal_loss_holes_keep_the_correct_causal_positions(self):
        import torch
        import torch.nn.functional as F

        scores = torch.arange(24, dtype=torch.float32).reshape(1, 6, 4) * 0.01
        scores[0, 3, 1] = 3
        labels = torch.tensor([[-100, -100, 2, -100, 1, 0]])

        def model(input_ids, logits_to_keep):
            self.assertEqual(logits_to_keep, 5)
            return Namespace(logits=scores[:, -logits_to_keep:])

        expected = F.cross_entropy(scores[0, :-1], labels[0, 1:], ignore_index=-100)
        torch.testing.assert_close(train_seg.reply_loss(model, {"input_ids": labels, "labels": labels}), expected)

    @unittest.skipUnless(os.environ.get("SEGBENCH_QWEN_PROCESSOR"), "requires cached Qwen processor")
    def test_materialized_seven_images_and_real_qwen_tokenizer(self):
        from PIL import Image
        from transformers import AutoProcessor

        processor = AutoProcessor.from_pretrained(os.environ["SEGBENCH_QWEN_PROCESSOR"], local_files_only=True)
        w = window("toy", "Fixture")
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            jpeg_root = root / "sources"
            (jpeg_root / "toy").mkdir(parents=True)
            fingerprints = {}
            for p in w["pages"]:
                photo = jpeg_root / p["jpeg"]
                Image.new("RGB", (64, 64), (p["n"] * 10, 0, 0)).save(photo)
                fingerprints[p["jpeg"]] = general.sha256(photo)
            rows, _ = general.build_rows([w], labels(w, {2, 4}), [response(w)], [], {}, fingerprints)
            pack = root / "pack"
            pack.mkdir()
            recipe = pack / "recipes.jsonl"
            general.write_rows(recipe, rows)
            general.write_json(pack / "summary.json", {"recipe_sha256": general.sha256(recipe)})
            out = root / "training"
            general.materialize(Namespace(pack=pack, arm=["masked-all", "permissive-all"], jpeg_root=jpeg_root,
                                          limit=None, out=out))
            row, = general.read_rows(out / "masked-all" / "train.jsonl")
            complete, = general.read_rows(out / "permissive-all" / "train.jsonl")
            self.assertEqual(row["prompt"], complete["prompt"])
            self.assertEqual(complete["target_mask"], [])
            encoded = train_seg.encode(processor, row, out / "images")
            self.assertEqual(encoded["image_grid_thw"].shape[0], 7)
            self.assertEqual(row["window"], list(range(1, 8)))
            learned = encoded["labels"][0]
            decoded = processor.tokenizer.decode(learned[learned != -100].tolist())
            self.assertEqual(decoded.count('"decision": "new"'), 4)
            self.assertNotIn("null", decoded)
            self.assertIn('"page": 7', decoded)


if __name__ == "__main__":
    unittest.main()
