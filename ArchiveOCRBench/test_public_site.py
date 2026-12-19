"""Verify the public projection, build freshness and rendered privacy boundary."""

import copy
from html.parser import HTMLParser
import json
from pathlib import Path
import re
import subprocess
import sys
import unittest

import public_export


HERE = Path(__file__).resolve().parent
PRIVATE_MARKERS = (
    "stanford", "farmshare", "sherlock", "stanton", "rg 165", "rg165", "sc0122", "sasha",
    "illustrated review", "shils", "deaver", "herrnstein", "spcex6zg", "b78dwr9g", "ubsmgh6j",
    "the owner", "p081", "segbench-results", "claude:viewport-fit-sides", "chatgpt subscription",
    "charlesapetersen/archive-suite/blob", "data:image/", "this mac",
)
REQUIRED_KEYS = {
    "summary", "routes", "charts", "tag_charts", "headline", "rerun_noise", "mac_local",
    "gpu_throughput", "newsbench", "public_corpus", "difficulty", "practical_lessons",
    "segmentation", "handwriting_dating", "methodology",
}


class PublicHTML(HTMLParser):
    def __init__(self, page):
        super().__init__()
        self.in_payload = False
        self.json_chunks = []
        self.external_assets = []
        self.by_id = {}
        self.feed(page)

    def handle_starttag(self, tag, attrs):
        attrs = dict(attrs)
        if "id" in attrs:
            self.by_id[attrs["id"]] = (tag, attrs)
        if tag == "script" and attrs.get("id") == "public-data":
            self.in_payload = attrs.get("type") == "application/json"
        if "src" in attrs or (tag == "link" and attrs.get("rel") == "stylesheet"):
            self.external_assets.append(attrs)

    def handle_data(self, data):
        if self.in_payload:
            self.json_chunks.append(data)

    def handle_endtag(self, tag):
        if tag == "script":
            self.in_payload = False


class PublicPageTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.html = (HERE / "public" / "index.html").read_text()
        cls.parsed = PublicHTML(cls.html)
        cls.public = json.loads("".join(cls.parsed.json_chunks))
        cls.global_html = (HERE / "public" / "global.html").read_text()
        cls.global_parsed = PublicHTML(cls.global_html)
        cls.global_public = json.loads("".join(cls.global_parsed.json_chunks))
        cls.collections_html = (HERE / "public" / "collections.html").read_text()
        cls.collections_parsed = PublicHTML(cls.collections_html)
        cls.collections_public = json.loads("".join(cls.collections_parsed.json_chunks))
        cls.appendix_html = (HERE / "public" / "appendix.html").read_text()
        cls.appendix_parsed = PublicHTML(cls.appendix_html)
        cls.appendix_public = json.loads("".join(cls.appendix_parsed.json_chunks))
        cls.internal = json.loads((HERE / "data" / "panel-data.json").read_text())

    def test_build_check(self):
        result = subprocess.run(
            [sys.executable, str(HERE / "build.py"), "--check"],
            cwd=HERE.parent, text=True, capture_output=True, timeout=180,
        )
        # Generated outputs are committed apart from their sources; stale here means the rebuild has not run yet.
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr
                         + " (python3 ArchiveOCRBench/rebuild_generated.py publishes the rebuilt outputs)")

    def test_payload_matches_live_projection(self):
        self.assertTrue(REQUIRED_KEYS <= self.public.keys())
        self.assertEqual(self.public, public_export.build_public_payload(self.internal))
        self.assertEqual(self.parsed.external_assets, [])
        self.assertEqual(self.global_parsed.external_assets, [])
        self.assertEqual(self.appendix_parsed.external_assets, [])
        self.assertEqual(self.global_public, self.public)
        self.assertEqual(self.collections_public, self.public)
        self.assertEqual(self.appendix_public, self.public)
        self.assertIn("Chart.js v4.4.1", self.html)
        self.assertIn("Chart.js v4.4.1", self.global_html)
        self.assertIn("Chart.js v4.4.1", self.collections_html)
        self.assertIn("Chart.js v4.4.1", self.appendix_html)
        self.assertEqual(self.html.count("data:font/woff2;base64,"), 3)
        for family in ("Bitter", '"Source Sans 3"', '"JetBrains Mono"'):
            self.assertIn(f'@font-face {{ font-family: {family}; src: url("data:font/woff2;base64,', self.html)

    def test_extension_coverage_exports_only_counts_and_categories(self):
        public = {"strata": {"N5": {"pages": 40, "reference_pages": 0, "script": "Hans"}},
                  "extension_coverage": [{"stratum": "E13", "language": "Japanese", "script": "Jpan",
                                          "era": "19th century", "kind": "manuscript", "pages": 40,
                                          "truth": "raw transcription", "image_sha256": "a" * 64}]}
        got = public_export.public_corpus(public, {}, {}, {})
        self.assertEqual(got["pages"], 40)
        self.assertEqual(got["extension_coverage"], [
            {"stratum": "E13", "language": "Japanese", "script": "Japanese", "era": "19th century",
             "kind": "manuscript", "pages": 40},
        ])
        self.assertNotIn("extension-coverage", self.collections_html)

    def test_refusals_report_answered_accuracy_with_completion_gate(self):
        items = {i["id"]: i for i in self.global_public["public_corpus"]["world_era"]["items"]}
        l20 = items["L20"]["best_cloud"]
        self.assertEqual((l20["nes"], l20["nes_strict"], l20["refused_pages"], l20["pages_scored"]), (99.77, 89.79, 2, 20))
        l21 = next(d for d in items["L21"]["score_details"]["cloud"] if d.get("metric") == "answered")
        self.assertEqual((l21["nes"], l21["refused_pages"], l21["pages_scored"]), (91.77, 19, 40))
        self.assertLess(l21["completion"], 0.9)
        self.assertNotEqual(items["L21"]["best_cloud"]["reader"], l21["reader"])  # <90% completion: not eligible

    def test_extension_scores_export_only_summary_figures(self):
        public = {"strata": {}, "extension_scores": [
            {"stratum": "E13", "reader": "Apple Vision", "setting": "Japanese named", "pages": 40, "with_text": 23,
             "nes": 0.0029, "word_f1": 0.0037, "chars_read": 61, "truth_chars": 15347, "terms_found": 0,
             "terms": 4, "text": "raw reading"}]}
        got = public_export.public_corpus(public, {}, {}, {})
        self.assertEqual(got["extension_scores"], [
            {"stratum": "E13", "reader": "Apple Vision", "setting": "Japanese named", "pages": 40, "with_text": 23,
             "nes": 0.0029, "chars_read": 61, "truth_chars": 15347, "terms_found": 0, "terms": 4},
        ])
        self.assertNotIn("extension-scores", self.collections_html)

    def test_canonical_routes_and_exact_chart_scores_and_prices(self):
        prefixes = ("enh-", "dewarp-", "regions-", "layout-photo-", "colour-", "gw-regions-")
        selected = {
            row["id"]: row for row in self.internal["routes"]
            if not row["id"].startswith(prefixes) and row["id"] != "owner-tess-contrast"
        }
        ids = {rid: public_export.public_route_id(rid) for rid in selected}
        public = {row["id"]: row for row in self.public["routes"]}
        self.assertEqual(set(public), set(ids.values()))
        self.assertEqual(len(public), len(selected))
        self.assertEqual(self.public["summary"]["canonical_routes"], len(selected))
        self.assertEqual({row["key"] for row in self.public["charts"]},
                         {"overall", "typewritten", "printed", "handwritten"})
        self.assertEqual({row["key"] for row in self.public["tag_charts"]},
                         {"clippings", "tables", "table_form"})
        for rid, source in selected.items():
            published = public[ids[rid]]
            if source.get("free_cluster"):
                self.assertEqual(published["panel"], "cluster")
                continue
            for price in ("std", "batch"):
                self.assertEqual(published[price], source[price])
        for group in ("charts", "tag_charts"):
            source_charts = {chart["key"]: chart for chart in self.internal[group]}
            for chart in self.public[group]:
                source = source_charts[chart["key"]]
                with self.subTest(chart=chart["key"]):
                    self.assertEqual(chart["scores"], {
                        ids[rid]: cell for rid, cell in source["scores"].items() if rid in ids
                    })
                    prices = {ids[rid]: cell for rid, cell in source.get("prices", {}).items() if rid in ids}
                    for key in chart["scores"]:
                        if public[key]["panel"] == "cluster":
                            prices[key] = {"std": public[key]["std"], "batch": None}
                    self.assertEqual(chart["prices"], prices)
        expected_headline = {
            ids[row["id"]]: row for row in self.internal["headline"]["rows"] if row["id"] in ids
        }
        self.assertEqual({row["id"] for row in self.public["headline"]["rows"]}, expected_headline.keys())
        for row in self.public["headline"]["rows"]:
            self.assertEqual(row["strict"], expected_headline[row["id"]]["strict"])
        self.assertEqual(self.public["headline"]["scorable_pages"],
                         max(row["pages"] for row in expected_headline.values()))

    def test_gpu_costs_follow_measured_time_and_only_mac_readers_are_free(self):
        routes = {row["id"]: row for row in self.public["routes"]}
        self.assertEqual(len({row["name"] for row in routes.values()}), len(routes))
        for rid, row in routes.items():
            with self.subTest(reader=rid):
                hours = row.get("gpu_hours_per_100k")
                if hours is not None:
                    self.assertGreater(row["std"], 0)
                if row["panel"] == "cluster" and hours is not None:
                    self.assertEqual(row["std"], max(0.01, round(hours / 100 * 1.20, 2)))
                    self.assertTrue(row["price_estimated"])
                    self.assertEqual(row["price_basis"], "Est. Colab / rented GPU ($1.20/GPU-hr)")
                    self.assertIsNone(row["batch"])
                self.assertEqual(row["std"] == 0, row["panel"] == "mac")
        original = self.internal["farmshare"]["truth"]
        for row, source in zip(self.public["gpu_throughput"], original, strict=True):
            hours, price = source.get("gpu_hours_100k"), source.get("usd_1000")
            if price is None and hours is not None:
                self.assertEqual(row["usd_1000"], max(0.01, round(hours / 100 * 1.20, 2)))
                self.assertTrue(row["price_estimated"])
            else:
                self.assertEqual(row["usd_1000"], price)
                self.assertFalse(row["price_estimated"])

    def test_benchmark_panes_have_separate_named_tabs_and_shared_methods(self):
        # Four scholarly companion pages: the two focused studies, the collection comparison, and the appendix.
        for label, html, parsed in (("index.html", self.html, self.parsed),
                                    ("global.html", self.global_html, self.global_parsed),
                                    ("collections.html", self.collections_html, self.collections_parsed),
                                    ("appendix.html", self.appendix_html, self.appendix_parsed)):
            with self.subTest(page=label):
                self.assertNotIn('class="kpis"', html)
                self.assertNotIn("renderKPIs", html)
                self.assertEqual(parsed.by_id["methodology"][0], "footer")
                self.assertIn("Methodology &amp; Honest Limitations", html)
                self.assertNotRegex(html, r"Strict NES|Answered-only NES|Cluster-only weights")
        self.assertIn('href="global.html"', self.html)
        self.assertIn('href="collections.html"', self.html)
        self.assertIn('href="appendix.html"', self.html)
        self.assertIn('href="index.html"', self.global_html)
        self.assertIn('href="collections.html"', self.global_html)
        self.assertIn('href="appendix.html"', self.global_html)
        self.assertIn('href="index.html"', self.appendix_html)
        self.assertIn('href="global.html"', self.appendix_html)
        self.assertIn('href="collections.html"', self.appendix_html)
        self.assertIn('href="global.html"', self.collections_html)
        self.assertIn('href="appendix.html"', self.collections_html)
        self.assertNotIn("checked", self.parsed.by_id["show-lower"][1])
        world_era = self.global_public["public_corpus"]["world_era"]
        self.assertIsNotNone(world_era)
        self.assertGreaterEqual(len(world_era["regions"]), 5)
        self.assertEqual([e["id"] for e in world_era["eras"]], ["pre0", "0_1000", "1000_1500", "1500_1750", "1750_1900", "1900_present"])
        self.assertGreaterEqual(len(world_era["media"]), 5)
        self.assertEqual(world_era["summary"]["frozen_pages"], 895)
        self.assertGreaterEqual(world_era["summary"]["extension_pages"], 1_400)
        self.assertEqual(world_era["summary"]["total_pages"],
                         world_era["summary"]["frozen_pages"] + world_era["summary"]["extension_pages"])
        self.assertEqual(world_era["summary"]["total_pages"] - world_era["summary"]["captured_pages"], 5)
        self.assertIn("world-era-corpus-total", self.global_parsed.by_id)
        self.assertEqual(world_era["summary"]["extension_pages"],
                         sum(row["pages"] for row in self.global_public["public_corpus"]["extension_coverage"]))
        self.assertTrue(all(row["pages"] > 0 for row in world_era["items"]))
        self.assertNotIn("Open gaps only", self.global_html)
        self.assertTrue(any(row["corpus"] == "extension" and row["pages"] > 0 for row in world_era["items"]))
        e1 = next(row for row in world_era["items"] if row["id"] == "E1")
        self.assertEqual((e1["pages"], e1["era"], e1["medium"]), (40, "1500_1750", "print"))
        self.assertIn("trade pamphlets", e1["place"])
        e1_sol, = (row for row in self.global_public["public_corpus"]["extension_scores"]
                   if row["stratum"] == "E1" and "GPT-6.2 Sol" in row["reader"])
        e1_hydrogen, = (row for row in self.global_public["public_corpus"]["extension_scores"]
                        if row["stratum"] == "E1" and "Gemini 4 Hydrogen" in row["reader"])
        self.assertEqual(e1_sol["pages"], 40)
        self.assertEqual(e1_hydrogen["pages"], 40)
        self.assertEqual(e1["best_cloud"]["nes"], round(100 * max(e1_sol["nes"], e1_hydrogen["nes"]), 2))
        self.assertIsNone(e1["best_local"])
        urdu = next(row for row in world_era["items"] if row["id"] == "N10")
        self.assertEqual((urdu["pages"], urdu["era"], urdu["medium"], urdu["countries"]),
                         (40, "1750_1900", "print", ["PK", "IN"]))
        self.assertIn("Hyderabad", urdu["place"])
        urdu_sol, = (row for row in self.global_public["public_corpus"]["extension_scores"]
                     if row["stratum"] == "N10" and "GPT-6.2 Sol" in row["reader"])
        urdu_hydrogen, = (row for row in self.global_public["public_corpus"]["extension_scores"]
                          if row["stratum"] == "N10" and "Gemini 4 Hydrogen" in row["reader"])
        urdu_vision, = (row for row in self.global_public["public_corpus"]["extension_scores"]
                        if row["stratum"] == "N10" and row["reader"] == "Apple Vision")
        self.assertEqual((urdu_sol["pages"], urdu_sol["setting"]),
                         (40, "Historical Urdu Nastaliq main text prompt, low effort"))
        self.assertEqual(urdu_hydrogen["pages"], 40)
        self.assertGreaterEqual(urdu["best_cloud"]["nes"], round(100 * urdu_sol["nes"], 2))
        self.assertEqual(urdu["best_cloud"]["nes"], round(100 * max(urdu_sol["nes"], urdu_hydrogen["nes"]), 2))
        self.assertEqual(urdu_vision["pages"], 40)
        self.assertEqual(urdu["best_local"]["reader"], "Apple Vision")
        self.assertEqual(urdu["best_local"]["nes"], round(100 * urdu_vision["nes"], 2))
        earthquake = next(row for row in world_era["items"] if row["id"] == "E13")
        self.assertEqual((earthquake["pages"], earthquake["corpus"], earthquake["region"],
                          earthquake["era"], earthquake["medium"], earthquake["countries"]),
                         (40, "extension", "east_asia", "1750_1900", "handwriting", ["JP"]))
        self.assertIn("Edo", earthquake["place"])
        earthquake_coverage = next(row for row in self.global_public["public_corpus"]["extension_coverage"]
                                   if row["stratum"] == "E13")
        self.assertEqual((earthquake_coverage["language"], earthquake_coverage["kind"],
                          earthquake_coverage["pages"]), ("Japanese", "Handwritten earthquake reports", 40))
        earthquake_sol = next(row for row in self.global_public["public_corpus"]["extension_scores"]
                              if row["stratum"] == "E13" and "GPT-6.2 Sol" in row["reader"])
        self.assertEqual(earthquake_sol["pages"], 40)
        self.assertGreaterEqual(earthquake["best_cloud"]["nes"], round(100 * earthquake_sol["nes"], 2))
        pentagon = next(row for row in world_era["items"] if row["id"] == "E15")
        self.assertEqual((pentagon["pages"], pentagon["corpus"], pentagon["era"],
                          pentagon["medium"], pentagon["countries"]),
                         (40, "extension", "1900_present", "typescript", ["US"]))
        self.assertIn("Arlington", pentagon["place"])
        pentagon_coverage = next(row for row in self.global_public["public_corpus"]["extension_coverage"]
                                 if row["stratum"] == "E15")
        self.assertEqual((pentagon_coverage["language"], pentagon_coverage["kind"],
                          pentagon_coverage["pages"]), ("English", "Declassified government typescript", 40))
        pentagon_sol = next(row for row in self.global_public["public_corpus"]["extension_scores"]
                            if row["stratum"] == "E15" and "GPT-6.2 Sol" in row["reader"])
        self.assertEqual(pentagon_sol["pages"], 40)
        self.assertEqual(pentagon["best_cloud"]["nes"], round(100 * pentagon_sol["nes"], 2))
        javanese = next(row for row in world_era["items"] if row["id"] == "N25")
        self.assertEqual((javanese["pages"], javanese["corpus"], javanese["region"],
                          javanese["era"], javanese["medium"]),
                         (40, "extension", "se_asia_other", "1900_present", "print"))
        self.assertIn("Surakarta", javanese["place"])
        editions = [row for row in self.global_public["public_corpus"]["extension_coverage"]
                    if row["stratum"] == "N25"]
        self.assertEqual(sorted((row["era"], row["language"], row["script"], row["pages"]) for row in editions),
                         [("1922", "Javanese", "Java", 21), ("1927", "Javanese", "Java", 19)])
        swahili_by_id = {row["id"]: row for row in world_era["items"] if row["languages"] == "Swahili"}
        self.assertIn("E17", swahili_by_id)
        self.assertIn("N52", swahili_by_id)
        self.assertNotIn("L11", swahili_by_id)
        swahili = swahili_by_id["E17"]
        self.assertEqual((swahili["pages"], swahili["corpus"], swahili["region"], swahili["era"],
                          swahili["medium"], swahili["countries"], swahili["place"], swahili["place_precision"]),
                         (40, "extension", "west_europe_americas", "1750_1900", "print", ["GB"], "London, United Kingdom",
                          "provenance"))
        swahili_ajami = swahili_by_id["N52"]
        self.assertEqual((swahili_ajami["pages"], swahili_ajami["corpus"], swahili_ajami["region"], swahili_ajami["era"],
                          swahili_ajami["medium"], swahili_ajami["countries"], swahili_ajami["place"], swahili_ajami["place_precision"]),
                         (40, "extension", "east_africa", "1900_present", "handwriting", ["KE"], "Mombasa, Kenya",
                          "regional_anchor"))
        swahili_coverage = {(row["stratum"], row["script"], row["pages"])
                            for row in self.global_public["public_corpus"]["extension_coverage"]
                            if row["language"] == "Swahili"}
        self.assertEqual(swahili_coverage, {("E17", "Latin", 40), ("N52", "Arabic", 40)})
        scores = self.global_public["public_corpus"]["extension_scores"]
        self.assertNotIn("L11", {row["stratum"] for row in scores})
        swahili_score = next(row for row in scores if row["stratum"] == "E17" and "GPT-6.2 Sol" in row["reader"])
        self.assertEqual((swahili_score["pages"], swahili_score["setting"]),
                         (40, "Historical Swahili body text prompt, low effort"))
        self.assertEqual(swahili["best_cloud"]["nes"], round(100 * swahili_score["nes"], 2))
        imvo = next(row for row in world_era["items"] if row["id"] == "L17")
        self.assertEqual((imvo["pages"], imvo["corpus"], imvo["region"], imvo["era"],
                          imvo["medium"], imvo["countries"], imvo["place"], imvo["place_precision"]),
                         (40, "extension", "southern_africa", "1750_1900", "newspaper", ["ZA"],
                          "Qonce, South Africa", "provenance"))
        imvo_coverage = next(row for row in self.global_public["public_corpus"]["extension_coverage"]
                             if row["stratum"] == "L17")
        self.assertEqual((imvo_coverage["language"], imvo_coverage["script"], imvo_coverage["pages"]),
                         ("isiXhosa", "Latin", 40))
        imvo_sol, = (row for row in scores if row["stratum"] == "L17" and "GPT-6.2 Sol" in row["reader"])
        imvo_vision, = (row for row in scores if row["stratum"] == "L17" and row["reader"] == "Apple Vision")
        self.assertEqual((imvo_sol["pages"], imvo_sol["setting"]),
                         (40, "isiXhosa newspaper column prompt, low effort"))
        self.assertEqual((imvo_vision["pages"], imvo_vision["with_text"]), (40, 40))
        self.assertEqual(imvo["best_cloud"]["nes"], round(100 * imvo_sol["nes"], 2))
        self.assertEqual(imvo["best_local"]["reader"], "Apple Vision")
        self.assertEqual(imvo["best_local"]["nes"], round(100 * imvo_vision["nes"], 2))
        hawaiian = next(row for row in world_era["items"] if row["id"] == "L14")
        self.assertEqual((hawaiian["pages"], hawaiian["region"], hawaiian["place"]),
                         (35, "oceania", "Honolulu, Hawaiʻi"))
        hawaiian_vision, = (row for row in scores if row["stratum"] == "L14" and row["reader"] == "Apple Vision")
        self.assertEqual((hawaiian_vision["pages"], hawaiian_vision["with_text"]), (35, 35))
        self.assertIn(("Apple Vision", round(100 * hawaiian_vision["nes"], 2)),
                      {(row["reader"], row["nes"]) for row in hawaiian["score_details"]["local"]})
        indonesian = next(row for row in world_era["items"] if row["id"] == "E16")
        self.assertEqual((indonesian["pages"], indonesian["region"], indonesian["place"]),
                         (40, "se_asia_other", "Jakarta, Indonesia (national collection)"))
        indonesian_vision, = (row for row in scores if row["stratum"] == "E16" and row["reader"] == "Apple Vision")
        self.assertEqual((indonesian_vision["pages"], indonesian_vision["with_text"]), (40, 40))
        # OvisOCR3 (32.00%) now outscores Apple Vision (15.97%) on E16, so check the rule, not a name.
        indonesian_local = {(row["reader"], row["nes"]) for row in indonesian["score_details"]["local"]}
        self.assertIn(("Apple Vision", round(100 * indonesian_vision["nes"], 2)), indonesian_local)
        self.assertEqual(indonesian["best_local"]["nes"], max(nes for _, nes in indonesian_local))
        yiddish = next(row for row in world_era["items"] if row["id"] == "E11")
        self.assertEqual((yiddish["pages"], yiddish["region"], yiddish["place"]),
                         (40, "west_europe_americas", "Amsterdam, Netherlands"))
        yiddish_vision, = (row for row in scores if row["stratum"] == "E11" and row["reader"] == "Apple Vision")
        self.assertEqual((yiddish_vision["pages"], yiddish_vision["with_text"]), (40, 40))
        self.assertIn(("Apple Vision", round(100 * yiddish_vision["nes"], 2)),
                      {(row["reader"], row["nes"]) for row in yiddish["score_details"]["local"]})
        revista = next(row for row in world_era["items"] if row["id"] == "L13")
        self.assertEqual((revista["pages"], revista["region"], revista["place"]),
                         (35, "south_america", "Buenos Aires, Argentina"))
        revista_vision, = (row for row in scores if row["stratum"] == "L13" and row["reader"] == "Apple Vision")
        self.assertEqual((revista_vision["pages"], revista_vision["with_text"]), (35, 35))
        # A Colab-run open-weight reader (CHURRO-3B) now outscores Apple Vision on L13, so check the rule, not a name.
        revista_local = {(row["reader"], row["nes"]) for row in revista["score_details"]["local"]}
        self.assertIn(("Apple Vision", round(100 * revista_vision["nes"], 2)), revista_local)
        self.assertEqual(revista["best_local"]["nes"], max(nes for _, nes in revista_local))
        gujarati_era = next(row for row in world_era["items"] if row["id"] == "N22")
        gujarati_vision, = (row for row in scores if row["stratum"] == "N22" and row["reader"] == "Apple Vision")
        self.assertEqual((gujarati_vision["pages"], gujarati_vision["with_text"]), (40, 40))
        self.assertIn(("Apple Vision", round(100 * gujarati_vision["nes"], 2)),
                      {(row["reader"], row["nes"]) for row in gujarati_era["score_details"]["local"]})
        japanese_era = next(row for row in world_era["items"] if row["id"] == "E18")
        japanese_vision = [row for row in scores if row["stratum"] == "E18" and row["reader"] == "Apple Vision"]
        self.assertEqual(sorted((row["pages"], row["with_text"]) for row in japanese_vision), [(40, 20), (40, 22)])
        self.assertTrue({("Apple Vision", round(100 * row["nes"], 2)) for row in japanese_vision}
                        <= {(row["reader"], row["nes"]) for row in japanese_era["score_details"]["local"]})
        javanese_era = next(row for row in world_era["items"] if row["id"] == "N25")
        javanese_vision, = (row for row in scores if row["stratum"] == "N25" and row["reader"] == "Apple Vision")
        self.assertEqual((javanese_vision["pages"], javanese_vision["with_text"]), (40, 39))
        self.assertIn(("Apple Vision", round(100 * javanese_vision["nes"], 2)),
                      {(row["reader"], row["nes"]) for row in javanese_era["score_details"]["local"]})
        bambarre =next(row for row in world_era["items"] if row["id"] == "L19")
        self.assertEqual((bambarre["pages"], bambarre["region"], bambarre["era"], bambarre["medium"],
                          bambarre["countries"], bambarre["place_precision"]),
                         (40, "central_africa", "1750_1900", "handwriting", ["CD"], "regional_anchor"))
        self.assertEqual(bambarre["place"], "Kabambare (Bambarre), DR Congo")
        bambarre_coverage, = (row for row in self.global_public["public_corpus"]["extension_coverage"]
                              if row["stratum"] == "L19")
        self.assertEqual((bambarre_coverage["language"], bambarre_coverage["script"],
                          bambarre_coverage["pages"]), ("English", "Latin", 40))
        bambarre_sol, = (row for row in self.global_public["public_corpus"]["extension_scores"]
                         if row["stratum"] == "L19" and "GPT-6.2 Sol" in row["reader"])
        bambarre_hydrogen, = (row for row in self.global_public["public_corpus"]["extension_scores"]
                              if row["stratum"] == "L19" and "Gemini 4 Hydrogen" in row["reader"])
        self.assertEqual((bambarre_sol["pages"], bambarre_sol["with_text"], bambarre_sol["setting"]),
                         (40, 40, "Handwritten diary overtext prompt, low effort"))
        self.assertEqual((bambarre_hydrogen["pages"], bambarre_hydrogen["with_text"]), (40, 40))
        self.assertEqual(bambarre["best_cloud"]["nes"],
                         round(100 * max(bambarre_sol["nes"], bambarre_hydrogen["nes"]), 2))
        hassall = next(row for row in world_era["items"] if row["id"] == "L21")
        self.assertEqual((hassall["pages"], hassall["corpus"], hassall["region"], hassall["era"],
                          hassall["medium"], hassall["countries"], hassall["place_precision"]),
                         (40, "extension", "oceania", "1750_1900", "handwriting", ["AU"], "regional_anchor"))
        self.assertEqual(hassall["place"], "Parramatta, New South Wales, Australia")
        hassall_coverage, = (row for row in self.global_public["public_corpus"]["extension_coverage"]
                             if row["stratum"] == "L21")
        self.assertEqual((hassall_coverage["language"], hassall_coverage["script"], hassall_coverage["pages"]),
                         ("English", "Latin", 40))
        hassall_score = next(row for row in self.global_public["public_corpus"]["extension_scores"]
                             if row["stratum"] == "L21" and "GPT-6.2 Sol" in row["reader"])
        self.assertEqual((hassall_score["pages"], hassall_score["with_text"], hassall_score["setting"]),
                         (40, 40, "Australian handwritten letterbook prompt, low effort"))
        hassall_cloud = {(row["reader"], row["nes"]) for row in hassall["score_details"]["cloud"]}
        self.assertIn(round(100 * hassall_score["nes"], 2), {nes for _, nes in hassall_cloud})
        self.assertEqual(hassall["best_cloud"]["nes"], max(nes for _, nes in hassall_cloud))
        helsinki = next(row for row in world_era["items"] if row["id"] == "L27")
        self.assertEqual((helsinki["pages"], helsinki["corpus"], helsinki["region"], helsinki["era"],
                          helsinki["medium"], helsinki["countries"], helsinki["place"], helsinki["place_precision"]),
                         (40, "extension", "northern_europe", "1900_present", "print", ["FI"],
                          "Helsinki, Finland", "provenance"))
        helsinki_coverage = next(row for row in self.global_public["public_corpus"]["extension_coverage"]
                                 if row["stratum"] == "L27")
        self.assertEqual((helsinki_coverage["language"], helsinki_coverage["script"], helsinki_coverage["pages"]),
                         ("Swedish", "Latin", 40))
        helsinki_score = next(row for row in self.global_public["public_corpus"]["extension_scores"]
                              if row["stratum"] == "L27" and "GPT-6.2 Sol" in row["reader"])
        self.assertEqual((helsinki_score["pages"], helsinki_score["with_text"]), (40, 40))
        # Gemini 4 Hydrogen now outscores GPT-6.2 Sol on L27, so check the rule, not a name.
        helsinki_cloud = {(row["reader"], row["nes"]) for row in helsinki["score_details"]["cloud"]}
        self.assertIn(round(100 * helsinki_score["nes"], 2), {nes for _, nes in helsinki_cloud})
        self.assertEqual(helsinki["best_cloud"]["nes"], max(nes for _, nes in helsinki_cloud))
        parish = next(row for row in world_era["items"] if row["id"] == "L15")
        self.assertEqual((parish["pages"], parish["corpus"], parish["region"], parish["era"], parish["medium"],
                          parish["countries"], parish["place"]),
                         (40, "extension", "northern_europe", "1500_1750", "handwriting",
                          ["DK"], "Ål parish, Oksbøl, Denmark"))
        ajami = next(row for row in world_era["items"] if row["id"] == "N15")
        self.assertEqual((ajami["pages"], ajami["corpus"], ajami["region"], ajami["era"],
                          ajami["medium"], ajami["countries"], ajami["place"]),
                         (40, "extension", "west_africa", "1900_present", "handwriting",
                          ["NG"], "Northern Nigeria (Zaria)"))
        indonesian = next(row for row in world_era["items"] if row["id"] == "E16")
        self.assertEqual((indonesian["pages"], indonesian["corpus"], indonesian["region"],
                          indonesian["era"], indonesian["medium"], indonesian["countries"], indonesian["place"]),
                         (40, "extension", "se_asia_other", "1900_present", "newspaper", ["ID"],
                          "Jakarta, Indonesia (national collection)"))
        indonesian_coverage = next(row for row in self.global_public["public_corpus"]["extension_coverage"]
                                   if row["stratum"] == "E16")
        self.assertEqual((indonesian_coverage["language"], indonesian_coverage["script"],
                          indonesian_coverage["era"], indonesian_coverage["kind"], indonesian_coverage["pages"]),
                         ("Indonesian", "Latin", "1960–1965", "Newspaper articles", 40))
        gujarati = next(row for row in world_era["items"] if row["id"] == "N22")
        self.assertEqual((gujarati["pages"], gujarati["corpus"], gujarati["region"], gujarati["era"],
                          gujarati["medium"], gujarati["countries"], gujarati["place"]),
                         (40, "extension", "south_asia", "1900_present", "print", ["IN"],
                          "Ahmedabad, Gujarat, India"))
        gujarati_coverage = next(row for row in self.global_public["public_corpus"]["extension_coverage"]
                                 if row["stratum"] == "N22")
        self.assertEqual((gujarati_coverage["language"], gujarati_coverage["script"],
                          gujarati_coverage["era"], gujarati_coverage["kind"], gujarati_coverage["pages"]),
                         ("Gujarati", "Gujr", "1923–1929", "Book print", 40))
        ethiopic = next(row for row in world_era["items"] if row["id"] == "N14")
        self.assertEqual((ethiopic["pages"], ethiopic["corpus"], ethiopic["region"], ethiopic["era"],
                          ethiopic["medium"], ethiopic["countries"], ethiopic["place"]),
                         (40, "extension", "east_africa", "1750_1900", "handwriting", ["ET"], "Gondar, Ethiopia"))
        ethiopic_coverage = next(row for row in self.global_public["public_corpus"]["extension_coverage"]
                                 if row["stratum"] == "N14")
        self.assertEqual((ethiopic_coverage["language"], ethiopic_coverage["script"],
                          ethiopic_coverage["era"], ethiopic_coverage["kind"], ethiopic_coverage["pages"]),
                         ("Ge’ez", "Ethi", "1837–1839", "Manuscript handwriting", 40))
        yiddish = next(row for row in world_era["items"] if row["id"] == "E11")
        self.assertEqual((yiddish["pages"], yiddish["corpus"], yiddish["region"], yiddish["era"],
                          yiddish["medium"], yiddish["countries"], yiddish["place"]),
                         (40, "extension", "west_europe_americas", "1500_1750", "print", ["NL"],
                          "Amsterdam, Netherlands"))
        yiddish_coverage = next(row for row in self.global_public["public_corpus"]["extension_coverage"]
                                if row["stratum"] == "E11")
        self.assertEqual((yiddish_coverage["language"], yiddish_coverage["script"], yiddish_coverage["era"],
                          yiddish_coverage["kind"], yiddish_coverage["pages"]),
                         ("Western Yiddish", "Hebrew", "1737", "Vaybertaytsh print", 40))
        matched_settings = {
            "E16": "Newspaper articles prompt, low effort",
            "N22": "Gujarati body text prompt, low effort",
            "N14": "Ge’ez manuscript prompt, low effort",
            "E11": "Western Yiddish print prompt, low effort",
        }
        extension_scores = self.global_public["public_corpus"]["extension_scores"]
        for item in (javanese, parish, ajami,
                     indonesian, gujarati, ethiopic, yiddish):
            with self.subTest(stratum=item["id"]):
                scores = [row for row in extension_scores if row["stratum"] == item["id"]]
                sol = next(row for row in scores if "GPT-6.2 Sol" in row["reader"])
                if setting := matched_settings.get(item["id"]):
                    hydrogen = next(
                        row for row in scores
                        if "Gemini 4 Hydrogen" in row["reader"] and row["setting"] == setting
                    )
                else:
                    h_rows = [row for row in scores if "Gemini 4 Hydrogen" in row["reader"]]
                    hydrogen = next(
                        (row for row in h_rows if row.get("setting") == "Whole scan, panel prompt"),
                        h_rows[0],
                    )
                self.assertEqual((sol["pages"], hydrogen["pages"]), (40, 40))
                if setting := matched_settings.get(item["id"]):
                    self.assertEqual((sol["setting"], hydrogen["setting"]), (setting, setting))
                cloud_scores = item["score_details"]["cloud"]
                for hosted in (sol, hydrogen):
                    headline = hosted["nes_answered"] if "nes_answered" in hosted else hosted["nes"]
                    self.assertIn((hosted["reader"], round(100 * headline, 2)),
                                  [(row["reader"], row["nes"]) for row in cloud_scores])
                self.assertEqual(item["best_cloud"]["nes"], max(row["nes"] for row in cloud_scores))
        vision = next(row for row in extension_scores
                      if row["stratum"] == "N15" and row["reader"] == "Apple Vision")
        ajami_local = ajami["score_details"]["local"]
        self.assertIn(("Apple Vision", round(100 * vision["nes"], 2)),
                      [(row["reader"], row["nes"]) for row in ajami_local])
        self.assertEqual(ajami["best_local"]["nes"], max(row["nes"] for row in ajami_local))
        self.assertEqual(ajami["cloud_local_gap"],
                         round(ajami["best_cloud"]["nes"] - ajami["best_local"]["nes"], 2))
        nahuatl = next(row for row in world_era["items"] if row["id"] == "L16")
        self.assertEqual((nahuatl["pages"], nahuatl["region"], nahuatl["era"], nahuatl["medium"],
                          nahuatl["countries"], nahuatl["place"]),
                         (40, "mesoamerica", "1500_1750", "handwriting", ["MX"], "Tlaxcala and Teotihuacan, Mexico"))
        nahuatl_coverage = next(row for row in self.global_public["public_corpus"]["extension_coverage"]
                                if row["stratum"] == "L16")
        self.assertEqual((nahuatl_coverage["language"], nahuatl_coverage["script"], nahuatl_coverage["pages"]),
                         ("Classical Nahuatl", "Latin", 40))
        malayalam = next(row for row in world_era["items"] if row["id"] == "N29")
        self.assertEqual((malayalam["pages"], malayalam["region"], malayalam["era"], malayalam["medium"],
                          malayalam["countries"], malayalam["place"]),
                         (40, "south_asia", "1750_1900", "print", ["IN"], "Mangaluru (Mangalore), India"))
        malayalam_coverage = next(row for row in self.global_public["public_corpus"]["extension_coverage"]
                                  if row["stratum"] == "N29")
        self.assertEqual((malayalam_coverage["language"], malayalam_coverage["script"], malayalam_coverage["pages"]),
                         ("Malayalam", "Mlym", 40))
        malayalam_sol = next(row for row in self.global_public["public_corpus"]["extension_scores"]
                             if row["stratum"] == "N29" and "GPT-6.2 Sol" in row["reader"])
        self.assertEqual((malayalam_sol["pages"], malayalam_sol["setting"]),
                         (40, "Malayalam body text and footnotes prompt, low effort"))
        # Gemini 4 Hydrogen now outscores GPT-6.2 Sol on N29, so check the rule, not a name.
        malayalam_cloud = {(row["reader"], row["nes"]) for row in malayalam["score_details"]["cloud"]}
        self.assertIn(round(100 * malayalam_sol["nes"], 2), {nes for _, nes in malayalam_cloud})
        self.assertEqual(malayalam["best_cloud"]["nes"], max(nes for _, nes in malayalam_cloud))
        odia = next(row for row in world_era["items"] if row["id"] == "N30")
        self.assertEqual((odia["pages"], odia["region"], odia["era"], odia["medium"],
                          odia["countries"], odia["place"]),
                         (40, "south_asia", "1900_present", "print", ["IN"], "Cuttack, Odisha, India"))
        odia_coverage = next(row for row in self.global_public["public_corpus"]["extension_coverage"]
                             if row["stratum"] == "N30")
        self.assertEqual((odia_coverage["language"], odia_coverage["script"], odia_coverage["pages"]),
                         ("Odia", "Orya", 40))
        odia_sol = next(row for row in self.global_public["public_corpus"]["extension_scores"]
                        if row["stratum"] == "N30" and "GPT-6.2 Sol" in row["reader"])
        self.assertEqual((odia_sol["pages"], odia_sol["setting"]),
                         (40, "Odia body text and footnotes prompt, low effort"))
        # Gemini 4 Hydrogen now outscores GPT-6.2 Sol on N30, so check the rule, not a name.
        odia_cloud = {(row["reader"], row["nes"]) for row in odia["score_details"]["cloud"]}
        self.assertIn(round(100 * odia_sol["nes"], 2), {nes for _, nes in odia_cloud})
        self.assertEqual(odia["best_cloud"]["nes"], max(nes for _, nes in odia_cloud))
        kannada = next(row for row in world_era["items"] if row["id"] == "N31")
        self.assertEqual((kannada["pages"], kannada["region"], kannada["era"], kannada["medium"],
                          kannada["countries"], kannada["place"]),
                         (40, "south_asia", "1900_present", "print", ["IN"], "Dharwad, Karnataka, India"))
        kannada_coverage = next(row for row in self.global_public["public_corpus"]["extension_coverage"]
                                if row["stratum"] == "N31")
        self.assertEqual((kannada_coverage["language"], kannada_coverage["script"], kannada_coverage["pages"]),
                         ("Kannada", "Knda", 40))
        kannada_sol = next(row for row in self.global_public["public_corpus"]["extension_scores"]
                           if row["stratum"] == "N31" and "GPT-6.2 Sol" in row["reader"])
        self.assertEqual((kannada_sol["pages"], kannada_sol["setting"]),
                         (40, "Kannada body text and quotations prompt, low effort"))
        # Gemini 4 Hydrogen now outscores GPT-6.2 Sol on N31, so check the rule, not a name.
        kannada_cloud = {(row["reader"], row["nes"]) for row in kannada["score_details"]["cloud"]}
        self.assertIn(round(100 * kannada_sol["nes"], 2), {nes for _, nes in kannada_cloud})
        self.assertEqual(kannada["best_cloud"]["nes"], max(nes for _, nes in kannada_cloud))
        telugu = next(row for row in world_era["items"] if row["id"] == "N32")
        self.assertEqual((telugu["pages"], telugu["region"], telugu["era"], telugu["medium"],
                          telugu["countries"], telugu["place"]),
                         (40, "south_asia", "1900_present", "print", ["IN"], "Madras (Chennai), India"))
        telugu_coverage = next(row for row in self.global_public["public_corpus"]["extension_coverage"]
                               if row["stratum"] == "N32")
        self.assertEqual((telugu_coverage["language"], telugu_coverage["script"], telugu_coverage["pages"]),
                         ("Telugu", "Telu", 40))
        telugu_sol = next(row for row in self.global_public["public_corpus"]["extension_scores"]
                          if row["stratum"] == "N32" and "GPT-6.2 Sol" in row["reader"])
        self.assertEqual((telugu_sol["pages"], telugu_sol["with_text"], telugu_sol["setting"]),
                         (40, 40, "Telugu body text and headings prompt, low effort"))
        # Gemini 4 Hydrogen now outscores GPT-6.2 Sol on N32, so check the rule, not a name.
        telugu_cloud = {(row["reader"], row["nes"]) for row in telugu["score_details"]["cloud"]}
        self.assertIn(round(100 * telugu_sol["nes"], 2), {nes for _, nes in telugu_cloud})
        self.assertEqual(telugu["best_cloud"]["nes"], max(nes for _, nes in telugu_cloud))
        gurmukhi = next(row for row in world_era["items"] if row["id"] == "N33")
        self.assertEqual((gurmukhi["pages"], gurmukhi["region"], gurmukhi["era"], gurmukhi["medium"],
                          gurmukhi["countries"], gurmukhi["place"]),
                         (40, "south_asia", "1750_1900", "print", ["PK"], "Lahore, now Pakistan"))
        gurmukhi_coverage = next(row for row in self.global_public["public_corpus"]["extension_coverage"]
                                 if row["stratum"] == "N33")
        self.assertEqual((gurmukhi_coverage["language"], gurmukhi_coverage["script"], gurmukhi_coverage["pages"]),
                         ("Hindustani", "Guru", 40))
        gurmukhi_sol = next(row for row in self.global_public["public_corpus"]["extension_scores"]
                            if row["stratum"] == "N33" and "GPT-6.2 Sol" in row["reader"])
        self.assertEqual((gurmukhi_sol["pages"], gurmukhi_sol["setting"]),
                         (40, "Gurmukhi body text and verse prompt, low effort"))
        self.assertEqual(gurmukhi["best_cloud"]["nes"], round(100 * gurmukhi_sol["nes"], 2))
        welsh = next(row for row in world_era["items"] if row["id"] == "N34")
        self.assertEqual((welsh["pages"], welsh["region"], welsh["era"], welsh["medium"],
                          welsh["countries"], welsh["place"]),
                         (40, "west_europe_americas", "1750_1900", "print", ["GB"], "Caernarfon, Wales"))
        welsh_coverage = next(row for row in self.global_public["public_corpus"]["extension_coverage"]
                              if row["stratum"] == "N34")
        self.assertEqual((welsh_coverage["language"], welsh_coverage["script"], welsh_coverage["pages"]),
                         ("Welsh", "Latin", 40))
        welsh_sol = next(row for row in self.global_public["public_corpus"]["extension_scores"]
                         if row["stratum"] == "N34" and "GPT-6.2 Sol" in row["reader"])
        self.assertEqual((welsh_sol["pages"], welsh_sol["setting"]),
                         (40, "Welsh body text and headings prompt, low effort"))
        # Gemini 4 Hydrogen now outscores GPT-6.2 Sol on N34, so check the rule, not a name.
        welsh_cloud = {(row["reader"], row["nes"]) for row in welsh["score_details"]["cloud"]}
        self.assertIn(round(100 * welsh_sol["nes"], 2), {nes for _, nes in welsh_cloud})
        self.assertEqual(welsh["best_cloud"]["nes"], max(nes for _, nes in welsh_cloud))
        coptic = next(row for row in world_era["items"] if row["id"] == "N26")
        self.assertEqual((coptic["pages"], coptic["region"], coptic["era"], coptic["medium"],
                          coptic["countries"], coptic["place"]),
                         (40, "mena", "1900_present", "print", ["EG"], "Cairo, Egypt"))
        coptic_coverage = next(row for row in self.global_public["public_corpus"]["extension_coverage"]
                               if row["stratum"] == "N26")
        self.assertEqual((coptic_coverage["language"], coptic_coverage["script"], coptic_coverage["pages"]),
                         ("Sahidic Coptic", "Copt", 40))
        coptic_sol = next(row for row in self.global_public["public_corpus"]["extension_scores"]
                          if row["stratum"] == "N26" and "GPT-6.2 Sol" in row["reader"])
        self.assertEqual((coptic_sol["pages"], coptic_sol["with_text"], coptic_sol["setting"]),
                         (40, 40, "Sahidic Coptic body columns prompt, low effort"))
        self.assertEqual(coptic["best_cloud"]["nes"], round(100 * coptic_sol["nes"], 2))
        slavonic = next(row for row in world_era["items"] if row["id"] == "N35")
        self.assertEqual((slavonic["pages"], slavonic["region"], slavonic["era"], slavonic["medium"],
                          slavonic["countries"], slavonic["place"], slavonic["place_precision"]),
                         (40, "central_eastern_europe", "1000_1500", "handwriting", ["BG"],
                          "Veliki Preslav, Bulgaria", "regional_anchor"))
        slavonic_coverage = next(row for row in self.global_public["public_corpus"]["extension_coverage"]
                                 if row["stratum"] == "N35")
        self.assertEqual((slavonic_coverage["language"], slavonic_coverage["script"], slavonic_coverage["pages"]),
                         ("Old Church Slavonic", "Cyrs", 40))
        slavonic_sol = next(row for row in self.global_public["public_corpus"]["extension_scores"]
                            if row["stratum"] == "N35" and "GPT-6.2 Sol" in row["reader"])
        self.assertEqual((slavonic_sol["pages"], slavonic_sol["setting"]),
                         (40, "Old Church Slavonic main column prompt, low effort"))
        # Gemini 4 Hydrogen now outscores GPT-6.2 Sol on N35, so check the rule, not a name.
        slavonic_cloud = {(row["reader"], row["nes"]) for row in slavonic["score_details"]["cloud"]}
        self.assertIn(round(100 * slavonic_sol["nes"], 2), {nes for _, nes in slavonic_cloud})
        self.assertEqual(slavonic["best_cloud"]["nes"], max(nes for _, nes in slavonic_cloud))
        balinese = next(row for row in world_era["items"] if row["id"] == "N37")
        self.assertEqual((balinese["pages"], balinese["region"], balinese["era"], balinese["medium"],
                          balinese["countries"], balinese["place"], balinese["place_precision"]),
                         (40, "se_asia_other", "1900_present", "handwriting", ["ID"],
                          "Singaraja, Bali, Indonesia", "regional_anchor"))
        balinese_coverage = next(row for row in self.global_public["public_corpus"]["extension_coverage"]
                                 if row["stratum"] == "N37")
        self.assertEqual((balinese_coverage["language"], balinese_coverage["script"], balinese_coverage["pages"]),
                         ("Balinese", "Bali", 40))
        balinese_sol = next(row for row in self.global_public["public_corpus"]["extension_scores"]
                            if row["stratum"] == "N37" and "GPT-6.2 Sol" in row["reader"])
        self.assertEqual((balinese_sol["pages"], balinese_sol["setting"]),
                         (40, "Balinese palm-leaf body text prompt, low effort"))
        # Gemini 4 Hydrogen now outscores GPT-6.2 Sol on N37, so check the rule, not a name.
        balinese_cloud = {(row["reader"], row["nes"]) for row in balinese["score_details"]["cloud"]}
        self.assertIn(round(100 * balinese_sol["nes"], 2), {nes for _, nes in balinese_cloud})
        self.assertEqual(balinese["best_cloud"]["nes"], max(nes for _, nes in balinese_cloud))
        sinhala = next(row for row in world_era["items"] if row["id"] == "N38")
        self.assertEqual((sinhala["pages"], sinhala["region"], sinhala["era"], sinhala["medium"],
                          sinhala["countries"], sinhala["place"], sinhala["place_precision"]),
                         (40, "south_asia", "1900_present", "print", ["LK"],
                          "Colombo, Sri Lanka", "regional_anchor"))
        sinhala_coverage = next(row for row in self.global_public["public_corpus"]["extension_coverage"]
                                if row["stratum"] == "N38")
        self.assertEqual((sinhala_coverage["language"], sinhala_coverage["script"], sinhala_coverage["pages"]),
                         ("Sinhala", "Sinh", 40))
        sinhala_score = next(row for row in self.global_public["public_corpus"]["extension_scores"]
                             if row["stratum"] == "N38" and "GPT-6.2 Sol" in row["reader"])
        self.assertEqual((sinhala_score["pages"], sinhala_score["with_text"], sinhala_score["setting"]),
                         (40, 40, "Sinhala legislative page prompt, low effort"))
        # Gemini 4 Hydrogen now outscores GPT-6.2 Sol on N38, so check the rule, not a name.
        sinhala_cloud = {(row["reader"], row["nes"]) for row in sinhala["score_details"]["cloud"]}
        self.assertIn(round(100 * sinhala_score["nes"], 2), {nes for _, nes in sinhala_cloud})
        self.assertEqual(sinhala["best_cloud"]["nes"], max(nes for _, nes in sinhala_cloud))
        vietnamese = next(row for row in world_era["items"] if row["id"] == "N12")
        self.assertEqual((vietnamese["pages"], vietnamese["medium"], vietnamese["countries"],
                          vietnamese["place"], vietnamese["place_precision"]),
                         (40, "print", ["VN"], "Hanoi, Vietnam (Vietnamese Quốc ngữ print)", "provenance"))
        vietnamese_coverage, = (row for row in self.global_public["public_corpus"]["extension_coverage"]
                                if row["stratum"] == "N12")
        self.assertEqual((vietnamese_coverage["language"], vietnamese_coverage["script"],
                          vietnamese_coverage["kind"], vietnamese_coverage["pages"]),
                         ("Vietnamese", "Latin", "Printed administrative survey", 40))
        vietnamese_score, = (row for row in self.global_public["public_corpus"]["extension_scores"]
                             if row["stratum"] == "N12" and "GPT-6.2 Sol" in row["reader"])
        self.assertEqual((vietnamese_score["pages"], vietnamese_score["with_text"], vietnamese_score["setting"]),
                         (40, 40, "Historical Vietnamese survey column prompt, low effort"))
        self.assertEqual(vietnamese["best_cloud"]["nes"], round(100 * vietnamese_score["nes"], 2))
        tagalog = next(row for row in world_era["items"] if row["id"] == "N39")
        self.assertEqual((tagalog["pages"], tagalog["region"], tagalog["era"], tagalog["medium"],
                          tagalog["countries"], tagalog["place"], tagalog["place_precision"]),
                         (40, "se_asia_other", "1900_present", "print", ["PH"],
                          "Manila, Philippines", "provenance"))
        tagalog_coverage = next(row for row in self.global_public["public_corpus"]["extension_coverage"]
                                if row["stratum"] == "N39")
        self.assertEqual((tagalog_coverage["language"], tagalog_coverage["script"], tagalog_coverage["pages"]),
                         ("Tagalog", "Latin", 40))
        self.assertEqual(tagalog_coverage["kind"], "Printed civic history")
        tagalog_score = next(row for row in self.global_public["public_corpus"]["extension_scores"]
                             if row["stratum"] == "N39" and "GPT-6.2 Sol" in row["reader"])
        self.assertEqual((tagalog_score["pages"], tagalog_score["with_text"], tagalog_score["setting"]),
                         (40, 40, "Historical Tagalog civic history prompt, low effort"))
        self.assertEqual(tagalog["best_cloud"]["nes"], round(100 * tagalog_score["nes"], 2))
        maghrebi = next(row for row in world_era["items"] if row["id"] == "N40")
        self.assertEqual((maghrebi["pages"], maghrebi["region"], maghrebi["era"], maghrebi["medium"],
                          maghrebi["countries"], maghrebi["place"], maghrebi["place_precision"]),
                         (40, "mena", "1500_1750", "handwriting", ["DZ"],
                          "Biskra region, Algeria", "regional_anchor"))
        maghrebi_coverage = next(row for row in self.global_public["public_corpus"]["extension_coverage"]
                                 if row["stratum"] == "N40")
        self.assertEqual((maghrebi_coverage["language"], maghrebi_coverage["script"], maghrebi_coverage["pages"]),
                         ("Arabic", "Arabic", 40))
        maghrebi_score = next(row for row in self.global_public["public_corpus"]["extension_scores"]
                              if row["stratum"] == "N40" and "GPT-6.2 Sol" in row["reader"])
        self.assertEqual((maghrebi_score["pages"], maghrebi_score["setting"]),
                         (40, "Maghrebi Arabic main column prompt, low effort"))
        # Gemini 4 Hydrogen now outscores GPT-6.2 Sol on N40, so check the rule, not a name.
        maghrebi_cloud = {(row["reader"], row["nes"]) for row in maghrebi["score_details"]["cloud"]}
        self.assertIn(round(100 * maghrebi_score["nes"], 2), {nes for _, nes in maghrebi_cloud})
        self.assertEqual(maghrebi["best_cloud"]["nes"], max(nes for _, nes in maghrebi_cloud))
        wolof = next(row for row in world_era["items"] if row["id"] == "N45")
        self.assertEqual((wolof["pages"], wolof["region"], wolof["era"], wolof["medium"],
                          wolof["countries"], wolof["place"], wolof["place_precision"]),
                         (40, "west_africa", "1900_present", "handwriting", ["SN"],
                          "Touba, Senegal", "regional_anchor"))
        wolof_coverage = next(row for row in self.global_public["public_corpus"]["extension_coverage"]
                              if row["stratum"] == "N45")
        self.assertEqual((wolof_coverage["language"], wolof_coverage["script"], wolof_coverage["pages"]),
                         ("Wolof", "Arabic", 40))
        wolof_score = next(row for row in self.global_public["public_corpus"]["extension_scores"]
                           if row["stratum"] == "N45" and "GPT-6.2 Sol" in row["reader"])
        self.assertEqual((wolof_score["pages"], wolof_score["setting"]),
                         (40, "Wolof Ajami manuscript prompt, low effort"))
        self.assertEqual(wolof["best_cloud"]["nes"], round(100 * wolof_score["nes"], 2))
        self.assertIn('both_struggle: "Poor or worse"', self.global_html)
        self.assertIn("we-era-slider", self.global_parsed.by_id)
        self.assertIn("we-zoom-bar", self.global_parsed.by_id)
        self.assertIn("world-era-medium-filter", self.global_parsed.by_id)
        self.assertIn("we-world-svg", self.global_html)
        self.assertTrue(all(row.get("x") is not None and row.get("y") is not None and row.get("place") for row in world_era["items"]))
        self.assertTrue(all(row.get("medium") and row.get("medium_label") for row in world_era["items"]))

    def test_retired_draws_are_absent_from_the_map_and_scores(self):
        corpus = self.global_public["public_corpus"]
        retired = {"E10", "L22", "N13", "N21", "N28", "N36"}
        self.assertTrue(retired.isdisjoint(item["id"] for item in corpus["world_era"]["items"]))
        for key in ("extension_coverage", "extension_scores"):
            with self.subTest(table=key):
                self.assertTrue(retired.isdisjoint(row["stratum"] for row in corpus[key]))
        # N27 was refilled with 23 Colonial Valley Zapotec pages; no retired 40-page Popol Wuj score may carry over.
        zapotec = next(item for item in corpus["world_era"]["items"] if item["id"] == "N27")
        self.assertEqual((zapotec["status"], zapotec["period_detail"]), ("scored", "1642–1744"))
        n27_scores = [row for row in corpus["extension_scores"] if row["stratum"] == "N27"]
        self.assertTrue(n27_scores)
        for row in n27_scores:
            self.assertEqual(row["pages"], 23)
            self.assertNotIn("popol", (row.get("setting") or "").lower())
            self.assertNotIn("popol", (row.get("report") or "").lower())

    def test_sol_breadth_pass_scores_the_retained_strata(self):
        corpus = self.global_public["public_corpus"]
        expected = {
            "L16": (40, "Nahuatl census and land records prompt, low effort"),
            "N48": (40, "Wolof Ajami diplomatic body text, low effort"),
            "E18": (40, "Japanese vertical print prompt, low effort"),
        }
        map_items = {item["id"]: item for item in corpus["world_era"]["items"]}
        for stratum, (pages, setting) in expected.items():
            with self.subTest(stratum=stratum):
                matching_scores = [
                    row for row in corpus["extension_scores"]
                    if (row["stratum"], row["reader"], row["setting"])
                    == (stratum, "GPT-6.2 Sol", setting)
                ]
                self.assertEqual(len(matching_scores), 1)
                score = matching_scores[0]
                item = map_items[stratum]
                self.assertEqual((score["pages"], item["pages"], item["status"]), (pages, pages, "scored"))
                self.assertGreaterEqual(item["best_cloud"]["nes"], round(100 * score["nes"], 2))
        self.assertFalse(any(row["stratum"] == "L16" and row["setting"] == "Nahuatl column prompt, low effort"
                             for row in corpus["extension_scores"]))

    def test_world_map_deep_zoom_and_hoca_label_budget_are_public(self):
        # Keep the generated page's interaction contract in step with the source template.
        for page in (self.global_html,):
            with self.subTest(page="global.html"):
                self.assertIn("const MAP_W = 960, MAP_H = 440, WE_MAX_ZOOM = 36", page)
                self.assertIn("newZoom = weClamp(newZoom, 1, 36)", page)
                self.assertIn("targetZoom = weClamp(targetZoom, 1, 36)", page)
                self.assertIn("weZoom.zoom >= 35.99", page)
                self.assertIn("WE_DOUBLE_ZOOM = 1.8", page)
                self.assertIn('ev.shiftKey ? weZoom.zoom / WE_DOUBLE_ZOOM : weZoom.zoom * WE_DOUBLE_ZOOM', page)
                self.assertIn('ev.key === "0"', page)
                self.assertIn("up to 36×", page)

                self.assertIn("function syncZoomLabels(svg)", page)
                self.assertIn("const selectedOnly = weZoom.zoom < 2.4", page)
                self.assertIn("const maxLbl = selectedOnly ? 1 : (weZoom.zoom >= 8.0 ? 18 : (weZoom.zoom >= 4.5 ? 10 : 6))", page)
                self.assertIn("const screenPx = Math.min(15, 11 + (weZoom.zoom - 2.4) * 0.7)", page)
                self.assertIn("const candidates = weZoom.markers.filter", page)
                self.assertIn('candidate.el.classList.toggle("we-label-hover", active)', page)
                self.assertIn('leader.setAttribute("class", "we-locus-leader")', page)
                self.assertNotIn("const showShort = weZoom.zoom >= 1.5", page)

                self.assertIn('const factor = weClamp(Math.exp(-ev.deltaY * (ev.ctrlKey ? 0.01 : 0.0025)), 0.7, 1.45)', page)
                self.assertIn("zoomAround(weZoom.zoom * pendingFactor", page)
                self.assertIn("syncMapZoom(true)", page)
                self.assertIn("syncZoomLabels(weZoom.svg)", page)
                self.assertIn("svg.setAttribute(\"viewBox\", `${weZoom.x.toFixed(2)}", page)
                self.assertIn("weZoom.markers = []", page)

    def test_world_map_cluster_spread_and_publication_leaders_are_public(self):
        page = self.global_html
        # Clusters are derived from the current view in screen-pixel units; audited cx/cy remain the source of truth.
        for needle in (
            "const collisionDistance = Math.min(2.6, 12 * px)",
            "marker.dx = marker.cx",
            "marker.dy = marker.cy",
            "marker.clusterSize = 1",
            'clusterLinksG.setAttribute("class", "we-cluster-links")',
            'spoke.setAttribute("class", "we-cluster-spoke")',
            'anchor.setAttribute("class", "we-cluster-anchor")',
            "group.sort((a, b) => String(a.item?.id || \"\").localeCompare",
            "marker.dx = ax + Math.cos(angle) * radius",
            "marker.dy = ay + Math.sin(angle) * radius",
            "clusterSize: 1, r: baseR",
            "if (marker.clusterSize > 1)",
        ):
            with self.subTest(needle=needle):
                self.assertIn(needle, page)
        self.assertIn("marker.dx", page)
        self.assertIn("marker.dy", page)
        self.assertNotIn("world_era_provenance.json", page)

        # Leaders are two-segment paths with a background casing, endpoint dot, and crossing avoidance.
        for needle in (
            "function segmentsIntersect(a, b, c, d)",
            "const placedLeaders = []",
            "const crossesPlacedLeader = geometry =>",
            "const leaderGeometry = (candidate, slot) =>",
            'casing.setAttribute("class", "we-locus-leader-casing")',
            'leader.setAttribute("class", "we-locus-leader")',
            'leaderDot.setAttribute("class", "we-locus-leader-dot")',
            "leadersG.append(casing, leader, leaderDot)",
            "L ${elbow.x.toFixed(3)} ${elbow.y.toFixed(3)} L ${end.x.toFixed(3)} ${end.y.toFixed(3)}",
            ".we-locus-label.hover { fill: var(--ink); stroke: var(--bg); }",
            ".we-locus-leader.hover, .we-locus-leader-dot.hover { stroke: var(--orange); stroke-opacity: 1; }",
        ):
            with self.subTest(needle=needle):
                self.assertIn(needle, page)
        self.assertNotIn('.we-locus-label.hover { fill: var(--orange)', page)

    def test_focused_public_pages_and_progressive_disclosure(self):
        self.assertNotIn('id="collections"', self.global_html)
        self.assertNotIn('id="collection-scores"', self.global_html)
        for section in ("external-medieval", "external-kitab", "external-finebooks"):
            self.assertNotIn(f'id="{section}"', self.global_html)
            self.assertIn(f'id="{section}"', self.appendix_html)
        self.assertIn('id="collections"', self.collections_html)
        self.assertIn('id="collection-scores"', self.collections_html)
        self.assertIn("fifteen frozen historical collections", self.collections_html)
        self.assertNotIn("top 15 collections", self.collections_html.lower())
        self.assertIn("Cartographic &amp; provenance notes", self.global_html)
        self.assertIn(".we-detail-row", self.global_html)
        self.assertIn('node("button", "Details ▸", "we-detail-toggle")', self.global_html)
        self.assertIn("cell.colSpan = columns.length", self.global_html)
        self.assertNotIn("Basis:", self.global_html)
        self.assertIn('"score_details"', self.global_html)

    def test_global_table_is_split_and_sortable(self):
        for heading in ("Language", "Script", "Medium", "Location", "Era", "Pages", "Best cloud", "Best local", "Gap", "Details"):
            self.assertIn(f'"{heading}"', self.global_html)
        self.assertIn('onSort: key =>', self.global_html)
        self.assertIn('aria-sort', self.global_html)
        self.assertNotIn("Script / language", self.global_html)

    def test_split_strata_keep_frozen_totals_and_audited_scope(self):
        items = {row["id"]: row for row in self.global_public["public_corpus"]["world_era"]["items"]}
        expected = {"L2a": 60, "L2b": 20, "L3a": 78, "L5a": 51, "L5b": 26}
        self.assertEqual({key: items[key]["pages"] for key in expected}, expected)
        self.assertFalse(set(items) & {"L2", "L3", "L5", "E2a", "E2b", "E4"})
        self.assertNotIn("L3b", items)
        self.assertNotIn("L5c", items)
        for sid in expected:
            self.assertEqual(items[sid]["parent_stratum"], sid[:2])
            self.assertTrue(items[sid]["place"])
            self.assertTrue(items[sid]["place_basis"])
            self.assertIn("score_scope", items[sid])
            self.assertIn("score_details", items[sid])

    def test_global_six_band_scale_sources_and_samples(self):
        page = self.global_html
        for label, color in (
            ("Strong", "#1a7ab8"), ("Good", "#56b3e6"), ("Inadequate", "#e0b04b"),
            ("Poor", "#d96b38"), ("Very poor", "#a82c1d"), ("Non-functional", "#5c1620"),
        ):
            self.assertIn(label, page)
            self.assertIn(color, page)
        self.assertNotIn("we-zoom-lvl", page)
        self.assertIn('.we-locus-label.hover { fill: var(--ink); stroke: var(--bg); }', page)
        self.assertIn('.we-locus-leader.hover, .we-locus-leader-dot.hover { stroke: var(--orange); stroke-opacity: 1; }', page)
        self.assertNotIn('fill: var(--orange); stroke: var(--orange)', page)
        items = self.global_public["public_corpus"]["world_era"]["items"]
        frozen_items = [row for row in items if row["corpus"] == "frozen_895"]
        extension_items = [row for row in items if row["corpus"] == "extension"]
        self.assertTrue(frozen_items and extension_items)
        # Option A (owner, 2026-12-17): transparent frozen_895 baseline + sealed extension holdout.
        self.assertTrue(all(not row["source_sealed"] and row["source_links"] for row in frozen_items if row["pages"]))
        self.assertTrue(all(link["url"].startswith(("http://", "https://"))
                        for row in frozen_items for link in row["source_links"]))
        for row in extension_items:
            self.assertTrue(row["source_sealed"], row["id"])
            self.assertEqual(row["source_links"], [], row["id"])
            self.assertEqual(row["licences"], [], row["id"])
            self.assertEqual(row["place_basis"], "", row["id"])
            self.assertEqual(row["note"], "", row["id"])
            self.assertFalse(row["has_sample"], row["id"])
            for bucket in ("cloud", "local"):
                nes_vals = [s["nes"] for s in row["score_details"][bucket]]
                self.assertEqual(nes_vals, sorted(nes_vals, reverse=True), f"{row['id']} {bucket}")
        self.assertIn("Sealed holdout stratum: source titles, shelfmarks, and archive links are withheld", page)
        sample_ids = {row["id"] for row in items if row["has_sample"]}
        self.assertGreaterEqual(len(sample_ids), 5)
        for sid in sample_ids:
            payload = json.loads((HERE / "public" / "samples" / f"{sid}.json").read_text())
            self.assertEqual(payload["schema_version"], 1)
            self.assertEqual(payload["stratum"], sid)
            self.assertTrue(payload["reference"]["text"])
            self.assertTrue(payload["models"])
            self.assertTrue(all("nes" in model and model["text"] for model in payload["models"]))

    def test_collections_visual_parity_and_no_global_extension_tables(self):
        self.assertIn('.skip{position:fixed', self.collections_html)
        self.assertIn('.tabs{display:flex', self.collections_html)
        self.assertIn('class="tabs"', self.collections_html)
        self.assertIn('score-high', self.collections_html)
        self.assertIn('score-mid', self.collections_html)
        self.assertIn('score-low', self.collections_html)
        self.assertNotIn('id="extension-coverage"', self.collections_html)
        self.assertNotIn('id="extension-scores"', self.collections_html)

    def test_new_model_flows_through_without_allowlist(self):
        original = copy.deepcopy(self.internal)
        future_id = "future-whole-page-2027"
        original["routes"].append({"id": future_id, "panel": "cloud", "name": "Future Reader", "std": 5, "batch": 2.5})
        new_gpu = {"id": "new-open-ocr", "panel": "farmshare", "free_cluster": True, "name": "New Open Reader",
                   "std": 0, "batch": None, "hw": {"gpu_hours_per_100k": 0.2}}
        original["routes"].append(new_gpu)
        overall = next(row for row in original["charts"] if row["key"] == "overall")
        overall["scores"][future_id] = [100, overall["n"], overall["n"]]
        for chart in (overall, *original["tag_charts"]):
            chart["scores"][new_gpu["id"]] = [99, chart["n"], chart["n"]]
        snapshot = copy.deepcopy(original)
        payload = public_export.build_public_payload(original)
        self.assertEqual(original, snapshot)
        self.assertIn(future_id, {row["id"] for row in payload["routes"]})
        self.assertIn(future_id, payload["charts"][0]["scores"])
        self.assertEqual(payload["summary"]["best_cloud"]["id"], future_id)
        route = next(row for row in payload["routes"] if row["id"] == new_gpu["id"])
        self.assertEqual((route["panel"], route["std"], route["price_estimated"]), ("cluster", 0.01, True))
        for chart in (payload["charts"][0], *payload["tag_charts"]):
            self.assertEqual(chart["prices"][new_gpu["id"]], {"std": 0.01, "batch": None})

    def test_corpus_and_mac_headlines_follow_source_measurements(self):
        corpus = self.public["public_corpus"]
        source = self.internal["public"]
        self.assertEqual(sum(row["pages"] for row in source["strata"].values()), corpus["pages"])
        self.assertEqual(len(source["strata"]), len(corpus["strata"]))
        full_sweep = [row for row in source["open_sweep"]["rows"]
                      if row["subset"] == "full895" and row["stratum"] == "all"]
        hosted = [row for row in self.internal["ocr_scorers"]["public895"]
                  if row["family"] == "gateway" and row["n"] == corpus["pages"]]
        hydrogen = self.internal["ocr_scorers"]["hydrogen_public"]
        subscription = [row for row in corpus["open_sweep"] if row["name"] == "Gemini 4 Hydrogen"]
        self.assertEqual(len(subscription), 1)
        self.assertEqual((subscription[0]["nes"], subscription[0]["pages"], subscription[0]["answered"]),
                         (hydrogen["strict_nes"], 895, 891))
        self.assertEqual(len(subscription[0]["strata"]), 15)
        self.assertEqual(corpus["hydrogen"]["paired_vs_38_on_440"], hydrogen["paired_vs_38_on_440"])
        self.assertEqual(corpus["hydrogen"]["paired_vs_38_on_440"]["n"], 418)
        full_sol = self.internal["gpt_subscription_ocr_full"]["public"]
        sol_rows = [row for row in corpus["open_sweep"] if row["name"] == "GPT-6.2 Sol"]
        self.assertEqual(len(sol_rows), 1)
        self.assertEqual((sol_rows[0]["nes"], sol_rows[0]["pages"], sol_rows[0]["answered"]),
                         (full_sol["routes"]["gpt"]["strict_nes"], 895, 895))
        self.assertEqual(sol_rows[0]["strata"], {
            key: row["routes"]["gpt"]["strict_nes"] for key, row in full_sol["strata"].items()
        })
        full_luna = self.internal["gpt_luna_ocr"]["sets"]["895"]
        luna, = [row for row in corpus["open_sweep"] if row["name"] == "GPT-6 Luna"]
        stats = full_luna["routes"]["gpt"]
        self.assertEqual((luna["nes"], luna["pages"], luna["answered"]),
                         (stats["strict_nes"], 895, stats["answered"]))
        self.assertEqual(luna["strata"], {
            key: row["routes"]["gpt"]["strict_nes"] for key, row in full_luna["groups"].items()
        })
        expected_sweep = full_sweep + hosted + subscription + sol_rows + [luna]
        self.assertEqual(len(corpus["open_sweep"]), len(expected_sweep))
        self.assertEqual(self.public["summary"]["best_public"]["nes"],
                         max(row["nes"] for row in expected_sweep))
        self.assertEqual(len(corpus["references"]), len({row["route"] for row in source["rows"]}))
        self.assertEqual(self.public["summary"]["best_mac"]["nes"], max(row["nes"] for row in self.public["mac_local"]))
        if self.internal["ovis_mac_summary"]:
            ovis = next(row for row in self.public["mac_local"] if row["id"] == "ovisocr3-mac-bf16")
            self.assertEqual(ovis["seconds"], self.internal["ovis_mac_summary"]["median_s"])
            self.assertEqual(ovis["handwritten_nes"],
                             next(row[4] for row in self.internal["ovis_full_comparison"] if row[0] == "Handwriting"))

    def test_segmentation_and_dating_omit_private_records_and_broken_runs(self):
        seg = self.public["segmentation"]
        self.assertEqual(len(seg["rows"]), len(self.internal["segmentation"]))
        self.assertEqual({row["name"] for row in seg["public_segmentation"]}, {"CIA CREST", "Lincoln Papers"})
        self.assertFalse(any(re.search(r"\b(c3|g2)\b", row["name"], re.I) for row in seg["rows"]))
        self.assertEqual({row["name"] for row in seg["rows"] if row["std"] is None},
                         {"Qwen3.5 4B fine-tuned (Rented GPU)"})
        local = [row for row in seg["rows"] if row["price_basis"] == "Free on your Mac"]
        self.assertEqual(len(local), sum(bool(row.get("mac")) for row in self.internal["segmentation"]))
        self.assertTrue(all(row["std"] == 0 for row in local))
        dating = self.public["handwriting_dating"]["dating"]["rows"]
        working = [row for row in self.internal["dating"]["open_models"].values()
                   if row["parse_failures"] != row["documents"]]
        self.assertEqual(len(dating), len(working) + 1)
        self.assertTrue(all(row["parse_failures"] < row["documents"] for row in dating))

    def test_no_private_labels_wave_tags_or_images_in_html(self):
        for label, html in (("index.html", self.html), ("global.html", self.global_html),
                            ("collections.html", self.collections_html), ("appendix.html", self.appendix_html)):
            for marker in PRIVATE_MARKERS:
                with self.subTest(page=label, marker=marker):
                    self.assertNotIn(marker, html.casefold())
            with self.subTest(page=label, check="wave_tags"):
                self.assertNotRegex(html, re.compile(r"\bW(?:4[0-9]|5[0-9])\.[a-z0-9-]+\b", re.I))

    def test_sanitization_preserves_public_names_and_cleans_private_names(self):
        names = ("NewsBench", "CIA CREST", "Lincoln Papers", "TABME++", "CHURRO-DS",
                 "Real5-OmniDocBench", "OmniDocBench", "Blackwell", "Bentham", "BiblIA")
        self.assertEqual(public_export.sanitize_text(" / ".join(names)), " / ".join(names))
        for internal, public in (
            ("(Stanford gateway, price estimated)", "(hosted API, est. price)"),
            ("(FarmShare)", "(open GPU)"), ("(Sherlock)", "(open GPU)"), ("(Colab)", "(cloud GPU)"),
            ("(Mac; the Processor's label reader)", "(Mac, 4-bit MLX)"),
            ("(gpt-6.2-sol, prompt c3)", "(GPT-6.2 Sol)"),
            ("Stanton / RG165 / SC0122 / Sasha / Illustrated Review / Shils",
             "Archival Box A / Archival Box B / Archival Box C / Archival Box D / Archival Periodical Box / Archival Folder A"),
        ):
            with self.subTest(internal=internal):
                self.assertEqual(public_export.sanitize_route_name(internal), public)
        self.assertEqual(public_export.sanitize_machine("four NVIDIA L40S, Stanford FarmShare"), "4x NVIDIA L40S")
        self.assertEqual(public_export.sanitize_machine("Apple M3 Pro, 18 GB"), "Apple Silicon Mac (M3 Pro, 18 GB)")
        self.assertEqual(public_export.sanitize_text("A W53.example report"), "A report")
        for internal, public in (
            ("Gemini 4 Hydrogen (Low, Antigravity subscription)", "Gemini 4 Hydrogen"),
            ("GPT-6.2 Sol (subscription, low effort)", "GPT-6.2 Sol"),
            ("Reader via Antigravity CLI at $0 in API charges Wave 2", "Reader"),
        ):
            with self.subTest(internal=internal):
                self.assertEqual(public_export.sanitize_route_name(internal), public)

    def test_json_script_boundary_and_privacy_failure(self):
        template = '<script id="public-data" type="application/json">__DATA__</script>'
        payload = {"name": "</script><script>bad()</script> & Reader"}
        page = public_export.render_public_page(template, payload)
        self.assertEqual(page.count("</script>"), 1)
        self.assertEqual(json.loads("".join(PublicHTML(page).json_chunks)), payload)
        with self.assertRaisesRegex(ValueError, "private marker"):
            public_export.render_public_page(template, {"name": "Stanton"})

    def test_local_ready_badge_distinguishes_in_app_from_open_weight(self):
        bench_root = Path(__file__).resolve().parent
        panel = json.loads((bench_root / "data/panel-data.json").read_text())
        we = panel["public"]["world_era"]
        by_id = {it["id"]: it for it in we["items"]}
        # Strata whose only >=85/within-5 local score comes from unshipped open-weight models must be open_ready.
        for sid in ("N5", "N6", "E2", "E12", "E15", "N22"):
            self.assertEqual(by_id[sid]["verdict"], "open_ready", f"{sid} should be open_ready, not local_ready")
        # Strata where a Processor-offered local reader meets the bar remain local_ready.
        for sid in ("L1", "E4a", "E6", "E7", "E8", "E17", "E18", "L10", "L14", "L24", "L26", "L36", "N7", "N11", "N39"):
            self.assertEqual(by_id[sid]["verdict"], "local_ready", f"{sid} should be local_ready")
            self.assertIsNotNone(by_id[sid]["best_app_local"])
        # Filter and legend labels must match in both site and public global templates.
        for rel in ("site/template.html", "public/global-template.html"):
            text = (bench_root / rel).read_text()
            self.assertIn("Local ready (in app)", text)
            self.assertIn("Open-weight ready (not in app)", text)
            self.assertNotIn("Local / open ready", text)
