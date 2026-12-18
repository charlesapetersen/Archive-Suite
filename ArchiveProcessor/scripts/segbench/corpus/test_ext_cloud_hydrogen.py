"""Offline unit tests for ext_cloud_hydrogen.py. No network, live CLI, or real cache needed."""
from __future__ import annotations

import json
from pathlib import Path
import tempfile
import threading
import time
import unittest

import common as C
import ext_cloud_hydrogen as H
import extension_manifest as E


def _make_page_fixture(
    stage_dir: Path,
    *,
    stratum: str,
    source: str,
    page_id: str,
    truth_text: str,
    img_bytes: bytes,
    language: str = "English",
    script: str = "Latn",
    era: str = "19th century",
    kind: str = "print",
) -> dict:
    stem = f"{source}__{page_id}"
    img_path = stage_dir / f"{stem}.jpg"
    txt_path = stage_dir / f"{stem}.txt"
    img_path.parent.mkdir(parents=True, exist_ok=True)
    img_path.write_bytes(img_bytes)
    txt_path.write_text(truth_text, encoding="utf-8")
    return {
        "stratum": stratum,
        "source": source,
        "page_id": page_id,
        "collection": f"Fixture {stratum}",
        "language": language,
        "script": script,
        "era": era,
        "kind": kind,
        "licence": "CC0-1.0",
        "item_url": f"https://example.org/{stratum}/{page_id}",
        "convention": "Main text in reading order.",
        "contamination": "low",
        "publish_image": False,
        "image_sha256": H.sha256_bytes(img_bytes),
        "truth_sha256": H.sha256_bytes(truth_text.encode("utf-8")),
    }


def _make_receipt(row: dict, prompt_sha256: str, text: str, *, wall_s: float = 2.5, attempt: int = 1) -> dict:
    raw = f"KIND: printed\nTABLE: no\nTEXT:\n{text}"
    return {
        "fingerprint": H.build_fingerprint(row, prompt_sha256),
        "raw": raw,
        "usage": {"output_tokens": 42},
        "wall_s": wall_s,
        "provider_s": wall_s,
        "model_reported": H.MODEL,
        "image_reads": 1,
        "status": "ok" if text.strip() else "empty",
        "attempts": attempt,
    }


