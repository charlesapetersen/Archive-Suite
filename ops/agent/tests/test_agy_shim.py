"""Tests for ops/autonomous/bin/agy — unattended model ceiling and quota floor shim."""

import json
import os
import stat
import subprocess
import tempfile
import unittest
from pathlib import Path

SHIM = Path(__file__).resolve().parents[2] / "autonomous" / "bin" / "agy"


class TestAgyShim(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp(prefix="agy-shim-test-"))
        self.fake_real = self.tmp / "fake-agy"
        self.fake_real.write_text("#!/bin/sh\necho REAL_AGY:$*\n")
        self.fake_real.chmod(0o755)
        self.cache = self.tmp / "usage-cache.json"
        self._write_usage(weekly=15.5, session=52.1)

    def tearDown(self):
        for p in sorted(self.tmp.rglob("*"), reverse=True):
            p.unlink(missing_ok=True)
        self.tmp.rmdir()

    def _write_usage(self, weekly, session):
        self.cache.write_text(json.dumps({
            "gemini": {
                "last_good": {
                    "windows": [
                        {"role": "session", "used_percent": session},
                        {"role": "weekly", "used_percent": weekly},
                    ]
                }
            }
        }))

    def _run(self, args, unattended="1", cache=True):
        env = os.environ.copy()
        env["ARCHIVE_REAL_TOOL"] = str(self.fake_real)
        if unattended is None:
            env.pop("ARCHIVE_UNATTENDED", None)
        else:
            env["ARCHIVE_UNATTENDED"] = unattended
        if cache:
            env["ARCHIVE_USAGE_CACHE"] = str(self.cache)
        else:
            env["ARCHIVE_USAGE_CACHE"] = str(self.tmp / "missing.json")
        return subprocess.run(
            [str(SHIM)] + args,
            env=env,
            capture_output=True,
            text=True,
        )

    def test_shim_is_executable(self):
        mode = SHIM.stat().st_mode
        self.assertTrue(mode & stat.S_IXUSR)

    def test_interactive_passthrough_even_without_model_or_top_tier(self):
        r = self._run(["-p", "audit"], unattended=None)
        self.assertEqual(r.returncode, 0)
        self.assertIn("REAL_AGY:-p audit", r.stdout)

        r2 = self._run(["-p", "audit", "--model", "gemini-4-carbon-high"], unattended="0")
        self.assertEqual(r2.returncode, 0)
        self.assertIn("REAL_AGY:-p audit --model gemini-4-carbon-high", r2.stdout)

    def test_unattended_meta_subcommands_pass_through(self):
        for args in [["usage", "--json"], ["--version"], ["--help"], ["models"]]:
            r = self._run(args, unattended="1")
            self.assertEqual(r.returncode, 0, f"failed for {args}: {r.stderr}")
            self.assertIn("REAL_AGY:", r.stdout)

    def test_unattended_refuses_missing_model(self):
        r = self._run(["-p", "audit"], unattended="1")
        self.assertEqual(r.returncode, 2)
        self.assertIn("explicit --model", r.stderr)

    def test_unattended_refuses_top_tier_models(self):
        for flag in [
            ["--model", "gemini-4-carbon-high"],
            ["--model=gemini-4-carbon-medium"],
            ["-m", "Gemini-4-Carbon-High"],
            ["-m=gemini-ultra"],
            ["--model", "claude-opus-4"],
        ]:
            r = self._run(["-p", "audit"] + flag, unattended="1")
            self.assertEqual(r.returncode, 2, f"should refuse {flag}")
            self.assertIn("top-tier model", r.stderr)

    def test_unattended_allows_explicit_non_top_tier_model_under_quota(self):
        r = self._run(["-p", "audit", "--model", "gemini-4-hydrogen-low"], unattended="1")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("REAL_AGY:-p audit --model gemini-4-hydrogen-low", r.stdout)

    def test_unattended_refuses_when_weekly_or_session_quota_at_floor(self):
        self._write_usage(weekly=90.0, session=20.0)
        r = self._run(["-p", "audit", "--model", "gemini-4-neon-medium"], unattended="1")
        self.assertEqual(r.returncode, 2)
        self.assertIn("weekly usage is 90.0%", r.stderr)

        self._write_usage(weekly=20.0, session=88.5)
        r2 = self._run(["-p", "audit", "--model", "gemini-4-neon-medium"], unattended="1")
        self.assertEqual(r2.returncode, 2)
        self.assertIn("5-hour session usage is 88.5%", r2.stderr)

    def test_unattended_tolerates_missing_usage_cache(self):
        r = self._run(["-p", "audit", "--model", "gemini-4-neon-medium"], unattended="1", cache=False)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("REAL_AGY:", r.stdout)


if __name__ == "__main__":
    unittest.main()
