#!/usr/bin/env python3
"""Standing cadences for Processor delta architecture review and new-model evaluation (owner, 2026-12-02).

    arch-review.py upkeep        tick W49.proc-arch-review-due (>=12 Processor source commits) and
                                 W46.eval-new-models-due (>=14 days) when due (called by ops/agent/upkeep.sh)
    arch-review.py status        print current commit count / days elapsed for both standing items
    arch-review.py done SHA      record that W49.proc-arch-review covered everything up to SHA
    arch-review.py eval-done     record that W46.eval-new-models completed a sweep now

Follows ops/agent/measure-review.py: state lives under $AGENT_STATE/arch-review/, plan edits go through
ops/autonomous/plan-edit.py `due`, and nothing touches tracked repository files during upkeep.
"""
import argparse
import importlib.util
import json
import os
import re
import subprocess
import sys
import time
from pathlib import Path

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPTS = os.path.normpath(os.path.join(HERE, "..", "autonomous"))

ARCH_GATE = "W49.proc-arch-review-due"
ARCH_ITEM = "W49.proc-arch-review"
ARCH_SEED = "4dca78be"          # Last Processor architecture review cutoff (2026-11-30)
ARCH_MIN_COMMITS = 12           # Trigger every ~12 Processor source commits
# ProcessorCore holds Processor logic the app target calls (queue files, tag parsing, Wizard model). Its
# commits count toward the cadence too, so a pass never skips a delta that lives only there (2026-12-08 pass).
ARCH_PATHS = ["ArchiveProcessor/macOS/Sources", "ArchiveProcessor/ProcessorCore/Sources"]

EVAL_GATE = "W46.eval-new-models-due"
EVAL_ITEM = "W46.eval-new-models"
EVAL_CADENCE_DAYS = 14          # Re-sweep at most once every 14 days
EVAL_SEED_AT = 1796227200.0     # 2026-12-02T16:00:00Z (today's sweep already ran)

SURVEY_GATE = "W52.bench-external-survey-due"
SURVEY_ITEM = "W52.bench-external-survey"
SURVEY_CADENCE_DAYS = 7         # Owner, 2026-12-19: weekly external benchmark survey cadence (was daily)

STORAGE_AUDIT_GATE = "W52.ops-storage-safety-audit-due"
STORAGE_AUDIT_ITEM = "W52.ops-storage-safety-audit"
STORAGE_AUDIT_CADENCE_DAYS = 7  # Owner, 2026-12-18: weekly whole-project storage-safety & backup audit

CLICKTHROUGH_DIR = "execution-plans/items/W52.bench-expand-clickthroughs"
CLICKTHROUGH_MIN_PENDING = 20   # Owner, 2026-12-17: rotating human click-through session at 20 pending leads
CLICKTHROUGH_STATE = "clickthrough-notified.json"


class Env:
    def __init__(self, a):
        self.repo = a.repo or os.environ.get("AGENT_REPO") or os.getcwd()
        self.state = os.path.join(a.state or os.environ.get("AGENT_STATE")
                                  or os.path.expanduser("~/.local/state/archive-autonomous"), "arch-review")
        self.plan = a.plan or os.environ.get("AUTONOMOUS_PLAN") or os.path.join(self.repo, ".maintenance/AUTONOMOUS_PLAN.md")
        self.now = a.now if a.now is not None else time.time()


def git(env, *args):
    r = subprocess.run(["git", "-C", env.repo, *args], capture_output=True, text=True)
    if r.returncode != 0:
        raise RuntimeError("git %s: %s" % (" ".join(args), r.stderr.strip()))
    return r.stdout


def head(env):
    for ref in ("origin/main", "HEAD"):
        try:
            return git(env, "rev-parse", "--verify", "-q", ref).strip()
        except RuntimeError:
            continue
    raise RuntimeError("no origin/main or HEAD")


def _read_json(path):
    try:
        with open(path) as f:
            d = json.load(f)
        return d if isinstance(d, dict) else None
    except (OSError, ValueError):
        return None


