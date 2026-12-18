#!/usr/bin/env python3
"""Rebuild ArchiveOCRBench's generated outputs as their own commit, apart from the results they are built from.

The bench's build writes about 9 MB of generated files (data/panel-data.json, site/index.html, public/*.html,
difficulty.md and public/samples/). When every bench slice committed them beside its measurement card, workers
finishing at the same time collided on those files at every rebase. Now (W52.bench-ocrbench-decouple-generated-html,
owner 2026-12-17) a slice commits only its sources: cards, manifests, world_era_provenance.json, build.py and the
templates. This script then regenerates the outputs from the latest origin/main and publishes them as a commit that
touches nothing else. It never merges a generated file: if main moves before the push lands, it drops its own commit
and builds again from the new main, so two workers cannot conflict on the outputs.

  python3 ArchiveOCRBench/rebuild_generated.py              rebuild from origin/main, commit, publish
  python3 ArchiveOCRBench/rebuild_generated.py --dry-run    rebuild and report what would change; publish nothing
  python3 ArchiveOCRBench/rebuild_generated.py --discard    put the generated files back to HEAD (before staging)
  python3 ArchiveOCRBench/rebuild_generated.py --list       print the generated paths
  python3 ArchiveOCRBench/rebuild_generated.py --install    install the pre-commit guard in this repository
  python3 ArchiveOCRBench/rebuild_generated.py --guard      the pre-commit check: refuse a commit that mixes
                                                            generated outputs with anything else

The rebuild runs in a throwaway detached worktree of origin/main, so nothing in the caller's worktree (uncommitted
results, untracked files) can reach the published outputs, and the caller's worktree is never touched.
"""
import fcntl
import os
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
BENCH = HERE.name  # "ArchiveOCRBench"
# Every file build.py writes (test_rebuild_generated.py keeps this list equal to build.py's OUT_* paths).
GENERATED_FILES = (
    f"{BENCH}/data/panel-data.json",
    f"{BENCH}/site/index.html",
    f"{BENCH}/difficulty.md",
    f"{BENCH}/public/index.html",
    f"{BENCH}/public/global.html",
    f"{BENCH}/public/collections.html",
    f"{BENCH}/public/appendix.html",
)
GENERATED_DIRS = (f"{BENCH}/public/samples/",)
PUBLISH = ["/Users/cp1/.local/libexec/agent-workflow", "publish-main"]
# The helper's refusals that mean "main moved under us": rebuild from the new main. Anything else stops.
RETRYABLE = ("main is not an ancestor", "git push failed")
WORKTREE_PARENT = Path("/Users/cp1/Claude/.worktrees/archive-suite")
# build.py reads its public samples from this local cache and silently drops them when it is missing (an
# offloaded or disconnected drive), which would publish a smaller site; refuse instead.
SAMPLE_CACHE = Path.home() / "Library" / "Caches" / "ArchiveSuiteRehearsal" / "bench-corpus" / "routes"
SAMPLE_CACHE_FILES = (SAMPLE_CACHE / "manifest.json", SAMPLE_CACHE / "scores.json")
ATTEMPTS = 4
LOCK_WAIT = 20 * 60
SUBJECT = "bench(site): rebuild generated ArchiveOCRBench outputs"
HOOK_MARKER = "# W52.bench-ocrbench-decouple-generated-html pre-commit guard"
IN_PROGRESS = ("MERGE_HEAD", "CHERRY_PICK_HEAD", "REVERT_HEAD", "rebase-merge", "rebase-apply")


def is_generated(path, files=GENERATED_FILES, dirs=GENERATED_DIRS):
    return path in files or any(path.startswith(d) for d in dirs)


def guard_verdict(paths):
    """Return None when a commit of these staged paths is allowed, else the refusal text."""
    generated = sorted(p for p in paths if is_generated(p))
    other = sorted(p for p in paths if not is_generated(p))
    if not generated or not other:
        return None
    return (
        "ArchiveOCRBench: this commit mixes generated bench outputs with other files.\n"
        "Generated outputs are committed on their own by ArchiveOCRBench/rebuild_generated.py, so concurrent\n"
        "bench workers never collide on them (W52.bench-ocrbench-decouple-generated-html).\n"
        "Staged generated files:\n  " + "\n  ".join(generated) + "\n"
        "Unstage and discard them, commit your sources, publish, then rebuild:\n"
        "  python3 ArchiveOCRBench/rebuild_generated.py --discard\n"
        "  git commit ...   (then publish as usual)\n"
        "  python3 ArchiveOCRBench/rebuild_generated.py\n"
    )


def clean_env():
    """The environment without GIT_* variables, so every git call acts on the cwd it is given."""
    return {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}


def git(*args, check=True, cwd=None, env=None):
    result = subprocess.run(["git", *args], cwd=cwd, text=True, capture_output=True,
                            env=clean_env() if env is None else env)
    if check and result.returncode != 0:
        sys.exit(f"rebuild_generated: git {' '.join(args)} failed:\n{result.stderr or result.stdout}")
    return result.stdout


