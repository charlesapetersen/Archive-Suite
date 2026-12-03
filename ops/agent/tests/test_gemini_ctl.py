"""Unit tests for ops/agent/gemini-ctl (owner Option 3, 2026-12-02)."""
import importlib.machinery
import importlib.util
import json
import os
import stat
import subprocess
import tempfile
import time
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parent.parent / "gemini-ctl"


def load_gemini_ctl():
    loader = importlib.machinery.SourceFileLoader("gemini_ctl_mod", str(SCRIPT))
    spec = importlib.util.spec_from_loader("gemini_ctl_mod", loader)
    mod = importlib.util.module_from_spec(spec)
    loader.exec_module(mod)
    return mod


class GeminiCtlTests(unittest.TestCase):
    def setUp(self):
        self.mod = load_gemini_ctl()
        self.tmp = tempfile.TemporaryDirectory(prefix="gemini-ctl-test-")
        self.root = Path(self.tmp.name)
        self.suite_state = self.root / "suite-state"
        self.mgr_state = self.root / "mgr-state"
        self.wt_root = self.root / "worktrees"
        self.suite_state.mkdir()
        self.mgr_state.mkdir()
        self.wt_root.mkdir()
        self.fake_claude = self.root / "fake-claude"
        self.fake_claude.write_text("#!/bin/sh\necho fake-claude\n", encoding="utf-8")
        self.fake_claude.chmod(0o755)
        self.env = {
            **os.environ,
            "ARCHIVE_SUITE_STATE": str(self.suite_state),
            "AGENT_MANAGER_STATE": str(self.mgr_state),
            "ARCHIVE_SUITE_WORKTREE_ROOT": str(self.wt_root),
            "GEMINI_CTL_CLAUDE": str(self.fake_claude),
            "ANTHROPIC_API_KEY": "sk-test-should-be-stripped",
            "OPENAI_API_KEY": "sk-test-should-be-stripped",
            "GEMINI_API_KEY": "gm-test-should-be-stripped",
        }

    def tearDown(self):
        self.tmp.cleanup()

    def _run(self, *args):
        return subprocess.run(
            ["/usr/bin/python3", str(SCRIPT), *args],
            env=self.env,
            capture_output=True,
            text=True,
        )

    def _write_status(self, claude_state="open", claude_5h=20.0, claude_wk=50.0, codex_state="stopped", codex_wk=100.0, token_expired=False):
        now = time.time()
        data = {
            "pool": {
                "subs": {
                    "claude": {"state": claude_state, "used_percent": claude_wk, "why": None},
                    "codex": {"state": codex_state, "used_percent": codex_wk, "why": "weekly limit"},
                }
            },
            "usage": [
                {
                    "provider": "claude",
                    "readings": [{"token_expired": token_expired}],
                    "windows": [
                        {"role": "session", "used_percent": claude_5h, "read_at": now, "reset_passed": False},
                        {"role": "weekly", "used_percent": claude_wk, "read_at": now, "reset_passed": False},
                    ],
                },
                {
                    "provider": "codex",
                    "readings": [{"token_expired": False}],
                    "windows": [
                        {"role": "weekly", "used_percent": codex_wk, "read_at": now, "reset_passed": False},
                    ],
                },
            ],
        }
        (self.mgr_state / "status.json").write_text(json.dumps(data), encoding="utf-8")

    def test_start_status_renew_stop_lifecycle(self):
        self._write_status()
        # Initially Agent Manager controls
        r0 = self._run("status", "--json")
        self.assertEqual(r0.returncode, 0, r0.stderr)
        self.assertEqual(json.loads(r0.stdout)["controller"], "agent-manager")

        # Start acquires lease
        r1 = self._run("start", "--ttl", "900", "--why", "test sprint")
        self.assertEqual(r1.returncode, 0, r1.stderr)
        lease_file = self.suite_state / "paused-for-gemini"
        self.assertTrue(lease_file.is_file())
        r2 = self._run("status", "--json")
        st = json.loads(r2.stdout)
        self.assertEqual(st["controller"], "gemini")
        self.assertTrue(st["lease"]["active"])
        self.assertEqual(st["lease"]["why"], "test sprint")

        # Renew extends TTL
        r3 = self._run("renew", "--ttl", "1800", "--json")
        self.assertEqual(r3.returncode, 0, r3.stderr)
        self.assertEqual(json.loads(r3.stdout)["ttl_seconds"], 1800)

        # Stop clears lease and hands back to Agent Manager
        r4 = self._run("stop")
        self.assertEqual(r4.returncode, 0, r4.stderr)
        self.assertFalse(lease_file.exists())
        r5 = self._run("status", "--json")
        self.assertEqual(json.loads(r5.stdout)["controller"], "agent-manager")

    def test_dispatch_dry_run_strips_api_keys_and_checks_quotas(self):
        self._write_status(claude_5h=25.0, claude_wk=60.0)
        r = self._run("dispatch", "W49.notes-preview-s055", "--agent", "claude", "--brief", "Fix S-055", "--dry-run")
        self.assertEqual(r.returncode, 0, r.stderr)
        out = json.loads(r.stdout)
        self.assertTrue(out["dry_run"])
        self.assertEqual(out["api_keys_present"], [])
        self.assertEqual(out["argv"][0], str(self.fake_claude))
        self.assertIn("--permission-mode", out["argv"])
        # Must never touch claims directory during dry-run or dispatch
        self.assertFalse((self.suite_state / "claims").exists())

    def test_dispatch_refuses_when_claude_5h_over_ceiling_or_token_expired(self):
        self._write_status(claude_5h=91.0, claude_wk=60.0)
        r = self._run("dispatch", "W49.notes-preview-s055", "--agent", "claude", "--brief", "Fix S-055", "--dry-run")
        self.assertEqual(r.returncode, 4)
        self.assertIn("5-hour window", r.stderr)

        self._write_status(claude_5h=10.0, claude_wk=50.0, token_expired=True)
        r2 = self._run("dispatch", "W49.notes-preview-s055", "--agent", "claude", "--brief", "Fix S-055", "--dry-run")
        self.assertEqual(r2.returncode, 4)
        self.assertIn("token is expired", r2.stderr)

    def test_dispatch_refuses_when_codex_stopped(self):
        self._write_status(codex_state="stopped", codex_wk=100.0)
        r = self._run("dispatch", "W49.notes-preview-s055", "--agent", "codex", "--brief", "Fix S-055", "--dry-run")
        self.assertEqual(r.returncode, 4)
        self.assertIn("stopped", r.stderr)

    def test_dispatch_refuses_when_item_actively_claimed_by_agent_manager(self):
        self._write_status()
        claim_dir = self.suite_state / "claims" / "W49.notes-preview-s055"
        claim_dir.mkdir(parents=True)
        (claim_dir / "owner.json").write_text(
            json.dumps({"pid": os.getpid(), "agent": "claude"}), encoding="utf-8"
        )
        r = self._run("dispatch", "W49.notes-preview-s055", "--agent", "claude", "--brief", "Fix S-055", "--dry-run")
        self.assertEqual(r.returncode, 3)
        self.assertIn("already claimed", r.stderr)


if __name__ == "__main__":
    unittest.main()