def _write_json(env, name, d):
    os.makedirs(env.state, exist_ok=True)
    path = os.path.join(env.state, name)
    with open(path + ".tmp", "w") as f:
        json.dump(d, f)
    os.replace(path + ".tmp", path)


def last_arch(env):
    d = _read_json(os.path.join(env.state, "last.json"))
    if d and isinstance(d.get("commit"), str):
        return d
    d = {"commit": ARCH_SEED, "at": env.now, "seeded": True}
    _write_json(env, "last.json", d)
    return d


def last_eval(env):
    d = _read_json(os.path.join(env.state, "eval-last.json"))
    if d and isinstance(d.get("at"), (int, float)):
        return d
    d = {"at": min(env.now, EVAL_SEED_AT), "seeded": True}
    _write_json(env, "eval-last.json", d)
    return d


def last_survey(env):
    d = _read_json(os.path.join(env.state, "survey-last.json"))
    if d and isinstance(d.get("at"), (int, float)):
        return d
    d = {"at": env.now, "seeded": True}
    _write_json(env, "survey-last.json", d)
    return d


def last_storage_audit(env):
    d = _read_json(os.path.join(env.state, "storage-audit-last.json"))
    if d and isinstance(d.get("at"), (int, float)):
        return d
    d = {"at": env.now, "seeded": True}
    _write_json(env, "storage-audit-last.json", d)
    return d


def arch_commits_since(env, commit):
    out = git(env, "rev-list", "--first-parent", "%s..%s" % (commit, head(env)), "--", *ARCH_PATHS)
    return [c for c in out.split() if c]


def gate_ticked(env, gate):
    try:
        with open(env.plan) as f:
            text = f.read()
    except OSError:
        return False
    m = re.search(r"(?m)^## RECURRING.*$", text)
    if not m:
        return False
    nxt = re.search(r"(?m)^## ", text[m.end():])
    text = text[m.end():m.end() + nxt.start()] if nxt else text[m.end():]
    return re.search(r"(?m)^\s*[-*]\s+\[[xX]\]\s*\**`?%s\b" % re.escape(gate), text) is not None


def gate_exists(env, gate):
    try:
        with open(env.plan) as f:
            text = f.read()
    except OSError:
        return False
    m = re.search(r"(?m)^## RECURRING.*$", text)
    if not m:
        return False
    nxt = re.search(r"(?m)^## ", text[m.end():])
    text = text[m.end():m.end() + nxt.start()] if nxt else text[m.end():]
    return re.search(r"(?m)^\s*[-*]\s+\[[ xX]\]\s*\**`?%s\b" % re.escape(gate), text) is not None


def plan_edit(env, action, values):
    spec = importlib.util.spec_from_file_location("plan_edit", os.path.join(SCRIPTS, "plan-edit.py"))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    mod.edit(Path(env.plan), action, values)


def arch_due(env):
    lr = last_arch(env)
    n = len(arch_commits_since(env, lr["commit"]))
    if n >= ARCH_MIN_COMMITS:
        return True, "%d Processor source commits since %s" % (n, lr["commit"][:8]), n, lr
    return False, "%d of %d Processor source commits since %s" % (n, ARCH_MIN_COMMITS, lr["commit"][:8]), n, lr


def eval_due(env):
    le = last_eval(env)
    days = (env.now - float(le["at"])) / 86400.0
    if days >= EVAL_CADENCE_DAYS:
        return True, "%.1f days since last eval-new-models pass (cadence %d d)" % (days, EVAL_CADENCE_DAYS), days, le
    return False, "%.1f of %d days since last eval-new-models pass" % (days, EVAL_CADENCE_DAYS), days, le


def survey_due(env):
    ls = last_survey(env)
    days = (env.now - float(ls["at"])) / 86400.0
    if days >= SURVEY_CADENCE_DAYS:
        return True, "%.1f days since last external-survey pass (cadence %d d)" % (days, SURVEY_CADENCE_DAYS), days, ls
    return False, "%.1f of %d days since last external-survey pass" % (days, SURVEY_CADENCE_DAYS), days, ls


