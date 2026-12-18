#!/usr/bin/python3
"""Tests for the Agent Manager hooks in ops/agent/ (CONTRACT.md section 2 in the manager's repo).

Each test gets a private copy of a prepared scratch Git repository with a plan, trackers and the hook
sources. Tests can edit their copy or add fake heavy scripts without affecting any other test. The real
gate never runs.

Run: /usr/bin/python3 -m unittest discover -s ops/agent/tests   (from the repo root)
"""
import hashlib
import json
import os
from pathlib import Path
import shlex
import shutil
import subprocess
import tempfile
import time
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
AGENT = os.path.dirname(HERE)
AUTONOMOUS = os.path.join(os.path.dirname(AGENT), "autonomous")
DAEMON = os.path.join(AUTONOMOUS, "archive-suite-autonomous.sh")
EM = "—"
BOX = "\u2500"   # the step banner health-gate.sh prints: `── name ──`

PLAN = """# plan

RUN STATUS: IN_PROGRESS — fixture

## WORK QUEUE (priority order — do top to bottom)

- [x] **A.done — finished**
- [ ] **A.one — first item [S · ~1 session]** (lane: notes) (uses: light) (effort: high)
- [ ] **A.two — waits on the owner** (lane: reader) (blocked-on: H.ok)
- [ ] **A.three — waits on two** (blocked-on: H.two, A.one)
- [ ] **A.held — held here [hold]** (lane: docs)
- [ ] **A.bad — bad uses** (uses: lots)
- [ ] **A.four — waits on a hold that is not ready** (blocked-on: H.wait)

## HOLD QUEUE (owner-gated — the daemon must NOT execute these)

- [ ] **H.ok — owner says yes**
- [ ] **H.two — owner second**
- [ ] **H.perm — a settled judgement** ⛔ OWNER JUDGEMENT
- [x] **H.done — answered**
- [ ] **H.wait — decide once A.one reports** (blocked-on: A.one)

## Session Log

- 2026-10-08 A.done abc — shipped

## Daemon Report — owner decisions / follow-ups

W1.x (2026-10-08) — first unheaded entry
continues on a second line.

W2.y — second entry, undated

### 2026-10-07 — a headed entry

its body paragraph

### ✅ 2026-10-06 — walkthrough done (owner): everything below is settled.

W0.old — a settled entry
"""


def run(cmd, cwd=None, env=None, check=True):
    p = subprocess.run(cmd, cwd=cwd, env=env, capture_output=True, text=True, timeout=120)
    if check and p.returncode != 0:
        raise AssertionError("%s failed (%d): %s%s" % (cmd, p.returncode, p.stdout, p.stderr))
    return p


def setUpModule():
    global _repo_seed
    seed = tempfile.TemporaryDirectory(prefix="agent-hooks-seed-")
    unittest.addModuleCleanup(seed.cleanup)
    repo = Path(seed.name) / "repo"
    (repo / ".maintenance").mkdir(parents=True)
    shutil.copytree(AGENT, repo / "ops" / "agent",
                    ignore=shutil.ignore_patterns("tests", "__pycache__"))
    auto = repo / "ops" / "autonomous"
    auto.mkdir()
    for name in ("next-queue-item.sh", "worker-state.py", "keychain-provider-accounts.sh", "cluster-reach.py",
                 "plan-edit.sh", "plan-edit.py", "plan_manifest.py"):
        shutil.copy2(os.path.join(AUTONOMOUS, name), auto)
    (auto / "resume-prompt.txt").write_text("work __REPO__\n")
    (repo / ".maintenance" / "AUTONOMOUS_PLAN.md").write_text(PLAN, encoding="utf-8")
    (repo / "SUITE_TODO.md").write_text("- [ ] **T.1 — todo**\n- [x] **T.0 — done**\n", encoding="utf-8")
    (repo / "SUITE_TODO_DONE.md").write_text("- [x] **T.old — archived**\n", encoding="utf-8")
    (repo / ".gitignore").write_text(".maintenance/\n")
    git = ["git", "-C", str(repo)]
    identity = ["-c", "user.email=t@example.invalid", "-c", "user.name=t"]
    run(git + ["init", "-q", "-b", "main"])
    run(git + identity + ["add", "-A"])
    run(git + identity + ["commit", "-q", "-m", "fixture"])
    _repo_seed = repo


class Fixture(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix="agent-hooks-")
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.repo = os.path.join(self.tmp, "repo")
        self.state = os.path.join(self.tmp, "state")
        # Copy .git as well so refs, index, config and hooks belong to each test.
        shutil.copytree(_repo_seed, self.repo, symlinks=True)
        os.makedirs(self.state)
        self.env = dict(os.environ, AGENT_REPO=self.repo, AGENT_STATE=self.state, AGENT_PROJECT="fixture",
                        HOME=self.tmp)
        self.env.pop("AUTONOMOUS_PLAN", None)
        for k in ("AGENT_GATE_ONLY", "AUTONOMOUS_GATE_ONLY"):   # a retry list in the runner's environment
            self.env.pop(k, None)
        self.env["AGENT_GATE_PGREP"] = "no-such-gate-" + os.path.basename(self.tmp)   # never a real gate

    def write(self, rel, text, mode=None):
        p = os.path.join(self.repo, rel)
        os.makedirs(os.path.dirname(p), exist_ok=True)
        with open(p, "w") as f:
            f.write(text)
        if mode:
            os.chmod(p, mode)

    def hook(self, name, **env):
        e = dict(self.env, AGENT_HOOK=name, **env)
        return run(["/bin/bash", "-c", "ops/agent/%s.sh" % name], cwd=self.repo, env=e, check=False)

    def daemon_function(self, *names):
        """The named functions' source, cut from the daemon script as it stands in this checkout."""
        with open(DAEMON) as f:
            lines = f.read().splitlines()
        out = []
        for name in names:
            start = next(i for i, ln in enumerate(lines) if ln.startswith(name + "() {"))
            end = next(i for i in range(start, len(lines)) if lines[i] == "}")
            out += lines[start:end + 1]
        return "\n".join(out)

    def jsonl(self, out):
        return [json.loads(ln) for ln in out.splitlines() if ln.strip()]


class Queue(Fixture):
    def test_items_statuses_and_fields(self):
        r = self.hook("queue")
        self.assertEqual(r.returncode, 0, r.stderr)
        items = {d["tag"]: d for d in self.jsonl(r.stdout)}
        self.assertEqual(list(items), ["A.one", "A.two", "A.three", "A.held", "A.bad", "A.four"])
        one = items["A.one"]
        self.assertEqual((one["status"], one["lanes"], one["uses"], one["effort"], one["estimate"]),
                         ("ok", ["notes"], ["light"], "high", "~1 session"))
        self.assertEqual((items["A.two"]["status"], items["A.two"]["blocked_on"]), ("blocked", ["H.ok"]))
        self.assertEqual(items["A.three"]["blocked_on"], ["H.two", "A.one"])
        self.assertEqual((items["A.held"]["status"], items["A.held"]["uses"]), ("hold", ["build"]))
        self.assertEqual(items["A.three"]["lanes"], ["suite"])          # no lane tag means suite
        self.assertEqual(items["A.bad"]["status"], "blocked")
        self.assertIn("unknown uses value: lots", items["A.bad"]["reason"])
        for d in items.values():
            self.assertTrue(set(d) <= {"tag", "status", "reason", "text", "lanes", "uses", "effort", "estimate",
                                       "blocked_on", "attempts", "sessions_since_progress", "agents",
                                       "exclude_agents"}, d)
        self.assertNotIn("agents", one)

    def test_an_agent_marker_keeps_the_item_to_that_agent(self):
        plan = PLAN.replace("(uses: light) (effort: high)", "(uses: light) (effort: high) (agent: codex)") \
            .replace("- [ ] **A.three — waits on two**", "- [ ] **A.three — waits on two** (agents: Claude, codex, Gemini)")
        self.write(".maintenance/AUTONOMOUS_PLAN.md", plan)
        items = {d["tag"]: d for d in self.jsonl(self.hook("queue").stdout)}
        self.assertEqual((items["A.one"]["status"], items["A.one"]["agents"]), ("ok", ["codex"]))
        self.assertEqual(items["A.three"]["agents"], ["claude", "codex", "gemini"])
        self.assertNotIn("agents", items["A.two"])

    def test_a_long_clock_uses_value_reaches_the_engine(self):
        plan = PLAN.replace("(uses: light) (effort: high)", "(uses: light,long-clock) (effort: high)")
        self.write(".maintenance/AUTONOMOUS_PLAN.md", plan)
        items = {d["tag"]: d for d in self.jsonl(self.hook("queue").stdout)}
        self.assertEqual((items["A.one"]["status"], items["A.one"]["uses"]), ("ok", ["light", "long-clock"]))

    def test_gemini_and_negated_cross_family_agent_markers(self):
        plan = PLAN.replace("(uses: light) (effort: high)", "(uses: light) (effort: high) (agent: !codex)") \
            .replace("- [ ] **A.three — waits on two**", "- [ ] **A.three — waits on two** (agent: gemini)")
        self.write(".maintenance/AUTONOMOUS_PLAN.md", plan)
        items = {d["tag"]: d for d in self.jsonl(self.hook("queue").stdout)}
        self.assertEqual(items["A.one"]["status"], "ok")
        self.assertNotIn("agents", items["A.one"])
        self.assertEqual(items["A.one"]["exclude_agents"], ["codex"])
        self.assertEqual(items["A.three"]["agents"], ["gemini"])
        self.assertNotIn("exclude_agents", items["A.three"])

    def test_an_agent_marker_naming_a_model_blocks_the_item(self):
        plan = PLAN.replace("(uses: light) (effort: high)", "(uses: light) (effort: high) (agent: sonnet)")
        self.write(".maintenance/AUTONOMOUS_PLAN.md", plan)
        r = self.hook("queue")
        one = {d["tag"]: d for d in self.jsonl(r.stdout)}["A.one"]
        self.assertEqual(one["status"], "blocked")
        self.assertIn("names sonnet, not claude, codex or gemini", one["reason"])
        self.assertNotIn("agents", one)

    def test_sessions_since_progress_from_the_state(self):
        os.makedirs(os.path.join(self.state, "item-progress"))
        with open(os.path.join(self.state, "item-progress", "A.one"), "w") as f:
            f.write("2\n")
        items = {d["tag"]: d for d in self.jsonl(self.hook("queue").stdout)}
        self.assertEqual(items["A.one"]["sessions_since_progress"], 2)
        self.assertNotIn("sessions_since_progress", items["A.two"])

    def test_all_blocked_exits_3_and_empty_exits_2(self):
        plan = PLAN.replace("- [ ] **A.one", "- [x] **A.one").replace(" (blocked-on: H.ok)", " (blocked-on: H.two)")
        self.write(".maintenance/AUTONOMOUS_PLAN.md", plan)
        r = self.hook("queue")
        self.assertEqual(r.returncode, 3, r.stdout + r.stderr)
        self.assertFalse(any(d["status"] == "ok" for d in self.jsonl(r.stdout)))
        drained = "RUN STATUS: IN_PROGRESS\n\n## WORK QUEUE\n\n- [x] **A.one — done**\n\n## HOLD QUEUE\n"
        self.write(".maintenance/AUTONOMOUS_PLAN.md", drained)
        r = self.hook("queue")
        self.assertEqual((r.returncode, r.stdout), (2, ""))

    def test_a_bad_plan_is_a_fault(self):
        os.remove(os.path.join(self.repo, ".maintenance", "AUTONOMOUS_PLAN.md"))
        r = self.hook("queue")
        self.assertEqual(r.returncode, 1)
        self.assertIn("no plan", r.stderr)


