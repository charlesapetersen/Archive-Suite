#!/usr/bin/python3
"""The Agent Manager's queue, holds and status hooks for this repo (CONTRACT.md section 2, in the manager's repo).

    hooks.py queue | holds | status

Thin adapters: the queue is ops/autonomous/next-queue-item.sh's answer, with its rows' lanes and uses read by
worker-state.py's own lanes() and uses(); the holds are the plan's HOLD QUEUE, the WORK QUEUE's [hold] items and
the unwalked Daemon Report entries; the status is status-digest.sh's counts. The scripts are found beside this
file (../autonomous); the data comes from $AGENT_REPO (the plan is gitignored and lives only in the primary
checkout) and $AGENT_STATE. Read-only on the repo, stdlib only. The one network call: an open item with a
`(cluster: NAME)` marker makes the queue run ../autonomous/cluster-reach.py's cached SSH preflight, whose cache is
in $AGENT_STATE (W46.engine-cluster); the login request it leads to is written by the upkeep hook. Sherlock is never
preflighted: its items are offered for Mac-side preparation only (cluster-reach.py PREP_ONLY).
"""
import hashlib
import importlib.util
import json
import os
import re
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPTS = os.path.normpath(os.path.join(HERE, "..", "autonomous"))
REPO = os.environ.get("AGENT_REPO") or os.path.normpath(os.path.join(HERE, "..", ".."))
STATE = os.environ.get("AGENT_STATE") or os.path.expanduser("~/.local/state/archive-autonomous")
PLAN = os.environ.get("AUTONOMOUS_PLAN") or os.path.join(REPO, ".maintenance", "AUTONOMOUS_PLAN.md")
PATH = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

HOLD_MARK = re.compile(r"\[hold\]|needs:\s*owner", re.I)     # worker-state.py's hold test
OVERFLOW_2_0 = re.compile(r"\(overflow:\s*2\.0-spare\)", re.I)   # 2.0 autonomous overflow gate (owner, 2026-12-16)
FINAL_DAY_GATE = re.compile(r"\(gate:\s*final-day\)", re.I)      # final 24h subscription spend-down gate (owner, 2026-12-16)
ROTATE_GROUP = re.compile(r"\(rotate:\s*([A-Za-z0-9._-]+)\)", re.I)  # least-recently-run rotation within a group (owner, 2026-12-17)
ROTATE_LOG_LIMIT = 500
# (primary_group, secondary_group, ratio): place primary ahead until it has >= ratio runs strictly newer than
# secondary's latest run, then place secondary ahead for 1 run (owner, 2026-12-17: 2:1 depth vs breadth).
ROTATE_INTERLEAVE = (("bench-depth", "bench-strata", 2),)
USAGE_CACHE = os.environ.get("ARCHIVE_USAGE_CACHE") or os.path.expanduser(
    "~/.local/state/agent-manager/usage-cache.json"
)
USAGE_KEYS = (("claude", "claude-oauth"), ("codex", "codex"), ("gemini", "gemini"))
FINAL_DAY_SECONDS = 24 * 3600    # matches Agent Manager pool_final_hours (24)
FINAL_DAY_MAX_USED = 98.0        # leave a 2-point margin below 100% stop
FINAL_DAY_MAX_AGE = 3600         # ignore readings older than 1 hour
STANDING_ITEM = re.compile(r"\bstanding\b", re.I)                # repeated/standing items excluded from blocking 2.0 overflow
COLAB_HINT = re.compile(r"\(cluster:\s*colab\)|\(lane:[^)]*\bcolab\b", re.I)
EFFORT = re.compile(r"\(effort:\s*(low|medium|high|xhigh|max)\)")
AGENT = re.compile(r"\(agents?:\s*([^)]*)\)", re.I)                # the engine's per-item agents (Agent Manager CONTRACT.md)
AGENTS = ("claude", "codex", "gemini")
ESTIMATE = re.compile(r"~\d+(?:-\d+)?\s+sessions?\b")         # the daemon's estimate_sessions evidence
CHECKBOX = re.compile(r"^\s*[-*]\s+\[([ xX])\]\s*")
DATE = re.compile(r"\b(20\d\d-\d\d-\d\d)\b")
WALKED = re.compile(r"^### .*✅.*[Ww]alkthrough")         # status-digest.sh's stop line
REPORT_HEADER = re.compile(r"^## (Daemon Report|Morning Review)")
DETAIL_MAX = 4000   # the email's full text of an item; `text` stays one short line
NO_DECISION = re.compile(r"\bno decision\b", re.I)   # the writer's own label for a mention (resume-prompt.txt)
NEEDS_YOU = re.compile(r"\bneeds you\b", re.I)   # the writer's own label for a question (resume-prompt.txt)


