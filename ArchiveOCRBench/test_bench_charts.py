"""Tests for ArchiveOCRBench tag-subset charts (W49.bench-more-kinds), NewsBench chart, and seg checking chart."""
import csv
import json
import unittest
from pathlib import Path

import build

ROOT = Path(__file__).resolve().parent


class BenchChartsTests(unittest.TestCase):
    def test_tag_subset_charts_cover_clippings_tables_and_table_forms_without_mixed(self):
        d = json.loads((ROOT / "data" / "panel-data.json").read_text())
        by_key = {c["key"]: c for c in d["tag_charts"]}
        self.assertEqual(list(by_key.keys()), ["clippings", "tables", "table_form"])
        self.assertNotIn("mixed", by_key)
        self.assertEqual(by_key["clippings"]["n"], 13)
        self.assertEqual(by_key["tables"]["n"], 12)
        self.assertEqual(by_key["table_form"]["n"], 4)

        # Clippings and tables include all 65 whole-page routes + 17 crop arms (12 open + 2 gateway + 3 layout-photo).
        self.assertEqual(len(by_key["clippings"]["scores"]), 82)
        self.assertEqual(len(by_key["tables"]["scores"]), 82)
        # Table forms covers all 65 whole-page routes (OCRia-1 added by W46.eval-new-models).
        self.assertEqual(len(by_key["table_form"]["scores"]), 65)
        for chart in d["charts"] + d["tag_charts"]:
            for route in ("deepseek-ocr-2", "mineru25-pro", "owner-tess-raw", "owner-tess-contrast"):
                self.assertEqual(chart["scores"][route][2], chart["n"])

        # Cross-check cloud panel scores against ocr-panel-cloud-groups.csv directly.
        with build.CLOUD_CSV.open(newline="") as f:
            cloud = {(r["route"], r["attribute"], r["value"]): r for r in csv.DictReader(f)}
        for key, attr in (("clippings", "clippings_tag"), ("tables", "tables_tag"), ("table_form", "table_form")):
            c = by_key[key]
            for (rid, a, v), row in cloud.items():
                if a == attr and v == "yes" and rid in c["scores"]:
                    self.assertAlmostEqual(c["scores"][rid][0], round(100 * float(row["nes"]), 2), places=2)
                    self.assertEqual(c["scores"][rid][1], int(row["ok"]))
                    self.assertEqual(c["scores"][rid][2], int(row["n"]))

        # OpenRouter-priced FarmShare runs carry subset-specific prices.
        self.assertIn("qwen3.6-27b-farmshare", by_key["clippings"]["prices"])
        self.assertGreater(by_key["clippings"]["prices"]["qwen3.6-27b-farmshare"]["std"], 0)
        # table_only runs also receive subset scores.
        for e in d["table_only"]:
            for key in ("clippings", "tables", "table_form"):
                self.assertIn(key, e["scores"])

    def test_template_handles_subset_charts_safely(self):
        html = (ROOT / "site" / "index.html").read_text()
        self.assertIn("DATA.tag_charts", html)
        self.assertIn('"clippings"', html)
        self.assertIn('"tables"', html)
        self.assertIn('"table_form"', html)

    def test_newsbench_chart_renders_all_measured_and_reference_rows(self):
        d = json.loads((ROOT / "data" / "panel-data.json").read_text())
        self.assertEqual(len(d["farmshare"]["news"]), 7)
        self.assertEqual(len(d["farmshare"]["news_reference"]), 5)
        for row in d["farmshare"]["news"] + d["farmshare"]["news_reference"]:
            for metric in ("overall", "broadsheet", "page"):
                self.assertGreater(row[metric], 0)
                self.assertLessEqual(row[metric], 1.0)
        html = (ROOT / "site" / "index.html").read_text()
        self.assertIn('id="fs-news-chart"', html)
        self.assertIn("renderNews()", html)

    def test_segmentation_checking_chart_covers_all_routes_and_identifies_shared_points(self):
        d = json.loads((ROOT / "data" / "panel-data.json").read_text())
        seg = d["segmentation"]
        self.assertEqual(len(seg), 15)
        groups = {}
        for row in seg:
            self.assertIsNotNone(row["checks"])
            self.assertIsNotNone(row["after"])
            key = (round(row["checks"], 1), round(row["after"], 1))
            groups.setdefault(key, []).append(row["name"])
        self.assertIn("Claude only", groups[(10.2, 98.5)])
        options = json.loads((build.RESULTS / "options.json").read_text())
        for row in options["approaches"]:
            if row["id"] in ("openai", "mix"):
                figures = row["figures"]["test"]
                key = (round(figures["flagged_per_100_pages"], 1), round(100 * figures["pages_exact_after_review"], 1))
                self.assertIn(f"{row['label']} (gpt-6.2-sol, prompt c3)", groups[key])
        self.assertIn((86.8, 100.0), groups)
        self.assertEqual(len(groups[(86.8, 100.0)]), 3)
        html = (ROOT / "site" / "index.html").read_text()
        self.assertIn('id="seg-check-canvas"', html)
        self.assertIn("renderSegCheck()", html)

    def test_c3_teacher_results_are_reported_on_the_three_locked_boxes(self):
        data = json.loads((ROOT / "data" / "panel-data.json").read_text())
        report = json.loads((build.RESULTS / "seg-kit-c3-chatgpt.json").read_text())
        panel = data["seg_kit_c3_chatgpt"]
        self.assertEqual(panel["observed"], report["observed"])
        self.assertEqual(panel["windows"], {"Sasha": 61, "IllustratedReview": 50, "SC0122": 68})
        self.assertEqual(len(panel["observed"]), 6)
        self.assertEqual(panel["spent_usd"], 0)
        gemini_report = json.loads((build.RESULTS / "seg-kit-c3-gemini.json").read_text())
        gemini_panel = data["seg_kit_c3_gemini"]
        self.assertEqual(gemini_panel["observed"], gemini_report["observed"])
        self.assertEqual(gemini_panel["windows"], panel["windows"])
        self.assertEqual(len(gemini_panel["observed"]), 3)
        self.assertEqual(gemini_panel["spent_usd"], gemini_report["spent_usd"])
        page = (ROOT / "site" / "index.html").read_text()
        self.assertIn('id="seg-kit-c3-chatgpt"', page)
        self.assertIn("seg-kit-c3-chatgpt.md", page)
        self.assertIn("seg-kit-c3-gemini.md", page)

    def test_sealed_general_segmentation_replay_is_reported(self):
        data = json.loads((ROOT / "data" / "panel-data.json").read_text())
        report = json.loads((build.RESULTS / "seg-general-eval-ship.json").read_text())
        self.assertEqual(data["seg_general_eval_ship"], report)
        self.assertEqual(report["decision"]["default"], "shipped-c1")
        self.assertEqual(report["test_shelf_totals"]["seed-47"]["before"]["checks"], 65)
        self.assertEqual(report["cloud_replay"]["cost_usd"], 0)
        self.assertIn('id="seg-general-eval-ship"', (ROOT / "site" / "index.html").read_text())

    def test_churro_overlap_count_attached_to_gemini_and_churro_public_rows(self):
        d = json.loads((ROOT / "data" / "panel-data.json").read_text())
        ov = d["public"]["churro_overlap"]
        self.assertEqual(ov["churro_test_pages"], 1170)
        self.assertEqual(ov["bench_pages"], 895)
        self.assertEqual(ov["overlap_895"], 24)
        self.assertEqual(ov["overlap_440"], 16)
        self.assertEqual(ov["overlap_455"], 8)
        pub895 = {r["route"]: r for r in d["ocr_scorers"]["public895"]}
        self.assertIn("24/895", pub895["churro-3b"]["note"])
        self.assertIn("24/895", pub895["gemini3.7-flash-gw"]["note"])
        self.assertIn("16/440", pub895["gemini3.8-flash"]["note"])
        self.assertIn("16/440", pub895["fs-churro"]["note"])

    def test_hydrogen_public_row_keeps_subscription_provenance(self):
        data = json.loads((ROOT / "data" / "panel-data.json").read_text())
        source = json.loads(build.HYDROGEN_PUBLIC.read_text())["public_895"]
        scorers = data["ocr_scorers"]
        self.assertEqual(scorers["hydrogen_public"], source)
        row = next(r for r in scorers["public895"] if r["route"] == "Gemini 4 Hydrogen (Low)")
        self.assertEqual((row["family"], row["ok"], row["n"], row["nes"]),
                         ("Antigravity subscription", 891, 895, source["strict_nes"]))
        self.assertIsNone(row["added_rate"])
        self.assertEqual(source["paired_vs_38_on_440"]["n"], 418)

    def test_gpt_image_sweep_keeps_the_matched_dating_and_heldout_rotation_support(self):
        data = json.loads((ROOT / "data" / "panel-data.json").read_text())
        report = json.loads(build.MODEL_SWEEP_CHATGPT.read_text())
        dating = {r["arm"]: r for r in data["dating_image"]["rows"]}
        rotation = {r["id"]: r for r in data["rotation"]["rows"]}
        for model in build.SWEEP_GPT_NAMES:
            date_row = dating["w52:" + model]
            self.assertEqual(date_row["n"], 118)
            self.assertEqual(date_row["exact"], report["dating"]["image_panel"][model]["exact"])
            self.assertIn("ChatGPT plan", date_row["name"])
            rot_row = rotation["vision=paddle>" + model]
            self.assertEqual(rot_row["heldout"]["n"], 476)
            self.assertEqual(rot_row["heldout"], report["rotation"]["routes"][model]["bench"]["heldout"])
            self.assertIsNone(rot_row["owner96"])

    def test_note_link_pilot_keeps_all_arms_on_the_same_frozen_support(self):
        data = json.loads((ROOT / "data" / "panel-data.json").read_text())
        report = json.loads((build.RESULTS / "gpt-note-link-vlm-pilot.json").read_text())
        pilot = data["note_link_vlm_pilot"]
        self.assertEqual(pilot, report)
        self.assertEqual(set(pilot["arms"]), {"gpt-6.2-astra", "gpt-6.1-terra", "gemini-4-neon-low"})
        for arm in pilot["arms"].values():
            for cohort, support in (("pooled", (81, 144)), ("backmatter_endnotes", (34, 84))):
                row = arm["groups"][cohort]
                self.assertEqual((row["pages"], row["gt"]), support)
        self.assertEqual(len(pilot["paired"]), 3)
        self.assertEqual(pilot["spent_usd"], 0)
        html = (ROOT / "site" / "index.html").read_text()
        self.assertIn('id="note-link-vlm-pilot"', html)
        self.assertIn("DATA.note_link_vlm_pilot", html)

    def test_gpt_ocr_uses_a_separate_matched_sample(self):
        data = json.loads((ROOT / "data" / "panel-data.json").read_text())
        report = json.loads(build.GPT_OCR_ASTRA_TERRA.read_text())
        self.assertEqual(data["gpt_ocr_astra_terra"], report)
        self.assertEqual(report["additional_charges_usd"], 0)
        self.assertEqual(report["effort"], "low")
        self.assertEqual(set(report["models"]), {"gpt-6.2-astra", "gpt-6.1-terra", "gpt-6.2-sol", "gemini-3.7-flash"})
        for cohort, count in (("96", 96), ("owner95", 95), ("895", 150)):
            results = report["sets"][cohort]
            self.assertEqual({r["attempted"] for r in results["routes"].values()}, {count})
            self.assertEqual(len(results["pairs"]), 5)
            self.assertEqual({p["strict"]["n"] for p in results["pairs"]}, {count})
        strata = report["sets"]["895"]["groups"]
        self.assertEqual(len(strata), 15)
        self.assertEqual({r["attempted"] for s in strata.values() for r in s.values()}, {10})
        historical = data["gpt_subscription_ocr"]["sets"]
        for cohort in ("96", "895"):
            for arm, model in (("gpt", "gpt-6.2-sol"), ("gemini", "gemini-3.7-flash")):
                row = report["sets"][cohort]["routes"][model]
                for metric in ("answered", "strict_nes", "answered_nes"):
                    self.assertAlmostEqual(row[metric], historical[cohort][arm][metric])
        page = (ROOT / "site" / "index.html").read_text()
        self.assertIn('id="gpt-subscription-pair-rows"', page)
        self.assertIn("gpt-ocr-astra-terra.md", page)

    def test_family_rerun_keeps_the_matched_crop_route_out_of_the_whole_page_sweep(self):
        d = json.loads((ROOT / "data" / "panel-data.json").read_text())
        sweep = d["public"]["open_sweep"]
        self.assertNotIn("deepseek-ocr-2", sweep["routes"])
        mineru = next(row for row in sweep["rows"] if (row["route"], row["subset"], row["stratum"])
                      == ("mineru25-pro", "full895", "L9"))
        self.assertEqual((mineru["ok"], mineru["n"]), (15, 15))
        self.assertAlmostEqual(100 * mineru["nes"], 96.80, places=2)
        assert_news = d["family_rerun"]["newspapers"]
        self.assertEqual([assert_news["deepseek-ocr-2"][arm]["n"] for arm in
                          ("newspapers", "app-regions", "whole-fallback")], [15, 14, 1])
        self.assertAlmostEqual(100 * assert_news["paddle-app-crops-bf16"]["newspapers"]["nes"], 61.65, places=2)
        self.assertEqual(assert_news["paddle-app-crops-bf16"]["whole-fallback"]["outcomes"], {"cap": 1})


if __name__ == "__main__":
    unittest.main()
