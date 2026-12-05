"""Invented photographs and returns. No private corpus access."""
from copy import deepcopy
import json
from pathlib import Path
import random
import subprocess
import sys
import tempfile
import unittest
from zipfile import ZipFile

from PIL import Image, ImageDraw

import seg_general_eval as E
from seg_general_eval_score import comparison


def fixture(work):
    sources = work / "sources"
    sources.mkdir()
    runs = []
    for index in range(4):
        pages = []
        for page in range(6):
            name = f"private-source-{index}-{page}.jpg"
            photo = Image.new("RGB", (620, 860), "#f9f1dc")
            draw = ImageDraw.Draw(photo)
            draw.rectangle((35, 30, 580, 50), fill="#315e3b")
            draw.text((50, 75), "Pine Hill Reading Room", fill="#28352d", font_size=38)
            rows = ("Minutes of the garden committee", "12 May 1954",
                    "The members met at the library.", "They agreed to plant six elms",
                    "and repair the path in October.", "A second discussion will follow.")
            for line, text in enumerate(rows):
                draw.text((50, 175 + 55 * line), text, fill="#2b302c", font_size=27)
            draw.text((50, 760), f"Invented photograph {index + 1}-{page + 1}", fill="#39443d", font_size=25)
            exif = photo.getexif()
            exif[270] = "private source metadata sentinel"
            if page == 1:
                photo = photo.rotate(90, expand=True)
            elif page == 2:
                photo = photo.rotate(90, expand=True)
                exif[274] = 6
            photo.save(sources / name, exif=exif)
            pages.append({"file": name, "turn": 90 if page == 1 else 0})
        runs.append({"run": f"private-run-{index}", "collection": f"private-collection-{index // 2}",
                     "material": f"private-kind-{index % 2}", "first": (index % 2) * 10 + 1, "pages": pages})
    return {"seed": 117, "readers": [f"private-reader-{i}" for i in range(4)],
            "adjudicator": "private-adjudicator", "near_duplicate_check": "Invented independent pages.",
            "builds": dict(zip(E.ARMS, ("1" * 64, "2" * 64))), "review_protocol": "3" * 64,
            "exclusions": {key: {"aliases": [], "hashes": []} for key in ("training", "screen", "pilot")},
            "runs": runs}


def predictions(panel):
    count = sum(len(run["gaps"]) for run in panel["runs"])
    return {"panel": E.digest(panel), "arms": {
        arm: {"build": panel["config"]["builds"][arm], "review_protocol": panel["config"]["review_protocol"],
              "requests": "4" * 64, "failed_windows": [0] * len(panel["runs"]),
              "gaps": [{"choice": "new" if i % 2 == 0 else "same", "check": i % 3 == 0} for i in range(count)]}
        for arm in E.ARMS}}


def answer_files(work, panel, phase, answer, mode="browser"):
    folder = work / f"{phase}-{mode}-answers"
    folder.mkdir()
    mapping = E.read(work / phase / "assignments.json")["packets"]
    for token, assignment in mapping.items():
        runs = []
        for group in assignment["runs"]:
            who = assignment["reader"]
            run = panel["runs"][group["run"]]
            runs.append({"active_ms": 17000 + 1000 * (run["roles"]["incumbent"] == who),
                         "answers": [{"choice": answer(run, gap, who), "note": f"Synthetic note {gap}"}
                                     for gap in group["gaps"]]})
        E.write(folder / f"document-review-{token}-answers.json",
                {"packet": token, "mode": mode, "updated": 0, "position": 0, "turns": {}, "runs": runs})
    return folder


class PacketTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.work = Path(temp.name).resolve()
        self.config = fixture(self.work)

    def freeze(self):
        return E.freeze(self.work, self.config, rehearsal=True)

    def test_freeze_guards_and_contiguous_sampling(self):
        with self.assertRaisesRegex(ValueError, "1,000"):
            E.freeze(self.work, self.config)
        self.assertFalse((self.work / "frozen").exists())
        self.assertFalse(list(self.work.glob(".stage-*")))
        self.config["runs"][0]["take"] = 4
        result = self.freeze()
        pages = result["runs"][0]["pages"]
        self.assertEqual([p["position"] for p in pages], list(range(pages[0]["position"], pages[0]["position"] + 4)))
        self.assertEqual(sum(len(run["gaps"]) for run in result["runs"]), 18)
        self.assertEqual(len(result["double"]), 4)
        for run in result["runs"]:
            self.assertEqual(len(set(run["roles"].values())), 4)
        for reader, order in result["correction_order"].items():
            self.assertEqual(len(order), 2)
            self.assertEqual({arm for i in order for arm in E.ARMS if result["runs"][i]["roles"][arm] == reader},
                             set(E.ARMS))

    def test_stratified_draw_reproducible_and_balanced(self):
        strata = {("a", "letters"): list(range(17)), ("a", "clippings"): list(range(17, 40)),
                  ("b", "journals"): list(range(40, 44))}
        draw = E.overlap(strata, random.Random(22))
        self.assertEqual(draw, E.overlap(strata, random.Random(22)))
        self.assertEqual(len(draw), 9)
        self.assertEqual([len(draw.intersection(gaps)) for gaps in strata.values()], [3, 5, 1])

    def test_rejects_alias_exclusion_hash_and_duplicate_run(self):
        self.config["exclusions"]["screen"]["aliases"] = ["PRIVATE Collection 0"]
        with self.assertRaisesRegex(ValueError, "Excluded collection"):
            self.freeze()
        self.config["exclusions"]["screen"]["aliases"] = []
        self.config["exclusions"]["training"]["hashes"] = [
            E.checksum(self.work / "sources" / self.config["runs"][0]["pages"][0]["file"])]
        with self.assertRaisesRegex(ValueError, "exclusion inventory"):
            self.freeze()
        self.config["exclusions"]["training"]["hashes"] = []
        self.config["runs"][1]["first"] = self.config["runs"][0]["first"]
        with self.assertRaisesRegex(ValueError, "overlap"):
            self.freeze()
        self.assertFalse((self.work / "frozen").exists())

    def test_rejects_source_symlink_escape_and_git_workspace(self):
        outside = self.work / "outside.jpg"
        path = self.work / "sources" / self.config["runs"][0]["pages"][0]["file"]
        path.rename(outside)
        path.symlink_to(outside)
        with self.assertRaisesRegex(ValueError, "Invalid scratch photo"):
            self.freeze()
        with self.assertRaisesRegex(ValueError, "outside Git"):
            E.private(Path(E.__file__).parent)

    def test_packets_are_blind_and_photos_clean_upright(self):
        panel = self.freeze()
        mapping = E.jobs(panel, "reference")
        E.stage(self.work, panel, "reference", mapping)
        self.assertEqual(sum(len(group["gaps"]) for assignment in mapping.values() for group in assignment["runs"]),
                         24)
        for token in mapping:
            with ZipFile(self.work / "reference" / f"document-review-{token}.zip") as archive:
                self.assertIsNone(archive.testzip())
                self.assertIn("00_READ_ME_FIRST.html", archive.namelist())
                self.assertIn("START_HERE.html", archive.namelist())
                spec = archive.read("support_files/assignment.js")
                self.assertNotIn(b"private-", spec)
                self.assertNotIn(b"suggestion", spec)
                for file in archive.namelist():
                    if file.endswith(".jpg"):
                        with archive.open(file) as source, Image.open(source) as photo:
                            self.assertEqual(photo.size, (620, 860))
                            self.assertFalse(photo.getexif())
                            r, g, b = photo.getpixel((310, 40))
                            self.assertGreater(g, r + 20)
                            self.assertGreater(g, b + 20)

    def test_fold_adjudicate_lock_and_score(self):
        panel = self.freeze()
        E.stage(self.work, panel, "reference", E.jobs(panel, "reference"))
        overlap = set(panel["double"])
        disputed, unsure = sorted(overlap)[:2]

        def first(run, gap, reader):
            if gap == disputed and run["roles"]["second"] == reader:
                return "same" if gap % 2 == 0 else "new"
            return "unsure" if gap == unsure else ("new" if gap % 2 == 0 else "same")

        first_returns = answer_files(self.work, panel, "reference", first)
        E.adjudicate(self.work, panel, first_returns)
        record = self.work / "adjudication"
        self.assertEqual(set(E.read(record / "evidence.json")), {str(disputed), str(unsure)})
        self.assertEqual(len(list(record.glob("*.zip"))), 1)
        decision = lambda _run, gap, _who: "unsure" if gap == unsure else ("new" if gap % 2 == 0 else "same")
        adjudicator = answer_files(self.work, panel, "adjudication", decision)
        locked = E.lock(self.work, panel, E.read(record / "reference-returns.json"), adjudicator)
        self.assertEqual(locked["agreement"], {"overlap": 4, "identical_including_unsure": 3,
                                              "both_resolved": 3, "identical_resolved": 2})
        self.assertEqual(locked["truth"][str(unsure)], "unsure")
        self.assertEqual(len(locked["originals"][str(disputed)]), 2)
        self.assertIn("Synthetic note", locked["originals"][str(disputed)][0]["note"])
        E.write(self.work / "locked.json", locked)
        evidence = predictions(panel)
        E.timed(self.work, panel, evidence)
        corrected = answer_files(self.work, panel, "timed", decision)
        report = comparison(self.work, panel, corrected, "browser")
        self.assertEqual(report["total"]["incumbent"]["before"]["gaps"], 20)
        self.assertEqual(report["changes"]["exact_gain"], 0)
        self.assertGreater(report["changes"]["minutes_saved_per_1000"], 0)
        self.assertFalse(report["criteria"]["processor_timing"])
        with self.assertRaisesRegex(ValueError, "different packet or review mode"):
            comparison(self.work, panel, corrected, "processor")
        native = answer_files(self.work, panel, "timed", decision, mode="processor")
        native_report = comparison(self.work, panel, native, "processor")
        self.assertTrue(native_report["criteria"]["processor_timing"])
        self.assertFalse(native_report["criteria"]["final_panel"])
        locked["truth"][str(unsure)] = "same"
        (self.work / "locked.json").write_bytes(E.encoded(locked))
        with self.assertRaisesRegex(ValueError, "locked truth has changed"):
            comparison(self.work, panel, corrected, "browser")

    def test_full_agreement_needs_no_adjudicator_packet(self):
        panel = self.freeze()
        E.stage(self.work, panel, "reference", E.jobs(panel, "reference"))
        returns = answer_files(self.work, panel, "reference", lambda *_: "new")
        E.adjudicate(self.work, panel, returns)
        record = self.work / "adjudication"
        self.assertFalse(list(record.glob("*.zip")))
        locked = E.lock(self.work, panel, E.read(record / "reference-returns.json"), None)
        self.assertEqual(locked["rulings"], {})
        self.assertEqual(locked["agreement"]["identical_resolved"], len(panel["double"]))

    def test_rejects_incomplete_mismatched_and_duplicate_returns(self):
        panel = self.freeze()
        E.stage(self.work, panel, "reference", E.jobs(panel, "reference"))
        folder = answer_files(self.work, panel, "reference", lambda *_: "new")
        result = next(folder.glob("*.json"))
        original = result.read_text()
        value = json.loads(original)
        value["runs"][0]["answers"][0]["choice"] = None
        result.write_text(json.dumps(value))
        with self.assertRaisesRegex(ValueError, "needs a choice"):
            E.adjudicate(self.work, panel, folder)
        value = json.loads(original)
        value["packet"] = "wrong"
        result.write_text(json.dumps(value))
        with self.assertRaisesRegex(ValueError, "different packet"):
            E.adjudicate(self.work, panel, folder)
        result.write_text(original.replace('"packet":', '"packet":"duplicate","packet":'))
        with self.assertRaisesRegex(ValueError, "Duplicate key"):
            E.adjudicate(self.work, panel, folder)
        result.unlink()
        with self.assertRaisesRegex(ValueError, "exactly the assigned"):
            E.adjudicate(self.work, panel, folder)
        self.assertFalse((self.work / "adjudication").exists())

    def test_prediction_parity_and_lock_enforced(self):
        panel = self.freeze()
        evidence = predictions(panel)
        with self.assertRaises(FileNotFoundError):
            E.timed(self.work, panel, evidence)
        for field, value, message in [
            ("build", "f" * 64, "frozen build"),
            ("requests", "f" * 64, "identical windows"),
            ("review_protocol", "f" * 64, "review protocol"),
            ("gaps", [], "every frozen pair"),
        ]:
            bad = deepcopy(evidence)
            bad["arms"]["challenger"][field] = value
            with self.assertRaisesRegex(ValueError, message):
                E.validate_predictions(panel, bad)
        bad = deepcopy(evidence)
        bad["arms"]["incumbent"]["gaps"][1]["choice"] = None
        with self.assertRaisesRegex(ValueError, "every frozen pair"):
            E.validate_predictions(panel, bad)
        E.validate_predictions(panel, evidence)

    def test_cli_creates_private_artifacts_without_overwriting(self):
        E.write(self.work / "inputs.json", self.config)
        command = [sys.executable, str(E.__file__), "--work", str(self.work)]
        subprocess.run([*command, "freeze", "--rehearsal"], check=True)
        subprocess.run([*command, "reference"], check=True)
        frozen = self.work / "frozen" / "panel.json"
        self.assertEqual(frozen.stat().st_mode & 0o777, 0o600)
        prior = frozen.read_bytes()
        result = subprocess.run([*command, "freeze", "--rehearsal"], capture_output=True, check=False)
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(prior, frozen.read_bytes())