def read(path):
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            return f.read()
    except OSError:
        return None


def worker_state():
    spec = importlib.util.spec_from_file_location("worker_state", os.path.join(SCRIPTS, "worker-state.py"))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def resolver_rows():
    """(rc, [(status, tag, text)]) from next-queue-item.sh, claims ignored (claims are the engine's)."""
    env = dict(os.environ, AUTONOMOUS_IGNORE_CLAIMS="1", AUTONOMOUS_PLAN=PLAN, PATH=PATH + ":" + os.environ.get("PATH", ""))
    p = subprocess.run(["/bin/bash", os.path.join(SCRIPTS, "next-queue-item.sh"), REPO], env=env,
                       capture_output=True, text=True, timeout=120)
    rows = []
    if p.returncode in (0, 4):
        for line in p.stdout.splitlines():
            f = line.split("\t", 2)
            if len(f) == 3:
                rows.append(tuple(f))
    return p.returncode, rows, (p.stdout + p.stderr).strip()


def tag_of(rest):
    """The tag rule next-queue-item.sh uses: strip a leading bold marker and one backtick, take the first token."""
    rest = re.sub(r"^\*+\s*", "", rest)
    rest = re.sub(r"^`", "", rest)
    m = re.match(r"[A-Za-z0-9][A-Za-z0-9._-]*", rest)
    return m.group(0) if m else None


def section(text, header):
    """The lines of `## <header>...` up to the next `## ` heading."""
    out, inside = [], False
    for line in text.splitlines():
        if line.startswith("## "):
            if inside:
                break
            inside = line.startswith("## " + header)
            continue
        if inside:
            out.append(line)
    return out


def clean(s, n=200):
    s = re.sub(r"\*\*|`", "", s).strip()
    s = re.sub(r"^#+\s*", "", s)
    return s if len(s) <= n else s[:n - 3] + "..."


# ---- queue ------------------------------------------------------------------------------------------------

_cluster = {}


def cluster_offer(tag, text):
    """cluster-reach.py's offer(): an item with a `(cluster: NAME)` marker is offered only while that cluster's login
    answers, or once Box holds its finished results (W46.engine-cluster); a Sherlock item without a login check, for
    its Mac-side preparation (PREP_ONLY). The module and the done-state of
    W46.box-collect are loaded on the first marked item, so an unmarked queue costs nothing and touches no network."""
    if "(cluster:" not in text:
        return True, None
    cluster_module()
    return _cluster["mod"].offer(tag, text, _cluster["box"])


def cluster_module():
    if not _cluster:
        spec = importlib.util.spec_from_file_location("cluster_reach", os.path.join(SCRIPTS, "cluster-reach.py"))
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)
        done, pend = tag_states()
        _cluster.update(mod=mod, box=mod.BOX_ITEM in done and mod.BOX_ITEM not in pend)
    return _cluster["mod"]


def cluster_submitted(tag, text):
    """True for a cluster item whose jobs are marked `submitted` (cluster-reach.py mark): it waits on the cluster, not
    on the owner, so its hold is not a question until the batch request asks for the collect session (owner,
    2026-10-31: two running Sherlock packs showed as needing him)."""
    return "(cluster:" in text and cluster_module().ledger(tag) == "submitted"


