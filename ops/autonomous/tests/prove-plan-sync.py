#!/usr/bin/env python3
"""Prove check-plan-sync.sh and plan-edit.py Gate 5 (W52.ops-plan-completeness-guard, owner 2026-12-17), on scratch only."""
import os
from pathlib import Path
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent.parent
SYNC = str(HERE / "check-plan-sync.sh")
PLAN_EDIT = str(HERE / "plan-edit.sh")
PASSED = 0


def check(cond, label):
    global PASSED
    assert cond, f"FAILED: {label}"
    PASSED += 1
    print("PASS " + label, flush=True)


def sync(repo):
    return subprocess.run(["bash", SYNC], capture_output=True, text=True,
                          env=dict(os.environ, AUTONOMOUS_REPO=str(repo)))


def edit(plan, *args, env):
    return subprocess.run(["bash", PLAN_EDIT, str(plan), *args], capture_output=True, text=True, env=env)


MANIFEST = """# Big plan

<!-- plan-manifest
plan: execution-plans/big.md
closeout: W9.big-archive-close
items:
  - S1: DONE (abc1234)
  - S2: W9.child-a (OPEN)
  - S3: `W9.child-b` (OPEN)
  - S4: SUPERSEDED (folded into S2)
  - S5: MERGED:W9.child-a (same run)
  - S6: W9.sweep (STANDING)
  - S7: W9.big-archive-close (closeout)
-->

Body text.
"""

TODO = """# SUITE_TODO

## Active execution plans (`execution-plans/`)
- `big.md` — **ACTIVE**: the big plan.

## Queue
- [ ] **W9.child-a — first child** (lane: ops)
- [ ] **`W9.child-b` — second child** (lane: ops)
- [ ] **W9.sweep — standing sweep [standing]** (lane: ops)
- [ ] **W9.big-archive-close — close the big plan** (lane: ops) — closes: execution-plans/big.md
- [ ] **W9.other-close — close nothing** (lane: ops)
"""

