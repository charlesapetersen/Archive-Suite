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
        self.fake_codex = self.root / "fake-codex"
        self.fake_codex.write_text("#!/bin/sh\necho fake-codex\n", encoding="utf-8")
        self.fake_codex.chmod(0o755)
        self.codex_home = self.root / "codex-home"
        self.codex_home.mkdir()
        (self.codex_home / "auth.json").write_text(json.dumps({"auth_mode": "chatgpt"}), encoding="utf-8")
        self.env = {
            **os.environ,
            "ARCHIVE_SUITE_STATE": str(self.suite_state),
            "AGENT_MANAGER_STATE": str(self.mgr_state),
            "ARCHIVE_SUITE_WORKTREE_ROOT": str(self.wt_root),
            "GEMINI_CTL_CLAUDE": str(self.fake_claude),
            "GEMINI_CTL_CODEX": str(self.fake_codex),
            "GEMINI_CTL_LONG_TOKEN_OFF": "1",
            "CODEX_HOME": str(self.codex_home),
            "ANTHROPIC_API_KEY": "sk-test-should-be-stripped",
            "OPENAI_API_KEY": "sk-test-should-be-stripped",
            "GEMINI_API_KEY": "gm-test-should-be-stripped",
        }

    def tearDown(self):
        self.tmp.cleanup()

    def _run(self, *args, env_override=None):
        env = dict(self.env)
        if env_override:
            env.update(env_override)
        return subprocess.run(
            ["/usr/bin/python3", str(SCRIPT), *args],
            env=env,
            capture_output=True,
            text=True,
        )

    def _write_status(
        self,
        claude_state="open",
        claude_5h=20.0,
        claude_wk=50.0,
        claude_wk_reset=None,
        codex_state="stopped",
        codex_5h=None,
        codex_wk=100.0,
        codex_wk_reset=None,
        token_expired=False,
        long_token=False,
        signed_out=False,
        key="subscriptions",
    ):
        now = time.time()
        codex_windows = [
            {
                "role": "weekly",
                "used_percent": codex_wk,
                "read_at": now,
                "resets_at": codex_wk_reset if codex_wk_reset is not None else now + 86400,
                "reset_passed": False,
            },
        ]
        if codex_5h is not None:
            codex_windows.append(
                {
                    "role": "session",
                    "used_percent": codex_5h,
                    "read_at": now,
                    "resets_at": now + 3600,
                    "reset_passed": False,
                }
            )
        data = {
            "pool": {
                "subs": {
                    "claude": {
                        "state": claude_state,
                        "used_percent": claude_wk,
                        "resets_at": claude_wk_reset if claude_wk_reset is not None else now + 172800,
                        "why": None if claude_state == "open" else "weekly limit",
                    },
                    "codex": {
                        "state": codex_state,
                        "used_percent": codex_wk,
                        "resets_at": codex_wk_reset if codex_wk_reset is not None else now + 86400,
                        "why": None if codex_state == "open" else "weekly limit",
                    },
                }
            },
            key: [
                {
                    "provider": "claude",
                    "readings": [
                        {
                            "token_expired": token_expired,
                            "long_token": long_token,
                            "signed_out": signed_out,
                        }
                    ],
                    "windows": [
                        {"role": "session", "used_percent": claude_5h, "read_at": now, "resets_at": now + 3600, "reset_passed": False},
                        {
                            "role": "weekly",
                            "used_percent": claude_wk,
                            "read_at": now,
                            "resets_at": claude_wk_reset if claude_wk_reset is not None else now + 172800,
                            "reset_passed": False,
                        },
                    ],
                },
                {
                    "provider": "codex",
                    "readings": [{"token_expired": False}],
                    "windows": codex_windows,
                },
            ],
        }
        (self.mgr_state / "status.json").write_text(json.dumps(data), encoding="utf-8")

    def test_start_status_renew_stop_lifecycle(self):
        self._install_stop_gate(self._init_temp_repo())
        self._write_status()
        # Initially Agent Manager controls
        r0 = self._run("status", "--json")
        self.assertEqual(r0.returncode, 0, r0.stderr)
        st0 = json.loads(r0.stdout)
        self.assertEqual(st0["controller"], "agent-manager")
        # Live status.json uses "subscriptions": verify 5h reading is parsed (not None) and recommendation points to claude.
        self.assertEqual(st0["quotas"]["claude"]["session_percent"], 20.0)
        self.assertEqual(st0["recommended_agent"], "claude")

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
        r4 = self._run("stop", env_override={"AUTONOMOUS_GATE_ONLY": "coherence"})
        self.assertEqual(r4.returncode, 0, r4.stderr)
        self.assertIn("HEALTH GATE: GREEN", r4.stderr)
        self.assertFalse(lease_file.exists())
        r5 = self._run("status", "--json")
        self.assertEqual(json.loads(r5.stdout)["controller"], "agent-manager")

    def test_dispatch_claude_dry_run_includes_allow_deny_and_exhausts_up_to_99_percent(self):
        # Owner 2026-12-04: no weekly or 5h ceiling below 100% — 99% weekly and 96% 5h must be allowed.
        self._write_status(claude_5h=96.0, claude_wk=99.0)
        r = self._run(
            "dispatch", "W49.notes-preview-s055",
            "--agent", "claude",
            "--model", "opus",
            "--effort", "medium",
            "--brief", "Fix S-055",
            "--dry-run",
        )
        self.assertEqual(r.returncode, 0, r.stderr)
        out = json.loads(r.stdout)
        self.assertTrue(out["dry_run"])
        self.assertEqual(out["agent"], "claude")
        self.assertEqual(out["api_keys_present"], [])
        self.assertEqual(out["unattended"], "1")
        self.assertEqual(out["argv"][0], str(self.fake_claude))
        self.assertIn("--permission-mode", out["argv"])
        self.assertIn("--allowedTools", out["argv"])
        self.assertIn("Edit", out["argv"])
        self.assertIn("Bash", out["argv"])
        self.assertIn("--disallowedTools", out["argv"])
        self.assertIn("Bash(hdiutil:*)", out["argv"])
        self.assertIn("--add-dir", out["argv"])
        self.assertIn("--model", out["argv"])
        self.assertIn("opus", out["argv"])
        self.assertIn("--effort", out["argv"])
        # Must never touch claims directory during dry-run or dispatch
        self.assertFalse((self.suite_state / "claims").exists())

    def test_dispatch_codex_dry_run_uses_approve_for_me_add_dir_and_no_weekly_ceiling(self):
        # 99% weekly and 85% 5h must be allowed (no 30%/95% early caps).
        self._write_status(claude_state="stopped", claude_wk=100.0, codex_state="open", codex_5h=85.0, codex_wk=99.0)
        r = self._run(
            "dispatch", "W49.proc-fix-s069",
            "--agent", "codex",
            "--model", "gpt-6.2-sol",
            "--effort", "high",
            "--brief", "Fix S-069",
            "--dry-run",
        )
        self.assertEqual(r.returncode, 0, r.stderr)
        out = json.loads(r.stdout)
        self.assertEqual(out["agent"], "codex")
        self.assertIn("--approve-for-me", out["argv"])
        self.assertNotIn("--full-auto", out["argv"])
        self.assertIn("--add-dir", out["argv"])
        self.assertIn("-m", out["argv"])
        self.assertIn("gpt-6.2-sol", out["argv"])
        self.assertIn("model_reasoning_effort=high", out["argv"])
        self.assertEqual(out["unattended"], "1")

    def test_dispatch_codex_refuses_non_chatgpt_auth(self):
        self._write_status(codex_state="open", codex_wk=20.0)
        (self.codex_home / "auth.json").write_text(json.dumps({"auth_mode": "apikey"}), encoding="utf-8")
        r = self._run("dispatch", "W49.notes-preview-s055", "--agent", "codex", "--brief", "Fix", "--dry-run")
        self.assertEqual(r.returncode, 4)
        self.assertIn("ChatGPT subscription", r.stderr)

    def test_dispatch_refuses_only_when_exhausted_or_unauthenticated(self):
        # 100% 5h window -> refused
        self._write_status(claude_5h=100.0, claude_wk=60.0)
        r = self._run("dispatch", "W49.notes-preview-s055", "--agent", "claude", "--brief", "Fix S-055", "--dry-run")
        self.assertEqual(r.returncode, 4)
        self.assertIn("5-hour window is exhausted", r.stderr)

        # 100% weekly window -> refused
        self._write_status(claude_5h=10.0, claude_wk=100.0)
        r_wk = self._run("dispatch", "W49.notes-preview-s055", "--agent", "claude", "--brief", "Fix S-055", "--dry-run")
        self.assertEqual(r_wk.returncode, 4)
        self.assertIn("weekly window is exhausted", r_wk.stderr)

        # Expired login without long token -> refused
        self._write_status(claude_5h=10.0, claude_wk=50.0, token_expired=True, long_token=False)
        r2 = self._run("dispatch", "W49.notes-preview-s055", "--agent", "claude", "--brief", "Fix S-055", "--dry-run")
        self.assertEqual(r2.returncode, 4)
        self.assertIn("token is expired", r2.stderr)

        # Expired login WITH long token active -> allowed!
        self._write_status(claude_5h=10.0, claude_wk=50.0, token_expired=True, long_token=True)
        r3 = self._run("dispatch", "W49.notes-preview-s055", "--agent", "claude", "--brief", "Fix S-055", "--dry-run")
        self.assertEqual(r3.returncode, 0, r3.stderr)

    def test_dispatch_auto_prefers_soonest_reset_and_exhausts_both_before_refusing(self):
        now = time.time()
        # Both open: codex resets sooner -> auto chooses codex so expiring allowance is exhausted first.
        self._write_status(
            claude_state="open", claude_wk=20.0, claude_wk_reset=now + 200000,
            codex_state="open", codex_wk=60.0, codex_wk_reset=now + 36000,
        )
        r1 = self._run("dispatch", "W49.auto-test", "--agent", "auto", "--brief", "Do work", "--dry-run")
        self.assertEqual(r1.returncode, 0, r1.stderr)
        self.assertEqual(json.loads(r1.stdout)["agent"], "codex")

        # Codex exhausted, Claude at 98% -> auto chooses claude to exhaust it.
        self._write_status(claude_state="open", claude_wk=98.0, codex_state="stopped", codex_wk=100.0)
        r2 = self._run("dispatch", "W49.auto-test", "--brief", "Do work", "--dry-run")
        self.assertEqual(r2.returncode, 0, r2.stderr)
        self.assertEqual(json.loads(r2.stdout)["agent"], "claude")

        # Both exhausted -> auto refuses cleanly so Gemini knows to take overflow.
        self._write_status(claude_state="stopped", claude_wk=100.0, codex_state="stopped", codex_wk=100.0)
        r3 = self._run("dispatch", "W49.auto-test", "--agent", "auto", "--brief", "Do work", "--dry-run")
        self.assertEqual(r3.returncode, 4)
        self.assertIn("no Claude/Codex subscription available", r3.stderr)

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

    def _init_temp_repo(self):
        """Create a temp git repo with a bare `origin` remote so cleanup tests never touch the real repo."""
        origin = self.root / "origin.git"
        repo = self.root / "primary checkout"
        subprocess.run(["/usr/bin/git", "init", "--bare", "-b", "main", str(origin)], check=True, capture_output=True)
        subprocess.run(["/usr/bin/git", "init", "-b", "main", str(repo)], check=True, capture_output=True)
        subprocess.run(["/usr/bin/git", "-C", str(repo), "config", "user.name", "Test"], check=True)
        subprocess.run(["/usr/bin/git", "-C", str(repo), "config", "user.email", "test@example.com"], check=True)
        (repo / "README.md").write_text("init\n", encoding="utf-8")
        (repo / ".gitignore").write_text("/.maintenance/\n", encoding="utf-8")
        subprocess.run(["/usr/bin/git", "-C", str(repo), "add", "README.md", ".gitignore"], check=True)
        subprocess.run(["/usr/bin/git", "-C", str(repo), "commit", "-m", "init"], check=True, capture_output=True)
        subprocess.run(["/usr/bin/git", "-C", str(repo), "remote", "add", "origin", str(origin)], check=True)
        subprocess.run(["/usr/bin/git", "-C", str(repo), "push", "-u", "origin", "main"], check=True, capture_output=True)
        self.env["ARCHIVE_SUITE_REPO"] = str(repo)
        return repo

    def _install_stop_gate(self, repo, *, verdict=None, before_verdict=""):
        maintenance = repo / ".maintenance"
        maintenance.mkdir(exist_ok=True)
        (maintenance / "AUTONOMOUS_PLAN.md").write_text("fixture plan\n", encoding="utf-8")
        (maintenance / "gui-vm-next-app").write_text("fixture rotation\n", encoding="utf-8")
        scripts = repo / "ops" / "autonomous"
        scripts.mkdir(parents=True, exist_ok=True)
        lock = scripts / "mac-heavy-lock.py"
        lock.write_text(
            '#!/bin/sh\n'
            '[ "$1 $2 $3 $4" = "--label gemini-stop run --" ] || exit 23\n'
            'shift 4\n'
            'STOP_GATE_USED_LOCK=1 exec "$@"\n',
            encoding="utf-8",
        )
        lock.chmod(0o755)
        (scripts / "health-gate.sh").write_text(
            '[ "$STOP_GATE_USED_LOCK" = 1 ] || exit 24\n'
            '[ -e "$ARCHIVE_SUITE_STATE/paused-for-gemini" ] || exit 25\n'
            '[ -z "${AUTONOMOUS_GATE_ONLY+x}" ] || exit 26\n'
            '[ "$PWD/ops/autonomous/health-gate.sh" = "$0" ] || exit 27\n'
            '[ "$PWD" != "$(dirname "$(git rev-parse --git-common-dir)")" ] || exit 28\n'
            '[ "$AUTONOMOUS_PLAN" = "$PWD/.maintenance/AUTONOMOUS_PLAN.md" ] || exit 30\n'
            '[ "$(cat "$AUTONOMOUS_PLAN")" = "fixture plan" ] || exit 31\n'
            '[ "$(cat .maintenance/gui-vm-next-app)" = "fixture rotation" ] || exit 32\n'
            'echo "next rotation" > .maintenance/gui-vm-next-app\n'
            + before_verdict + (verdict or "echo 'HEALTH GATE: GREEN'\nexit 0") + "\n",
            encoding="utf-8",
        )
        subprocess.run(["/usr/bin/git", "-C", str(repo), "add", "ops"], check=True)
        subprocess.run(["/usr/bin/git", "-C", str(repo), "commit", "-m", "install fixture gate"],
                       check=True, capture_output=True)
        subprocess.run(["/usr/bin/git", "-C", str(repo), "push", "origin", "main"],
                       check=True, capture_output=True)

    def test_stop_refuses_when_gate_cannot_run(self):
        self._init_temp_repo()
        self.mod.write_lease(600, state=self.suite_state)
        result = self._run("stop")
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertIn("Handoff refused", result.stderr)
        self.assertIn("mac-heavy-lock.py", result.stderr)
        self.assertTrue(self.mod.read_lease(self.suite_state)["active"])
        self.assertEqual(list(self.wt_root.iterdir()), [])

    def test_stop_requires_an_explicit_green_verdict(self):
        repo = self._init_temp_repo()
        for output in ("echo 'fixture did not complete'", "echo 'HEALTH GATE: RED — drive-store'"):
            with self.subTest(output=output):
                self._install_stop_gate(repo, verdict=output + "\nexit 0")
                self.mod.write_lease(600, state=self.suite_state)
                result = self._run("stop")
                self.assertEqual(result.returncode, 1, result.stderr)
                self.assertIn("The health gate did not pass", result.stderr)
                self.assertTrue(self.mod.read_lease(self.suite_state)["active"])

    def test_stop_refuses_if_the_primary_checkout_changes_during_the_gate(self):
        repo = self._init_temp_repo()
        self._install_stop_gate(
            repo, before_verdict='echo update >> "$(dirname "$(git rev-parse --git-common-dir)")/README.md"\n',
        )
        self.mod.write_lease(600, state=self.suite_state)
        result = self._run("stop")
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertIn("HEALTH GATE: GREEN", result.stderr)
        self.assertIn("The primary checkout has tracked changes", result.stderr)
        self.assertTrue(self.mod.read_lease(self.suite_state)["active"])

    def test_stop_requires_the_published_revision(self):
        repo = self._init_temp_repo()
        self._install_stop_gate(repo)
        subprocess.run(["/usr/bin/git", "-C", str(repo), "commit", "--allow-empty", "-m", "local tip"],
                       check=True, capture_output=True)
        self.mod.write_lease(600, state=self.suite_state)
        result = self._run("stop")
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertIn("The primary checkout must be at origin/main", result.stderr)
        self.assertNotIn("Running the health gate", result.stderr)
        self.assertTrue(self.mod.read_lease(self.suite_state)["active"])

    def test_stop_keeps_a_lease_renewed_during_the_gate(self):
        repo = self._init_temp_repo()
        self._install_stop_gate(
            repo, before_verdict='"$FIXTURE_GEMINI_CTL" renew --ttl 900 >&2 || exit 29\n',
        )
        self.mod.write_lease(600, state=self.suite_state)
        result = self._run("stop", env_override={"FIXTURE_GEMINI_CTL": str(SCRIPT)})
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertIn("The orchestration lease expired or changed", result.stderr)
        self.assertLessEqual(self.mod.read_lease(self.suite_state)["remaining"], 900)
        self.assertTrue(self.mod.read_lease(self.suite_state)["active"])

    def test_stop_can_explicitly_bypass_the_gate(self):
        self._install_stop_gate(self._init_temp_repo(), verdict="echo 'HEALTH GATE: RED'\nexit 1")
        for option in ("--skip-health-gate", "--force"):
            with self.subTest(option=option):
                self.mod.write_lease(600, state=self.suite_state)
                result = self._run("stop", option)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertIn("skipping the health gate", result.stderr)
                self.assertNotIn("HEALTH GATE: RED", result.stderr)
                self.assertFalse(self.mod.read_lease(self.suite_state)["exists"])

    def test_cleanup_removes_merged_and_keeps_dirty_or_unmerged(self):
        repo = self._init_temp_repo()

        # 1. Clean worktree pushed to origin/main (even while local main has not fast-forwarded yet)
        wt_merged = self.wt_root / "suite-wt-gemini-merged-1"
        subprocess.run(
            ["/usr/bin/git", "-C", str(repo), "worktree", "add", "-b", "gemini-merged-1", str(wt_merged), "HEAD"],
            check=True, capture_output=True,
        )
        (wt_merged / "merged.txt").write_text("ok\n", encoding="utf-8")
        subprocess.run(["/usr/bin/git", "-C", str(wt_merged), "add", "merged.txt"], check=True)
        subprocess.run(["/usr/bin/git", "-C", str(wt_merged), "commit", "-m", "merged change"], check=True, capture_output=True)
        subprocess.run(
            ["/usr/bin/git", "-C", str(wt_merged), "push", "origin", "HEAD:main"],
            check=True, capture_output=True,
        )

        # 2. Dirty worktree (must be kept)
        wt_dirty = self.wt_root / "suite-wt-gemini-dirty-2"
        subprocess.run(
            ["/usr/bin/git", "-C", str(repo), "worktree", "add", "-b", "gemini-dirty-2", str(wt_dirty), "HEAD"],
            check=True, capture_output=True,
        )
        (wt_dirty / "uncommitted.txt").write_text("wip\n", encoding="utf-8")

        # 3. Clean worktree with unmerged commit (must be kept)
        wt_unmerged = self.wt_root / "suite-wt-gemini-unmerged-3"
        subprocess.run(
            ["/usr/bin/git", "-C", str(repo), "worktree", "add", "-b", "gemini-unmerged-3", str(wt_unmerged), "HEAD"],
            check=True, capture_output=True,
        )
        (wt_unmerged / "unpushed.txt").write_text("local only\n", encoding="utf-8")
        subprocess.run(["/usr/bin/git", "-C", str(wt_unmerged), "add", "unpushed.txt"], check=True)
        subprocess.run(["/usr/bin/git", "-C", str(wt_unmerged), "commit", "-m", "unpushed"], check=True, capture_output=True)

        # 4. Non-gemini slot worktree (must never be touched)
        wt_slot = self.wt_root / "slot-1"
        subprocess.run(
            ["/usr/bin/git", "-C", str(repo), "worktree", "add", "-b", "wt/slot-1", str(wt_slot), "HEAD"],
            check=True, capture_output=True,
        )

        # Refuses explicit non-gemini worktree
        bad = self._run("cleanup", str(wt_slot))
        self.assertEqual(bad.returncode, 2)
        self.assertTrue(wt_slot.is_dir())

        # Sweep removes only wt_merged and deletes its local branch
        res = self._run("cleanup", "--json")
        self.assertEqual(res.returncode, 0, res.stderr)
        data = json.loads(res.stdout)
        self.assertEqual(len(data["removed"]), 1)
        self.assertEqual(Path(data["removed"][0]["worktree"]).name, "suite-wt-gemini-merged-1")
        self.assertTrue(data["removed"][0]["branch_deleted"])
        self.assertFalse(wt_merged.exists())
        br_check = subprocess.run(
            ["/usr/bin/git", "-C", str(repo), "rev-parse", "--verify", "--quiet", "refs/heads/gemini-merged-1"],
            capture_output=True,
        )
        self.assertNotEqual(br_check.returncode, 0)

        # Dirty, unmerged, and slot worktrees remain intact
        self.assertTrue(wt_dirty.is_dir())
        self.assertTrue(wt_unmerged.is_dir())
        self.assertTrue(wt_slot.is_dir())
        reasons = {Path(s["worktree"]).name: s["reason"] for s in data["skipped"]}
        self.assertEqual(reasons["suite-wt-gemini-dirty-2"], "dirty working tree")
        self.assertIn("unmerged commits", reasons["suite-wt-gemini-unmerged-3"])

        # Explicit cleanup on dirty worktree returns non-zero
        explicit_dirty = self._run("cleanup", str(wt_dirty))
        self.assertEqual(explicit_dirty.returncode, 1)

    def test_stop_auto_cleans_finished_gemini_worktrees(self):
        repo = self._init_temp_repo()
        self._install_stop_gate(repo, verdict="echo 'HEALTH GATE: RED — drive-store processor-launch'\nexit 1")
        wt_done = self.wt_root / "suite-wt-gemini-done-1"
        subprocess.run(
            ["/usr/bin/git", "-C", str(repo), "worktree", "add", "-b", "gemini-done-1", str(wt_done), "HEAD"],
            check=True, capture_output=True,
        )
        r_start = self._run("start", "--ttl", "600", "--why", "cleanup test")
        self.assertEqual(r_start.returncode, 0, r_start.stderr)

        park_files = [self.suite_state / name for name in ("park.json", "upkeep-park.json")]
        for park in park_files:
            park.write_text("{}", encoding="utf-8")
        env = {"ARCHIVE_SUITE_REPO": str(wt_done)}
        refused = self._run("stop", "--json", env_override=env)
        self.assertEqual(refused.returncode, 1, refused.stderr)
        self.assertIn("HEALTH GATE: RED — drive-store processor-launch", refused.stderr)
        self.assertIn("unpark Archive Suite", refused.stderr)
        self.assertFalse(json.loads(refused.stdout)["lease_removed"])
        self.assertTrue(self.mod.read_lease(self.suite_state)["active"])
        self.assertTrue(wt_done.is_dir())

        self._install_stop_gate(repo)
        r_stop = self._run("stop", "--json", env_override=env)
        self.assertEqual(r_stop.returncode, 0, r_stop.stderr)
        out = json.loads(r_stop.stdout)
        self.assertTrue(out["lease_removed"])
        self.assertEqual(len(out["removed"]), 1)
        self.assertEqual(Path(out["removed"][0]["worktree"]).name, "suite-wt-gemini-done-1")
        self.assertFalse(wt_done.exists())
        self.assertEqual(list(self.wt_root.iterdir()), [])
        for park in park_files:
            self.assertIn(park.name, r_stop.stderr)
            self.assertTrue(park.is_file())
        self.assertEqual((repo / ".maintenance/gui-vm-next-app").read_text(), "fixture rotation\n")

    def test_dispatch_auto_removes_empty_noop_worktree(self):
        self._init_temp_repo()
        self._write_status(claude_5h=20.0, claude_wk=50.0)
        # fake_claude prints and exits 0 without touching any files -> empty worktree should be removed immediately.
        r = self._run("dispatch", "W49.noop-test", "--agent", "claude", "--brief", "Check only")
        self.assertEqual(r.returncode, 0, r.stderr)
        out = json.loads(r.stdout)
        self.assertTrue(out["worktree_removed"])
        self.assertFalse(Path(out["worktree"]).exists())

    def test_dispatch_warm_slot_reuses_clean_slot_and_preserves_build_cache(self):
        repo = self._init_temp_repo()
        self._write_status(claude_5h=20.0, claude_wk=50.0)
        # First dispatch creates gemini-slot-1 and keeps it intact.
        r1 = self._run("dispatch", "W49.slot-one", "--agent", "claude", "--brief", "First", "--warm-slot")
        self.assertEqual(r1.returncode, 0, r1.stderr)
        out1 = json.loads(r1.stdout)
        self.assertTrue(out1["warm_slot"])
        self.assertFalse(out1["worktree_removed"])
        slot1 = Path(out1["worktree"])
        self.assertEqual(slot1.name, "gemini-slot-1")
        self.assertTrue(slot1.is_dir())
        # Simulate gitignored ./build/DD cache inside slot-1 (using repo/.git/info/exclude so status stays clean).
        exclude = repo / ".git/info/exclude"
        exclude.parent.mkdir(parents=True, exist_ok=True)
        exclude.write_text("build/\n", encoding="utf-8")
        dd = slot1 / "build/DD"
        dd.mkdir(parents=True, exist_ok=True)
        (dd / "warm.marker").write_text("warm", encoding="utf-8")
        # Second dispatch reuses gemini-slot-1 and preserves build/DD/warm.marker.
        r2 = self._run("dispatch", "W49.slot-two", "--agent", "claude", "--brief", "Second", "--warm-slot")
        self.assertEqual(r2.returncode, 0, r2.stderr)
        out2 = json.loads(r2.stdout)
        self.assertTrue(out2["warm_slot"])
        self.assertEqual(Path(out2["worktree"]), slot1)
        self.assertTrue((dd / "warm.marker").exists())
        # Dirty slot-1 must NEVER be reset; next dispatch moves to gemini-slot-2.
        (slot1 / "uncommitted.txt").write_text("keep me", encoding="utf-8")
        r3 = self._run("dispatch", "W49.slot-three", "--agent", "claude", "--brief", "Third", "--warm-slot")
        self.assertEqual(r3.returncode, 0, r3.stderr)
        out3 = json.loads(r3.stdout)
        self.assertTrue(out3["warm_slot"])
        self.assertEqual(Path(out3["worktree"]).name, "gemini-slot-2")
        self.assertEqual((slot1 / "uncommitted.txt").read_text(encoding="utf-8"), "keep me")

    def test_dispatch_gemini_uses_sandboxed_agy_and_enforces_90_percent_floor(self):
        fake_agy = self.root / "fake-agy"
        fake_agy.write_text("#!/bin/sh\nexit 0\n", encoding="utf-8")
        fake_agy.chmod(0o755)
        self.env["GEMINI_CTL_GEMINI"] = str(fake_agy)
        now = time.time()
        st_payload = {
            "pool": {
                "subs": {
                    "claude": {"state": "stopped", "used_percent": 100.0},
                    "codex": {"state": "open", "used_percent": 60.0},
                    "gemini": {"state": "open", "used_percent": 62.0},
                }
            },
            "subscriptions": [
                {"provider": "gemini", "windows": [
                    {"role": "session", "used_percent": 20.0, "resets_at": now + 3600, "read_at": now},
                    {"role": "weekly", "used_percent": 62.0, "resets_at": now + 86400, "read_at": now},
                ], "readings": [{"source": "agy", "status": "ok"}]}
            ],
        }
        (self.mgr_state / "status.json").write_text(json.dumps(st_payload), encoding="utf-8")

        r1 = self._run("dispatch", "W50.rc2-audit-core", "--agent", "gemini", "--model", "gemini-4-neon-high",
                       "--effort", "high", "--brief", "Audit core", "--dry-run")
        self.assertEqual(r1.returncode, 0, r1.stderr)
        out = json.loads(r1.stdout)
        self.assertEqual(out["agent"], "gemini")
        self.assertEqual(out["api_keys_present"], [])
        self.assertIn("--sandbox", out["argv"])
        self.assertIn("auto", out["argv"])
        self.assertIn("stream-json", out["argv"])
        self.assertIn("--settings", out["argv"])
        self.assertIn("gemini-4-neon-high", out["argv"])
        self.assertEqual(out["argv"][-2:], ["-p", "Audit core"])
        self.assertEqual(out["quotas"]["weekly_percent"], 62.0)

        # Verify generated settings JSON has terminal sandbox + scoped allow/deny rules (Deny > Ask > Allow).
        settings_path = self.mod.gemini_settings_file(self.suite_state, write=True)
        cfg = json.loads(Path(settings_path).read_text(encoding="utf-8"))
        self.assertTrue(cfg["enableTerminalSandbox"])
        self.assertIn("command(bash)", cfg["permissions"]["allow"])
        self.assertIn("command(python3)", cfg["permissions"]["allow"])
        self.assertIn("command(sudo)", cfg["permissions"]["deny"])
        self.assertIn("command(hdiutil)", cfg["permissions"]["deny"])
        self.assertIn("command(git push --force)", cfg["permissions"]["deny"])

        # At or above 90% weekly floor -> refused cleanly
        st_payload["pool"]["subs"]["gemini"]["used_percent"] = 90.5
        st_payload["subscriptions"][0]["windows"][1]["used_percent"] = 90.5
        (self.mgr_state / "status.json").write_text(json.dumps(st_payload), encoding="utf-8")
        r2 = self._run("dispatch", "W50.rc2-audit-core", "--agent", "gemini", "--brief", "Audit core", "--dry-run")
        self.assertEqual(r2.returncode, 4)
        self.assertIn("pause floor", r2.stderr)


if __name__ == "__main__":
    unittest.main()