def repo_root():
    return Path(git("rev-parse", "--show-toplevel").strip())


def common_dir(cwd=None):
    return Path(git("rev-parse", "--path-format=absolute", "--git-common-dir", cwd=cwd).strip())


# ---- the pre-commit guard (keeps git's own environment: a partial or -a commit stages into GIT_INDEX_FILE) ----

def amending():
    try:
        args = subprocess.run(["ps", "-o", "args=", "-p", str(os.getppid())], capture_output=True,
                              text=True).stdout
    except OSError:
        return False
    return "--amend" in args.split()


def staged_paths():
    env = dict(os.environ)
    def g(*args):
        return subprocess.run(["git", *args], capture_output=True, text=True, env=env)
    base = None
    if amending() and g("rev-parse", "--verify", "-q", "HEAD^").returncode == 0:
        base = "HEAD^"  # an amend replaces HEAD, so the new commit's changes are measured from its parent
    elif g("rev-parse", "--verify", "-q", "HEAD").returncode == 0:
        base = "HEAD"
    else:
        base = g("hash-object", "-t", "tree", "/dev/null").stdout.strip()
    out = g("diff", "--cached", "--no-renames", "--name-only", "-z", base).stdout
    return [p for p in out.split("\0") if p]


def cmd_guard():
    gitdir = Path(subprocess.run(["git", "rev-parse", "--git-dir"], capture_output=True, text=True).stdout.strip())
    if any((gitdir / marker).exists() for marker in IN_PROGRESS):
        return 0  # finishing a merge, cherry-pick, revert or rebase of commits made before the guard
    verdict = guard_verdict(staged_paths())
    if verdict:
        sys.stderr.write(verdict)
        return 1
    return 0


def hook_text():
    return f"""#!/bin/sh
{HOOK_MARKER} (installed by {BENCH}/rebuild_generated.py --install).
# Runs the checked-out tree's own copy, so a branch from before the guard existed is not checked.
top="$(git rev-parse --show-toplevel 2>/dev/null)" || exit 0
[ -f "$top/{BENCH}/rebuild_generated.py" ] || exit 0
exec /usr/bin/python3 "$top/{BENCH}/rebuild_generated.py" --guard
"""


def install_hook():
    """Install the guard; return a message on success, raise OSError/RuntimeError on failure."""
    hook = common_dir() / "hooks" / "pre-commit"
    if hook.exists():
        current = hook.read_text(errors="replace")
        if HOOK_MARKER not in current:
            raise RuntimeError(f"{hook} exists and is not this guard; chain it by hand rather than replace it")
        if current == hook_text():
            return f"pre-commit guard already installed at {hook}"
    hook.parent.mkdir(parents=True, exist_ok=True)
    tmp = hook.with_name(f"pre-commit.tmp.{os.getpid()}")
    tmp.write_text(hook_text())
    tmp.chmod(0o755)
    tmp.replace(hook)
    return f"pre-commit guard installed at {hook}"


def cmd_install():
    try:
        print("rebuild_generated: " + install_hook())
    except (OSError, RuntimeError) as error:
        sys.exit(f"rebuild_generated: {error}")
    return 0


# ---- --discard: for a worker who ran build.py locally and must commit only its sources ----

def generated_pathspecs():
    return [*GENERATED_FILES, *GENERATED_DIRS]


def discard(root):
    """Put the generated outputs back to HEAD in the index and working tree, and drop new untracked samples."""
    specs = generated_pathspecs()
    git("reset", "-q", "HEAD", "--", *specs, cwd=root)  # unstage; a path HEAD lacks becomes untracked
    in_head = [p for p in git("ls-tree", "-r", "-z", "--name-only", "HEAD", "--", *specs, cwd=root).split("\0") if p]
    if in_head:
        git("restore", "--worktree", "--source=HEAD", "--", *in_head, cwd=root)
    # Outputs the build wrote that HEAD does not have: rebuildable, so cleaning them loses nothing.
    git("clean", "-q", "-f", "--", *specs, cwd=root)


def cmd_discard():
    discard(repo_root())
    print("rebuild_generated: generated outputs restored to HEAD")
    return 0


# ---- the rebuild ----

def acquire(lock):
    """Take the Mac-wide rebuild lock, saying so while waiting; give up after LOCK_WAIT seconds."""
    start = time.monotonic()
    while True:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            return
        except BlockingIOError:
            waited = time.monotonic() - start
            if waited > LOCK_WAIT:
                sys.exit("rebuild_generated: another rebuild held the lock for 20 minutes; rerun later")
            print(f"rebuild_generated: waiting for another rebuild ({int(waited)} s)", flush=True)
            time.sleep(15)


def changed_paths(tree):
    out = git("status", "--porcelain=v1", "-z", "--untracked-files=all", cwd=tree)
    paths, entries, i = [], out.split("\0"), 0
    while i < len(entries):
        entry = entries[i]
        if entry:
            paths.append(entry[3:])
            if entry[0] in "RC":  # a rename carries its source as the next entry
                i += 1
        i += 1
    return paths