class Cluster(Fixture):
    """W46.engine-cluster: a `(cluster: NAME)` item is offered only while its login answers (cluster-reach.py)."""

    ITEMS = ("- [ ] **C.sub — to submit** (lane: segbench) (uses: light) (cluster: farmshare)\n"
             "- [ ] **C.got — finished** (lane: segbench) (uses: light) (cluster: farmshare)\n"
             "- [ ] **C.run — running** (lane: segbench) (uses: light) (cluster: farmshare)\n"
             "- [ ] **C.dep — not ready** (lane: segbench) (uses: light) (cluster: farmshare) (blocked-on: H.ok)\n")

    def setUp(self):
        super().setUp()
        self.write(".maintenance/AUTONOMOUS_PLAN.md", PLAN.replace("- [ ] **A.four", self.ITEMS + "- [ ] **A.four"))
        self.calls = os.path.join(self.tmp, "ssh-calls")
        self.ssh = os.path.join(self.tmp, "fake-ssh")
        self.fake_ssh(0)
        self.mark("C.got", "finished")
        self.mark("C.run", "submitted")

    def fake_ssh(self, rc):
        with open(self.ssh, "w") as f:
            f.write("#!/bin/sh\necho \"$@\" >> %s\necho rice-01; echo cp1; echo /home/cp1\nexit %d\n"
                    % (shlex.quote(self.calls), rc))
        os.chmod(self.ssh, 0o755)

    def mark(self, tag, state):
        run(["/usr/bin/python3", os.path.join(self.repo, "ops/autonomous/cluster-reach.py"), "mark", tag, state],
            env=self.env)

    def socket(self):
        os.makedirs(os.path.join(self.tmp, ".ssh"), exist_ok=True)
        open(os.path.join(self.tmp, ".ssh", "cm-farmshare"), "w").close()

    def queue(self):
        r = self.hook("queue", CLUSTER_SSH=self.ssh)
        self.assertIn(r.returncode, (0, 3), r.stderr)
        return {d["tag"]: d for d in self.jsonl(r.stdout)}

    def report(self):
        with open(os.path.join(self.repo, ".maintenance", "AUTONOMOUS_PLAN.md")) as f:
            return f.read().split("## Daemon Report")[1]

    def ssh_args(self):
        if not os.path.exists(self.calls):
            return ""
        with open(self.calls) as f:
            return f.read()

    def ssh_calls(self):
        return len(self.ssh_args().splitlines())

    def upkeep(self):
        r = self.hook("upkeep", CLUSTER_SSH=self.ssh)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        return r.stdout

    def test_no_login_skips_the_items_and_upkeep_asks_once_a_day(self):
        before = self.report()
        items = self.queue()
        for tag in ("C.sub", "C.got", "C.run"):
            self.assertEqual(items[tag]["status"], "blocked", items[tag])
            self.assertTrue(items[tag]["reason"].startswith("cluster farmshare not reachable (no SSH master"))
            self.assertNotIn("blocked_on", items[tag])
        self.assertEqual(items["C.dep"]["blocked_on"], ["H.ok"])
        self.assertEqual(items["A.one"]["status"], "ok")
        self.assertEqual(self.ssh_calls(), 0)                # no socket: the network is never touched
        self.assertEqual(self.report(), before)              # the queue hook is read-only on the repo
        self.assertIn("asked the owner", self.upkeep())
        rep = self.report()
        # C.got is finished and C.run submitted (it may have finished: only a login can tell); C.dep is not ready.
        self.assertIn("FarmShare: 1 item ready to submit, 2 submitted or finished to collect", rep)
        line = next(ln for ln in rep.splitlines() if "Cluster login" in ln)
        self.assertNotRegex(line, r"(?i)no decision")        # so the owner is emailed
        self.assertIn("nothing to ask", self.upkeep())
        self.assertEqual(self.report().count("Cluster login"), 1)
        holds = {d["key"]: d for d in self.jsonl(self.hook("holds").stdout)}
        report = [d for k, d in holds.items() if k.startswith("daemon-report:")]
        self.assertIn("Cluster login", report[0]["text"])

    def test_the_ask_is_an_entry_under_the_digest_rule_too(self):
        plan = PLAN.replace("- [ ] **A.four", self.ITEMS + "- [ ] **A.four")
        head, tail = plan.split("## Daemon Report — owner decisions / follow-ups\n")
        older = ("\n### 2026-10-20 — overnight (no decision)\n\n- **[W1.a]** a mention\n- **[W1.b]** another\n\n"
                 "### ✅ 2026-10-06 — walkthrough done (owner): settled.\n")
        self.write(".maintenance/AUTONOMOUS_PLAN.md", head + "## Daemon Report — owner decisions / follow-ups\n" + older)
        self.upkeep()
        holds = {d["key"]: d for d in self.jsonl(self.hook("holds").stdout)}
        report = [d for k, d in holds.items() if k.startswith("daemon-report:")]
        self.assertEqual(len(report), 1, holds)
        self.assertIn("Cluster login", report[0]["text"])

    def test_a_live_login_offers_them_and_the_check_is_cached(self):
        self.socket()
        items = self.queue()
        self.assertEqual([items[t]["status"] for t in ("C.sub", "C.got", "C.run")], ["ok"] * 3)
        self.assertEqual(self.ssh_calls(), 1)                # one round trip for three items
        self.assertIn("ProxyCommand=false", self.ssh_args())
        self.assertIn("BatchMode=yes", self.ssh_args())
        self.queue()
        self.assertEqual(self.ssh_calls(), 1)                # within CACHE_SECONDS: no second round trip
        self.assertIn("nothing to ask", self.upkeep())
        self.assertNotIn("Cluster login", self.report())

    def test_an_unwritable_cache_still_costs_one_round_trip_per_run(self):
        self.socket()
        open(os.path.join(self.state, "cluster-reach"), "w").close()   # a file where the cache dir should be
        self.queue()
        self.assertEqual(self.ssh_calls(), 1)

    def test_a_stalled_login_is_not_reachable(self):
        self.socket()
        self.fake_ssh(255)
        items = self.queue()
        self.assertIn("preflight exited 255", items["C.sub"]["reason"])

    def test_box_holds_the_results_once_box_collect_is_done(self):
        self.mark("C.got", "in-box")
        self.assertEqual(self.queue()["C.got"]["status"], "blocked")    # W46.box-collect not done yet
        self.write("SUITE_TODO_DONE.md", "- [x] **T.old — archived**\n- [x] **W46.box-collect — Box**\n")
        items = self.queue()
        self.assertEqual((items["C.got"]["status"], items["C.sub"]["status"]), ("ok", "blocked"))

    def test_sherlock_items_are_offered_for_preparation_without_any_ssh(self):
        # Owner, 2026-10-22: the engine prepares Sherlock items on the Mac and never contacts Sherlock (its /etc/agents
        # rules), not even with a live master socket; the held item is not offered and nothing asks for a login.
        items = ("- [ ] **S.prep — to prepare** (lane: segbench) (uses: light) (cluster: sherlock)\n"
                 "- [ ] **S.held — ready** (lane: segbench) (uses: light) (cluster: sherlock) (needs: owner)\n")
        self.write(".maintenance/AUTONOMOUS_PLAN.md", PLAN.replace("- [ ] **A.four", items + "- [ ] **A.four"))
        os.makedirs(os.path.join(self.tmp, ".ssh"), exist_ok=True)
        open(os.path.join(self.tmp, ".ssh", "cm-sherlock"), "w").close()
        got = self.queue()
        self.assertEqual(got["S.prep"]["status"], "ok", got["S.prep"])
        self.assertEqual(got["S.held"]["status"], "hold")
        self.assertEqual(self.ssh_calls(), 0)
        r = run(["/usr/bin/python3", os.path.join(self.repo, "ops/autonomous/cluster-reach.py"), "check", "sherlock"],
                env=dict(self.env, CLUSTER_SSH=self.ssh), check=False)
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("never contacted", r.stdout + r.stderr)
        self.assertEqual(self.ssh_calls(), 0)
        self.assertIn("nothing to ask", self.upkeep())

    def test_colab_uses_colab_cli_preflight_and_asks_on_expired_auth(self):
        # Owner, 2026-12-02 (Option B): Colab is no longer PREP_ONLY; it preflights via `colab usage`
        # (stubbed by CLUSTER_COLAB) and writes a once-a-day `colab auth` ask when unreachable.
        items = "- [ ] **G.run — Colab sweep** (lane: segbench) (uses: light) (cluster: colab)\n"
        self.write(".maintenance/AUTONOMOUS_PLAN.md", PLAN.replace("- [ ] **A.four", items + "- [ ] **A.four"))
        colab_calls = os.path.join(self.tmp, "colab-calls")
        colab_bin = os.path.join(self.tmp, "fake-colab")
        with open(colab_bin, "w") as f:
            f.write("#!/bin/sh\necho \"$@\" >> %s\necho 'Current balance: 800.00 compute units'\nexit 0\n"
                    % shlex.quote(colab_calls))
        os.chmod(colab_bin, 0o755)
        r = self.hook("queue", CLUSTER_SSH=self.ssh, CLUSTER_COLAB=colab_bin)
        self.assertIn(r.returncode, (0, 3), r.stderr)
        got = {d["tag"]: d for d in self.jsonl(r.stdout)}
        self.assertEqual(got["G.run"]["status"], "ok", got["G.run"])
        # Cached on second call
        self.hook("queue", CLUSTER_SSH=self.ssh, CLUSTER_COLAB=colab_bin)
        with open(colab_calls) as f:
            self.assertEqual(len(f.read().splitlines()), 1)

        # Now expire auth and clear cache
        os.remove(os.path.join(self.state, "cluster-reach", "colab.json"))
        with open(colab_bin, "w") as f:
            f.write("#!/bin/sh\necho 'OAuth expired' >&2\nexit 1\n")
        os.chmod(colab_bin, 0o755)
        r2 = self.hook("queue", CLUSTER_SSH=self.ssh, CLUSTER_COLAB=colab_bin)
        got2 = {d["tag"]: d for d in self.jsonl(r2.stdout)}
        self.assertEqual(got2["G.run"]["status"], "blocked", got2["G.run"])
        self.assertTrue(got2["G.run"]["reason"].startswith("cluster colab not reachable"))
        up = self.hook("upkeep", CLUSTER_SSH=self.ssh, CLUSTER_COLAB=colab_bin)
        self.assertEqual(up.returncode, 0, up.stdout + up.stderr)
        self.assertIn("colab auth", self.report())
        self.assertIn("Google Colab: 1 item ready to submit", self.report())

    def test_a_submitted_sherlock_hold_waits_on_the_cluster_not_the_owner(self):
        # Owner, 2026-10-31: two running Sherlock packs showed as needing him. Once its jobs are marked submitted, a
        # held cluster item is not a question; the batch request asks for the collect session a day later.
        items = ("- [ ] **S.held — ready** (lane: segbench) (uses: light) (cluster: sherlock) (needs: owner)\n"
                 "- [ ] **S.next — scores it** (lane: segbench) (blocked-on: S.held)\n")
        self.write(".maintenance/AUTONOMOUS_PLAN.md", PLAN.replace("- [ ] **A.four", items + "- [ ] **A.four"))
        by = {d["key"]: d for d in self.jsonl(self.hook("holds").stdout)}
        self.assertFalse(by["S.held"]["permanent"], by["S.held"])
        self.mark("S.held", "submitted")
        by = {d["key"]: d for d in self.jsonl(self.hook("holds").stdout)}
        self.assertTrue(by["S.held"]["permanent"], by["S.held"])
        self.mark("S.held", "finished")
        by = {d["key"]: d for d in self.jsonl(self.hook("holds").stdout)}
        self.assertFalse(by["S.held"]["permanent"], by["S.held"])

    def test_processor_priority_tracks_dependencies_without_capturing_followups(self):
        items = ("### TIER P — Processor guided session\n\n"
                 "- [ ] **P.other — unrelated work** (lane: processor)\n"
                 "- [x] **P.done — finished prerequisite**\n"
                 "- [ ] **W40.g3 — prepare the pack** (lane: processor) (blocked-on: P.middle, P.done)\n\n"
                 "### TIER 0\n\n"
                 "- [ ] **P.middle — required** (lane: processor)\n"
                 "  (blocked-on: P.first)\n"
                 "- [ ] **P.first — second-level prerequisite** (lane: processor)\n"
                 "- [ ] **P.regular — regular work** (lane: processor)\n\n")
        self.write(".maintenance/AUTONOMOUS_PLAN.md", PLAN.replace("- [ ] **A.four", items + "- [ ] **A.four"))
        plan = os.path.join(self.repo, ".maintenance", "AUTONOMOUS_PLAN.md")
        editor = os.path.join(self.repo, "ops/autonomous/plan-edit.sh")

        def edit(*args, check=True):
            return run(["/bin/bash", editor, plan, *args], env=self.env, check=check)

        def priority():
            with open(plan) as source:
                return source.read().split("### TIER P", 1)[1].split("### TIER 0", 1)[0]

        before = {tag: row["status"] for tag, row in self.queue().items()}
        self.assertNotEqual(edit("check-processor-priority", check=False).returncode, 0)
        edit("prioritize-processor")
        edit("check-processor-priority")
        after = self.queue()
        self.assertEqual({tag: row["status"] for tag, row in after.items()}, before)
        self.assertIn("P.first", priority())
        self.assertNotIn("**P.done", priority())
        self.assertLess(list(after).index("P.first"), list(after).index("W40.g3"))
        self.assertLess(list(after).index("W40.g3"), list(after).index("P.other"))
        edit("add", "P.followup", "P.first", "**P.followup — optional follow-up** (lane: processor)")
        self.assertNotIn("P.followup", priority())
        edit("append", "## WORK QUEUE", "- [ ] **P.early — unprioritized** (lane: processor)")
        queue = list(self.queue())
        self.assertLess(queue.index("W40.g3"), queue.index("P.early"))
        edit("depend", "P.first", "P.followup", "The pack needs this through P.first")
        self.assertIn("**P.followup", priority())
        edit("undepend", "P.first", "P.followup", "The pack no longer needs this")
        self.assertNotIn("**P.followup", priority())
        edit("check-processor-priority")

    def test_hold_hands_an_item_to_the_owner(self):
        items = "- [ ] **S.prep — to prepare** (lane: segbench) (uses: light) (cluster: sherlock)\n"
        self.write(".maintenance/AUTONOMOUS_PLAN.md", PLAN.replace("- [ ] **A.four", items + "- [ ] **A.four"))
        plan = os.path.join(self.repo, ".maintenance", "AUTONOMOUS_PLAN.md")
        edit = os.path.join(self.repo, "ops/autonomous/plan-edit.sh")
        run(["/bin/bash", edit, plan, "hold", "S.prep", "ready to submit: bash x.sh"], env=self.env)
        self.assertEqual(self.queue()["S.prep"]["status"], "hold")
        with open(plan) as f:
            self.assertIn("(needs: owner) — HELD ", f.read())
        again = run(["/bin/bash", edit, plan, "hold", "S.prep", "twice"], env=self.env, check=False)
        self.assertNotEqual(again.returncode, 0)            # already held: refused, not doubled
        self.assertIn("already held", again.stderr)
        rel = run(["/bin/bash", edit, plan, "release", "S.prep", "results collected"], env=self.env)
        self.assertEqual(rel.returncode, 0)
        self.assertEqual(self.queue()["S.prep"]["status"], "ok")
        with open(plan) as f:
            body = f.read()
        self.assertIn("— RELEASED ", body)
        self.assertNotRegex(body.split("S.prep", 1)[1].split("\n", 1)[0], r"needs:\s*owner")
        bad = run(["/bin/bash", edit, plan, "release", "S.prep", "again"], env=self.env, check=False)
        self.assertIn("not held", bad.stderr)                # nothing to lift
        sneaky = run(["/bin/bash", edit, plan, "hold", "S.prep", "x (blocked-on: Z.never)"], env=self.env, check=False)
        self.assertIn("queue marker", sneaky.stderr)         # a note cannot add a prerequisite
        self.mark("S.prep", "submitted")
        got = self.queue()["S.prep"]
        self.assertEqual(got["status"], "blocked")           # jobs on Sherlock: the owner's session collects
        self.assertIn("owner-started session collects", got["reason"])
        self.assertEqual(self.ssh_calls(), 0)

    def test_hold_refuses_an_item_already_marked_hold(self):
        items = "- [ ] **S.h — held** (lane: segbench) (uses: light) (cluster: sherlock) [hold]\n"
        self.write(".maintenance/AUTONOMOUS_PLAN.md", PLAN.replace("- [ ] **A.four", items + "- [ ] **A.four"))
        plan = os.path.join(self.repo, ".maintenance", "AUTONOMOUS_PLAN.md")
        r = run(["/bin/bash", os.path.join(self.repo, "ops/autonomous/plan-edit.sh"), plan, "hold", "S.h", "n"],
                env=self.env, check=False)
        self.assertIn("already held", r.stderr)

    def test_marker_case_and_unknown_clusters(self):
        items = ("- [ ] **C.cap — capitalised** (lane: segbench) (uses: light) (cluster: FarmShare)\n"
                 "- [ ] **C.typo — misspelt** (lane: segbench) (uses: light) (cluster: sherlok)\n")
        self.write(".maintenance/AUTONOMOUS_PLAN.md", PLAN.replace("- [ ] **A.four", items + "- [ ] **A.four"))
        got = self.queue()
        self.assertEqual((got["C.cap"]["status"], got["C.typo"]["status"]), ("blocked", "blocked"))
        self.upkeep()
        rep = self.report()
        self.assertIn("FarmShare: 1 item ready to submit", rep)
        self.assertNotIn("sherlok", rep.split("Cluster login")[1].split("\n")[0])

    def test_nothing_to_ask_when_no_cluster_item_is_ready(self):
        self.write(".maintenance/AUTONOMOUS_PLAN.md", PLAN.replace(
            "- [ ] **A.four", "- [ ] **C.dep — not ready** (uses: light) (cluster: farmshare) (blocked-on: H.ok)\n"
            "- [ ] **A.four"))
        self.assertIn("nothing to ask", self.upkeep())
        self.assertNotIn("Cluster login", self.report())