with tempfile.TemporaryDirectory(prefix="plan-sync-") as scratch:
    repo = Path(scratch)
    plans = repo / "execution-plans"
    (plans / "items").mkdir(parents=True)
    (repo / ".maintenance").mkdir()
    todo, done = repo / "SUITE_TODO.md", repo / "SUITE_TODO_DONE.md"
    big = plans / "big.md"
    todo.write_text(TODO)
    done.write_text("# Done\n")
    big.write_text(MANIFEST)
    (plans / "items" / "W9.child-a.md").write_text("# notes, never a plan\n")
    (plans / "runbook.md").write_text("# Runbook\n\n<!-- plan-status: reference — access notes -->\n")
    (plans / "old.md").write_text("# Old\n<!-- plan-status: retired -->\n")

    # --- check-plan-sync.sh
    r = sync(repo)
    check(r.returncode == 0 and "✓ plan-sync" in r.stdout, "clean: linked plan, full manifest, reference/retired/items skipped: " + r.stdout)

    (plans / "orphan.md").write_text("# Orphan plan\nStages that nobody queued.\n")
    r = sync(repo)
    check(r.returncode == 1 and "orphan.md: not linked" in r.stdout, "an unlinked active plan is reported")
    check("orphan.md: no <!-- plan-manifest" in r.stdout, "a plan without a manifest is reported")
    (plans / "orphan.md").unlink()

    big.write_text(MANIFEST.replace("  - S6: W9.sweep (STANDING)\n", "  - S6: W9.sweep (STANDING)\n  - S8: W9.never-queued (TODO)\n"))
    r = sync(repo)
    check(r.returncode == 1 and "S8: W9.never-queued is neither open" in r.stdout, "an unqueued manifest child is reported")

    big.write_text(MANIFEST.replace("closeout: W9.big-archive-close\n", ""))
    r = sync(repo)
    check(r.returncode == 1 and "no closeout: tag" in r.stdout, "a manifest without closeout is reported")

    big.write_text(MANIFEST.replace("  - S1: DONE (abc1234)\n", "  - S1: maybe later\n"))
    r = sync(repo)
    check(r.returncode == 1 and "unrecognised manifest entry" in r.stdout, "an unparseable manifest entry is reported")

    big.write_text(MANIFEST.replace("MERGED:W9.child-a", "MERGED:W9.gone"))
    r = sync(repo)
    check(r.returncode == 1 and "W9.gone is neither open" in r.stdout, "MERGED into an untracked tag is reported")

    todo.write_text(TODO.replace("- `big.md` — **ACTIVE**: the big plan.\n", "- `notbig.md` — another plan.\n"))
    r = sync(repo)
    check(r.returncode == 1 and "big.md: not linked" in r.stdout, "a name that only prefixes a linked plan does not count as linked")
    todo.write_text(TODO.replace("## Active execution plans (`execution-plans/`)\n- `big.md` — **ACTIVE**: the big plan.\n",
                                 "## Active execution plans (`execution-plans/`)\n\n## Elsewhere\n- `big.md` is mentioned here.\n"))
    r = sync(repo)
    check(r.returncode == 1 and "big.md: not linked" in r.stdout, "a link outside the Active execution plans section does not count")
    todo.write_text(TODO)
    big.write_text(MANIFEST)

    # A child that finished moves to SUITE_TODO_DONE.md: still resolved.
    todo.write_text(TODO.replace("- [ ] **W9.child-a — first child** (lane: ops)\n", ""))
    done.write_text("# Done\n- [x] **W9.child-a — first child** · §Queue SHIPPED\n  <!-- /W9.child-a -->\n")
    r = sync(repo)
    check(r.returncode == 0, "a child done in SUITE_TODO_DONE.md resolves: " + r.stdout)

    # --- plan-edit.py Gate 5
    plan = repo / ".maintenance" / "AUTONOMOUS_PLAN.md"
    plan.write_text(
        "RUN STATUS: IN_PROGRESS\n## WORK QUEUE\n"
        "- [ ] **`W9.child-b` — second child** (lane: ops)\n"
        "- [ ] **W9.sweep — standing sweep [standing]** (lane: ops)\n"
        "- [ ] **W9.big-archive-close — close the big plan** (lane: ops) — closes: execution-plans/big.md\n"
        "- [ ] **W9.other-close — close nothing** (lane: ops)\n"
        "- [ ] **W9.followup — finish child b later** (lane: ops)\n"
        "## HOLD QUEUE\n## Session Log\n## Daemon Report\n"
    )
    todo.write_text(TODO.replace("- [ ] **W9.child-a — first child** (lane: ops)\n", "")
                    + "- [ ] **W9.followup — finish child b later** (lane: ops)\n")
    env = dict(os.environ, AUTONOMOUS_REPO=str(repo), AUTONOMOUS_SUITE_TODO=str(todo))

    r = edit(plan, "complete", "W9.other-close", "abcdef0", "closed", env=env)
    check(r.returncode == 0, "a *-close item that closes no plan completes normally: " + r.stderr)

    r = edit(plan, "complete", "W9.big-archive-close", "abcdef1", "archived", env=env)
    check(r.returncode == 2 and "W9.child-b is not finished" in r.stderr, "Gate 5 refuses while a manifest child is open")
    check("W9.child-a" not in r.stderr and "W9.sweep" not in r.stderr,
          "done, MERGED-into-done and STANDING children are not blockers: " + r.stderr)
    check("[ ] **W9.big-archive-close" in plan.read_text(), "a refused close leaves the plan unticked")

    r = edit(plan, "complete", "W9.big-archive-close", "abcdef1", "archived",
             "--partial", "child b moved to a follow-up", "--followup", "W9.followup", env=env)
    check(r.returncode == 0 and "[x] **W9.big-archive-close" in plan.read_text(),
          "--partial + --followup lets the closeout through: " + r.stderr)

    # Open checkboxes in the plan body block the close even with every child finished.
    plan.write_text(plan.read_text().replace("[x] **W9.big-archive-close", "[ ] **W9.big-archive-close")
                    .replace("- [ ] **`W9.child-b` — second child** (lane: ops)\n", ""))
    todo.write_text(todo.read_text().replace("- [ ] **`W9.child-b` — second child** (lane: ops)\n", ""))
    done.write_text(done.read_text() + "- [x] **W9.child-b — second child** · §Queue SHIPPED\n  <!-- /W9.child-b -->\n")
    big.write_text(MANIFEST + "\n## Checklist\n- [x] archived weights\n- [ ] offline restore proof\n")
    r = edit(plan, "complete", "W9.big-archive-close", "abcdef2", "archived", env=env)
    check(r.returncode == 2 and "1 open [ ] checkbox" in r.stderr, "Gate 5 refuses while the plan keeps an open [ ] checkbox")

    big.write_text(MANIFEST + "\n## Checklist\n- [x] archived weights\n- [x] offline restore proof\n")
    r = edit(plan, "complete", "W9.big-archive-close", "abcdef2", "archived", env=env)
    check(r.returncode == 0, "Gate 5 passes once every child and checkbox is finished: " + r.stderr)

    # A *-close item with no `closes:` text is matched to the plan through the manifest's closeout field.
    big.write_text(MANIFEST.replace("W9.big-archive-close", "W9.bare-close"))
    plan.write_text(plan.read_text().replace("## HOLD QUEUE", "- [ ] **W9.bare-close — close by manifest** (lane: ops)\n## HOLD QUEUE"))
    todo.write_text(todo.read_text() + "- [ ] **W9.bare-close — close by manifest** (lane: ops)\n"
                    + "- [ ] **W9.child-c — reopened child** (lane: ops)\n")
    big.write_text(big.read_text().replace("  - S6:", "  - S9: W9.child-c (OPEN)\n  - S6:"))
    r = edit(plan, "complete", "W9.bare-close", "abcdef3", "closed", env=env)
    check(r.returncode == 2 and "W9.child-c is not finished" in r.stderr, "a bare *-close is matched to its plan by closeout:")

    r = edit(plan, "complete", "W9.followup", "abcdef4", "done", env=env)
    plan.write_text(plan.read_text().replace("## HOLD QUEUE",
                                             "- [ ] **W9.escape-close — bad path** (lane: ops) — closes: execution-plans/../SUITE_TODO.md\n## HOLD QUEUE"))
    todo.write_text(todo.read_text() + "- [ ] **W9.escape-close — bad path** (lane: ops) — closes: execution-plans/../SUITE_TODO.md\n")
    r = edit(plan, "complete", "W9.escape-close", "abcdef5", "closed", env=env)
    check(r.returncode == 2 and "without . or .." in r.stderr, "a closes: path that leaves execution-plans/ is refused")