def final_day_agents(cache_path=None, now=None):
    """Subscriptions in the final 24 hours before weekly reset with remaining weekly quota, soonest reset first."""
    path = cache_path if cache_path is not None else USAGE_CACHE
    raw = read(path)
    if not raw:
        return []
    try:
        data = json.loads(raw)
    except ValueError:
        return []
    if not isinstance(data, dict):
        return []
    now = time.time() if now is None else float(now)
    hits = []
    for agent, key in USAGE_KEYS:
        entry = data.get(key)
        if not isinstance(entry, dict):
            continue
        lg = entry.get("last_good")
        if not isinstance(lg, dict):
            continue
        windows = lg.get("windows")
        if not isinstance(windows, list):
            continue
        wk = next((w for w in windows if isinstance(w, dict) and w.get("role") == "weekly"), None)
        if wk is None:
            continue
        read_at = wk.get("read_at") if wk.get("read_at") is not None else lg.get("read_at")
        resets_at = wk.get("resets_at")
        used = wk.get("used_percent")
        if not all(isinstance(v, (int, float)) and not isinstance(v, bool) for v in (read_at, resets_at, used)):
            continue
        age = now - read_at
        left_s = resets_at - now
        if 0 <= age <= FINAL_DAY_MAX_AGE and 0 < left_s <= FINAL_DAY_SECONDS and used < FINAL_DAY_MAX_USED:
            hits.append((resets_at, agent))
    hits.sort()
    return [agent for _, agent in hits]


def recent_run_timestamps(tags, limits=None):
    """Best-effort recent unix timestamps per tag (newest-first, up to limits[tag] entries, default 1) from git
    commits and $STATE/item-progress/<tag> mtime. Returns {tag: [float, ...]}. Runs at most one git log call."""
    wanted = list(dict.fromkeys(tags))
    if not wanted:
        return {}
    cap = {t: max(1, int((limits or {}).get(t, 1))) for t in wanted}
    progress = {}
    for t in wanted:
        try:
            progress[t] = os.path.getmtime(os.path.join(STATE, "item-progress", t))
        except OSError:
            pass
    commits = {t: [] for t in wanted}
    patterns = {t: re.compile(r"(?<![A-Za-z0-9._-])" + re.escape(t) + r"(?![A-Za-z0-9._-])") for t in wanted}
    remaining = set(wanted)
    rc, out = git("log", "-n", str(ROTATE_LOG_LIMIT), "--format=%ct\x1f%s\x1f%b\x1e")
    if rc == 0 and out:
        for rec in out.split("\x1e"):
            if not rec.strip() or not remaining:
                continue
            parts = rec.lstrip("\n").split("\x1f", 2)
            if len(parts) < 2 or not parts[0].strip().isdigit():
                continue
            ts = float(parts[0].strip())
            msg = parts[1] + "\n" + (parts[2] if len(parts) > 2 else "")
            for t in list(remaining):
                if patterns[t].search(msg):
                    commits[t].append(ts)
                    if len(commits[t]) >= cap[t]:
                        remaining.remove(t)
    seen = {}
    for t in wanted:
        vals = list(commits[t])
        pm = progress.get(t)
        if pm is not None and (not vals or pm > vals[0]):
            vals.insert(0, pm)
        seen[t] = sorted(vals, reverse=True)[:cap[t]]
    return seen


def rotate_runnable_groups(items, group_by_tag):
    """Rotate runnable (status == 'ok') items sharing a (rotate: <group>) marker in least-recently-run order,
    then apply ROTATE_INTERLEAVE weighted alternation across paired groups, preserving exact slot positions
    and original order on ties."""
    groups = {}
    all_tags_by_group = {}
    for idx, d in enumerate(items):
        grp = group_by_tag.get(d["tag"])
        if grp:
            all_tags_by_group.setdefault(grp, []).append(d["tag"])
            if d.get("status") == "ok":
                groups.setdefault(grp, []).append(idx)
    limits = {}
    for grp, idxs in groups.items():
        if len(idxs) >= 2:
            for i in idxs:
                limits[items[i]["tag"]] = max(limits.get(items[i]["tag"], 1), 1)
    active_pairs = []
    for primary, secondary, ratio in ROTATE_INTERLEAVE:
        if groups.get(primary) and groups.get(secondary):
            active_pairs.append((primary, secondary, ratio))
            for t in all_tags_by_group.get(primary, ()):
                limits[t] = max(limits.get(t, 1), ratio)
            for t in all_tags_by_group.get(secondary, ()):
                limits[t] = max(limits.get(t, 1), 1)
    if not limits:
        return items
    ts_by_tag = recent_run_timestamps(limits.keys(), limits)
    out = list(items)
    for idxs in groups.values():
        if len(idxs) < 2:
            continue
        ordered = sorted(idxs, key=lambda i: (ts_by_tag[items[i]["tag"]][0] if ts_by_tag.get(items[i]["tag"]) else 0.0, i))
        for dst, src in zip(idxs, ordered):
            out[dst] = items[src]
    for primary, secondary, ratio in active_pairs:
        p_idxs, s_idxs = groups[primary], groups[secondary]
        combined = sorted(p_idxs + s_idxs)
        p_items = [out[i] for i in p_idxs]
        s_items = [out[i] for i in s_idxs]
        s_latest = max((ts_by_tag[t][0] for t in all_tags_by_group.get(secondary, ()) if ts_by_tag.get(t)), default=0.0)
        p_recent = sorted(
            (ts for t in all_tags_by_group.get(primary, ()) for ts in ts_by_tag.get(t, ())),
            reverse=True,
        )[:ratio]
        streak = sum(1 for ts in p_recent if ts > s_latest)
        merged = (p_items + s_items) if streak < ratio else (s_items + p_items)
        for dst, item in zip(combined, merged):
            out[dst] = item
        if streak < ratio:
            groups[primary] = combined[:len(p_items)]
            groups[secondary] = combined[len(p_items):]
        else:
            groups[secondary] = combined[:len(s_items)]
            groups[primary] = combined[len(s_items):]
    return out