class Holds(Fixture):
    def test_permanence_and_sources(self):
        r = self.hook("holds")
        self.assertEqual(r.returncode, 0, r.stderr)
        items = self.jsonl(r.stdout)
        by = {d["key"]: d for d in items}
        self.assertFalse(by["H.ok"]["permanent"])       # A.two waits on it alone
        self.assertTrue(by["H.two"]["permanent"])       # A.three also waits on A.one
        self.assertTrue(by["H.perm"]["permanent"])
        self.assertNotIn("H.done", by)
        self.assertEqual((by["A.held"]["source"], by["A.held"]["permanent"]), ("WORK QUEUE", True))
        self.assertFalse(any("W0.old" in d["text"] for d in items))   # below the walkthrough: settled

    def test_a_hold_whose_own_prerequisite_is_open_is_not_pending(self):
        # R1 review finding 4: A.four waits on H.wait alone, but H.wait itself waits on A.one.
        by = {d["key"]: d for d in self.jsonl(self.hook("holds").stdout)}
        self.assertTrue(by["H.wait"]["permanent"])
        self.write(".maintenance/AUTONOMOUS_PLAN.md", PLAN.replace("- [ ] **A.one", "- [x] **A.one"))
        by = {d["key"]: d for d in self.jsonl(self.hook("holds").stdout)}
        self.assertFalse(by["H.wait"]["permanent"])
        # done only in SUITE_TODO_DONE.md counts too, as next-queue-item.sh counts it
        self.write(".maintenance/AUTONOMOUS_PLAN.md", PLAN.replace("(blocked-on: A.one)", "(blocked-on: T.old)"))
        by = {d["key"]: d for d in self.jsonl(self.hook("holds").stdout)}
        self.assertFalse(by["H.wait"]["permanent"])

    def test_the_daemon_report_is_one_pending_item(self):
        # R1 review finding 3 (decision 3): one item for the report, keyed by its newest entry, so a new entry
        # notifies once and the cutover notifies once.
        items = self.jsonl(self.hook("holds").stdout)
        report = [d for d in items if d["source"] == "Daemon Report"]
        self.assertEqual(len(report), 1)
        d = report[0]
        self.assertTrue(d["key"].startswith("daemon-report:"))
        self.assertFalse(d["permanent"])
        self.assertTrue(d["text"].startswith("Daemon Report: 3 decisions since the last walkthrough; newest: W1.x "
                                             "(2026-10-08) \u2014 first unheaded entry"), d["text"])
        self.assertEqual(d["since"], "2026-10-08")

    def test_keys_are_stable_and_a_new_entry_changes_the_report_key(self):
        first = [d["key"] for d in self.jsonl(self.hook("holds").stdout)]
        self.assertEqual(first, [d["key"] for d in self.jsonl(self.hook("holds").stdout)])
        self.write(".maintenance/AUTONOMOUS_PLAN.md",
                   PLAN.replace("follow-ups\n\n", "follow-ups\n\nW3.z (2026-10-09) \u2014 newest\n\n"))
        items = self.jsonl(self.hook("holds").stdout)
        second = [d["key"] for d in items]
        self.assertEqual(len(second), len(first))
        changed = set(first) ^ set(second)
        self.assertEqual(len(changed), 2)
        self.assertTrue(all(k.startswith("daemon-report:") for k in changed))
        self.assertIn("Daemon Report: 4 decisions", [d for d in items if d["source"] == "Daemon Report"][0]["text"])

    def test_mentions_never_make_or_move_the_item(self):
        # Owner, 2026-10-11: an email only when something needs him. A "no decision" entry is a mention.
        first = [d for d in self.jsonl(self.hook("holds").stdout) if d["source"] == "Daemon Report"]
        self.write(".maintenance/AUTONOMOUS_PLAN.md", PLAN.replace(
            "follow-ups\n\n", "follow-ups\n\nW3.z (2026-10-11), No decision needed yet \u2014 a mention\n\n"))
        items = [d for d in self.jsonl(self.hook("holds").stdout) if d["source"] == "Daemon Report"]
        self.assertEqual([d["key"] for d in items], [d["key"] for d in first])
        self.assertTrue(items[0]["text"].startswith("Daemon Report: 3 decisions since the last walkthrough "
                                                    "(and 1 mention); newest: W1.x"), items[0]["text"])
        only = ("## Daemon Report \u2014 owner decisions / follow-ups\n\n"
                "W3.z \u2014 worth knowing, no decision\n\nW4.q (no decision needed, FYI)\n\n"
                "### \u2705 2026-10-06 \u2014 walkthrough done (owner): everything below is settled.\n")
        self.write(".maintenance/AUTONOMOUS_PLAN.md", PLAN.split("## Daemon Report")[0] + only)
        self.assertEqual([d for d in self.jsonl(self.hook("holds").stdout) if d["source"] == "Daemon Report"], [])

    def test_a_report_entry_for_a_pending_hold_is_that_holds_detail(self):
        # Owner, 2026-10-11: one question emailed as two items, and cut off. The entry becomes the hold's detail.
        ask = "H.ok (abc1234) \u2014 your call: " + "every figure in full. " * 20 + "Options: (1) yes; (2) no."
        perm = "H.two \u2014 asked while its hold still waits on A.one"
        self.write(".maintenance/AUTONOMOUS_PLAN.md", PLAN.replace(
            "follow-ups\n\n", "follow-ups\n\n%s\n\n%s\n\n" % (ask, perm)))
        items = self.jsonl(self.hook("holds").stdout)
        by = {d["key"]: d for d in items}
        self.assertEqual(by["H.ok"]["detail"], ask)
        self.assertLess(len(by["H.ok"]["text"]), len(ask))
        self.assertNotIn("asked", by["H.ok"])
        report = [d for d in items if d["source"] == "Daemon Report"]
        self.assertEqual(len(report), 1)   # H.two's hold is permanent, so its entry still counts
        self.assertTrue(report[0]["text"].startswith("Daemon Report: 4 decisions"), report[0]["text"])
        self.assertTrue(report[0]["detail"].startswith("H.two"))
        self.write(".maintenance/AUTONOMOUS_PLAN.md", PLAN.split("## Daemon Report")[0] +
                   "## Daemon Report \u2014 owner decisions / follow-ups\n\n%s\n\n"
                   "### \u2705 2026-10-06 \u2014 walkthrough done (owner): settled.\n" % ask)
        items = self.jsonl(self.hook("holds").stdout)
        self.assertEqual([d for d in items if d["source"] == "Daemon Report"], [])
        self.assertEqual([d["key"] for d in items if not d["permanent"]], ["H.ok"])

    def test_a_standing_gate_is_never_a_question(self):
        # Owner, 2026-11-18: the menu bar shows only what he must decide; W46.nice-to-have is kept closed on purpose.
        plan = PLAN.replace("- [ ] **A.four", "- [ ] **A.nice — later** (blocked-on: W46.nice-to-have)\n- [ ] **A.four")
        plan = plan.replace("- [ ] **H.ok — owner says yes**",
                            "- [ ] **H.ok — owner says yes**\n- [ ] **W46.nice-to-have — OWNER GATE: nice-to-have**")
        self.write(".maintenance/AUTONOMOUS_PLAN.md", plan)
        by = {d["key"]: d for d in self.jsonl(self.hook("holds").stdout)}
        self.assertTrue(by["W46.nice-to-have"]["permanent"])
        self.assertFalse(by["H.ok"]["permanent"])

    def test_the_v2_release_gate_is_standing(self):
        # Owner, 2026-11-25: the 2.0 gate is not "needs you" while we are not at it.
        plan = PLAN.replace("- [ ] **A.four", "- [ ] **A.v2 — later** (blocked-on: W50.v2-release)\n- [ ] **A.four")
        plan = plan.replace("- [ ] **H.ok — owner says yes**",
                            "- [ ] **H.ok — owner says yes**\n- [ ] **W50.v2-release — OWNER GATE (2.0 release)**")
        self.write(".maintenance/AUTONOMOUS_PLAN.md", plan)
        by = {d["key"]: d for d in self.jsonl(self.hook("holds").stdout)}
        self.assertTrue(by["W50.v2-release"]["permanent"])
        self.assertFalse(by["H.ok"]["permanent"])

    def test_a_dated_gate_waits_for_its_date(self):
        # Owner, 2026-11-25: a gate answerable only on a set day is a permanent hold until that day.
        for date, permanent in (("2999-01-01", True), ("2000-01-01", False), ("2026-13-45", False)):
            plan = PLAN.replace("- [ ] **H.ok — owner says yes**",
                                "- [ ] **H.ok — owner says yes** (not-before: %s)" % date)
            self.write(".maintenance/AUTONOMOUS_PLAN.md", plan)
            by = {d["key"]: d for d in self.jsonl(self.hook("holds").stdout)}
            self.assertEqual(by["H.ok"]["permanent"], permanent, date)

    def test_a_report_entry_finds_its_owner_ok_gate_past_a_leading_date(self):
        # 2026-11-18: "W46.owner-set-grow — …" asked the question its gate W46.owner-set-grow-owner-ok asks, and
        # "2026-11-18 — W46.ocr-cells-l4-more — needs you" stayed a decision after its gate was ticked.
        plan = PLAN.replace("- [ ] **A.four", "- [ ] **A.grow — grow** (blocked-on: A.grow-owner-ok)\n"
                            "- [ ] **A.cells — cells**\n- [ ] **A.four")
        plan = plan.replace("- [x] **H.done — answered**", "- [x] **H.done — answered**\n"
                            "- [ ] **A.grow-owner-ok — OWNER GATE for A.grow: which size?**\n"
                            "- [x] **A.cells-owner-ok — OWNER GATE for A.cells** — OWNER ANSWERED 2026-11-18: no")
        plan = plan.replace("follow-ups\n\n", "follow-ups\n\nA.grow \u2014 the sheet is big: which way?\n\n"
                            "2026-11-18 ~09:35 \u2014 A.cells \u2014 needs you: a sheet\n\n")
        self.write(".maintenance/AUTONOMOUS_PLAN.md", plan)
        items = self.jsonl(self.hook("holds").stdout)
        by = {d["key"]: d for d in items}
        self.assertFalse(by["A.grow-owner-ok"]["permanent"])
        self.assertTrue(by["A.grow-owner-ok"]["detail"].startswith("A.grow \u2014 the sheet is big"))
        report = [d for d in items if d["source"] == "Daemon Report"]
        self.assertEqual(len(report), 1)
        self.assertTrue(report[0]["text"].startswith("Daemon Report: 3 decisions"), report[0]["text"])  # the fixture's own
        self.assertNotIn("A.cells", report[0]["text"] + report[0]["detail"])

    def test_a_finished_items_needs_you_question_still_counts(self):
        # 2026-11-19: W47.wh-item-fields-mac completed and asked "(needs you)" in one session; the item was ticked,
        # so the entry read as answered and the walkthrough said "Open questions: 0". A ticked gate still answers it.
        plan = PLAN.replace("follow-ups\n\n", "follow-ups\n\nA.done (needs you, owner call 13): keep it withheld?\n\n")
        self.write(".maintenance/AUTONOMOUS_PLAN.md", plan)
        report = [d for d in self.jsonl(self.hook("holds").stdout) if d["source"] == "Daemon Report"]
        self.assertEqual(len(report), 1)
        self.assertTrue(report[0]["detail"].startswith("A.done (needs you"), report[0]["detail"])
        plan = plan.replace("- [x] **H.done — answered**", "- [x] **H.done — answered**\n"
                            "- [x] **A.done-owner-ok — OWNER GATE for A.done** — OWNER ANSWERED 2026-11-19: keep")
        self.write(".maintenance/AUTONOMOUS_PLAN.md", plan)
        report = [d for d in self.jsonl(self.hook("holds").stdout) if d["source"] == "Daemon Report"]
        self.assertNotIn("A.done", "".join(d["text"] + d["detail"] for d in report))

    def test_a_walked_report_has_no_item(self):
        plan = PLAN.replace("## Daemon Report \u2014 owner decisions / follow-ups\n\n",
                            "## Daemon Report \u2014 owner decisions / follow-ups\n\n"
                            "### \u2705 2026-10-09 \u2014 walkthrough done (owner)\n\n")
        self.write(".maintenance/AUTONOMOUS_PLAN.md", plan)
        items = self.jsonl(self.hook("holds").stdout)
        self.assertEqual([d for d in items if d["source"] == "Daemon Report"], [])

    def test_an_answer_recorded_only_in_suite_todo_is_flagged(self):
        # 2026-10-13: W41.seg-cheap-more's approval went into SUITE_TODO.md alone; the gate stayed open.
        self.write("SUITE_TODO.md", "- [ ] **A.two — waits on the owner** (blocked-on: H.ok)\n")
        by = {d["key"]: d for d in self.jsonl(self.hook("holds").stdout)}
        self.assertFalse(by["H.ok"]["text"].startswith("HALF-RECORDED"))
        self.write("SUITE_TODO.md", "- [ ] **A.two — waits on the owner** OWNER APPROVED 2026-10-13\n")
        by = {d["key"]: d for d in self.jsonl(self.hook("holds").stdout)}
        self.assertTrue(by["H.ok"]["text"].startswith("HALF-RECORDED: SUITE_TODO.md no longer blocks A.two"),
                        by["H.ok"]["text"])
        self.assertIn("approve H.ok", by["H.ok"]["detail"])
        self.assertFalse(by["H.two"]["text"].startswith("HALF-RECORDED"))   # A.three has no SUITE_TODO line

    def test_approve_ticks_the_gate_and_unblocks_its_item(self):
        for name in ("plan-edit.py", "plan_manifest.py"):
            shutil.copy2(os.path.join(AUTONOMOUS, name), os.path.join(self.repo, "ops", "autonomous"))
        plan = os.path.join(self.repo, ".maintenance", "AUTONOMOUS_PLAN.md")
        edit = ["/usr/bin/python3", os.path.join(self.repo, "ops", "autonomous", "plan-edit.py"), plan]
        self.assertNotEqual(run(edit + ["approve", "H.done", "again"], check=False).returncode, 0)  # already ticked
        self.assertNotEqual(run(edit + ["approve", "A.two", "x"], check=False).returncode, 0)   # not a gate
        run(edit + ["approve", "H.ok", "walkthrough: yes"])
        with open(plan) as f:
            text = f.read()
        self.assertRegex(text, r"- \[x\] \*\*H\.ok — owner says yes\*\* — OWNER ANSWERED 20\d\d-\d\d-\d\d: "
                               r"walkthrough: yes\n")
        self.assertNotIn("H.ok", [d["key"] for d in self.jsonl(self.hook("holds").stdout)])
        items = {d["tag"]: d for d in self.jsonl(self.hook("queue").stdout)}
        self.assertEqual(items["A.two"]["status"], "ok")

    def test_unblocking_the_other_prerequisite_makes_a_hold_pending(self):
        self.write(".maintenance/AUTONOMOUS_PLAN.md", PLAN.replace("- [ ] **A.one", "- [x] **A.one"))
        by = {d["key"]: d for d in self.jsonl(self.hook("holds").stdout)}
        self.assertFalse(by["H.two"]["permanent"])