def storage_audit_due(env):
    ls = last_storage_audit(env)
    days = (env.now - float(ls["at"])) / 86400.0
    if days >= STORAGE_AUDIT_CADENCE_DAYS:
        return True, "%.1f days since last storage-safety audit (cadence %d d)" % (days, STORAGE_AUDIT_CADENCE_DAYS), days, ls
    return False, "%.1f of %d days since last storage-safety audit" % (days, STORAGE_AUDIT_CADENCE_DAYS), days, ls


def pending_clickthroughs(env):
    """Return sorted list of pending lead dicts from CLICKTHROUGH_DIR/*.json."""
    root = os.path.join(env.repo, CLICKTHROUGH_DIR)
    if not os.path.isdir(root):
        return []
    out = []
    for name in sorted(os.listdir(root)):
        if not name.endswith(".json"):
            continue
        d = _read_json(os.path.join(root, name))
        if d and str(d.get("status") or "").strip().lower() == "pending":
            out.append(d)
    return out


def clickthrough_due(env):
    leads = pending_clickthroughs(env)
    n = len(leads)
    if n >= CLICKTHROUGH_MIN_PENDING:
        return True, "%d pending click-through leads (threshold %d)" % (n, CLICKTHROUGH_MIN_PENDING), n, leads
    return False, "%d of %d pending click-through leads" % (n, CLICKTHROUGH_MIN_PENDING), n, leads


def _clickthrough_notified(env):
    return _read_json(os.path.join(env.state, CLICKTHROUGH_STATE))


def _clear_clickthrough_notified(env):
    path = os.path.join(env.state, CLICKTHROUGH_STATE)
    try:
        os.remove(path)
    except OSError:
        pass


def upkeep(env):
    if gate_ticked(env, ARCH_GATE):
        print("arch-review: %s is ticked; awaiting review re-arm" % ARCH_GATE)
    elif gate_exists(env, ARCH_GATE):
        ok, why, _, _ = arch_due(env)
        if ok:
            plan_edit(env, "due", [ARCH_GATE, "review due: " + why])
            print("arch-review: opened %s: %s" % (ARCH_ITEM, why))
        else:
            print("arch-review: not due: " + why)

    if gate_ticked(env, EVAL_GATE):
        print("eval-new-models: %s is ticked; awaiting sweep re-arm" % EVAL_GATE)
    elif gate_exists(env, EVAL_GATE):
        ok, why, _, _ = eval_due(env)
        if ok:
            plan_edit(env, "due", [EVAL_GATE, "sweep due: " + why])
            print("eval-new-models: opened %s: %s" % (EVAL_ITEM, why))
        else:
            print("eval-new-models: not due: " + why)

    if gate_ticked(env, SURVEY_GATE):
        print("external-survey: %s is ticked; awaiting pass re-arm" % SURVEY_GATE)
    elif gate_exists(env, SURVEY_GATE):
        ok, why, _, _ = survey_due(env)
        if ok:
            plan_edit(env, "due", [SURVEY_GATE, "survey due: " + why])
            print("external-survey: opened %s: %s" % (SURVEY_ITEM, why))
        else:
            print("external-survey: not due: " + why)

    if gate_ticked(env, STORAGE_AUDIT_GATE):
        print("storage-audit: %s is ticked; awaiting audit re-arm" % STORAGE_AUDIT_GATE)
    elif gate_exists(env, STORAGE_AUDIT_GATE):
        ok, why, _, _ = storage_audit_due(env)
        if ok:
            plan_edit(env, "due", [STORAGE_AUDIT_GATE, "audit due: " + why])
            print("storage-audit: opened %s: %s" % (STORAGE_AUDIT_ITEM, why))
        else:
            print("storage-audit: not due: " + why)

    c_ok, c_why, c_n, c_leads = clickthrough_due(env)
    if not c_ok:
        _clear_clickthrough_notified(env)
        print("clickthrough: not due: " + c_why)
    elif _clickthrough_notified(env):
        print("clickthrough: already notified (%s); awaiting rotating interactive session" % c_why)
    else:
        date = time.strftime("%Y-%m-%d", time.localtime(env.now))
        sample = ", ".join(str(d.get("id") or d.get("title") or "?") for d in c_leads[:6])
        more = " (+%d more)" % (c_n - 6) if c_n > 6 else ""
        entry = (
            "### 🖱️ %s — Bench-expand human click-through batch ready (%d leads) (owner)\n"
            "%d pending benchmark leads in `%s/` are blocked only by bot challenges, WAF/403s, or web-UI-only "
            "flows (threshold: %d): %s%s. Ready for a rotating interactive click-through session to download "
            "scans/transcripts into `~/Library/Caches/ArchiveSuiteRehearsal/clickthroughs/<id>/`, mark each "
            "`downloaded` or `dropped`, and run `python3 ops/agent/arch-review.py clickthrough-done`."
        ) % (date, c_n, c_n, CLICKTHROUGH_DIR, CLICKTHROUGH_MIN_PENDING, sample, more)
        plan_edit(env, "report", [entry])
        _write_json(env, CLICKTHROUGH_STATE, {"at": env.now, "count": c_n})
        print("clickthrough: reported %d pending leads to Daemon Report" % c_n)
    return 0


