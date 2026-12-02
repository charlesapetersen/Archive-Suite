#!/usr/bin/env python3
"""Unit tests for ops/agent/arch-review.py (Processor arch-review & eval-new-models cadences)."""
import importlib.util
import json
import os
import subprocess
import tempfile
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
MOD_PATH = HERE.parent / "arch-review.py"


def load_mod():
    spec = importlib.util.spec_from_file_location("arch_review", MOD_PATH)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def run(cmd, cwd):
    r = subprocess.run(cmd, cwd=cwd, capture_output=True, text=True, check=True)
    return r.stdout.strip()


class TestArchReviewCadence(unittest.TestCase):
    def setUp(self):
        self.mod = load_mod()
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        self.repo = self.root / "repo"
        self.state = self.root / "state"
        self.repo.mkdir()
        self.state.mkdir()
        run(["git", "init", "-q", "-b", "main"], self.repo)
        run(["git", "config", "user.email", "test@example.com"], self.repo)
        run(["git", "config", "user.name", "Test"], self.repo)
        (self.repo / "ArchiveProcessor/macOS/Sources").mkdir(parents=True)
        (self.repo / "ArchiveProcessor/macOS/Sources/App.swift").write_text("let a = 0\n")
        run(["git", "add", "."], self.repo)
        run(["git", "commit", "-q", "-m", "seed"], self.repo)
        self.seed = run(["git", "rev-parse", "HEAD"], self.repo)

        # Copy plan-edit.py into scripts location or point SCRIPTS to real repo's ops/autonomous
        self.plan = self.root / "AUTONOMOUS_PLAN.md"
        self.plan.write_text(
            "# Plan\n\n## WORK QUEUE\n\n## RECURRING\n\n"
            "- [ ] **W49.proc-arch-review-due** — Processor architecture review cadence.\n"
            "- [ ] **W46.eval-new-models-due** — New-model sweep cadence.\n"
        )

    def tearDown(self):
        self.tmp.cleanup()

    def _env(self, now=1800000000.0):
        class A:
            pass
        a = A()
        a.repo = str(self.repo)
        a.state = str(self.state)
        a.plan = str(self.plan)
        a.now = now
        return self.mod.Env(a)

    def test_arch_review_triggers_at_12_commits(self):
        env = self._env(now=1796227200.0)
        self.mod.done(env, self.seed)
        self.mod.eval_done(env)

        # 11 commits: not due yet
        for i in range(11):
            (self.repo / "ArchiveProcessor/macOS/Sources/App.swift").write_text(f"let a = {i + 1}\n")
            run(["git", "commit", "-qam", f"proc {i + 1}"], self.repo)
        ok, _, n, _ = self.mod.arch_due(env)
        self.assertFalse(ok)
        self.assertEqual(n, 11)
        self.mod.upkeep(env)
        self.assertFalse(self.mod.gate_ticked(env, self.mod.ARCH_GATE))

        # 12th commit: opens gate
        (self.repo / "ArchiveProcessor/macOS/Sources/App.swift").write_text("let a = 12\n")
        run(["git", "commit", "-qam", "proc 12"], self.repo)
        ok, _, n, _ = self.mod.arch_due(env)
        self.assertTrue(ok)
        self.assertEqual(n, 12)
        self.mod.upkeep(env)
        self.assertTrue(self.mod.gate_ticked(env, self.mod.ARCH_GATE))

    def test_eval_new_models_triggers_after_14_days(self):
        t0 = 1796227200.0
        env0 = self._env(now=t0)
        self.mod.done(env0, self.seed)
        self.mod.eval_done(env0)

        env_early = self._env(now=t0 + 13 * 86400)
        self.mod.upkeep(env_early)
        self.assertFalse(self.mod.gate_ticked(env_early, self.mod.EVAL_GATE))

        env_due = self._env(now=t0 + 14.1 * 86400)
        self.mod.upkeep(env_due)
        self.assertTrue(self.mod.gate_ticked(env_due, self.mod.EVAL_GATE))


if __name__ == "__main__":
    unittest.main()
