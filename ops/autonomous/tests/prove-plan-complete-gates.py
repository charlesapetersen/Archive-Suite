#!/usr/bin/env python3
"""Prove mechanical completion gates in plan-edit.py (owner, 2026-12-16), on scratch only."""
import os
from pathlib import Path
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent.parent
PLAN_EDIT = str(HERE / "plan-edit.sh")
PASSED = 0


def check(cond, label):
    global PASSED
    assert cond, f"FAILED: {label}"
    PASSED += 1
    print("PASS " + label, flush=True)


def run_edit(plan, *args, env=None):
    return subprocess.run(["bash", PLAN_EDIT, str(plan), *args], capture_output=True, text=True, env=env)


with tempfile.TemporaryDirectory(prefix="plan-complete-gates-") as scratch:
    repo = Path(scratch)
    maint = repo / ".maintenance"
    maint.mkdir()
    plan = maint / "AUTONOMOUS_PLAN.md"
    todo = repo / "SUITE_TODO.md"
    items_dir = repo / "execution-plans" / "items"
    items_dir.mkdir(parents=True)
    receipt = repo / "vm-receipt.txt"
    receipt.write_text("XCUITest passed 4/4; screenshots checked\n")

    plan.write_text(
        "RUN STATUS: IN_PROGRESS\n"
        "## WORK QUEUE\n"
        "- [ ] **W1.plain — ordinary build item** (lane: processor) (uses: build)\n"
        "- [ ] **W1.vm-fix — fix wizard layout** (lane: processor) (uses: build,vm)\n"
        "- [ ] **W1.vm-partial — fix review pane** (lane: processor) (uses: build,vm)\n"
        "- [ ] **W1.vm-followup — VM check for review pane** (lane: processor) (uses: vm)\n"
        "- [ ] **W1.multi — multi-part work** (lane: processor) (uses: build) — (1) fix A and (2) fix B\n"
        "- [ ] **W1.notes-open — item with unchecked checklist** (lane: processor) (uses: build)\n"
        "- [ ] **W1.notes-followup — finish remaining step** (lane: processor) (uses: build)\n"
        "- [ ] **W1.r7-combined-app-check — combined in-app check** (lane: processor) (uses: build,vm)\n"
        "- [ ] **W1.r7-dogfood-build-r7 — build Release app** (lane: processor) (uses: build) (blocked-on: W1.r7-combined-app-check)\n"
        "## HOLD QUEUE\n"
        "## Session Log\n"
        "## Daemon Report\n"
    )
    todo.write_text(
        "- [ ] **W1.plain — ordinary build item** (lane: processor) (uses: build)\n"
        "- [ ] **W1.vm-fix — fix wizard layout** (lane: processor) (uses: build,vm)\n"
        "- [ ] **W1.vm-partial — fix review pane** (lane: processor) (uses: build,vm)\n"
        "- [ ] **W1.vm-followup — VM check for review pane** (lane: processor) (uses: vm)\n"
        "- [ ] **W1.multi — multi-part work** (lane: processor) (uses: build) — (1) fix A and (2) fix B\n"
        "- [ ] **W1.notes-open — item with unchecked checklist** (lane: processor) (uses: build)\n"
        "- [ ] **W1.notes-followup — finish remaining step** (lane: processor) (uses: build)\n"
        "- [ ] **W1.r7-combined-app-check — combined in-app check** (lane: processor) (uses: build,vm)\n"
        "- [ ] **W1.r7-dogfood-build-r7 — build Release app** (lane: processor) (uses: build) (blocked-on: W1.r7-combined-app-check)\n"
    )
    (items_dir / "W1.notes-open.md").write_text(
        "# W1.notes-open\n- [x] step 1 done\n- [ ] step 2 still unchecked\n"
    )

    env = dict(os.environ, AUTONOMOUS_REPO=str(repo), AUTONOMOUS_SUITE_TODO=str(todo))

    # 1. Ordinary non-vm, non-multipart item still closes cleanly without extra flags.
    r = run_edit(plan, "complete", "W1.plain", "abcdef0", "shipped", env=env)
    check(r.returncode == 0, "ordinary item completes without extra flags: " + r.stderr)

    # 2. (uses: vm) item refuses bare complete.
    r = run_edit(plan, "complete", "W1.vm-fix", "abcdef1", "fixed layout", env=env)
    check(r.returncode == 2 and "--verified" in r.stderr, "vm item refuses bare complete")

    # 3. (uses: vm) item refuses weak/dodge --verified values.
    for weak in ("unit tests only", "code read only", "no vm run — builds fine", "skipped"):
        r = run_edit(plan, "complete", "W1.vm-fix", "abcdef1", "fixed layout", "--verified", weak, env=env)
        check(r.returncode == 2, f"vm item rejects weak --verified ({weak!r})")

    # 4. (uses: vm) item succeeds with concrete --verified + valid --receipt-file.
    r = run_edit(
        plan, "complete", "W1.vm-fix", "abcdef1", "fixed layout",
        "--verified", "Tart VM XCUITest WizardLayoutTests passed + screenshot inspected",
        "--receipt-file", str(receipt), env=env,
    )
    check(r.returncode == 0, "vm item completes with concrete --verified and --receipt-file: " + r.stderr)
    text = plan.read_text()
    check("[verified: Tart VM XCUITest WizardLayoutTests passed + screenshot inspected; receipt: vm-receipt.txt]" in text,
          "verified receipt stamped into plan line")

    # 5. --partial without --followup refuses; --followup pointing to nonexistent tag refuses.
    r = run_edit(plan, "complete", "W1.vm-partial", "abcdef2", "code landed", "--partial", "VM offline", env=env)
    check(r.returncode == 2, "--partial without --followup refuses")
    r = run_edit(plan, "complete", "W1.vm-partial", "abcdef2", "code landed",
                 "--partial", "VM offline", "--followup", "W1.does-not-exist", env=env)
    check(r.returncode == 2, "--followup naming missing tag refuses")

    # 6. --partial + valid open --followup succeeds and stamps PARTIAL/UNVERIFIED.
    r = run_edit(plan, "complete", "W1.vm-partial", "abcdef2", "code landed",
                 "--partial", "Tart VM unavailable during session", "--followup", "W1.vm-followup", env=env)
    check(r.returncode == 0, "--partial + open --followup succeeds: " + r.stderr)
    check("[PARTIAL/UNVERIFIED: Tart VM unavailable during session; followup: W1.vm-followup]" in plan.read_text(),
          "partial/followup marker stamped into plan line")

    # 7. Multi-part item refuses without --reconciled, succeeds with --reconciled.
    r = run_edit(plan, "complete", "W1.multi", "abcdef3", "both done", env=env)
    check(r.returncode == 2 and "--reconciled" in r.stderr, "multi-part item refuses without --reconciled")
    r = run_edit(plan, "complete", "W1.multi", "abcdef3", "both done",
                 "--reconciled", "(1) fix A verified in testA; (2) fix B verified in testB", env=env)
    check(r.returncode == 0, "multi-part item completes with --reconciled: " + r.stderr)
    check("[reconciled: (1) fix A verified in testA; (2) fix B verified in testB]" in plan.read_text(),
          "reconciled summary stamped into plan line")

    # 8. Item with unchecked [ ] items in execution-plans/items/<TAG>.md refuses bare complete,
    #    allows close only with --partial + --followup + --reconciled.
    r = run_edit(plan, "complete", "W1.notes-open", "abcdef4", "done",
                 "--reconciled", "step 1 done; step 2 left", env=env)
    check(r.returncode == 2 and "unchecked" in r.stderr, "unchecked item checklist refuses without --partial")
    r = run_edit(plan, "complete", "W1.notes-open", "abcdef4", "step 1 landed",
                 "--partial", "step 2 split out", "--followup", "W1.notes-followup",
                 "--reconciled", "step 1 done; step 2 tracked in W1.notes-followup", env=env)
    check(r.returncode == 0, "unchecked item checklist completes when closed via --partial + --followup + --reconciled")

    # 9. Dogfood build gate: `add` refuses without (blocked-on: ...); `complete` refuses while combined-app-check is open.
    r = run_edit(plan, "add", "W1.r8-dogfood-build-r8", "W1.r7-dogfood-build-r7",
                 "**W1.r8-dogfood-build-r8 — build r8** (lane: processor) (uses: build)", env=env)
    check(r.returncode == 2 and "blocked-on" in r.stderr, "adding unblocked dogfood-build item refuses")

    r = run_edit(plan, "complete", "W1.r7-dogfood-build-r7", "abcdef5", "staged",
                 "--verified", "staged Release app after VM check", env=env)
    check(r.returncode == 2 and "combined in-app check" in r.stderr,
          "dogfood build refuses to close while combined-app-check is still open")

    # Close combined-app-check with --verified, then dogfood build succeeds with --verified.
    r = run_edit(plan, "complete", "W1.r7-combined-app-check", "abcdef6", "all green",
                 "--verified", "Tart VM wizard+review XCUITest + cold 10-photo real batch green", env=env)
    check(r.returncode == 0, "combined-app-check closes with --verified")
    r = run_edit(plan, "complete", "W1.r7-dogfood-build-r7", "abcdef7", "staged build",
                 "--verified", "W1.r7-combined-app-check passed; Release DMG staged in ~/Downloads", env=env)
    check(r.returncode == 0, "dogfood build closes after combined-app-check completes: " + r.stderr)

print(f"prove-plan-complete-gates: {PASSED} passed")