def status(env):
    a_ok, a_why, _, _ = arch_due(env)
    e_ok, e_why, _, _ = eval_due(env)
    s_ok, s_why, _, _ = survey_due(env)
    st_ok, st_why, _, _ = storage_audit_due(env)
    c_ok, c_why, _, _ = clickthrough_due(env)
    print("arch-review: %s (%s)" % ("DUE" if a_ok else "not due", a_why))
    print("eval-new-models: %s (%s)" % ("DUE" if e_ok else "not due", e_why))
    print("external-survey: %s (%s)" % ("DUE" if s_ok else "not due", s_why))
    print("storage-audit: %s (%s)" % ("DUE" if st_ok else "not due", st_why))
    print("clickthrough: %s (%s)" % ("DUE" if c_ok else "not due", c_why))
    return 0


def done(env, sha):
    full = git(env, "rev-parse", "--verify", "-q", sha + "^{commit}").strip()
    _write_json(env, "last.json", {"commit": full, "at": env.now})
    print("arch-review: next pass covers commits after %s" % full[:8])
    return 0


def eval_done(env):
    _write_json(env, "eval-last.json", {"at": env.now})
    print("eval-new-models: recorded sweep completion; next due in %d days" % EVAL_CADENCE_DAYS)
    return 0


def survey_done(env):
    _write_json(env, "survey-last.json", {"at": env.now})
    print("external-survey: recorded pass completion; next due in %d days" % SURVEY_CADENCE_DAYS)
    return 0


def storage_audit_done(env):
    _write_json(env, "storage-audit-last.json", {"at": env.now})
    print("storage-audit: recorded pass completion; next due in %d days" % STORAGE_AUDIT_CADENCE_DAYS)
    return 0


def clickthrough_done(env):
    _clear_clickthrough_notified(env)
    _, why, _, _ = clickthrough_due(env)
    print("clickthrough: cleared batch alert (%s)" % why)
    return 0


def main(argv=None):
    ap = argparse.ArgumentParser(description="Cadence helper for Processor arch review, eval-new-models, external-survey, and click-through batches")
    ap.add_argument("--repo")
    ap.add_argument("--state")
    ap.add_argument("--plan")
    ap.add_argument("--now", type=float)
    sub = ap.add_subparsers(dest="cmd", required=True)
    sub.add_parser("upkeep")
    sub.add_parser("status")
    p_done = sub.add_parser("done")
    p_done.add_argument("sha")
    sub.add_parser("eval-done")
    sub.add_parser("survey-done")
    sub.add_parser("storage-audit-done")
    sub.add_parser("clickthrough-done")
    a = ap.parse_args(argv)
    env = Env(a)
    if a.cmd == "upkeep":
        return upkeep(env)
    if a.cmd == "status":
        return status(env)
    if a.cmd == "done":
        return done(env, a.sha)
    if a.cmd == "eval-done":
        return eval_done(env)
    if a.cmd == "survey-done":
        return survey_done(env)
    if a.cmd == "storage-audit-done":
        return storage_audit_done(env)
    if a.cmd == "clickthrough-done":
        return clickthrough_done(env)
    return 1


if __name__ == "__main__":
    sys.exit(main())
