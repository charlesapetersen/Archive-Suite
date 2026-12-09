"""W50.beta-freeze-guard: ops/autonomous/beta-freeze.sh refuses app-source commits outside the beta rule.

Each test builds a scratch git repository with its own hooks folder, installs the hook through the script's
--install mode and makes real commits, so the check is exercised exactly as git runs it.
"""
import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[2] / "autonomous" / "beta-freeze.sh"


class BetaFreezeTests(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp(prefix="beta-freeze-"))
        self.repo = self.tmp / "repo with space"
        self.repo.mkdir()
        self.env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
        self.env.update(GIT_CONFIG_GLOBAL="/dev/null", GIT_CONFIG_NOSYSTEM="1", BETA_FREEZE_ACTIVE="1")
        self.git("init", "-q", "-b", "main")
        self.git("config", "user.email", "t@example.com")
        self.git("config", "user.name", "t")
        self.git("config", "core.hooksPath", str(self.repo / ".git" / "hooks"))
        dest = self.repo / "ops" / "autonomous"
        dest.mkdir(parents=True)
        shutil.copy(SCRIPT, dest / "beta-freeze.sh")
        self.commit_files({"README.md": "x"}, "docs: start")
        out = subprocess.run(["bash", str(dest / "beta-freeze.sh"), "--install"], cwd=self.repo, env=self.env,
                             capture_output=True, text=True)
        self.assertEqual(out.returncode, 0, out.stderr)

    def tearDown(self):
        shutil.rmtree(self.tmp, ignore_errors=True)

    def git(self, *args, check=True):
        return subprocess.run(["git", *args], cwd=self.repo, env=self.env, capture_output=True, text=True,
                              check=check)

    def commit_files(self, files, message):
        for rel, text in files.items():
            p = self.repo / rel
            p.parent.mkdir(parents=True, exist_ok=True)
            p.write_text(text)
            self.git("add", rel)
        return self.git("commit", "-q", "-m", message, check=False)

    def test_unrelated_item_refused_for_each_frozen_tree(self):
        for rel in ("ArchiveReader/macOS/Sources/A.swift", "ArchiveNotes/macOS/Sources/B.swift",
                    "ArchiveProcessor/macOS/Sources/ArchiveProcessor/C.swift",
                    "ArchiveProcessor/ProcessorCore/Sources/D.swift", "packages/ArchiveCore/Sources/E.swift",
                    "ArchiveProcessor/ArchiveCaptureiOS/Sources/F.swift",
                    "ArchiveProcessor/ArchiveCapture/app/src/main/G.kt"):
            with self.subTest(rel=rel):
                r = self.commit_files({rel: "x"}, "feat(notes): W52.notes-related-notes — a new feature")
                self.assertNotEqual(r.returncode, 0)
                self.assertIn("W50.beta-freeze-guard", r.stderr)
                self.assertIn(rel, r.stderr)
                self.git("reset", "-q", "HEAD", "--", rel)

    def test_allowed_subjects_pass(self):
        subjects = [
            "fix(notes): W50.rc2-notes-s230-verify — draw the rating",
            "feat(ops): W50.beta-report-button — the button",
            "fix(processor): W49.comp-s224-verify — a fix",
            "fix(notes): report rejected Open Note shortcuts (S-180)",
            "fix(reader): beta report 20261209T081500Z-1a2b3c4d — crash on open",
            "feat(processor): W46.layout-photo-newspapers (checkpoint 2) — ship it",
            "feat(processor): W49.corpus-legacy-retire.",
            "fix(processor): W49.colab-corpus-convert (checkpoint) — the conversion tool",
            "fix(processor): W49.colab-corpus-convert-full — Phase 2",
            "feat(processor): W52.newspaper-clipping-column-gate — clippings by shape",
            'Revert "feat(reader): W52.other — slipped past"',
        ]
        for i, s in enumerate(subjects):
            with self.subTest(subject=s):
                r = self.commit_files({f"ArchiveReader/macOS/Sources/ok{i}.swift": "x"}, s)
                self.assertEqual(r.returncode, 0, r.stderr)

    def test_lookalike_tags_and_body_mentions_refused(self):
        cases = [
            ("feat(processor): W49.corpus-legacy-retire-extra — not the named item", None),
            ("feat(processor): W49.colab-corpus-convert-pilot — not the named item", None),
            ("feat(reader): W51.rc-something — not W50", None),
            ("feat(reader): a feature", "body: S-215 filed while here, W50.rc2-x"),
        ]
        for i, (subject, body) in enumerate(cases):
            with self.subTest(subject=subject):
                msg = subject if body is None else f"{subject}\n\n{body}"
                rel = f"packages/ArchiveCore/Sources/bad{i}.swift"
                r = self.commit_files({rel: "x"}, msg)
                self.assertNotEqual(r.returncode, 0, subject)
                self.git("reset", "-q", "HEAD", "--", rel)

    def test_tests_docs_and_ops_are_free(self):
        r = self.commit_files({"ArchiveReader/macOS/Tests/T.swift": "x", "packages/ArchiveCore/Tests/U.swift": "x",
                               "ArchiveProcessor/ArchiveCapture/app/src/test/V.kt": "x",
                               "ArchiveProcessor/scripts/segbench/w.py": "x", "SUITE_TODO.md": "x"},
                              "test: anything at all")
        self.assertEqual(r.returncode, 0, r.stderr)

    def test_deleting_app_source_is_checked(self):
        self.assertEqual(self.commit_files({"ArchiveNotes/macOS/Sources/Z.swift": "x"},
                                           "fix(notes): (S-101) add").returncode, 0)
        self.git("rm", "-q", "ArchiveNotes/macOS/Sources/Z.swift")
        r = self.git("commit", "-q", "-m", "refactor(notes): tidy", check=False)
        self.assertNotEqual(r.returncode, 0)

    def test_inactive_allows_everything(self):
        self.env["BETA_FREEZE_ACTIVE"] = "0"
        r = self.commit_files({"ArchiveReader/macOS/Sources/late.swift": "x"}, "feat(reader): after the beta")
        self.assertEqual(r.returncode, 0, r.stderr)

    def test_range_lists_violations(self):
        start = self.git("rev-parse", "HEAD").stdout.strip()
        self.commit_files({"ArchiveReader/macOS/Sources/ok.swift": "x"}, "fix(reader): W50.rc2-x — ok")
        self.env["BETA_FREEZE_ACTIVE"] = "0"       # let a violation in, as a commit made without the hook would
        self.commit_files({"ArchiveReader/macOS/Sources/bad.swift": "x"}, "feat(reader): W52.other — no")
        r = subprocess.run(["bash", str(SCRIPT), "--range", f"{start}..HEAD"], cwd=self.repo, env=self.env,
                           capture_output=True, text=True)
        self.assertEqual(r.returncode, 1)
        self.assertIn("W52.other", r.stdout)
        self.assertNotIn("W50.rc2-x", r.stdout)

    def test_install_keeps_a_foreign_hook(self):
        hook = self.repo / ".git" / "hooks" / "commit-msg"
        hook.write_text("#!/bin/sh\nexit 0\n")
        r = subprocess.run(["bash", str(SCRIPT), "--install"], cwd=self.repo, env=self.env,
                           capture_output=True, text=True)
        self.assertEqual(r.returncode, 1)
        self.assertEqual(hook.read_text(), "#!/bin/sh\nexit 0\n")


if __name__ == "__main__":
    unittest.main()