def queue():
    rc, rows, msg = resolver_rows()
    if rc == 3:
        return 2
    if rc not in (0, 4):
        print("next-queue-item.sh exited %d: %s" % (rc, msg[:300]), file=sys.stderr)
        return 1
    ws = worker_state()
    enriched, runnable = [], 0
    rotate_groups = {}
    expiring_cache = None
    for status, tag, text in rows:
        d = {"tag": tag, "text": clean(text, 300), "lanes": sorted(ws.lanes(text))}
        try:
            d["uses"] = ws.uses(text).split(",")
        except ValueError as e:
            d["uses"] = []
            if status == "ok":
                status, d["reason"] = "blocked:", "worker-state refuses it: %s" % e
        if status.startswith("blocked:"):
            d["status"] = "blocked"
            unmet = [t for t in status[len("blocked:"):].split(",") if t]
            if unmet:
                d["blocked_on"] = unmet
                d.setdefault("reason", "waits for " + ", ".join(unmet))
        elif HOLD_MARK.search(text):
            d["status"], d["reason"] = "hold", "held for the owner ([hold] or needs: owner)"
        elif not date_reached(text):
            dates = sorted(NOT_BEFORE.findall(text))
            d["status"], d["reason"] = "blocked", "not before %s" % dates[-1]
        else:
            ok, why = cluster_offer(tag, text)
            if ok:
                d["status"] = "ok"
                runnable += 1
            else:
                d["status"], d["reason"] = "blocked", why
        m = AGENT.search(text)
        if m:
            raw_names = [a.strip().lower() for a in m.group(1).split(",") if a.strip()]
            allow, exclude, bad = [], [], []
            for entry in raw_names:
                neg = entry.startswith("!")
                name = entry[1:].strip() if neg else entry
                if name not in AGENTS:
                    bad.append(entry)
                elif neg:
                    if name not in exclude:
                        exclude.append(name)
                else:
                    if name not in allow:
                        allow.append(name)
            if raw_names and not bad:
                if allow:
                    d["agents"] = allow
                if exclude:
                    d["exclude_agents"] = exclude
            elif d["status"] == "ok":
                d["status"], d["reason"] = "blocked", "its (agent: ...) marker names %s, not claude, codex or gemini" \
                    % (", ".join(bad) or "no agent")
                runnable -= 1
        if FINAL_DAY_GATE.search(text) and d["status"] == "ok":
            if expiring_cache is None:
                expiring_cache = final_day_agents()
            allowed = set(d.get("agents") or AGENTS) - set(d.get("exclude_agents") or ())
            matching = [a for a in expiring_cache if a in allowed]
            if matching:
                d["agents"] = matching
            else:
                d["status"] = "blocked"
                d["reason"] = "final-day gate: no subscription is in its final 24 hours with remaining weekly quota"
                runnable -= 1
        m = EFFORT.search(text)
        if m:
            d["effort"] = m.group(1)
        m = ESTIMATE.search(text)
        if m:
            d["estimate"] = m.group(0)
        n = (read(os.path.join(STATE, "item-progress", tag)) or "").strip()
        if n.isdigit():
            d["sessions_since_progress"] = int(n)
        rm = ROTATE_GROUP.search(text)
        if rm:
            rotate_groups[tag] = rm.group(1).lower()
        enriched.append((d, bool(OVERFLOW_2_0.search(text)), bool(STANDING_ITEM.search(text)),
                         bool(COLAB_HINT.search(text))))
    # Owner, 2026-12-16: 2.0 spare-overflow items run only when nothing else is runnable other than
    # W52.bench-lang-script-expand or other standing/repeated items, with Colab overflow items prioritized first.
    regular_ok = sum(1 for d, ov, st, _ in enriched if d["status"] == "ok" and not ov and not st)
    if regular_ok > 0:
        for d, ov, _, _ in enriched:
            if ov and d["status"] == "ok":
                d["status"] = "blocked"
                d["reason"] = ("2.0 spare-overflow gate: waits while %d higher non-standing item(s) remain runnable"
                               % regular_ok)
                runnable -= 1
        items = [d for d, _, _, _ in enriched]
    else:
        # Gate open: prioritize runnable Colab 2.0 overflow items first, then other runnable 2.0 overflow items,
        # ahead of standing/repeated items (preserving relative order within each bucket).
        colab_ov = [d for d, ov, _, col in enriched if ov and col and d["status"] == "ok"]
        other_ov = [d for d, ov, _, col in enriched if ov and not col and d["status"] == "ok"]
        rest = [d for d, ov, _, _ in enriched if not (ov and d["status"] == "ok")]
        items = colab_ov + other_ov + rest
    if rotate_groups:
        items = rotate_runnable_groups(items, rotate_groups)
    for d in items:
        print(json.dumps(d, ensure_ascii=False, sort_keys=True))
    return 0 if runnable else (3 if items else 2)


