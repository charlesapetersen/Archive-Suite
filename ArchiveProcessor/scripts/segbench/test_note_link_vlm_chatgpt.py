from dataclasses import replace
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import AsyncMock, patch

import note_link_vlm_chatgpt as run
import note_link_vlm_chatgpt_score as score


class FrozenInputs(unittest.TestCase):
    def test_freeze_uses_only_the_selected_pages(self):
        with TemporaryDirectory() as folder:
            root = Path(folder)
            manifest, hashes = [], {}
            for work, count in run.PAGE_COUNTS.items():
                directory = root / work
                directory.mkdir()
                indices = list(range(1, 2 * count, 2))
                manifest.append({"key": work, "sampled_pages": indices, "total_pages": 2 * count})
                for index in indices:
                    stem = f"p{index:04d}"
                    (directory / f"{stem}.jpg").write_bytes(b"page")
                    hashes[f"{work}/{stem}"] = "frozen truth checksum"
            freeze = root / "freeze.json"
            freeze.write_text(json.dumps({"manifest": manifest, "hashes": hashes}))
            self.assertEqual(len(run.frozen_pages(freeze, root)), 81)
            manifest[0]["sampled_pages"][-1] = manifest[0]["sampled_pages"][0]
            freeze.write_text(json.dumps({"manifest": manifest, "hashes": hashes}))
            with self.assertRaisesRegex(ValueError, "page selection"):
                run.frozen_pages(freeze, root)

    def test_identity_binds_cached_reply_to_model_effort_image_and_prompt(self):
        with TemporaryDirectory() as folder:
            root = Path(folder)
            image = root / "p0000.jpg"
            image.write_bytes(b"page")
            page = run.Page("work", 0, image, run.sha256(b"page"), "truth checksum")
            astra, terra = run.MODELS
            run.save(root, page, astra, {"text": "[]", "finish": "completed"})
            self.assertEqual(run.cached(root, page, astra)["text"], "[]")
            self.assertIsNone(run.cached(root, page, terra))
            for field in ("PROMPT", "EFFORT"):
                with patch.object(run, field, "changed"), self.assertRaisesRegex(ValueError, "cached GPT reply"):
                    run.cached(root, page, astra)
            with self.assertRaisesRegex(ValueError, "cached GPT reply"):
                run.cached(root, replace(page, image_hash="changed"), astra)
            image.write_bytes(b"changed")
            with self.assertRaisesRegex(ValueError, "image changed"):
                run.page_input(page)

    def test_incomplete_arms_cannot_be_reported(self):
        with TemporaryDirectory() as folder, self.assertRaisesRegex(ValueError, "1 replies pending"):
            score.load_arms(Path(folder), [run.Page("work", 0, Path("image"), "image", "truth")], run.MODELS)


class IncludedUsage(unittest.IsolatedAsyncioTestCase):
    async def test_refuses_when_included_usage_is_unconfirmed_or_credits_are_available(self):
        client = run.subscription.Codex()
        rates = {"primary": {"usedPercent": 20}, "credits": {"hasCredits": False, "unlimited": False}}
        result = {"rateLimits": rates, "ordinaryUsageAllowed": True}
        client.rpc = AsyncMock(return_value=result)
        await client.check_usage(included_only=True)
        for allowed in (False, None):
            result["ordinaryUsageAllowed"] = allowed
            with self.assertRaises(run.subscription.CollectionStopped):
                await client.check_usage(included_only=True)
        result["ordinaryUsageAllowed"] = True
        rates["credits"]["hasCredits"] = True
        with self.assertRaisesRegex(run.subscription.CollectionStopped, "credits balance"):
            await client.check_usage(included_only=True)


class ReplayAndScoring(unittest.TestCase):
    def test_exact_schema_and_empty_reply(self):
        self.assertEqual(score.markers("[]"), [])
        good = {"label": "¹", "box_2d": [0, 2, 3, 1000]}
        self.assertEqual(score.markers(json.dumps([good])), [{**good, "label": "1"}])
        invalid = ["```json\n[]\n```", "{}", "[1]"]
        invalid += [json.dumps([{**good, **change}]) for change in (
            {"label": "quoted book text"}, {"extra": "text"}, {"label": 1}, {"label": "1000"},
            {"box_2d": [True, 2, 3, 4]}, {"box_2d": [1.2, 2, 3, 4]},
            {"box_2d": [3, 2, 3, 4]}, {"box_2d": [-1, 2, 3, 4]}, {"box_2d": [1, 2, 3, 1001]},
        )]
        for text in invalid:
            with self.subTest(text=text):
                self.assertIsNone(score.markers(text))

    def test_replay_replaces_only_sampled_markers_and_keeps_vision_context(self):
        pages = [{"index": i, "lines": [], "rules": [0.6]} for i in range(3)]
        vision = {i: {"markers": ["vision"], "raised_labels": ["raised"]} for i in range(3)}
        detected = [{"label": "7", "box_2d": [125, 250, 250, 500]}]
        prepared = score.replay_pages(pages, vision, {0: detected, 1: []})
        self.assertEqual(prepared[0]["markers"], [{"label": "7", "box": {"x": 0.25, "y": 0.125, "w": 0.25, "h": 0.125}}])
        self.assertEqual(prepared[1]["markers"], [])
        self.assertEqual(prepared[2]["markers"], ["vision"])
        self.assertEqual(prepared[0]["raised_labels"], ["raised"])
        self.assertEqual(prepared[0]["rules"], [0.6])
        with self.assertRaisesRegex(ValueError, "missing required"):
            score.replay_pages(pages, vision, {4: []})

    def test_repeated_labels_and_destination_types_are_matched_by_count(self):
        truth = [{"label": "1", "has_same_page_note": True}, {"label": "1", "has_same_page_note": False}]
        row = score.score_page(truth, [{"label": "1"}, {"label": "5"}], [True, True, False, False])
        self.assertEqual((row["matched_markers"], row["correct_links"], row["wrong_links"]), (1, 2, 2))
        self.assertEqual(score.score_page([], [], [False])["wrong_links"], 1)

    def test_paired_difference_weights_markers_and_keeps_empty_pages(self):
        expected = [{"label": "1", "has_same_page_note": True}]
        one = score.score_page(expected, [{"label": "1"}], [True])
        two = score.score_page(expected * 2, [], [])
        empty = score.score_page([], [], [False])
        result = score.paired([one, two, empty], [score.score_page(expected, [], []), two, empty], [[0, 1], [2]])
        self.assertEqual(result["matched_markers"]["delta_pp"], 33.33)
        self.assertEqual(result["correct_links"]["page_wins_ties_losses"], [1, 2, 0])
        self.assertEqual(result["wrong_links_delta"], 0)
