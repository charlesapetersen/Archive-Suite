"""Zero-CU regression checks for Priority 1B."""
import hashlib
import io
import json
from pathlib import Path
import sys
import tarfile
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
    def test_archival_dry_run_keeps_lineage_and_both_shifts(self):
        def digest(value):
            return hashlib.sha256(value.encode()).hexdigest()

        def fingerprint(key, kind, number=0):
            stem = f"{key}:{kind}:{number}"
            return {
                "work_key": key, "kind": kind, "png_sha256": digest(stem),
                "decoded_rgb_sha256": digest(stem + ":rgb"), "dhash": digest(stem + ":dhash")[:16],
            }

        with tempfile.TemporaryDirectory() as temp, patch.object(packs.os, "uname") as uname:
            uname.return_value.sysname = "Linux"
            root = Path(temp)
            intake = root / "intake"
            (intake / "images").mkdir(parents=True)
            packs.make_smoke(intake)
            sources = {}
            for role in ("train", "val"):
                path = intake / f"{role}.jsonl"
                rows = task.load_rows(path)
                sources[role] = {}
                for index, row in enumerate(rows):
                    key = f"{role}-{index}"
                    source_sha = digest(f"pdf:{key}")
                    sources[role][key] = {"attachment_key": key, "sha256": source_sha}
                    row.pop("id")
                    row.update(work_key=key, source_pdf_sha256=source_sha, physical_page=1,
                               parent_fingerprints=fingerprint(key, "page"),
                               review="independently_pixel_reviewed", lineage=["test fixture"])
                    row["id"] = packs.canonical_sha(row)
                packs.write_rows(path, rows)
            reserved = {}
            for name in packs.RESERVED_POOL_NAMES:
                keys = [f"{name}-{i}" for i in range(packs.MASTER_POOL_MINIMUMS.get(name, 1))]
                kinds = ("crop",) if name.endswith("_crops") else ("page", "crop")
                count = {"diagnostic_44_crops": 44, "v2_val_full_crops": 177}.get(name, 1)
                reserved[name] = {
                    "works": [{"attachment_key": key} for key in keys],
                    "fingerprints": [fingerprint(key, kind, number)
                                     for key in keys for kind in kinds for number in range(count)],
                }
            packs.write_json(intake / "source-registry.json", sources)
            packs.write_json(intake / "reserved.json", reserved)
            name = "archival-unit"
            report = packs.freeze_pack(root, name, packs.ARCHIVAL_DRY_RUN, 42, intake)
            pack = root / "packs" / name
            self.assertEqual(report["splits"]["shifted"]["crops"], 12)
            self.assertEqual(report["admission"]["status"], "DISJOINT")
            self.assertEqual(report["admission"]["pools"]["v2_val_full_crops"]["crops"], 177)
            self.assertEqual(len({row["shift_parent_id"] for row in task.load_rows(pack / "shifted.jsonl")}), 6)
            self.assertEqual(remote.stage_note_link_vlm_v2_local(pack, root / "remote")[2], report["input_id"])

            del reserved["v2_val_full_crops"]
            historical = reserved["v2_val"]
            for work in historical["works"]:
                historical["fingerprints"].append(fingerprint(work["attachment_key"], "page", 1))
            packs.write_json(intake / "reserved.json", reserved)
            works = sorted(sorted(packs.split.identities(work)) for work in historical["works"])
            crops = [fingerprint("historical", "crop", i) for i in range(100)]
            proof = {"recovered": crops[:70], "trials": [
                {"archive_sha256": digest("trial30"), "crops": crops[10:40]},
                {"archive_sha256": digest("trial60"), "crops": crops[40:]},
            ]}
            with (patch.object(packs, "make_historical_proof", return_value=proof),
                  patch.object(packs, "HISTORICAL_WORK_SHA", packs.canonical_sha(works)),
                  patch.object(packs, "HISTORICAL_RECOVERED_SHA", packs.canonical_sha(crops[:70]))):
                partial_name = "archival-partial-unit"
                partial = packs.freeze_pack(root, partial_name, packs.ARCHIVAL_DRY_RUN, 42, intake)
                partial_pack = root / "packs" / partial_name
                self.assertEqual(packs.preflight(partial_pack), partial)
                summary = partial["admission"]["historical_v2_pixels"]
                self.assertEqual(summary["unavailable_original_crops"], 107)
                self.assertEqual(summary["comparisons"], 2800)
                staged, _, identity = remote.stage_note_link_vlm_v2_local(partial_pack, root / "remote")
                self.assertEqual(identity, partial["input_id"])
                self.assertEqual(packs.preflight(staged), partial)
                proof["trials"].pop()
                with self.assertRaisesRegex(ValueError, "both frozen v2 trial archives"):
                    packs.audit_historical_proof(proof, historical["works"], {})
                proof["trials"].append({"archive_sha256": digest("trial60"), "crops": crops[40:]})
                with self.assertRaisesRegex(ValueError, "train crop collision with v2 historical"):
                    packs.audit_historical_proof(proof, historical["works"], {"train": [crops[99]], "val": []})
                with self.assertRaisesRegex(ValueError, "historical v2 work roster differs"):
                    packs.audit_historical_proof(proof, historical["works"][:-1], {})
                (partial_pack / packs.HISTORICAL_PROOF).write_text("{}")
                with self.assertRaisesRegex(ValueError, "frozen file mismatch"):
                    packs.preflight(partial_pack)

    def test_historical_trial_fingerprints_are_built_from_verified_archive_bytes(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            recovered = root / "recovered"
            (recovered / "images").mkdir(parents=True)
            path = recovered / "images" / "legacy-name.png"
            image = Image.new("RGB", (16, 16), "black")
            image.save(path)
            packs.write_rows(recovered / "historical_val_candidates.jsonl", [{"image_rel": "images/legacy-name.png"}])
            trial = root / "v2-pack-fixture"
            trial.mkdir()
            archive = trial / "images.tar"
            data = path.read_bytes()
            with tarfile.open(archive, "w") as tar:
                member = tarfile.TarInfo("images/crop.png")
                member.size = len(data)
                tar.addfile(member, io.BytesIO(data))
            packs.write_json(trial / "freeze.json", {"files": {"images.tar": task.sha256(archive)}})
            with (patch.object(packs, "HISTORICAL_RECOVERY", recovered),
                  patch.object(packs, "HISTORICAL_TRIALS", root)):
                proof = packs.make_historical_proof()
                self.assertEqual(proof["recovered"], [packs.fingerprints(path, image)])
                self.assertEqual(proof["trials"][0]["crops"], proof["recovered"])
                archive.write_bytes(b"changed")
                with self.assertRaisesRegex(ValueError, "differs from its freeze"):
                    packs.make_historical_proof()

    def test_mac_internal_reserve_is_ten_gb(self):
        # Owner, Dec 16: the pack stages on Archive Test, so the internal disk needs only a margin.
        class Usage:
            def __init__(self, free):
                self.free = free
        with tempfile.TemporaryDirectory() as temp, patch.object(packs.os, "uname") as uname:
            uname.return_value.sysname = "Darwin"
            root = Path(temp)
            with (patch.object(packs, "OFFLOAD", root), patch.object(packs.os.path, "ismount", return_value=True)):
                with patch.object(packs.shutil, "disk_usage", return_value=Usage(9_000_000_000)):
                    with self.assertRaisesRegex(ValueError, "below the 10 GB floor"):
                        packs.freeze_pack(root, packs.SMOKE_PACK, "smoke", 42, None)
                with patch.object(packs.shutil, "disk_usage", return_value=Usage(39_900_000_000)):
                    report = packs.freeze_pack(root, packs.SMOKE_PACK, "smoke", 42, None)
            self.assertEqual(report["splits"]["train"]["crops"], 20)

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