# ---- holds ------------------------------------------------------------------------------------------------

def pending_holds(rows):
    """Tags that are the ONLY unmet blocker of some open, otherwise-runnable WORK QUEUE item."""
    out = set()
    for status, tag, text in rows:
        if HOLD_MARK.search(text):
            continue                       # held itself: not otherwise runnable
        unmet = [t for t in status[len("blocked:"):].split(",") if t] if status.startswith("blocked:") else []
        if len(unmet) == 1:
            out.add(unmet[0])
    return out


BLOCKED_ON = re.compile(r"\(blocked-on:([^)]*)\)")


def tag_states():
    """(done, pending): next-queue-item.sh's tag -> state map, from every anchored checkbox line in SUITE_TODO.md,
    SUITE_TODO_DONE.md and the plan, fenced and blockquoted lines skipped. A tag is done iff it is ticked somewhere
    and open nowhere."""
    done, pend = set(), set()
    for path in (os.path.join(REPO, "SUITE_TODO.md"), os.path.join(REPO, "SUITE_TODO_DONE.md"), PLAN):
        fence = False
        for line in (read(path) or "").splitlines():
            if re.match(r"^\s*(```|~~~)", line):
                fence = not fence
                continue
            if fence or re.match(r"^\s*>", line):
                continue
            m = CHECKBOX.match(line)
            if m:
                tag = tag_of(line[m.end():])
                if tag:
                    (pend if m.group(1) == " " else done).add(tag)
    return done, pend


def own_prerequisites_met(text, states):
    """A hold is ready to decide only when its own (blocked-on: ...) tags are all done (R1 review finding 4)."""
    done, pend = states
    for clause in BLOCKED_ON.findall(text):
        for t in clause.split(","):
            t = t.replace("`", "").strip()
            if t and (t in pend or t not in done):
                return False
    return True


def half_recorded(gate, rows):
    """The plan items still blocked on GATE whose SUITE_TODO.md line no longer names it. That is an answer
    written into the tracker of record but not into the plan, so the daemon still waits: W41.seg-cheap-more was
    approved on 2026-10-13, SUITE_TODO.md lost its blocked-on, the HOLD QUEUE gate stayed open, and the manager
    kept asking the owner a question he had answered. The fix is `plan-edit.sh PLAN approve GATE NOTE`."""
    todo = {}
    for line in (read(os.path.join(REPO, "SUITE_TODO.md")) or "").splitlines():
        m = CHECKBOX.match(line)
        if m and m.group(1) == " ":
            todo.setdefault(tag_of(line[m.end():]), line)
    out = []
    for status, tag, text in rows:
        mine = {t.replace("`", "").strip() for c in BLOCKED_ON.findall(text) for t in c.split(",")}
        if gate in mine and tag in todo:
            theirs = {t.replace("`", "").strip() for c in BLOCKED_ON.findall(todo[tag]) for t in c.split(",")}
            if gate not in theirs:
                out.append(tag)
    return out