class ExtCloudHydrogenTests(unittest.TestCase):
    def test_select_next_strata_prioritizes_no_cloud_and_excludes_scored(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            results_dir = root / "bench-corpus"
            results_dir.mkdir()
            panel_path = root / "panel-data.json"

            # Manifest has 5 strata: E1, L17, N20, N53, N54.
            manifest_rows = [
                {"stratum": sid, "source": "s", "page_id": "p1"}
                for sid in ("N54", "N53", "N20", "L17", "E1")
            ]

            # panel-data.json has Hydrogen on E1, and Sol (no Hydrogen) on L17.
            panel_doc = {
                "public": {
                    "extension_scores": [
                        {"stratum": "E1", "reader": H.READER, "report": "bench-corpus/ext-e1-hydrogen.md"},
                        {"stratum": "L17", "reader": "GPT-6.2 Sol (Codex subscription)", "report": "bench-corpus/ext-l17-sol.md"},
                    ]
                }
            }
            panel_path.write_text(json.dumps(panel_doc), encoding="utf-8")

            # bench-corpus/ has a Hydrogen card for N20 (not yet in panel-data.json).
            (results_dir / "ext-n20-hydrogen-20261217.json").write_text(
                json.dumps({"model": H.MODEL, "rows": [{"stratum": "N20", "reader": H.READER}]}),
                encoding="utf-8",
            )

            # Unscored strata are N53, N54 (no cloud score at all) and L17 (has Sol, missing Hydrogen).
            picked_2 = H.select_next_strata(manifest_rows, results_dir, panel_path, 2)
            self.assertEqual(picked_2, ["N53", "N54"])

            picked_3 = H.select_next_strata(manifest_rows, results_dir, panel_path, 3)
            self.assertEqual(picked_3, ["N53", "N54", "L17"])

            picked_all = H.select_next_strata(manifest_rows, results_dir, panel_path, 10)
            self.assertEqual(picked_all, ["N53", "N54", "L17"])

    def test_pilot_then_parallel_fanout_cached_reuse_and_single_usage_checks(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            stage_dir = root / "stage" / "N53"
            cache_dir = root / "cache"
            results_dir = root / "results"
            results_dir.mkdir()

            rows = [
                _make_page_fixture(
                    stage_dir,
                    stratum="N53",
                    source="fixture",
                    page_id=f"p{i:02d}",
                    truth_text=f"Sample archival line {i} with long ſ.",
                    img_bytes=f"fake-jpg-{i}".encode("utf-8"),
                )
                for i in range(6)
            ]
            C.write_jsonl(results_dir / E.NAME, rows)

            # Pre-cache page 2 to verify cached replies are reused without calling runner.
            prompt_text, _prompt_name, _setting = H.prompt_for_stratum("N53")
            p_sha = H.sha256_bytes(prompt_text.encode("utf-8"))
            pre_cached = _make_receipt(rows[2], p_sha, "Sample archival line 2 with long ſ.")
            H.save_json_atomic(H.receipt_path(cache_dir, rows[2]), pre_cached)

            pilot_done = threading.Event()
            fanout_saw_pilot_done: list[bool] = []
            called_pages: list[str] = []
            call_lock = threading.Lock()
            flaked_once = {"p03": False}
            sleeps: list[float] = []

            def fake_runner(row: dict, _img: Path, _prompt: str, prompt_sha: str, attempt: int) -> dict:
                pid = row["page_id"]
                if pid == "p00":
                    time.sleep(0.02)
                    with call_lock:
                        called_pages.append(pid)
                    pilot_done.set()
                    return _make_receipt(row, prompt_sha, "Sample archival line 0 with long ſ.", attempt=attempt)
                # Every non-pilot page MUST observe pilot_done already set!
                with call_lock:
                    fanout_saw_pilot_done.append(pilot_done.is_set())
                    called_pages.append(pid)
                # Simulate one 429 rate-limit on p03 attempt 1.
                if pid == "p03" and not flaked_once["p03"]:
                    flaked_once["p03"] = True
                    raise H.RateLimitError("429 too many requests")
                idx = int(pid[1:])
                return _make_receipt(row, prompt_sha, f"Sample archival line {idx} with long ſ.", attempt=attempt)

            usage_calls: list[bool] = []

            def fake_usage(dispatch: bool) -> dict:
                usage_calls.append(dispatch)
                if dispatch:
                    return {
                        "weekly": {"remaining": 0.80, "reset": "2026-12-24T00:00:00Z"},
                        "5h": {"remaining": 0.90, "reset": "2026-12-18T05:00:00Z"},
                    }
                return {
                    "weekly": {"remaining": 0.78, "reset": "2026-12-24T00:00:00Z"},
                    "5h": {"remaining": 0.85, "reset": "2026-12-18T05:00:00Z"},
                }

            cards = H.run_batch(
                ["N53"],
                manifest_rows=rows,
                cache_dir=cache_dir,
                results_dir=results_dir,
                search_dirs=[root / "stage"],
                workers=4,
                date_tag="20261217",
                runner=fake_runner,
                usage_fn=fake_usage,
                retry_base_delay_s=0.01,
                sleep_fn=sleeps.append,
                bootstrap_rounds=200,
            )

            # 1. Single usage check before and after the batch.
            self.assertEqual(usage_calls, [True, False])
            # 2. Pilot ran before any fan-out worker started.
            self.assertEqual(called_pages[0], "p00")
            self.assertTrue(all(fanout_saw_pilot_done))
            # 3. Pre-cached p02 was NOT sent to runner.
            self.assertNotIn("p02", called_pages)
            # 4. Rate-limited p03 backed off and succeeded on retry.
            self.assertTrue(len(sleeps) >= 1)
            self.assertEqual(called_pages.count("p03"), 2)

            # 5. Card structure & quota delta verified.
            self.assertEqual(len(cards), 1)
            card = cards[0]
            self.assertEqual(card["model"], H.MODEL)
            self.assertEqual(card["spend"]["api_usd"], 0.0)
            self.assertEqual(card["spend"]["api_cost_fmt"], "$0.0000")
            self.assertEqual(card["collection"]["quota_checks"], 2)
            self.assertEqual(card["collection"]["cached_reused"], 1)
            self.assertEqual(card["collection"]["transport_retries"], 1)
            self.assertEqual(card["collection"]["quota_delta"]["weekly_delta"], -0.02)
            self.assertEqual(card["collection"]["quota_delta"]["5h_delta"], -0.05)

            # 6. Second run reuses 100% of cached replies with zero new runner calls.
            called_pages.clear()
            H.run_batch(
                ["N53"],
                manifest_rows=rows,
                cache_dir=cache_dir,
                results_dir=results_dir,
                search_dirs=[root / "stage"],
                workers=4,
                date_tag="20261217",
                runner=fake_runner,
                usage_fn=fake_usage,
                bootstrap_rounds=200,
            )
            self.assertEqual(called_pages, [])

    def test_score_only_and_dry_run_exact_metrics_and_card_emission(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            stage_dir = root / "stage" / "N53"
            cache_dir = root / "cache"
            results_dir = root / "results"
            results_dir.mkdir()

            rows = [
                _make_page_fixture(
                    stage_dir,
                    stratum="N53",
                    source="fixture",
                    page_id="p01",
                    truth_text="First page with long ſ.",
                    img_bytes=b"img-1",
                ),
                _make_page_fixture(
                    stage_dir,
                    stratum="N53",
                    source="fixture",
                    page_id="p02",
                    truth_text="Second page exact text.",
                    img_bytes=b"img-2",
                ),
                _make_page_fixture(
                    stage_dir,
                    stratum="N53",
                    source="fixture",
                    page_id="p03",
                    truth_text="Third page with errors.",
                    img_bytes=b"img-3",
                ),
            ]
            C.write_jsonl(results_dir / E.NAME, rows)

            prompt_text, _prompt_name, _setting = H.prompt_for_stratum("N53")
            p_sha = H.sha256_bytes(prompt_text.encode("utf-8"))

            # p01 exact match (1.0), p02 exact match (1.0), p03 partial match (<1.0).
            H.save_json_atomic(H.receipt_path(cache_dir, rows[0]), _make_receipt(rows[0], p_sha, "First page with long ſ."))
            H.save_json_atomic(H.receipt_path(cache_dir, rows[1]), _make_receipt(rows[1], p_sha, "Second page exact text."))
            H.save_json_atomic(H.receipt_path(cache_dir, rows[2]), _make_receipt(rows[2], p_sha, "Third page wrong words."))

            # Dry-run reports 3/3 cached and writes no measurement cards.
            dry = H.run_batch(
                ["N53"],
                manifest_rows=rows,
                cache_dir=cache_dir,
                results_dir=results_dir,
                search_dirs=[root / "stage"],
                dry_run=True,
                date_tag="20261217",
            )
            self.assertEqual(dry[0]["cached"], 3)
            self.assertEqual(dry[0]["remaining"], 0)
            self.assertFalse((results_dir / "ext-n53-hydrogen-20261217.json").exists())

            # Score-only scores offline and writes JSON + Markdown cards + private cache files.
            cards = H.run_batch(
                ["N53"],
                manifest_rows=rows,
                cache_dir=cache_dir,
                results_dir=results_dir,
                search_dirs=[root / "stage"],
                score_only=True,
                date_tag="20261217",
                bootstrap_rounds=200,
            )
            json_card_path = results_dir / "ext-n53-hydrogen-20261217.json"
            md_card_path = results_dir / "ext-n53-hydrogen-20261217.md"
            self.assertTrue(json_card_path.exists())
            self.assertTrue(md_card_path.exists())
            self.assertTrue((cache_dir / "N53" / "per-page-scores.jsonl").exists())
            self.assertTrue((cache_dir / "N53" / "responses.jsonl").exists())
            self.assertTrue((cache_dir / "N53" / "score-aggregate.json").exists())

            loaded = json.loads(json_card_path.read_text(encoding="utf-8"))
            self.assertEqual(loaded, cards[0])
            row_entry = loaded["rows"][0]
            self.assertEqual(row_entry["stratum"], "N53")
            self.assertEqual(row_entry["pages"], 3)
            self.assertEqual(row_entry["with_text"], 3)
            self.assertEqual(row_entry["median_nes"], 1.0)
            self.assertGreater(row_entry["nes"], 0.8)
            self.assertLess(row_entry["nes"], 1.0)
            self.assertGreater(row_entry["word_f1"], 0.8)
            self.assertGreater(row_entry["chrf"], 0.7)
            self.assertEqual(row_entry["report"], "bench-corpus/ext-n53-hydrogen-20261217.md")
            self.assertIn("## Measurement card", md_card_path.read_text(encoding="utf-8"))
            self.assertIn("$0.0000", md_card_path.read_text(encoding="utf-8"))

    def test_decode_agy_stdout_contract(self):
        row = {
            "stratum": "N53",
            "page_id": "p01",
            "image_sha256": "a" * 64,
            "truth_sha256": "b" * 64,
        }
        attachment = Path("/tmp/page.jpg")
        events = [
            {"init": {"model": H.MODEL}},
            {
                "step_update": {
                    "tool_name": "read_file",
                    "state": "DONE",
                    "tool_info": {"parameters": {"Path": str(attachment)}},
                }
            },
            {
                "result": {
                    "status": "SUCCESS",
                    "response": "KIND: printed\nTABLE: no\nTEXT:\nHello world",
                    "duration_seconds": 3.2,
                    "usage": {"output_tokens": 12},
                }
            },
        ]
        stdout = "\n".join(json.dumps(e) for e in events)
        rec = H.decode_agy_stdout(stdout, row, attachment, "c" * 64, 3.5, 1)
        self.assertEqual(rec["model_reported"], H.MODEL)
        self.assertEqual(rec["image_reads"], 1)
        self.assertEqual(rec["status"], "ok")
        self.assertEqual(H.extract_text(rec["raw"]), "Hello world")

        # Reject wrong tool
        bad_events = [
            events[0],
            {"step_update": {"tool_name": "run_command", "state": "DONE", "tool_info": {"parameters": {}}}},
            events[2],
        ]
        with self.assertRaisesRegex(RuntimeError, "image-reading contract"):
            H.decode_agy_stdout("\n".join(json.dumps(e) for e in bad_events), row, attachment, "c" * 64, 1.0, 1)


if __name__ == "__main__":
    unittest.main()
