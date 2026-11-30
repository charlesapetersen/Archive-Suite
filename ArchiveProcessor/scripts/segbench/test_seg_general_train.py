"""Offline checks for the Colab transport and matched screen."""
from argparse import Namespace
import ast
import importlib.util
import json
from pathlib import Path
import tarfile
import tempfile
import unittest
from unittest.mock import patch

import data
import method_window
import seg_general_data as general
from seg_general_screen import KEYS, compare, paired_gaps, screen_box
from test_seg_general_data import labels, response, window
from colab import colab_pack
from colab import seg_general_colab as transport
import train_seg


class GeneralTraining(unittest.TestCase):
    def test_image_only_archive_never_reads_old_ocr_and_keeps_masks(self):
        from PIL import Image

        with tempfile.TemporaryDirectory() as scratch:
            root = Path(scratch)
            jpeg_root = root / "source"
            (jpeg_root / "toy").mkdir(parents=True)
            w = window("toy", "Fixture")
            fingerprints = {}
            for p in w["pages"]:
                photo = jpeg_root / p["jpeg"]
                Image.new("RGB", (64, 64)).save(photo)
                fingerprints[p["jpeg"]] = general.sha256(photo)
            rows, _ = general.build_rows([w], labels(w, {2, 4}), [response(w)], [], {}, fingerprints)
            rows[0]["text"] = "abbyy"
            recipe = root / "recipe"
            recipe.mkdir()
            general.write_rows(recipe / "recipes.jsonl", rows)
            general.write_json(recipe / "summary.json", {"recipe_sha256": general.sha256(recipe / "recipes.jsonl")})
            out = root / "stage"
            args = Namespace(pack=recipe, arm=["masked-all", "permissive-all"], limit=None,
                             jpeg_root=jpeg_root, out=out)
            with patch.object(general.corpus, "page_text_of", side_effect=AssertionError("read old OCR")):
                general.materialize(args, image_only=True, archive_images=True)
            with tarfile.open(out / "images.tar") as archive:
                self.assertEqual(archive.getnames(), [f"images/toy/{i}.jpg" for i in range(1, 8)])
                archive.extractall(root / "unpacked", filter="data")
            with Image.open(root / "unpacked/images/toy/7.jpg") as first:
                self.assertEqual(first.size, (64, 64))
            masked, = general.read_rows(out / "masked-all/train.jsonl")
            permissive, = general.read_rows(out / "permissive-all/train.jsonl")
            self.assertEqual(masked["prompt"], permissive["prompt"])
            self.assertEqual(masked["text"], "none")
            self.assertEqual(len(masked["target_mask"]), 2)
            self.assertEqual(permissive["target_mask"], [])

    def test_training_pack_stages_sealed_files_without_a_second_archive(self):
        with tempfile.TemporaryDirectory() as scratch:
            root = Path(scratch)
            pack = root / transport.NAME
            for name in transport.FILES:
                path = pack / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text(name)
            hashes = {name: transport.digest(pack / name) for name in transport.FILES}
            meta = dict(name=transport.NAME, model=transport.MODEL, revision=transport.REVISION,
                        windows=transport.WINDOWS, files=hashes)
            (pack / "freeze.json").write_text(json.dumps(meta))
            args = Namespace(artifact_dir=pack, dest=root / "stage", name=None, drive_root=colab_pack.DEFAULT_DRIVE_ROOT)
            colab_pack.cmd_pack(args)
            out = args.dest / "packs" / pack.name
            self.assertTrue((out / "images.tar").samefile(pack / "images.tar"))
            (pack / "images.tar").write_text("edited")
            with self.assertRaisesRegex(ValueError, "digest mismatch"):
                transport.verify(out)

    def test_notebook_python_cells_compile(self):
        path = Path(transport.__file__).with_name("run_seg_general.ipynb")
        for cell in json.loads(path.read_text())["cells"]:
            if cell["cell_type"] == "code":
                ast.parse("".join(cell["source"]))

    def test_incomplete_download_cannot_release_the_screen(self):
        with tempfile.TemporaryDirectory() as scratch:
            root = Path(scratch)
            (root / "freeze.json").write_text("{}")
            pack_id = transport.digest(root / "freeze.json")
            for arm, windows in (("pilot", transport.PILOT_WINDOWS), *transport.WINDOWS.items()):
                runs = (root / arm / "masked-all", root / arm / "permissive-all") if arm == "pilot" else (root / arm,)
                for run in runs:
                    adapter = run / "adapter"
                    adapter.mkdir(parents=True)
                    names = ("adapter_config.json", "adapter_model.safetensors")
                    for name in names:
                        (adapter / name).write_text(name)
                    figures = dict(input_id=pack_id, model=transport.MODEL, revision=transport.REVISION,
                                   windows_seen=windows, windows=windows, steps=(windows + 7) // 8,
                                   adapter_sha256={name: transport.digest(adapter / name) for name in names})
                    (run / "train.json").write_text(json.dumps(figures))
                    (run / "run-environment.json").write_text("{}")
                ledger = root / f"units-{arm}"
                ledger.mkdir()
                (ledger / "session.json").write_text(json.dumps(dict(
                    run=arm, pack_sha256=pack_id, units_after=10, units_before=11)))
            self.assertEqual(len(transport.check_results(root, root)), 5)
            (root / "masked-all/adapter/adapter_model.safetensors").write_text("truncated")
            with self.assertRaisesRegex(ValueError, "incomplete or changed"):
                transport.check_results(root, root)

    @unittest.skipUnless(importlib.util.find_spec("peft"), "requires torch and peft")
    def test_resume_restores_adapter_optimizer_schedule_and_rng(self):
        import torch
        from peft import LoraConfig, get_peft_model, get_peft_model_state_dict

        def fresh():
            torch.manual_seed(46)
            model = get_peft_model(torch.nn.Sequential(torch.nn.Linear(3, 2)),
                                   LoraConfig(r=2, target_modules=["0"], lora_dropout=0.3))
            opt = torch.optim.AdamW(model.parameters(), lr=0.01)
            sched = torch.optim.lr_scheduler.StepLR(opt, step_size=1, gamma=0.8)
            return model, opt, sched

        def update(model, opt, sched):
            opt.zero_grad()
            model(torch.randn(4, 3)).square().mean().backward()
            opt.step()
            sched.step()
            return {k: v.clone() for k, v in get_peft_model_state_dict(model).items()}

        with tempfile.TemporaryDirectory() as scratch:
            state = Path(scratch) / "resume.pt"
            prior = fresh()
            update(*prior)
            cursor = (8, 1, 123, 456)
            signature = {"input_id": "fixture"}
            train_seg.save_resume(state, *prior, cursor, signature)
            expected = update(*prior)
            resumed = fresh()
            with self.assertRaisesRegex(ValueError, "different inputs"):
                train_seg.load_resume(state, *resumed, {"input_id": "other"})
            self.assertEqual(train_seg.load_resume(state, *resumed, signature), cursor)
            actual = update(*resumed)
            self.assertEqual(actual.keys(), expected.keys())
            for name in expected:
                torch.testing.assert_close(actual[name], expected[name], rtol=0, atol=0)
            self.assertEqual(prior[1].param_groups[0]["lr"], resumed[1].param_groups[0]["lr"])

    def test_screen_omits_unanswered_and_unsure_gaps(self):
        labels = ["New", "Cont", "Cont", "New", "Cont", "Cont", "New", "Cont", "Cont", "Cont"]
        col = data.Collection("toy", Path("."), [data.Page(n, kind, None) for n, kind in enumerate(labels, 1)],
                              unsure=(5,))
        answers = dict.fromkeys(method_window.windows(len(labels)))
        # Two bad calls on known gaps, one on an unsure gap, and no valid vote after page 7.
        answers[0, 7] = {"pages": dict.fromkeys(range(1, 8), "document"),
                         "boundaries": {n: {"decision": "new" if n in (2, 4, 6) else "continue",
                                            "confidence": 0.9, "cue": ""} for n in range(1, 7)}}
        result = screen_box(col, answers)
        self.assertEqual(result["false_splits"], 1)
        self.assertEqual(result["missed_starts"], 1)
        self.assertEqual(result["unanswered_gaps"], 3)
        self.assertEqual(result["answered_gaps"], 5)
        self.assertIsNone(result["pages_in_exact_doc"])
        self.assertIsNone(result["exact_resolved_doc_pages"])

    def test_pairs_count_only_gaps_both_models_answered(self):
        first = {1: "false_splits", 2: "unanswered_gaps", 3: "correct", 4: "false_splits"}
        second = {1: "correct", 2: "missed_starts", 3: "missed_starts", 4: "unanswered_gaps"}
        self.assertEqual(paired_gaps(first, second), {
            "known_gaps": 4, "common_gaps": 2,
            "first": {"false_splits": 1, "missed_starts": 0},
            "second": {"false_splits": 0, "missed_starts": 1},
        })
        with self.assertRaisesRegex(ValueError, "known gap identity"):
            paired_gaps(first, {1: "correct", 2: "correct", 3: "correct", 5: "correct"})

    def test_compare_ignores_warmup_records_beside_scores(self):
        with tempfile.TemporaryDirectory() as scratch:
            work = Path(scratch)
            for arm in KEYS:
                digest = "a" * 64
                (work / f"{arm}-{digest[:16]}.json").write_text(json.dumps({
                    "arm": arm, "inputs": {}, "weights_sha256": digest, "build": "/scratch/build",
                }))
                (work / f"{arm}-warmup.json").write_text("{}")
            with patch.dict("method_local.MODELS"):
                compare(work, [], {})
            result = json.loads((work / "screen-comparison.json").read_text())
            self.assertEqual(tuple(result["models"]), KEYS)
            self.assertEqual(len(result["pairs"]), 10)


if __name__ == "__main__":
    unittest.main()
