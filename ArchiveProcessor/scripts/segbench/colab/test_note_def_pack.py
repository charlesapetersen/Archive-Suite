"""Zero-CU regression checks for Priority 1B."""
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

from PIL import Image

import colab_cli_run as cli
import note_def_pack as packs
import note_def_contract as task
import note_def_train as train
import run_pack_remote as remote
import note_link_vlm_mlx_eval as mlx


class DefinitionReaderTests(unittest.TestCase):
    def test_freeze_preflight_and_tamper(self):
        with tempfile.TemporaryDirectory() as temp, patch.object(packs.os, "uname") as uname:
            uname.return_value.sysname = "Linux"
            root = Path(temp)
            report = packs.freeze_pack(root, packs.SMOKE_PACK, "smoke", 42, None)
            self.assertEqual(report["splits"]["train"]["crops"], 20)
            self.assertEqual(report["splits"]["val"]["hard_negatives"], 2)
            self.assertEqual(report["splits"]["shifted"]["crops"], 12)
            pack = root / "packs" / packs.SMOKE_PACK
            self.assertEqual(packs.preflight(pack), report)
            local, meta, identity = remote.stage_note_link_vlm_v2_local(pack, root / "remote")
            self.assertEqual(meta["model"], task.MODEL)
            self.assertEqual(identity, report["input_id"])
            self.assertEqual(packs.preflight(local), report)
            images = list((pack / "images").glob("*.png"))
            self.assertEqual(len(images), 40)
            images[0].write_bytes(b"changed")
            with self.assertRaisesRegex(ValueError, "frozen file mismatch"):
                packs.preflight(pack)

    def test_invalid_reply_and_wrong_label_are_distinct(self):
        image = Image.new("RGB", (200, 50), "white")
        with self.assertRaises(ValueError):
            task.normalized_targets([{"label": "9", "box": [10, 0, 5, 20]}], image.size)
        ref = [{"label": "12", "bbox_2d": [100, 100, 900, 400]}]
        wrong = [{"label": "13", "bbox_2d": [100, 100, 900, 400]}]
        receipts = [{"expected": ref, "predicted": wrong, "status": "accepted"},
                    {"expected": [], "predicted": [], "status": "token_budget"}]
        scored = task.metrics(receipts)
        self.assertEqual(scored["recall"], 0)
        self.assertEqual(scored["wrong_relabels"], 1)
        self.assertEqual(scored["negative_false_positives"], 1)
        self.assertEqual(task.parse(json.dumps(ref), image)[1], "line_ink")
        self.assertEqual(task.parse("[]", image), ([], "none"))
        self.assertEqual(task.parse("[]", image, capped=True)[1], "token_budget")

    def test_identical_crop_contract_and_shift_tolerance(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            (root / "images").mkdir()
            packs.make_smoke(root)
            row = next(x for x in task.load_rows(root / "val.jsonl") if x["body_empty_control"])
            image = task.common.load_image_rgb(packs.resolve_image(root, row))
            target = task.normalized_targets(row["targets"], image.size)
            self.assertNotEqual(task.PROMPT_HASHES[task.TASK], task.PROMPT_HASHES[task.BODY_TASK])
            self.assertEqual(task.parse(json.dumps(target), image)[0], target)
            self.assertEqual(task.common.parse_vlm_markers("[]", coord_mode=task.COORD_MODE,
                                                            proc_size=image.size)[1], "none")
            shifted = task.load_rows(root / "shifted.jsonl")[0]
            parents = {r["id"]: r for r in task.load_rows(root / "train.jsonl")}
            parent = parents[shifted["shift_parent_id"]]
            sizes = {shifted["id"]: (640, 224)}
            packs.verify_shift(root, shifted, parent)
            base = task.normalized_targets(parent["targets"], (640, 224))
            trans = task.normalized_targets(shifted["targets"], (640, 224))
            before = {parent["id"]: {"expected": base, "predicted": base}}
            perfect = [{"expected": trans, "predicted": trans}]
            self.assertEqual(train.shift_metrics([shifted], perfect, before, sizes)["stable"], 1)
            moved = [{"label": trans[0]["label"], "bbox_2d": [k + 10 for k in trans[0]["bbox_2d"]]}]
            self.assertEqual(train.shift_metrics([shifted], [{"expected": trans, "predicted": moved}],
                                                 before, sizes)["stable"], 0)

    def test_missing_fingerprint_domain_fails_closed(self):
        sources = {role: {role: {"attachment_key": role, "work_key": role}}
                   for role in ("train", "val")}
        with self.assertRaisesRegex(ValueError, "UNVERIFIED.*v2_val"):
            packs.dataset_audit({}, sources, {"v2_val": {"works": [{"attachment_key": "reserve"}]}})
        self.assertTrue(packs.pixel_overlap(("a", "rgb", 0), ("b", "rgb", 65535)))
        self.assertTrue(packs.pixel_overlap(("a", "a", 0), ("b", "b", 63)))
        self.assertFalse(packs.pixel_overlap(("a", "a", 0), ("b", "b", 127)))

    def test_processor_fields_stay_synchronized(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            (root / "preprocessor_config.json").write_text('{"patch_size":16,"size":{"shortest_edge":65536}}')
            nested = {"image_processor": {"size": {"longest_edge": 16777216}, "patch_size": 16},
                      "video_processor": {"min_pixels": 7}}
            (root / "processor_config.json").write_text(json.dumps(nested))
            mlx.patch_preprocessor_config(root, min_pixels=task.MIN_PIXELS, max_pixels=task.MAX_PIXELS)
            processor = json.loads((root / "processor_config.json").read_text())
            standalone = json.loads((root / "preprocessor_config.json").read_text())
            self.assertEqual(processor["image_processor"], standalone)
            self.assertEqual(processor["video_processor"], nested["video_processor"])

    def test_runner_stops_before_cloud_when_definition_preflight_errors(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            pack = root / "packs" / packs.SMOKE_PACK
            pack.mkdir(parents=True)
            (pack / "colab-pack.json").write_text('{"pack_type":"note-def-reader"}')
            args = cli.build_parser().parse_args(["run", pack.name, "--dest", str(root)])
            with patch.object(cli, "find_colab_bin", side_effect=AssertionError("cloud called")), \
                 patch.object(cli.subprocess, "check_call", side_effect=ValueError("pack invalid")) as verify:
                with self.assertRaisesRegex(ValueError, "pack invalid"):
                    cli.cmd_run(args)
            self.assertEqual(verify.call_args.args[0][0], sys.executable)


if __name__ == "__main__":
    unittest.main()