class FingerprintAndCompleted(Fixture):
    def test_the_fingerprint_hashes_to_the_daemons(self):
        r = self.hook("fingerprint")
        self.assertEqual(r.returncode, 0)
        mine = hashlib.sha256(r.stdout.encode()).hexdigest()
        script = 'REPO="$1"; PLAN="$2"\n%s\nwork_fingerprint\n' % self.daemon_function("work_fingerprint")
        theirs = run(["/bin/bash", "-c", script, "x", self.repo,
                      os.path.join(self.repo, ".maintenance", "AUTONOMOUS_PLAN.md")]).stdout.strip()
        self.assertEqual(mine, theirs)
        self.assertIn("## WORK QUEUE", r.stdout)
        self.assertNotIn("Daemon Report", r.stdout)

    def test_the_fingerprint_moves_with_the_queue_not_the_log(self):
        a = self.hook("fingerprint").stdout
        self.write(".maintenance/AUTONOMOUS_PLAN.md", PLAN.replace("- 2026-10-08 A.done", "- 2026-10-09 more"))
        self.assertEqual(a, self.hook("fingerprint").stdout)
        self.write(".maintenance/AUTONOMOUS_PLAN.md", PLAN.replace("- [ ] **A.one", "- [x] **A.one"))
        self.assertNotEqual(a, self.hook("fingerprint").stdout)

    def test_completed_matches_the_daemon(self):
        r = self.hook("completed")
        self.assertEqual((r.returncode, r.stdout), (0, "3\n"))   # A.done, T.0, T.old
        script = 'REPO="$1"; PLAN="$2"\n%s\ncompleted_items\n' % self.daemon_function("_tracker_body",
                                                                                      "completed_items")
        theirs = run(["/bin/bash", "-c", script, "x", self.repo,
                      os.path.join(self.repo, ".maintenance", "AUTONOMOUS_PLAN.md")]).stdout
        self.assertEqual(r.stdout, theirs)

    def test_completed_counts_an_item_once(self):
        # 2026-11-17: a finished item is ticked in the WORK QUEUE and moved to SUITE_TODO_DONE.md in one commit;
        # adding the trackers' tick counts reported 12 finished for 6. Tag or title, an item counts once; a
        # second archive entry for a reopened item still counts.
        self.write("SUITE_TODO_DONE.md", "- [x] **T.old — archived**\n- [x] **`A.done` — finished**\n"
                                         "- [x] **T.0 — done**\n- [x] **T.old — reopened, done again**\n")
        self.assertEqual(self.hook("completed").stdout, "4\n")
        self.write(".maintenance/AUTONOMOUS_PLAN.md",
                   PLAN.replace("- [x] **A.done — finished**",
                                "- [x] **A.done — finished**\n- [x] **Untagged sweep — remainder** shipped"))
        self.assertEqual(self.hook("completed").stdout, "5\n")
        self.write("SUITE_TODO_DONE.md", "- [x] **T.old — archived**\n- [x] **`A.done` — finished**\n"
                                         "- [x] **T.0 — done**\n- [x] **T.old — reopened, done again**\n"
                                         "- [x] **Untagged sweep — remainder** · §Ops\n")
        self.assertEqual(self.hook("completed").stdout, "5\n")