def tree_lists(tree):
    """The generated lists of the tree being built (a newer main may have added an output)."""
    out = subprocess.run([sys.executable, str(tree / BENCH / "rebuild_generated.py"), "--list"], cwd=tree,
                         text=True, capture_output=True, env=clean_env())
    if out.returncode != 0:
        return GENERATED_FILES, GENERATED_DIRS
    specs = out.stdout.split()
    return tuple(s for s in specs if not s.endswith("/")), tuple(s for s in specs if s.endswith("/"))


def attempt(root, tree, do_publish):
    """One build-and-publish from the current origin/main. Returns (done, message)."""
    git("worktree", "add", "-q", "--detach", str(tree), "origin/main", cwd=root)
    base = git("rev-parse", "HEAD", cwd=tree).strip()
    result = subprocess.run([sys.executable, str(tree / BENCH / "build.py")], cwd=tree, text=True,
                            capture_output=True, env=clean_env())
    if result.returncode != 0:
        sys.exit(f"rebuild_generated: build.py failed on origin/main {base[:9]}; nothing published\n"
                 f"{result.stdout}{result.stderr}")
    files, dirs = tree_lists(tree)
    changed = changed_paths(tree)
    if not changed:
        return True, f"outputs already match origin/main {base[:9]}; nothing to commit"
    stray = [p for p in changed if not is_generated(p, files, dirs)]
    if stray:
        sys.exit("rebuild_generated: build.py changed files outside the generated list: " + ", ".join(stray)
                 + " (add them to GENERATED_FILES or fix the build); nothing published")
    if not do_publish:
        return True, f"dry run on origin/main {base[:9]}: would commit\n  " + "\n  ".join(changed)
    git("add", "-A", "--", *changed, cwd=tree)
    body = f"Built by ArchiveOCRBench/rebuild_generated.py from origin/main {base[:9]}; only generated files.\n" \
           f"{result.stdout.strip()}\n"
    git("commit", "-q", "-m", SUBJECT, "-m", body, cwd=tree)
    pub = subprocess.run(PUBLISH, cwd=tree, env=clean_env(), text=True, capture_output=True)
    out = (pub.stdout + pub.stderr).strip()
    if pub.returncode == 0:
        return True, f"published rebuild of origin/main {base[:9]}\n{out}"
    if not any(marker in out for marker in RETRYABLE):
        sys.exit(f"rebuild_generated: publish refused; nothing published\n{out}")
    return False, f"main moved before the push landed ({out.splitlines()[-1] if out else 'no output'})"


def remove_tree(root, tree):
    if not tree.exists():
        git("worktree", "prune", cwd=root, check=False)
        return
    # Only this script writes here: generated outputs and, at most, its own unpublished commit. Drop the
    # outputs so the removal needs no force; an unpublished detached commit is rebuildable and left unreferenced.
    discard(tree)
    if subprocess.run(["git", "worktree", "remove", str(tree)], cwd=root, env=clean_env(),
                      capture_output=True).returncode != 0:
        print(f"rebuild_generated: could not remove the throwaway worktree {tree}; remove it by hand",
              file=sys.stderr)


def cmd_rebuild(do_publish=True):
    root = repo_root()
    missing = [str(p) for p in SAMPLE_CACHE_FILES if not p.exists()]
    if missing:
        sys.exit("rebuild_generated: the public-sample cache is missing (" + ", ".join(missing) + "); building "
                 "without it would drop the samples from the public site. Restore it, then rerun.")
    try:
        print("rebuild_generated: " + install_hook())  # self-heal the guard in this repository's shared hooks
    except (OSError, RuntimeError) as error:
        print(f"rebuild_generated: warning: guard not installed: {error}", file=sys.stderr)
    with open(common_dir(root) / "ocrbench-rebuild.lock", "w") as lock:
        acquire(lock)  # one rebuilder at a time per repository; others wait rather than race
        parent = WORKTREE_PARENT if WORKTREE_PARENT.is_dir() else Path(tempfile.gettempdir())
        for n in range(1, ATTEMPTS + 1):
            git("fetch", "-q", "origin", "main", cwd=root)
            tree = parent / f"ocrbench-rebuild-{os.getpid()}-{n}_NoBackup"
            try:
                done, message = attempt(root, tree, do_publish)
            finally:
                remove_tree(root, tree)
            print(f"rebuild_generated: {message}")
            if done:
                return 0
            time.sleep(2)
    sys.exit(f"rebuild_generated: main kept moving; gave up after {ATTEMPTS} attempts (rerun later)")


def main(argv):
    if argv == ["--guard"]:
        return cmd_guard()
    if argv == ["--install"]:
        return cmd_install()
    if argv == ["--discard"]:
        return cmd_discard()
    if argv == ["--list"]:
        print("\n".join(generated_pathspecs()))
        return 0
    if argv == ["--dry-run"]:
        return cmd_rebuild(do_publish=False)
    if not argv:
        return cmd_rebuild()
    sys.stderr.write(__doc__)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