# Standing gates (owner, 2026-11-18: "let's not show things in the menubar that I don't actually need to make
# decisions about"). A gate the owner keeps closed on purpose is not a question: it is listed as a permanent hold,
# never notified, and the walkthrough does not ask it. Opening it is his to raise. W46.nice-to-have: the end-of-project
# gate (owner, 2026-10-22), kept closed at every walkthrough since. W50.v2-release: the 2.0 release gate (owner,
# 2026-11-24), which comes after 1.1 (owner, 2026-11-25: not shown as "needs you" while we are not at the gate).
STANDING_GATES = {"W46.nice-to-have", "W50.v2-release"}
# A dated gate (owner, 2026-11-25): `(not-before: YYYY-MM-DD)` on its HOLD QUEUE line keeps it a permanent hold
# until that local date, so a gate that can only be answered on a set day (the gateway budget reset on 1 Dec) is
# not listed, notified or asked before then. A malformed date is ignored, so the gate shows rather than hides.
NOT_BEFORE = re.compile(r"\(not-before:\s*(\d{4}-\d\d-\d\d)\s*\)")


def date_reached(text, today=None):
    """False while any (not-before: DATE) on TEXT is still in the future."""
    today = today or time.strftime("%Y-%m-%d")
    valid = re.compile(r"\d{4}-(0[1-9]|1[0-2])-(0[1-9]|[12]\d|3[01])")
    return all(d <= today for d in NOT_BEFORE.findall(text) if valid.fullmatch(d))


LEAD_DATE = re.compile(r"^\d{4}-\d\d-\d\d(?:\s+[~\d:]+)?\s*[\u2014-]+\s*")


def entry_tag(entry):
    """The tag a Daemon Report entry is about: its first token, after a leading date and dash if it has one."""
    return tag_of(LEAD_DATE.sub("", clean(entry, DETAIL_MAX)))


def short_hash(s):
    return hashlib.sha1(s.strip().encode("utf-8")).hexdigest()[:8]


DIGEST_ENTRY = re.compile(r"^(### 20\d\d-\d\d-\d\d|- \*\*\[|\*\*\[)")   # status-digest.sh's DR_ENTRY_RE
TAG_LEAD = re.compile(r"^(?:\*\*)?`?([A-Za-z][A-Za-z0-9._-]*)`?(?:\*\*)?\s+\u2014\s+")


def _is_standalone_tag_entry(block_lines, parent_heading):
    """True when a blank-separated block under a `### ` heading is its own tag-prefixed entry rather than a
    continuation of that heading (AM.report-question-under-heading)."""
    head = block_lines[0]
    m = TAG_LEAD.match(head)
    if not m:
        return False
    tok = tag_of(head) or m.group(1)
    if "." not in tok and "-" not in tok and not re.search(r"\d", tok):
        return False   # plain prose like "Note — ..." stays attached
    parent_tag = entry_tag(re.sub(r"^#+\s*", "", parent_heading))
    if parent_tag and tok == parent_tag:
        return False   # same tag as its heading: avoid double-counting one question
    body_text = " ".join(block_lines)
    if NO_DECISION.search(parent_heading) and not NEEDS_YOU.search(body_text) and "?" not in head:
        return False   # inherit parent's no-decision status unless the block explicitly asks a question
    return True