# --- parser strictness
sys.path.insert(0, str(HERE))
import plan_manifest  # noqa: E402

m = plan_manifest.parse_manifest("<!-- plan-manifest\ncloseout: W9.c-close\nitems:\n"
                                 "  - A: W9.a (OPEN, not standing)\n  - B: W9.b (STANDING)\n  - C: W9.c (OPEN, STANDING)\n"
                                 "  * D: W9.d (OPEN)\n  - E: MERGED: W9.a (same run)\n-->\n")
kinds = {e[0] or e[2]: e[1] for e in m["entries"]}
check(kinds["A"] == "tag" and kinds["B"] == "standing" and kinds["C"] == "standing",
      "only an upper-case (STANDING) status token exempts a child: " + str(kinds))
check(any(e[1] == "bad" and "W9.d" in e[2] for e in m["entries"]), "a non-dash line under items: is reported, not skipped")
check(kinds["E"] == "merged", "MERGED: with a space is accepted")
check(plan_manifest.parse_manifest("Prose quoting `<!-- plan-manifest closeout: X -->` inline.\n") is None,
      "an inline manifest mention is not a manifest")
check(plan_manifest.plan_status("```\n<!-- plan-status: retired -->\n```\n") is None,
      "a fenced plan-status example does not exempt a plan")