class Gate(Fixture):
    def fake_gate(self, lines, rc):
        body = "".join("echo %s\n" % shlex.quote(ln) for ln in lines)
        self.write("ops/autonomous/health-gate.sh", "#!/bin/bash\n%sexit %d\n" % (body, rc), 0o755)

    def test_green(self):
        self.fake_gate(["step ok", "HEALTH GATE: GREEN (all builds) %s NOT VERIFIED: gui-vm" % EM], 0)
        r = self.hook("gate")
        self.assertEqual(r.returncode, 0)
        self.assertEqual(r.stdout.splitlines()[-1], "HEALTH GATE: GREEN")
        self.assertIn("step ok", r.stdout)

    def test_red_code_doc_and_mixed(self):
        for steps, klass in (("build-reader unit-notes", "code"), ("context-budget", "doc"),
                             ("context-budget build-reader", "mixed")):
            with self.subTest(steps=steps):
                self.fake_gate(["HEALTH GATE: RED %s %s" % (EM, steps), "--- failing output ---", "boom"], 1)
                r = self.hook("gate")
                self.assertEqual(r.returncode, 1)
                self.assertEqual(r.stdout.splitlines()[-2:],
                                 ["HEALTH GATE: RED %s %s" % (EM, ", ".join(steps.split())),
                                  "HEALTH GATE CLASS: %s" % klass])

    def test_no_verdict_is_red(self):
        # R1 review finding 1 (decision 1): the daemon calls any nonzero gate exit RED.
        for lines, rc in (([], 2), (["half a log"], 137), (["HEALTH GATE: GREEN"], 2)):
            with self.subTest(rc=rc):
                self.fake_gate(lines, rc)
                r = self.hook("gate")
                self.assertEqual(r.returncode, 1)
                self.assertEqual(r.stdout.splitlines()[-2:],
                                 ["HEALTH GATE: RED %s no verdict (exit %d)" % (EM, rc), "HEALTH GATE CLASS: code"])

    def filtering_gate(self):
        """A fake health-gate.sh that filters like the real one: it reads AUTONOMOUS_GATE_ONLY space-separated,
        prints `── name ──` for each step it runs, and logs each call's list to calls.log."""
        self.write("ops/autonomous/health-gate.sh", "\n".join([
            "#!/bin/bash",
            'only="${AUTONOMOUS_GATE_ONLY:-}"',
            'echo "only=[$only]" >> "%s/calls.log"' % self.tmp,
            "for name in build-reader tag-vocabulary write-surface-lint; do",
            '  case " $only " in "  "|*" $name "*) ;; *) continue ;; esac',
            '  echo "%s%s $name %s%s"' % (BOX, BOX, BOX, BOX),
            "done",
            'echo "HEALTH GATE: GREEN"', "exit 0", ""]), 0o755)

    def calls(self):
        with open(os.path.join(self.tmp, "calls.log")) as f:
            return f.read().splitlines()

    def test_a_retry_runs_only_the_failing_steps(self):
        # 2026-11-12: the engine sends AGENT_GATE_ONLY as a comma list and the adapter dropped it, so a retry of
        # three steps re-ran all 63.
        self.filtering_gate()
        r = self.hook("gate", AGENT_GATE_ONLY="write-surface-lint,tag-vocabulary")
        self.assertEqual(r.returncode, 0, r.stdout)
        self.assertEqual(self.calls(), ["only=[write-surface-lint tag-vocabulary]"])
        self.assertNotIn("%s%s build-reader" % (BOX, BOX), r.stdout)
        self.assertEqual(r.stdout.splitlines()[-1], "HEALTH GATE: GREEN")

    def test_a_first_run_ignores_an_inherited_list(self):
        self.filtering_gate()
        r = self.hook("gate", AUTONOMOUS_GATE_ONLY="build-reader")
        self.assertEqual(r.returncode, 0, r.stdout)
        self.assertEqual(self.calls(), ["only=[]"])

    def test_a_retry_naming_no_step_runs_the_whole_gate(self):
        # A name that matches no step would run nothing and print GREEN; the adapter must not pass that on.
        self.filtering_gate()
        r = self.hook("gate", AGENT_GATE_ONLY="tag-vocabulary,no-such-step")
        self.assertEqual(r.returncode, 0, r.stdout)
        self.assertEqual(self.calls(), ["only=[tag-vocabulary no-such-step]", "only=[]"])
        self.assertIn("ran no step named: no-such-step", r.stdout)
        self.assertIn("%s%s build-reader %s%s" % (BOX, BOX, BOX, BOX), r.stdout)
        self.assertEqual(r.stdout.count("HEALTH GATE: GREEN"), 2, r.stdout)   # the whole gate's, then the adapter's
        self.assertNotIn("tag-vocabulary no-such-step", r.stdout)   # nothing from the abandoned retry

    def test_a_retry_list_does_not_reach_the_steps(self):
        # Review finding: left exported, AGENT_GATE_ONLY reached agent-hooks-proof's own fixture gates.
        self.write("ops/autonomous/health-gate.sh",
                   '#!/bin/bash\necho "child=[${AGENT_GATE_ONLY-unset}]"\necho "%s%s s %s%s"\n'
                   'echo "HEALTH GATE: GREEN"\n' % (BOX, BOX, BOX, BOX), 0o755)
        r = self.hook("gate", AGENT_GATE_ONLY="s")
        self.assertIn("child=[unset]", r.stdout)

    def test_a_full_rerun_that_fails_is_red(self):
        self.write("ops/autonomous/health-gate.sh",
                   '#!/bin/bash\nif [ -n "$AUTONOMOUS_GATE_ONLY" ]; then echo "HEALTH GATE: GREEN"; exit 0; fi\n'
                   'echo "HEALTH GATE: RED %s build-reader"\nexit 1\n' % EM, 0o755)
        r = self.hook("gate", AGENT_GATE_ONLY="no-such-step")
        self.assertEqual(r.returncode, 1, r.stdout)
        self.assertEqual(r.stdout.splitlines()[-2:], ["HEALTH GATE: RED %s build-reader" % EM, "HEALTH GATE CLASS: code"])

    def test_the_sandbox_refusal_is_the_one_skip(self):
        self.fake_gate(["The health gate launches apps; request execution outside the Codex sandbox."], 3)
        r = self.hook("gate")
        self.assertEqual(r.returncode, 3)
        self.assertTrue(r.stdout.splitlines()[-1].startswith("HEALTH GATE: SKIPPED %s " % EM), r.stdout)


