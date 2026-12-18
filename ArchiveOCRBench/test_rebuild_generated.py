"""Tests for rebuild_generated.py: the generated-output list, the pre-commit guard and --discard."""
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import build  # noqa: E402
import rebuild_generated as rg  # noqa: E402


class GeneratedListTests(unittest.TestCase):
    def test_list_matches_build_outputs(self):
        outs = {str(getattr(build, name).relative_to(HERE.parent)) for name in dir(build) if name.startswith("OUT_")}
        self.assertEqual(outs, set(rg.GENERATED_FILES))

    def test_samples_dir_is_generated(self):
        self.assertTrue(rg.is_generated("ArchiveOCRBench/public/samples/L6.json"))
        self.assertTrue(rg.is_generated("ArchiveOCRBench/public/samples/img/L6.jpg"))

    def test_sources_are_not_generated(self):
        for path in ("ArchiveOCRBench/build.py", "ArchiveOCRBench/public/template.html",
                     "ArchiveOCRBench/site/template.html", "ArchiveOCRBench/data/world_era_provenance.json",
                     "ArchiveOCRBench/public/vendor/world-map.svg",
                     "ArchiveProcessor/segbench-results/bench-corpus/manifest-ext-v1.jsonl"):
            self.assertFalse(rg.is_generated(path), path)


class GuardVerdictTests(unittest.TestCase):
    def test_sources_only_allowed(self):
        self.assertIsNone(rg.guard_verdict(["ArchiveOCRBench/build.py", "SUITE_TODO.md"]))

    def test_generated_only_allowed(self):
        self.assertIsNone(rg.guard_verdict(list(rg.GENERATED_FILES)))

    def test_mixed_refused_and_names_the_files(self):
        verdict = rg.guard_verdict(["ArchiveOCRBench/public/index.html", "ArchiveOCRBench/build.py"])
        self.assertIsNotNone(verdict)
        self.assertIn("ArchiveOCRBench/public/index.html", verdict)
        self.assertNotIn("ArchiveOCRBench/build.py\n", verdict.split("Unstage")[0])
        self.assertIn("--discard", verdict)


def run(cwd, *args, env=None, check=True):
    result = subprocess.run(args, cwd=cwd, text=True, capture_output=True, env=env)
    if check and result.returncode != 0:
        raise AssertionError(f"{args} failed: {result.stdout}{result.stderr}")
    return result