def report_entries(plan):
    """The first lines of the Daemon Report's entries above the newest `### ✅ … walkthrough` heading, newest
    first. Each blank-separated block is an entry, and a block opening with a `### ` heading carries the blocks
    after it until the next heading (or a standalone block starting with a distinct item tag and ` — `, so a
    question filed without a `### ` heading under another entry is never swallowed; AM.report-question-under-heading).
    status-digest.sh's rule (a line opening `### <date>`, `- **[` or `**[`) is used instead when it finds every
    entry the block rule finds; today's entries are plain paragraphs, which it misses."""
    inside, body = False, []
    for line in plan.splitlines():
        if REPORT_HEADER.match(line):
            inside = True
            continue
        if inside and (line.startswith("## ") or WALKED.match(line)):
            break
        if inside:
            body.append(line)
    digest = [line for line in body if DIGEST_ENTRY.match(line)]
    blocks, cur = [], []
    for line in body + [""]:
        if line.strip():
            cur.append(line)
        elif cur:
            blocks.append(cur)
            cur = []
    entries = []
    for b in blocks:
        if (b[0].startswith("### ") or DIGEST_ENTRY.match(b[0])
                or not entries or not entries[-1][0].startswith("### ")
                or _is_standalone_tag_entry(b, entries[-1][0])):
            entries.append(list(b))
        else:
            entries[-1].extend(b)
    if digest and len(digest) >= len(entries):
        return digest
    return [e[0] for e in entries]


def holds():
    plan = read(PLAN)
    if plan is None:
        print("no plan at %s" % PLAN, file=sys.stderr)
        return 1
    rc, rows, msg = resolver_rows()
    if rc not in (0, 3, 4):
        print("next-queue-item.sh exited %d: %s" % (rc, msg[:300]), file=sys.stderr)
        return 1
    pending, states, seen, out = pending_holds(rows), tag_states(), set(), []
    for line in section(plan, "HOLD QUEUE"):
        m = CHECKBOX.match(line)
        if not m or m.group(1) != " ":
            continue
        tag = tag_of(line[m.end():])
        if not tag or tag in seen:
            continue
        seen.add(tag)
        ready = (tag in pending and own_prerequisites_met(line, states) and not cluster_submitted(tag, line)
                 and tag not in STANDING_GATES and date_reached(line))
        text = clean(line[m.end():])
        half = half_recorded(tag, rows)
        if half:
            text = ("HALF-RECORDED: SUITE_TODO.md no longer blocks %s on this gate but the plan still does; if the "
                    "owner answered, run ops/autonomous/plan-edit.sh .maintenance/AUTONOMOUS_PLAN.md approve %s "
                    "NOTE. %s" % (", ".join(half), tag, text))
        out.append({"key": tag, "text": text, "permanent": not ready, "source": "HOLD QUEUE",
                    "detail": clean(text if half else line[m.end():], DETAIL_MAX)})
    for status, tag, text in rows:
        if HOLD_MARK.search(text) and tag not in seen:
            seen.add(tag)
            ready = tag in pending and not status.startswith("blocked:") and not cluster_submitted(tag, text)
            out.append({"key": tag, "text": clean(text), "permanent": not ready, "source": "WORK QUEUE",
                        "detail": clean(text, DETAIL_MAX)})
    # The Daemon Report is ONE pending item, keyed by its newest unwalked entry that asks for a decision: a new
    # question notifies once, and the owner walks the report as a whole (decision 2026-10-08, R1 review finding 3).
    # An entry its writer labels "no decision" is a mention: it never makes the item or changes its key, so a report
    # of mentions only emails nobody (owner, 2026-10-11: "only receive an email when something actually needs me").
    # An entry that opens with the tag of a pending hold is that hold's question: it becomes the hold's detail (the
    # email's full text) and is not counted again, so one question is one item (owner, 2026-10-11). The entry
    # usually names the item and its gate is the item's tag plus -owner-ok, so either matches; a leading date is
    # skipped. An entry whose item or gate is already ticked has been answered and is not counted (owner,
    # 2026-11-18: the menu bar listed three decisions where one was his).
    entries = report_entries(plan)
    holds_by_tag = {d["key"]: d for d in out if not d["permanent"]}
    done = states[0]
    asks = []
    for e in entries:
        if NO_DECISION.search(e):
            continue
        t = entry_tag(e) or ""
        h = holds_by_tag.get(t) or holds_by_tag.get(t + "-owner-ok")
        if h is not None:
            if not h.get("asked"):
                h["detail"], h["asked"] = clean(e, DETAIL_MAX), True
            continue
        # A finished item's own "(needs you)" question is not answered by the item being ticked: an item that
        # completes and asks in the same session (W47.wh-item-fields-mac, 2026-11-19) was dropped and the
        # walkthrough said "Open questions: 0". Only its ticked owner gate answers it.
        answered = (t + "-owner-ok" in done) if NEEDS_YOU.search(e) else (t in done or t + "-owner-ok" in done)
        if t and answered:
            continue
        asks.append(e)
    for d in out:
        d.pop("asked", None)
    if asks:
        mentions = len(entries) - len(asks)
        d = {"key": "daemon-report:" + short_hash(asks[0]),
             "text": "Daemon Report: %d decision%s since the last walkthrough%s; newest: %s"
                     % (len(asks), "" if len(asks) == 1 else "s",
                        " (and %d mention%s)" % (mentions, "" if mentions == 1 else "s") if mentions else "",
                        clean(asks[0], 100)),
             "permanent": False, "source": "Daemon Report", "detail": clean(asks[0], DETAIL_MAX)}
        m = DATE.search(asks[0])
        if m:
            d["since"] = m.group(1)
        out.append(d)
    for d in out:
        print(json.dumps(d, ensure_ascii=False, sort_keys=True))
    return 0