check(plan_manifest.close_blockers("# Plan without a manifest\n", "W9.x-close", set(), set())
      == ["the plan has no plan-manifest listing its children"], "a closeout of a plan with no manifest is refused")

# --- Gate 5 at a real commit: read the plan and trackers at SHA, never the working tree
with tempfile.TemporaryDirectory(prefix="plan-sync-git-") as scratch:
    repo = Path(scratch)
    git = lambda *a: subprocess.run(["git", "-C", str(repo), *a], capture_output=True, text=True, check=True).stdout.strip()
    git("init", "-q")
    git("config", "user.email", "t@example.com")
    git("config", "user.name", "t")
    (repo / "execution-plans").mkdir()
    (repo / ".maintenance").mkdir()
    plan_md = repo / "execution-plans" / "big.md"
    plan_md.write_text(MANIFEST + "\n## Checklist\n- [ ] offline restore proof\n")
    todo, done = repo / "SUITE_TODO.md", repo / "SUITE_TODO_DONE.md"
    todo.write_text(TODO)
    done.write_text("# Done\n")
    git("add", "-A")
    git("commit", "-qm", "seed")
    # the closing commit deletes the plan while W9.child-a and W9.child-b are still open
    git("rm", "-q", "execution-plans/big.md")
    git("commit", "-qm", "close with children open")
    sha_open = git("rev-parse", "HEAD")
    plan = repo / ".maintenance" / "AUTONOMOUS_PLAN.md"
    plan.write_text("RUN STATUS: IN_PROGRESS\n## WORK QUEUE\n"
                    "- [ ] **W9.big-archive-close — close the big plan** (lane: ops) — closes: execution-plans/big.md\n"
                    "## HOLD QUEUE\n## Session Log\n## Daemon Report\n")
    env = dict(os.environ, AUTONOMOUS_REPO=str(repo), AUTONOMOUS_SUITE_TODO=str(todo))
    plan_md.parent.mkdir(exist_ok=True)
    plan_md.write_text("# stale working-tree copy\n<!-- plan-status: retired -->\n")   # must be ignored
    r = edit(plan, "complete", "W9.big-archive-close", sha_open, "archived", env=env)
    check(r.returncode == 2 and "W9.child-a is not finished" in r.stderr,
          "a closing commit that deletes the plan is checked against the parent's manifest: " + r.stderr)
    plan_md.unlink()
    # finish both children in a later commit that also deletes the plan: the parent's open checkbox is not held against it
    git("checkout", "-q", "HEAD~1", "--", "execution-plans/big.md")
    todo.write_text(TODO.replace("- [ ] **W9.child-a — first child** (lane: ops)\n", "")
                    .replace("- [ ] **`W9.child-b` — second child** (lane: ops)\n", ""))
    done.write_text("# Done\n- [x] **W9.child-a — a** · §Q\n- [x] **W9.child-b — b** · §Q\n")
    git("add", "-A")
    git("commit", "-qm", "children done")
    git("rm", "-q", "execution-plans/big.md")
    git("commit", "-qm", "close")
    r = edit(plan, "complete", "W9.big-archive-close", git("rev-parse", "HEAD"), "archived", env=env)
    check(r.returncode == 0, "deleting a plan whose children are all done closes it: " + r.stderr)
    # stripping the manifest in the closing commit does not bypass the gate
    plan.write_text(plan.read_text().replace("## HOLD QUEUE",
                                             "- [ ] **W9.strip-close — strip** (lane: ops) — closes: execution-plans/strip.md\n## HOLD QUEUE"))
    (repo / "execution-plans").mkdir(exist_ok=True)
    (repo / "execution-plans" / "strip.md").write_text("# Strip\nNo manifest any more.\n")
    git("add", "-A")
    git("commit", "-qm", "strip manifest")
    r = edit(plan, "complete", "W9.strip-close", git("rev-parse", "HEAD"), "closed", env=env)
    check(r.returncode == 2 and "no plan-manifest" in r.stderr, "a plan stripped of its manifest cannot be closed")

print(f"prove-plan-sync: {PASSED} passed")
sys.exit(0)