class Pregate(Fixture):
    def fake_budget(self, lines):
        body = "".join("echo %s\n" % shlex.quote(ln) for ln in lines)
        self.write("ops/autonomous/context-budget.sh", "#!/bin/bash\n%sexit 0\n" % body, 0o755)

    def test_only_the_total_dispatches(self):
        self.fake_budget(["context-budget: OVER ArchiveNotes/CLAUDE.md 80000 77000",
                          "context-budget: TOTAL OK 400000 500000"])
        self.assertEqual(self.hook("pregate").returncode, 0)
        self.fake_budget(["context-budget: OVER .maintenance/AUTONOMOUS_PLAN.md 130000 125000",
                          "context-budget: OVER My Notes.md 9 8",
                          "context-budget: TOTAL OVER 510000 500000"])
        r = self.hook("pregate")
        self.assertEqual(r.returncode, 10)
        self.assertIn("510000 of 500000 bytes", r.stdout)
        self.assertIn(".maintenance/AUTONOMOUS_PLAN.md, My Notes.md", r.stdout)

    def test_no_budget_script_fails_open(self):
        self.assertEqual(self.hook("pregate").returncode, 0)

    def test_one_item_plan_over_twice_its_budget_dispatches_even_with_total_ok(self):
        self.fake_budget(["context-budget: TOTAL OK 400000 500000"])
        self.write("execution-plans/items/W1.big.md", "x" * 260000)
        r = self.hook("pregate", PLAN_BUDGET="125000")
        self.assertEqual(r.returncode, 10, r.stdout)
        self.assertIn("execution-plans/items/W1.big.md", r.stdout)
        self.write("execution-plans/items/W1.big.md", "x" * 200000)
        self.assertEqual(self.hook("pregate", PLAN_BUDGET="125000").returncode, 0)


class Precheck(Fixture):
    def setUp(self):
        super().setUp()
        self.claude = os.path.join(self.tmp, "claude")
        with open(self.claude, "w") as f:
            f.write("#!/bin/sh\n")
        os.chmod(self.claude, 0o755)

    def test_ok_and_each_refusal(self):
        self.assertEqual(self.hook("precheck", AGENT_CLAUDE=self.claude).returncode, 0)
        r = self.hook("precheck", AGENT_CLAUDE=os.path.join(self.tmp, "none"))
        self.assertEqual(r.returncode, 1)
        self.assertIn("claude CLI not executable", r.stdout)
        with open(os.path.join(self.state, "agent"), "w") as f:
            f.write("codex\n")
        r = self.hook("precheck", AGENT_CLAUDE=self.claude, AGENT_CODEX=os.path.join(self.tmp, "none"))
        self.assertIn("codex CLI not executable", r.stdout)
        os.remove(os.path.join(self.state, "agent"))
        self.write(".maintenance/AUTONOMOUS_PLAN.md", PLAN.replace("RUN STATUS: IN_PROGRESS", "RUN STATUS: COMPLETE"))
        r = self.hook("precheck", AGENT_CLAUDE=self.claude)
        self.assertEqual(r.returncode, 1)
        self.assertIn("COMPLETE", r.stdout)
        self.write(".maintenance/AUTONOMOUS_PLAN.md", PLAN.replace("fixture", "fixture, not the COMPLETE path"))
        self.assertEqual(self.hook("precheck", AGENT_CLAUDE=self.claude).returncode, 0)
        os.remove(os.path.join(self.repo, ".maintenance", "AUTONOMOUS_PLAN.md"))
        r = self.hook("precheck", AGENT_CLAUDE=self.claude)
        self.assertIn("plan missing", r.stdout)