# ---- status -----------------------------------------------------------------------------------------------

def git(*args):
    p = subprocess.run(["git", "-C", REPO] + list(args), capture_output=True, text=True, timeout=8)
    return p.returncode, p.stdout


def count(path, pattern):
    t = read(path)
    return 0 if t is None else sum(1 for line in t.splitlines() if re.match(pattern, line))


def health():
    """status-digest.sh's Health line: a RED in last-gate.log (unless a gate is running), else how far HEAD is
    past the last green sha."""
    gate_red = ""
    # AGENT_GATE_PGREP lets the tests point this at a pattern of their own: the real one matches any live gate on the
    # Mac, so Status.test_counts_and_health failed whenever Archive Suite's own gate was running (2026-10-13).
    pattern = os.environ.get("AGENT_GATE_PGREP") or r"ops/autonomous/health-gate\.sh"
    running = subprocess.run(["pgrep", "-f", pattern], capture_output=True).returncode == 0
    if not running:
        for line in (read(os.path.join(STATE, "last-gate.log")) or "").splitlines():
            if line.startswith("HEALTH GATE: RED"):
                gate_red = " ".join(re.sub(r"^HEALTH GATE: RED[^A-Za-z0-9]*", "", line).split())
                break
    code = " ".join(s for s in gate_red.split() if s not in ("context-budget", "tracker-sync", "coherence"))
    if code:
        return "The last full check FAILED: %s; the build or tests are broken" % code
    if gate_red:
        return "The last full check FAILED: %s; the code built and passed, a document is over its size limit" % gate_red
    last = (read(os.path.join(STATE, "last-gate")) or "").strip()
    if last and git("cat-file", "-e", last + "^{commit}")[0] == 0:
        rc, n = git("rev-list", "--count", last + "..HEAD")
        n = int(n.strip()) if rc == 0 and n.strip().isdigit() else None
        if n == 0:
            return "Build and tests passed, on the current code"
        if n is not None:
            return "Build and tests passed, %d change%s ago" % (n, "" if n == 1 else "s")
    return "Not checked yet; the next run will do a full build and test"


def status():
    rc, out = git("log", "--since=24 hours ago", "--oneline")
    d = {"done_24h": len(out.splitlines()) if rc == 0 else 0,
         "left": count(os.path.join(REPO, "SUITE_TODO.md"), r"^\s*[-*]\s+\[ \]"),
         "finished": count(os.path.join(REPO, "SUITE_TODO.md"), r"^\s*[-*]\s+\[[xX]\]")
         + count(os.path.join(REPO, "SUITE_TODO_DONE.md"), r"^\s*[-*]\s+\[[xX]\]"),
         "health": health()}
    if not os.path.exists(os.path.join(STATE, "keychain-partition-fixed")):
        d["note"] = "Keychain not set up; it may ask for a password. Run once: ./ops/autonomous/fix-keychain-access.sh"
    print(json.dumps(d, ensure_ascii=False, sort_keys=True))
    return 0


if __name__ == "__main__":
    cmds = {"queue": queue, "holds": holds, "status": status}
    if len(sys.argv) != 2 or sys.argv[1] not in cmds:
        print("usage: hooks.py queue|holds|status", file=sys.stderr)
        sys.exit(64)
    sys.exit(cmds[sys.argv[1]]())
