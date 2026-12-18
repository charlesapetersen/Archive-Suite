"""Tests for ArchiveOCRBench/build.py's input-hash-keyed frozen-baseline disk cache."""
import os
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

HERE = Path(__file__).resolve().parent
if str(HERE) not in sys.path:
    sys.path.insert(0, str(HERE))

import build  # noqa: E402
import difficulty  # noqa: E402


class BaselineCacheTests(unittest.TestCase):
    def test_env_var_controls_cache_path(self):
        with mock.patch.dict(os.environ, {}, clear=False):
            os.environ.pop("ARCHIVE_OCRBENCH_CACHE", None)
            self.assertEqual(build.baseline_cache_path(), build.DEFAULT_BASELINE_CACHE)
        for disabled in ("0", "false", "OFF", "no"):
            with mock.patch.dict(os.environ, {"ARCHIVE_OCRBENCH_CACHE": disabled}, clear=False):
                self.assertIsNone(build.baseline_cache_path())
        with mock.patch.dict(os.environ, {"ARCHIVE_OCRBENCH_CACHE": "/tmp/custom-cache.json"}, clear=False):
            self.assertEqual(build.baseline_cache_path(), Path("/tmp/custom-cache.json"))

    def test_bootstrap_cache_hit_equals_miss_and_invalidates(self):
        deltas = [0.01 * ((i % 7) - 3) for i in range(40)]
        expected = build.bootstrap(deltas, rounds=1000, seed=0, cache=None)
        with tempfile.TemporaryDirectory() as tmp:
            cache_file = Path(tmp) / "cache.json"
            cache1 = build._BaselineCache(cache_file)
            got1 = build.bootstrap(deltas, rounds=1000, seed=0, cache=cache1)
            cache1.save()
            self.assertEqual(got1, expected)
            self.assertTrue(cache_file.exists())

            # Warm hit must not call _bootstrap_compute
            cache2 = build._BaselineCache(cache_file)
            with mock.patch.object(build, "_bootstrap_compute", side_effect=AssertionError("should hit cache")):
                got2 = build.bootstrap(deltas, rounds=1000, seed=0, cache=cache2)
            self.assertEqual(got2, expected)

            # Mutating inputs invalidates cache
            modified = list(deltas)
            modified[0] += 0.001
            got3 = build.bootstrap(modified, rounds=1000, seed=0, cache=cache2)
            self.assertEqual(got3, build.bootstrap(modified, rounds=1000, seed=0, cache=None))
            self.assertNotEqual(
                build._bootstrap_cache_key(deltas, 1000, 0),
                build._bootstrap_cache_key(modified, 1000, 0),
            )
            self.assertNotEqual(
                build._bootstrap_cache_key(deltas, 1000, 0),
                build._bootstrap_cache_key(deltas, 2000, 0),
            )
            self.assertNotEqual(
                build._bootstrap_cache_key(deltas, 1000, 0),
                build._bootstrap_cache_key(deltas, 1000, 1),
            )

    def test_difficulty_cache_preserves_key_order_and_invalidates_on_input_or_file_change(self):
        # Insertion order of dict keys must survive disk round-trip (used by difficulty.report)
        fake_result = {
            "pages": 96,
            "bulk": {"printed": {"pages": 10}, "handwritten": {"pages": 5}, "typewritten": {"pages": 8}},
            "routes": [{"id": "b"}, {"id": "a"}],
        }
        prices = {"a": 1.5, "b": 0.0}
        names = {"a": "Route A", "b": "Route B"}
        app_routes = ["a", "b"]
        fitted = {"a", "b"}

        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            cache_file = tmp_path / "cache.json"
            fake_pages = tmp_path / "ocr-pages.csv"
            fake_agree = tmp_path / "ocr-pages-agree.csv"
            fake_pages.write_text("route,page\na,p001\n", encoding="utf-8")
            fake_agree.write_text("a,b,page,nes\n", encoding="utf-8")

            with mock.patch.object(difficulty, "PAGES_CSV", fake_pages), \
                 mock.patch.object(difficulty, "AGREE_CSV", fake_agree), \
                 mock.patch.object(difficulty, "BULK", tmp_path / "missing-bulk.json"), \
                 mock.patch.object(difficulty, "BULK_PAGES", tmp_path / "missing-pages.csv"), \
                 mock.patch.object(difficulty, "BULK_VISION", tmp_path / "missing-vision.csv"):
                calls = []

                def fake_analyse(*args, **kwargs):
                    calls.append((args, kwargs))
                    return fake_result

                with mock.patch.object(difficulty, "analyse", side_effect=fake_analyse):
                    cache1 = build._BaselineCache(cache_file)
                    out1 = build.cached_difficulty_analyse(prices, names, app_routes, fitted=fitted, cache=cache1)
                    cache1.save()
                    self.assertEqual(len(calls), 1)
                    self.assertEqual(out1, fake_result)

                    # Reload from disk -> cache hit and exact key order preserved
                    cache2 = build._BaselineCache(cache_file)
                    out2 = build.cached_difficulty_analyse(prices, names, app_routes, fitted=fitted, cache=cache2)
                    self.assertEqual(len(calls), 1)
                    self.assertEqual(out2, fake_result)
                    self.assertEqual(list(out2["bulk"].keys()), ["printed", "handwritten", "typewritten"])

                    # Changing an input price triggers recompute
                    build.cached_difficulty_analyse({"a": 2.0, "b": 0.0}, names, app_routes, fitted=fitted, cache=cache2)
                    self.assertEqual(len(calls), 2)

                    # Changing app_routes order triggers recompute
                    build.cached_difficulty_analyse(prices, names, ["b", "a"], fitted=fitted, cache=cache2)
                    self.assertEqual(len(calls), 3)

                    # Changing input CSV bytes triggers recompute
                    fake_pages.write_text("route,page\na,p001\nb,p002\n", encoding="utf-8")
                    build.cached_difficulty_analyse(prices, names, app_routes, fitted=fitted, cache=cache2)
                    self.assertEqual(len(calls), 4)

    def test_corrupt_and_unwritable_cache_fall_back_gracefully(self):
        deltas = [0.1, -0.05, 0.02, 0.0, 0.03]
        expected = build.bootstrap(deltas, rounds=500, seed=0, cache=None)
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            # Corrupt cache file
            corrupt = tmp_path / "corrupt.json"
            corrupt.write_text("{not valid json", encoding="utf-8")
            cache = build._BaselineCache(corrupt)
            self.assertEqual(build.bootstrap(deltas, rounds=500, seed=0, cache=cache), expected)
            cache.save()
            # Corrupt file is overwritten with valid JSON on save
            reloaded = build._BaselineCache(corrupt)
            with mock.patch.object(build, "_bootstrap_compute", side_effect=AssertionError("should hit")):
                self.assertEqual(build.bootstrap(deltas, rounds=500, seed=0, cache=reloaded), expected)

            # Unwritable parent (file blocking directory creation)
            blocker = tmp_path / "blocker"
            blocker.write_text("file", encoding="utf-8")
            unwritable_cache = build._BaselineCache(blocker / "nested" / "cache.json")
            self.assertEqual(build.bootstrap(deltas, rounds=500, seed=0, cache=unwritable_cache), expected)
            unwritable_cache.save()  # must not raise


if __name__ == "__main__":
    unittest.main()