class ScratchRepoTests(unittest.TestCase):
    """A throwaway repository with the script and fake outputs; nothing here touches the real checkout."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name) / "repo"
        bench = self.root / "ArchiveOCRBench"
        (bench / "public" / "samples").mkdir(parents=True)
        (bench / "data").mkdir()
        (bench / "site").mkdir()
        (bench / "rebuild_generated.py").write_text((HERE / "rebuild_generated.py").read_text())
        for path in rg.GENERATED_FILES:
            (self.root / path).write_text("old\n")
        (bench / "public" / "samples" / "L6.json").write_text("{}\n")
        (bench / "build.py").write_text("# source\n")
        self.env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
        self.env.update(GIT_CONFIG_GLOBAL="/dev/null", GIT_CONFIG_NOSYSTEM="1", GIT_AUTHOR_NAME="t",
                        GIT_AUTHOR_EMAIL="t@example.invalid", GIT_COMMITTER_NAME="t",
                        GIT_COMMITTER_EMAIL="t@example.invalid")
        self.git("init", "-q", "-b", "main")
        self.git("add", "-A")
        self.git("commit", "-q", "-m", "init")
        self.script = [sys.executable, str(bench / "rebuild_generated.py")]

    def tearDown(self):
        self.tmp.cleanup()

    def git(self, *args, check=True):
        return run(self.root, "git", *args, env=self.env, check=check)

    def test_discard_restores_outputs_and_keeps_sources(self):
        (self.root / rg.GENERATED_FILES[0]).write_text("new\n")
        (self.root / "ArchiveOCRBench/public/samples/N9.json").write_text("{}\n")
        (self.root / "ArchiveOCRBench/build.py").write_text("# edited source\n")
        self.git("add", "-A")
        run(self.root, *self.script, "--discard", env=self.env)
        self.assertEqual((self.root / rg.GENERATED_FILES[0]).read_text(), "old\n")
        self.assertFalse((self.root / "ArchiveOCRBench/public/samples/N9.json").exists())
        self.assertEqual((self.root / "ArchiveOCRBench/build.py").read_text(), "# edited source\n")
        staged = self.git("diff", "--cached", "--name-only").stdout.split()
        self.assertEqual(staged, ["ArchiveOCRBench/build.py"])

    def test_installed_guard_refuses_mixed_and_allows_split_commits(self):
        run(self.root, *self.script, "--install", env=self.env)
        hook = self.root / ".git" / "hooks" / "pre-commit"
        self.assertIn(rg.HOOK_MARKER, hook.read_text())
        run(self.root, *self.script, "--install", env=self.env)  # idempotent
        (self.root / rg.GENERATED_FILES[1]).write_text("new\n")
        (self.root / "ArchiveOCRBench/build.py").write_text("# edited\n")
        self.git("add", "-A")
        refused = self.git("commit", "-q", "-m", "mixed", check=False)
        self.assertNotEqual(refused.returncode, 0)
        self.assertIn("mixes generated bench outputs", refused.stderr)
        self.git("reset", "-q", "HEAD", "--", rg.GENERATED_FILES[1])
        self.git("commit", "-q", "-m", "sources")
        self.git("add", "-A")
        self.git("commit", "-q", "-m", "generated only")
        self.assertEqual(self.git("rev-list", "--count", "HEAD").stdout.strip(), "3")

    def test_guard_exempts_cherry_pick_and_catches_amend(self):
        run(self.root, *self.script, "--install", env=self.env)
        git_dir = self.root / ".git"
        (git_dir / "CHERRY_PICK_HEAD").write_text(self.git("rev-parse", "HEAD").stdout)
        (self.root / rg.GENERATED_FILES[1]).write_text("new\n")
        (self.root / "ArchiveOCRBench/build.py").write_text("# edited\n")
        self.git("add", "-A")
        self.git("commit", "-q", "-m", "finishing a cherry-pick of an old mixed commit")
        (git_dir / "CHERRY_PICK_HEAD").unlink(missing_ok=True)  # git clears it on commit
        (self.root / "ArchiveOCRBench/build.py").write_text("# sources only\n")
        self.git("commit", "-q", "-am", "sources")
        (self.root / rg.GENERATED_FILES[2]).write_text("new\n")
        self.git("add", "-A")
        amended = self.git("commit", "-q", "--amend", "-m", "sources plus outputs", check=False)
        self.assertNotEqual(amended.returncode, 0)
        self.assertIn("mixes generated bench outputs", amended.stderr)

    def setup_origin(self, build_text):
        (self.root / "ArchiveOCRBench/build.py").write_text(build_text)
        self.git("commit", "-q", "-am", "fake build")
        self.origin = Path(self.tmp.name) / "origin.git"
        run(self.tmp.name, "git", "clone", "-q", "--bare", str(self.root), str(self.origin), env=self.env)
        self.git("remote", "add", "origin", str(self.origin))
        self.git("fetch", "-q", "origin")
        self.parent = Path(self.tmp.name) / "wt"
        self.parent.mkdir()

    FAKE_BUILD = (
        "from pathlib import Path\n"
        "h = Path(__file__).resolve().parent\n"
        f"for p in {list(rg.GENERATED_FILES)!r}:\n"
        "    (h.parent / p).write_text('built\\n')\n"
        "(h / 'public/samples/N9.json').write_text('{}\\n')\n"
        "print('wrote outputs')\n")

    def stub(self, body):
        """A stand-in for publish-main: a scratch push to the scratch origin, never the real remote."""
        path = Path(self.tmp.name) / "stub-publish.sh"
        path.write_text("#!/bin/sh\nexport GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1\n" + body)
        path.chmod(0o755)
        return [str(path)]

    def rebuild(self, publish, dry=False):
        saved = (rg.PUBLISH, rg.WORKTREE_PARENT, rg.SAMPLE_CACHE_FILES, os.getcwd(), dict(os.environ))
        rg.PUBLISH, rg.WORKTREE_PARENT, rg.SAMPLE_CACHE_FILES = publish, self.parent, ()
        os.environ.update({k: v for k, v in self.env.items() if k.startswith("GIT_CONFIG")})
        os.chdir(self.root)
        try:
            return rg.cmd_rebuild(do_publish=not dry)
        finally:
            rg.PUBLISH, rg.WORKTREE_PARENT, rg.SAMPLE_CACHE_FILES = saved[:3]
            os.chdir(saved[3])
            os.environ.clear()
            os.environ.update(saved[4])

    def origin_log(self):
        return run(self.root, "git", "--git-dir", str(self.origin), "log", "--format=%s", "main",
                   env=self.env).stdout.split("\n")

    def test_rebuild_publishes_generated_only_and_leaves_caller_untouched(self):
        self.setup_origin(self.FAKE_BUILD)
        (self.root / "ArchiveOCRBench/build.py").write_text("# caller's uncommitted edit\n")
        (self.root / "ArchiveOCRBench/untracked-result.json").write_text("{}\n")
        push = self.stub('git push -q origin HEAD:main\n')
        self.assertEqual(self.rebuild(push), 0)
        self.assertEqual(self.origin_log()[0], rg.SUBJECT)
        touched = run(self.root, "git", "--git-dir", str(self.origin), "show", "--name-only", "--format=",
                      "main", env=self.env).stdout.split()
        self.assertEqual(sorted(touched), sorted([*rg.GENERATED_FILES, "ArchiveOCRBench/public/samples/N9.json"]))
        self.assertEqual((self.root / "ArchiveOCRBench/build.py").read_text(), "# caller's uncommitted edit\n")
        self.assertTrue((self.root / "ArchiveOCRBench/untracked-result.json").exists())
        self.assertEqual(list(self.parent.iterdir()), [])  # the throwaway worktree is gone
        self.assertEqual(self.rebuild(push), 0)  # second run: outputs match, nothing to publish
        self.assertEqual(self.origin_log().count(rg.SUBJECT), 1)

    def test_rebuild_rebuilds_when_main_moves(self):
        self.setup_origin(self.FAKE_BUILD)
        flag = Path(self.tmp.name) / "moved"
        other = Path(self.tmp.name) / "other"
        run(self.tmp.name, "git", "clone", "-q", str(self.origin), str(other), env=self.env)
        push = self.stub(
            f'if [ ! -e "{flag}" ]; then touch "{flag}"\n'
            f'  cd "{other}" && echo x > SOURCE && git add SOURCE && git -c user.name=t -c user.email=t@example.invalid commit -qm "another worker" '
            f'&& git push -q origin HEAD:main\n'
            '  echo "main is not an ancestor of this commit; reconcile and verify first" >&2; exit 1\n'
            'fi\ngit push -q origin HEAD:main\n')
        self.assertEqual(self.rebuild(push), 0)
        self.assertEqual(self.origin_log()[:2], [rg.SUBJECT, "another worker"])

    def test_rebuild_stops_on_other_refusals(self):
        self.setup_origin(self.FAKE_BUILD)
        refuse = self.stub('echo "the required outgoing-history secrets scan did not pass" >&2; exit 1\n')
        with self.assertRaises(SystemExit) as caught:
            self.rebuild(refuse)
        self.assertIn("secrets scan", str(caught.exception))
        self.assertEqual(self.origin_log()[0], "fake build")
        self.assertEqual(list(self.parent.iterdir()), [])

    def test_dry_run_publishes_nothing(self):
        self.setup_origin(self.FAKE_BUILD)
        self.assertEqual(self.rebuild(self.stub("exit 99\n"), dry=True), 0)
        self.assertEqual(self.origin_log()[0], "fake build")

    def test_install_refuses_to_replace_a_foreign_hook(self):
        hook = self.root / ".git" / "hooks" / "pre-commit"
        hook.write_text("#!/bin/sh\nexit 0\n")
        result = run(self.root, *self.script, "--install", env=self.env, check=False)
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(hook.read_text(), "#!/bin/sh\nexit 0\n")


if __name__ == "__main__":
    unittest.main()