class Status(Fixture):
    def test_counts_and_health(self):
        r = self.hook("status")
        self.assertEqual(r.returncode, 0, r.stderr)
        d = json.loads(r.stdout)
        self.assertEqual((d["done_24h"], d["left"], d["finished"]), (1, 1, 2))
        self.assertTrue(d["health"].startswith("Not checked yet"))
        self.assertIn("Keychain not set up", d["note"])
        head = run(["git", "-C", self.repo, "rev-parse", "HEAD"]).stdout.strip()
        with open(os.path.join(self.state, "last-gate"), "w") as f:
            f.write(head + "\n")
        open(os.path.join(self.state, "keychain-partition-fixed"), "w").close()
        d = json.loads(self.hook("status").stdout)
        self.assertEqual(d["health"], "Build and tests passed, on the current code")
        self.assertNotIn("note", d)
        with open(os.path.join(self.state, "last-gate.log"), "w") as f:
            f.write("HEALTH GATE: RED %s context-budget\n" % EM)
        d = json.loads(self.hook("status").stdout)
        self.assertIn("a document is over its size limit", d["health"])
        with open(os.path.join(self.state, "last-gate.log"), "w") as f:
            f.write("HEALTH GATE: RED %s build-reader context-budget\n" % EM)
        d = json.loads(self.hook("status").stdout)
        self.assertEqual(d["health"], "The last full check FAILED: build-reader; the build or tests are broken")


class Upkeep(Fixture):
    def test_compactor_abort_fails_upkeep_and_checks_never_do(self):
        self.write("ops/autonomous/check-tracker-sync.sh", "#!/bin/bash\necho drift\nexit 1\n", 0o755)
        self.write("ops/autonomous/check-todo-stubs.sh", "#!/bin/bash\nexit 0\n", 0o755)
        self.write("ops/autonomous/check-plan-sync.sh", "#!/bin/bash\necho plan-orphan\nexit 1\n", 0o755)
        self.write("ops/autonomous/compact-plan.sh", "#!/bin/bash\necho no-op\nexit 0\n", 0o755)
        r = self.hook("upkeep")
        self.assertEqual(r.returncode, 0, r.stdout)
        self.assertIn("drift", r.stdout)
        self.assertIn("plan-orphan", r.stdout)
        self.write("ops/autonomous/compact-plan.sh", "#!/bin/bash\necho abort\nexit 1\n", 0o755)
        r = self.hook("upkeep")
        self.assertEqual(r.returncode, 1)
        self.assertIn("ABORTED", r.stdout)

    def test_cache_budget_reports_and_warns_but_never_deletes_or_fails(self):
        for f in ("check-tracker-sync.sh", "check-todo-stubs.sh", "check-plan-sync.sh", "compact-plan.sh"):
            self.write("ops/autonomous/" + f, "#!/bin/bash\nexit 0\n", 0o755)
        shutil.copy2(os.path.join(AUTONOMOUS, "cache-budget.py"), os.path.join(self.repo, "ops", "autonomous"))
        cache = os.path.join(self.tmp, "bench-cache")
        venv = os.path.join(cache, "item-a", "venv")
        os.makedirs(os.path.join(venv, "lib", "python3.12", "site-packages", "torch-2.15.0.dist-info"))
        open(os.path.join(venv, "pyvenv.cfg"), "w").close()
        with open(os.path.join(cache, "item-a", "pages.bin"), "wb") as f:
            f.write(b"x" * 65536)
        os.makedirs(os.path.join(cache, "item-b"))
        os.makedirs(os.path.join(self.state, "retired-worktrees", "suite-wt-old"))
        env = dict(ARCHIVE_BENCH_CACHE=cache, CACHE_BUDGET_FOLDER_GB="0.00001")
        r = self.hook("upkeep", **env)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertIn("WARN folder item-a", r.stdout)
        self.assertNotIn("WARN folder item-b", r.stdout)
        self.assertIn("item-a/venv", r.stdout)
        self.assertIn("torch 2.15.0", r.stdout)
        self.assertIn("suite-wt-old", r.stdout)
        self.assertTrue(os.path.isfile(os.path.join(cache, "item-a", "pages.bin")))
        self.assertTrue(os.path.isdir(os.path.join(self.state, "retired-worktrees", "suite-wt-old")))
        with open(os.path.join(self.state, "cache-budget.txt")) as f:
            self.assertIn("WARN folder item-a", f.read())
        r = self.hook("upkeep", **env)   # within six hours: the saved report, not a new measurement
        self.assertIn("last measured", r.stdout)
        self.assertIn("WARN folder item-a", r.stdout)
        os.remove(os.path.join(self.state, "cache-budget.txt"))
        r = self.hook("upkeep", ARCHIVE_BENCH_CACHE=os.path.join(self.tmp, "none"))
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertIn("no bench cache", r.stdout)


class SpareOverflowGateTests(Fixture):
    def test_overflow_2_0_gate_blocks_while_non_standing_work_exists_and_prioritizes_colab_when_open(self):
        # 1. With a regular non-standing item runnable, all (overflow: 2.0-spare) items stay blocked.
        plan = (
            "## WORK QUEUE\n"
            "- [ ] **A.regular — normal item** (lane: processor) (uses: build)\n"
            "- [ ] **V2.mac — autonomous 2.0 mac item** (lane: processor) (uses: build) (overflow: 2.0-spare)\n"
            "- [ ] **V2.colab — autonomous 2.0 colab item** (lane: segbench) (uses: light) (cluster: colab) (overflow: 2.0-spare)\n"
            "- [ ] **S.repeat — standing benchmark [S · standing]** (lane: colab) (uses: light)\n"
            "## HOLD QUEUE\n"
            "## Session Log\n"
            "## Daemon Report\n"
        )
        self.write(".maintenance/AUTONOMOUS_PLAN.md", plan)
        self.write("SUITE_TODO.md", plan)
        # Stub cluster-reach.py so (cluster: colab) offers ok without network.
        self.write("ops/autonomous/cluster-reach.py",
                   "BOX_ITEM = 'W46.box-collect'\ndef offer(tag, text, box): return True, None\ndef ledger(tag): return None\n")
        rows = self.jsonl(self.hook("queue").stdout)
        by = {d["tag"]: d for d in rows}
        self.assertEqual(by["A.regular"]["status"], "ok")
        self.assertEqual(by["S.repeat"]["status"], "ok")
        self.assertEqual(by["V2.mac"]["status"], "blocked")
        self.assertIn("2.0 spare-overflow gate", by["V2.mac"]["reason"])
        self.assertEqual(by["V2.colab"]["status"], "blocked")

        # 2. Once A.regular is done, ONLY standing S.repeat remains -> gate opens and V2.colab comes FIRST!
        plan_open = plan.replace("- [ ] **A.regular", "- [x] **A.regular")
        self.write(".maintenance/AUTONOMOUS_PLAN.md", plan_open)
        rows2 = self.jsonl(self.hook("queue").stdout)
        ok_order = [d["tag"] for d in rows2 if d["status"] == "ok"]
        self.assertEqual(ok_order, ["V2.colab", "V2.mac", "S.repeat"])


class FinalDayGateTests(Fixture):
    def _plan(self, extra_marker=""):
        return (
            "## WORK QUEUE\n"
            f"- [ ] **S.cloud — cloud backfill [S · standing]** (lane: bench) (uses: light,long-clock) (gate: final-day){extra_marker}\n"
            "## HOLD QUEUE\n"
            "## Session Log\n"
            "## Daemon Report\n"
        )

    def _cache(self, entries):
        p = os.path.join(self.repo, "usage-cache.json")
        self.write("usage-cache.json", json.dumps(entries))
        return p

    def test_blocks_when_missing_or_no_subscription_expiring_or_exhausted_or_stale(self):
        self.write(".maintenance/AUTONOMOUS_PLAN.md", self._plan())
        self.write("SUITE_TODO.md", self._plan())
        # Missing cache fails closed.
        rows = self.jsonl(self.hook("queue", ARCHIVE_USAGE_CACHE=os.path.join(self.repo, "missing.json")).stdout)
        self.assertEqual(rows[0]["status"], "blocked")
        self.assertIn("final-day gate", rows[0]["reason"])

        now = time.time()
        cache = self._cache({
            "claude-oauth": {"last_good": {"read_at": now - 60, "windows": [
                {"role": "weekly", "resets_at": now + 30 * 3600, "used_percent": 40.0},
            ]}},
            "codex": {"last_good": {"read_at": now - 60, "windows": [
                {"role": "weekly", "resets_at": now + 4 * 3600, "used_percent": 99.0},
            ]}},
            "gemini": {"last_good": {"read_at": now - 7200, "windows": [
                {"role": "weekly", "resets_at": now + 4 * 3600, "used_percent": 10.0},
            ]}},
        })
        rows = self.jsonl(self.hook("queue", ARCHIVE_USAGE_CACHE=cache).stdout)
        self.assertEqual(rows[0]["status"], "blocked")

    def test_unlocks_and_pins_only_expiring_subscriptions_soonest_first(self):
        self.write(".maintenance/AUTONOMOUS_PLAN.md", self._plan())
        self.write("SUITE_TODO.md", self._plan())
        now = time.time()
        cache = self._cache({
            "claude-oauth": {"last_good": {"read_at": now - 60, "windows": [
                {"role": "weekly", "resets_at": now + 18 * 3600, "used_percent": 65.0},
            ]}},
            "codex": {"last_good": {"read_at": now - 60, "windows": [
                {"role": "weekly", "resets_at": now + 5 * 3600, "used_percent": 82.0},
            ]}},
            "gemini": {"last_good": {"read_at": now - 60, "windows": [
                {"role": "weekly", "resets_at": now + 120 * 3600, "used_percent": 5.0},
            ]}},
        })
        rows = self.jsonl(self.hook("queue", ARCHIVE_USAGE_CACHE=cache).stdout)
        self.assertEqual(rows[0]["status"], "ok")
        self.assertEqual(rows[0]["agents"], ["codex", "claude"])

        # Respects explicit (agent: !codex) exclusion.
        self.write(".maintenance/AUTONOMOUS_PLAN.md", self._plan(" (agent: !codex)"))
        self.write("SUITE_TODO.md", self._plan(" (agent: !codex)"))
        rows = self.jsonl(self.hook("queue", ARCHIVE_USAGE_CACHE=cache).stdout)
        self.assertEqual(rows[0]["status"], "ok")
        self.assertEqual(rows[0]["agents"], ["claude"])


class RotateGroupTests(Fixture):
    def _plan(self):
        return (
            "## WORK QUEUE\n"
            "- [ ] **A.first — ahead of group** (lane: processor) (uses: light)\n"
            "- [ ] **S.africa — sub-saharan [S · standing]** (lane: bench) (uses: light) (rotate: bench-strata)\n"
            "- [ ] **S.africa-north — north africa [S · standing]** (lane: bench) (uses: light) (rotate: bench-strata)\n"
            "- [ ] **S.asia — asia [S · standing]** (lane: bench) (uses: light) (rotate: bench-strata)\n"
            "- [ ] **S.blocked — blocked [S · standing]** (lane: bench) (uses: light) (rotate: bench-strata) (blocked-on: X.nope)\n"
            "- [ ] **S.europe — europe [S · standing]** (lane: bench) (uses: light) (rotate: bench-strata)\n"
            "- [ ] **Z.last — after group** (lane: bench) (uses: light)\n"
            "## HOLD QUEUE\n"
            "## Session Log\n"
            "## Daemon Report\n"
        )

    def test_rotates_runnable_group_least_recently_run_in_place(self):
        plan = self._plan()
        self.write(".maintenance/AUTONOMOUS_PLAN.md", plan)
        self.write("SUITE_TODO.md", plan)

        # 1. Never-run items preserve original order; non-group and blocked items stay anchored.
        tags = [d["tag"] for d in self.jsonl(self.hook("queue").stdout)]
        self.assertEqual(tags, ["A.first", "S.africa", "S.africa-north", "S.asia", "S.blocked", "S.europe", "Z.last"])

        # 2. Recording item-progress mtime moves S.africa behind never-run items, without matching S.africa-north.
        ip = os.path.join(self.state, "item-progress")
        os.makedirs(ip, exist_ok=True)
        p_africa = os.path.join(ip, "S.africa")
        with open(p_africa, "w") as f:
            f.write("1\n")
        os.utime(p_africa, (2000, 2000))
        tags = [d["tag"] for d in self.jsonl(self.hook("queue").stdout)]
        self.assertEqual(tags, ["A.first", "S.africa-north", "S.asia", "S.europe", "S.blocked", "S.africa", "Z.last"])

        # 3. Git commits also drive rotation; newer commit on S.africa-north puts it last, never matching S.africa.
        git_base = ["git", "-C", self.repo, "-c", "user.email=t@example.invalid",
                    "-c", "user.name=t", "-c", "commit.gpgsign=false"]
        subprocess.run(git_base + ["commit", "-q", "--allow-empty", "-m", "docs: S.asia slice"],
                       env=dict(self.env, GIT_COMMITTER_DATE="@1500 +0000", GIT_AUTHOR_DATE="@1500 +0000"),
                       check=True, capture_output=True)
        subprocess.run(git_base + ["commit", "-q", "--allow-empty", "-m", "docs: S.africa-north slice"],
                       env=dict(self.env, GIT_COMMITTER_DATE="@3000 +0000", GIT_AUTHOR_DATE="@3000 +0000"),
                       check=True, capture_output=True)
        tags = [d["tag"] for d in self.jsonl(self.hook("queue").stdout)]
        self.assertEqual(tags, ["A.first", "S.europe", "S.asia", "S.africa", "S.blocked", "S.africa-north", "Z.last"])

    def test_interleaves_depth_and_strata_two_to_one(self):
        plan = (
            "## WORK QUEUE\n"
            "- [ ] **A.first — ahead** (lane: processor) (uses: light)\n"
            "- [ ] **D.depth — depth track [S · standing]** (lane: bench) (uses: light) (rotate: bench-depth)\n"
            "- [ ] **B.one — breadth 1 [S · standing]** (lane: bench) (uses: light) (rotate: bench-strata)\n"
            "- [ ] **B.two — breadth 2 [S · standing]** (lane: bench) (uses: light) (rotate: bench-strata)\n"
            "- [ ] **Z.last — after** (lane: bench) (uses: light)\n"
            "## HOLD QUEUE\n"
            "## Session Log\n"
            "## Daemon Report\n"
        )
        self.write(".maintenance/AUTONOMOUS_PLAN.md", plan)
        self.write("SUITE_TODO.md", plan)
        git_base = ["git", "-C", self.repo, "-c", "user.email=t@example.invalid",
                    "-c", "user.name=t", "-c", "commit.gpgsign=false"]
        def commit_at(tag, ts):
            subprocess.run(git_base + ["commit", "-q", "--allow-empty", "-m", f"docs: {tag} slice"],
                           env=dict(self.env, GIT_COMMITTER_DATE=f"@{ts} +0000", GIT_AUTHOR_DATE=f"@{ts} +0000"),
                           check=True, capture_output=True)
        def order():
            return [d["tag"] for d in self.jsonl(self.hook("queue").stdout)]

        # 0 runs: depth first (streak 0 < 2).
        self.assertEqual(order(), ["A.first", "D.depth", "B.one", "B.two", "Z.last"])
        # 1 depth run: depth still first (streak 1 < 2).
        commit_at("D.depth", 1000)
        self.assertEqual(order(), ["A.first", "D.depth", "B.one", "B.two", "Z.last"])
        # 2 depth runs: breadth moves ahead (streak 2 >= 2), picking LRU B.one.
        commit_at("D.depth", 2000)
        self.assertEqual(order(), ["A.first", "B.one", "B.two", "D.depth", "Z.last"])
        # 1 breadth run (B.one): resets streak to 0 -> depth first again; B.two is now LRU ahead of B.one.
        commit_at("B.one", 3000)
        self.assertEqual(order(), ["A.first", "D.depth", "B.two", "B.one", "Z.last"])
        # 2 more depth runs: breadth moves ahead again, picking B.two!
        commit_at("D.depth", 4000)
        commit_at("D.depth", 5000)
        self.assertEqual(order(), ["A.first", "B.two", "B.one", "D.depth", "Z.last"])


class ReportEntriesTests(unittest.TestCase):
    def test_plain_tag_paragraph_under_heading_is_separate_entry(self):
        import importlib.util
        spec = importlib.util.spec_from_file_location("agent_hooks_mod", os.path.join(AGENT, "hooks.py"))
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)
        plan = (
            "## Daemon Report\n\n"
            "### 2026-12-09 — W46.layout-photo-newspapers needs review (an owner action)\n"
            "Continuation line inside the first entry.\n\n"
            "Another continuation paragraph without an item tag.\n\n"
            "W50.beta-freeze-guard — Should W49.colab-corpus-convert join the Closed Beta freeze's allowed list?\n\n"
            "### 2026-12-09 — W52.dup (needs you)\n\n"
            "W52.dup — Same tag under its own heading must not duplicate.\n\n"
            "### 2026-12-09 — W52.info (no decision)\n\n"
            "W52.sub — Shipped summary under a no-decision heading stays merged.\n\n"
            "SUITE.digitless — Digitless tag question under no-decision still splits?\n\n"
            "### ✅ 2026-12-08 — walkthrough done\n"
            "W1.old — should not be returned.\n"
        )
        got = mod.report_entries(plan)
        self.assertEqual(len(got), 5, got)
        self.assertTrue(got[0].startswith("### 2026-12-09 — W46.layout-photo-newspapers"))
        self.assertTrue(got[1].startswith("W50.beta-freeze-guard — Should"))
        self.assertTrue(got[2].startswith("### 2026-12-09 — W52.dup"))
        self.assertTrue(got[3].startswith("### 2026-12-09 — W52.info"))
        self.assertTrue(got[4].startswith("SUITE.digitless — Digitless"))


class NoOtherProject(unittest.TestCase):
    def test_no_hook_names_another_project(self):
        for f in sorted(os.listdir(AGENT)):
            p = os.path.join(AGENT, f)
            if os.path.isfile(p):
                with open(p) as fh:
                    text = fh.read().lower()
                for name in ("vision" + sep + "ocr" for sep in (" ", "-", "")):
                    self.assertNotIn(name, text, f)


if __name__ == "__main__":
    unittest.main()
