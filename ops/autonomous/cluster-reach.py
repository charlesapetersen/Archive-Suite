#!/usr/bin/python3
"""Whether a cluster item can be offered now (W46.engine-cluster).

    cluster-reach.py check NAME          exit 0 if NAME's login answers, else 1; prints why
    cluster-reach.py mark TAG STATE      record where TAG's cluster jobs are: submitted|finished|in-box|clear
    cluster-reach.py ask                 the upkeep hook's login requests in the Daemon Report (FarmShare daily,
                                         Sherlock once per batch)
    cluster-reach.py ready               the Sherlock packs ready to submit and the collections waiting, as TSV

An item names its cluster with a `(cluster: farmshare)` or `(cluster: sherlock)` marker. It is not a uses value,
because worker-state.py and the Agent Manager refuse unknown ones. The queue hook (ops/agent/hooks.py) offers such
an item only when `offer()` says so:

  * the cluster's login answers the bounded read-only preflight of execution-plans/farmshare-access.md, through
    the owner's existing SSH master (never a fresh login, never a password or Duo prompt); or
  * W46.box-collect is done, the item's ledger says `in-box`, and so only collection is left and Box has the files.

Otherwise the item is `blocked` with a reason starting `cluster NAME not reachable`, which the engine skips without
an alert. The upkeep hook then runs `ask`, which writes at most one Daemon Report line a day, without the words
that mark a mention, so the owner is emailed: which clusters to log in to, with the items ready to submit and the
items submitted or finished to collect. An item still waiting on a prerequisite is not counted: there is nothing to submit yet.

Sherlock is asked in batches instead (owner, 2026-10-28, W46.sherlock-batch), so the owner logs in once per batch
rather than once per item. A Sherlock pack is ready when its plan line is held `(needs: owner)` with a last note
`HELD <date>: ready to submit: …` (plan-edit.sh hold) and its ledger is empty or `finished`: `batch_mac.py fetch` marks
an item `finished` and releases it, so a later HELD note is a new stage's pack. `ask` writes one `[Sherlock batch]`
entry, emailed, when BATCH_READY packs are ready or the oldest has waited BATCH_WAIT_DAYS, or a submission has
waited BATCH_COLLECT_DAYS to be collected (while it waits, its hold is not counted as the owner's question); it names each pack with its jobs and GPU-hour ceiling from its manifest
(ArchiveProcessor/scripts/segbench/sherlock/packs/<TAG>.json) and the collections waiting. It does not ask again
for the same packs until BATCH_WAIT_DAYS more have passed. The batch itself is
ArchiveProcessor/scripts/segbench/sherlock/batch_mac.py; execution-plans/sherlock-access.md §"Batches".

The ledger is one file per item, `$AGENT_STATE/cluster-jobs/<TAG>`, holding one word. A session that submits an
item's jobs writes `submitted`; one that sees them finish writes `finished`; the Box pickup (W46.box-collect)
writes `in-box`; the item's last session writes `clear` (deletes the file). No file means nothing submitted yet.

The preflight result is cached for CACHE_SECONDS in `$AGENT_STATE/cluster-reach/<NAME>.json`, so the queue hook,
which the engine runs often, costs at most one SSH round trip per cluster per five minutes. Stdlib only.
"""
import datetime
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time

HERE = os.path.dirname(os.path.abspath(__file__))
STATE = os.environ.get("AGENT_STATE") or os.path.expanduser("~/.local/state/archive-autonomous")
REPO = os.environ.get("AGENT_REPO") or os.path.normpath(os.path.join(HERE, "..", ".."))
PLAN = os.environ.get("AUTONOMOUS_PLAN") or os.path.join(REPO, ".maintenance", "AUTONOMOUS_PLAN.md")
SSH = os.environ.get("CLUSTER_SSH") or "/usr/bin/ssh"          # the tests point this at a stub
COLAB = os.environ.get("CLUSTER_COLAB") or shutil.which("colab") or os.path.expanduser("~/.local/bin/colab")
GTIMEOUT = "/opt/homebrew/bin/gtimeout"
CACHE_SECONDS = 300
BOX_ITEM = "W46.box-collect"
PACKS = os.path.join(REPO, "ArchiveProcessor", "scripts", "segbench", "sherlock", "packs")
BATCH_READY = 3
BATCH_WAIT_DAYS = 5
# A submission is asked to be collected after one day (owner, 2026-10-31): while its jobs run, its hold counts as
# waiting on the cluster, not on the owner (ops/agent/hooks.py cluster_submitted), so this ask is what brings it back.
BATCH_COLLECT_DAYS = 1

# name -> (display name, control socket, login). Sherlock stays PREP_ONLY; Colab uses `google-colab-cli` (`colab usage`).
CLUSTERS = {
    "farmshare": ("FarmShare", "~/.ssh/cm-farmshare", "cp1@login.farmshare.stanford.edu"),
    "sherlock": ("Sherlock", "~/.ssh/cm-sherlock", "cp1@login.sherlock.stanford.edu"),
    "colab": ("Google Colab", "", ""),
}
# Clusters no engine session may contact at all (Sherlock: owner 2026-10-22, execution-plans/sherlock-access.md).
# Google Colab was moved out of PREP_ONLY on 2026-12-02 (Option B: automated via `google-colab-cli` when `colab usage`
# answers; execution-plans/colab-access.md). Sherlock items are offered for Mac-side preparation only, with no preflight.
PREP_ONLY = {"sherlock"}
MARKER = re.compile(r"\(cluster:\s*([A-Za-z]+)\s*\)")
LEDGER_STATES = ("submitted", "finished", "in-box")
UNREACHABLE = re.compile(r"^cluster ([a-z]+) not reachable")
OPEN_ITEM = re.compile(r"^- \[ \] \*\*`?([A-Za-z0-9][A-Za-z0-9._-]*)`?")
NOTE = re.compile(r" — (HELD|RELEASED) (\d{4}-\d{2}-\d{2}): ")


def cluster_of(text):
    """The item's cluster name, or None. An unknown name is returned as is, and is never reachable."""
    m = MARKER.search(text or "")
    return m.group(1).lower() if m else None


def preflight(name):
    """(ok, why): bounded preflight (`colab usage` for Colab, existing SSH master for FarmShare)."""
    if name not in CLUSTERS:
        return False, "unknown cluster %r" % name
    if name in PREP_ONLY:
        return False, "%s is never contacted by the engine; an owner-started session submits" % CLUSTERS[name][0]
    if name == "colab":
        if not (os.path.isfile(COLAB) and os.access(COLAB, os.X_OK)):
            return False, "google-colab-cli not found at %s; install via `uv tool install google-colab-cli`" % COLAB
        cmd = [COLAB, "usage"]
        if os.access(GTIMEOUT, os.X_OK):
            cmd = [GTIMEOUT, "--foreground", "-k", "3", "15"] + cmd
        try:
            p = subprocess.run(cmd, stdin=subprocess.DEVNULL, capture_output=True, text=True, errors="replace",
                               timeout=25)
        except (OSError, subprocess.TimeoutExpired) as e:
            return False, "colab preflight failed: %s" % type(e).__name__
        if p.returncode != 0:
            tail = " ".join((p.stderr or p.stdout).split())[-160:]
            return False, "colab auth expired or unreachable (exit %d%s); run `colab auth`" % (
                p.returncode, ": " + tail if tail else "")
        return True, "colab usage ok: " + " ".join(p.stdout.split())[:120]
    _, socket, host = CLUSTERS[name]
    socket = os.path.expanduser(socket)
    if not os.path.exists(socket):
        return False, "no SSH master at %s; the owner logs in to open it" % socket
    cmd = [SSH, "-S", socket, "-o", "ControlMaster=no", "-o", "BatchMode=yes", "-o", "ConnectTimeout=5",
           "-o", "ProxyCommand=false", host, "hostname; id -un; pwd"]
    if os.access(GTIMEOUT, os.X_OK):
        cmd = [GTIMEOUT, "--foreground", "-k", "3", "15"] + cmd   # ConnectTimeout alone did not bound a stall
    try:
        p = subprocess.run(cmd, stdin=subprocess.DEVNULL, capture_output=True, text=True, errors="replace",
                           timeout=25)
    except (OSError, subprocess.TimeoutExpired) as e:
        return False, "preflight failed: %s" % type(e).__name__
    if p.returncode != 0:
        tail = " ".join((p.stderr or p.stdout).split())[-160:]
        return False, "preflight exited %d%s" % (p.returncode, ": " + tail if tail else "")
    return True, "preflight answered: " + " ".join(p.stdout.split())[:120]


_seen = {}


def reachable(name, now=None):
    """(ok, why), from this run's memo, else the cache when it is fresh, else one preflight. The memo matters when
    the cache cannot be written: without it a stalled login would cost up to 25 s for EVERY marked item, and thirty
    of them would run the queue hook past its 300 s limit, which offers no work at all."""
    if name not in _seen:
        _seen[name] = _reachable(name, time.time() if now is None else now)
    return _seen[name]


def _reachable(name, now):
    path = os.path.join(STATE, "cluster-reach", name + ".json")
    try:
        with open(path) as f:
            c = json.load(f)
        if 0 <= now - float(c["at"]) < CACHE_SECONDS:
            return bool(c["ok"]), str(c["why"])
    except (OSError, ValueError, KeyError, TypeError):
        pass
    ok, why = preflight(name)
    try:
        os.makedirs(os.path.dirname(path), exist_ok=True)
        fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path), prefix=name + ".")
        with os.fdopen(fd, "w") as f:
            json.dump({"ok": ok, "why": why, "at": now}, f)
        os.replace(tmp, path)
    except OSError:
        pass                                   # an unwritable cache costs a round trip, not a wrong answer
    return ok, why


def ledger(tag):
    try:
        with open(os.path.join(STATE, "cluster-jobs", tag), errors="replace") as f:
            word = f.read().strip()
    except OSError:
        return None
    return word if word in LEDGER_STATES else None


def offer(tag, text, box_collect_done, check=reachable):
    """(True, None) to offer the item; (False, reason) to skip it. Items without a marker are always offered."""
    name = cluster_of(text)
    if name is None:
        return True, None
    if box_collect_done and ledger(tag) == "in-box":
        return True, None
    if name in PREP_ONLY:
        # Mac-side work only; no SSH (PREP_ONLY above). Jobs already submitted there are the owner's to collect: a
        # session offered the item now would find nothing to score, so it waits for `mark TAG finished`.
        if ledger(tag) == "submitted":
            return False, "%s jobs submitted; an owner-started session collects them" % CLUSTERS[name][0]
        return True, None
    ok, why = check(name)
    if ok:
        return True, None
    return False, "cluster %s not reachable (%s)" % (name, why)


# ---- ask ----------------------------------------------------------------------------------------------------

def ask_text(rows, today):
    """The report line, or None when no cluster is holding back an otherwise-runnable item. A `submitted` item counts
    as one to collect: only a session that can reach the cluster can see its jobs end and mark it `finished`, so
    leaving it out would go quiet exactly when results are waiting behind an expired login."""
    counts = {}
    for d in rows:
        m = UNREACHABLE.match(d.get("reason") or "")
        if d.get("status") != "blocked" or not m or d.get("blocked_on"):
            continue
        state = ledger(d["tag"])
        if m.group(1) not in CLUSTERS or m.group(1) in PREP_ONLY:
            continue                           # a misspelt marker: nobody to ask; Sherlock is asked by batch_ask_text
        c = counts.setdefault(m.group(1), [0, 0])
        c[0 if state is None else 1] += 1
    parts = []
    for name, (submit, collect) in sorted(counts.items()):
        if submit or collect:
            label = CLUSTERS[name][0]
            parts.append("%s: %d item%s ready to submit, %d submitted or finished to collect"
                         % (label, submit, "" if submit == 1 else "s", collect))
    if not parts:
        return None
    has_colab = "colab" in counts
    has_ssh = any(k != "colab" for k in counts)
    if has_colab and not has_ssh:
        how = "run `colab auth` in Terminal, execution-plans/colab-access.md"
    elif has_colab and has_ssh:
        how = "open the SSH master with Duo (execution-plans/farmshare-access.md) and run `colab auth` (execution-plans/colab-access.md)"
    else:
        how = "open the SSH master with Duo, execution-plans/farmshare-access.md"
    # `- **[…]**` opens an entry under both of hooks.py report_entries() rules, so the ask is always its own entry.
    return ("- **[Cluster login]** (%s) — please log in so cluster work can go on (%s). %s. Cluster items are skipped "
            "until the login answers; this asks at most once a day." % (today, how, "; ".join(parts)))


def ask(rows, today=None):
    """Write ask_text(rows) to the Daemon Report, at most once a day. The upkeep hook calls it (`ask` below) with
    the queue hook's rows, because only upkeep and gate may write the repo (Agent Manager CONTRACT.md). The day's
    stamp is created with O_EXCL, so two runs at once cannot both ask; a failed write removes it so a later run
    tries again."""
    today = today or datetime.date.today().isoformat()
    text = ask_text(rows, today)
    if text is None:
        return None
    stamp = os.path.join(STATE, "cluster-ask-" + today)
    try:
        os.close(os.open(stamp, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o644))
    except FileExistsError:
        return None
    try:
        p = subprocess.run(["/bin/bash", os.path.join(HERE, "plan-edit.sh"), PLAN, "report", text],
                           capture_output=True, text=True, errors="replace", timeout=120)
        if p.returncode != 0:
            raise RuntimeError("report failed (%d): %s" % (p.returncode, p.stderr.strip()[:200]))
    except BaseException:
        os.remove(stamp)
        raise
    for f in os.listdir(STATE):
        if f.startswith("cluster-ask-") and f != os.path.basename(stamp):
            try:
                os.remove(os.path.join(STATE, f))
            except OSError:
                pass
    return text


# ---- Sherlock batches ---------------------------------------------------------------------------------------

def held_ready(line):
    """The date a plan line was held ready to submit, or None: it must still carry `(needs: owner)` and its last
    plan-edit.sh note must be `HELD <date>: ready to submit`."""
    if "(needs: owner)" not in line:
        return None
    notes = list(NOTE.finditer(line))
    if not notes or notes[-1].group(1) != "HELD" or not line[notes[-1].end():].startswith("ready to submit"):
        return None
    return notes[-1].group(2)


def manifest(tag):
    try:
        with open(os.path.join(PACKS, tag + ".json")) as f:
            m = json.load(f)
        return m if isinstance(m, dict) and m.get("tag") == tag else None
    except (OSError, ValueError):
        return None


def ledger_since(tag):
    """The day TAG's ledger file was last written, or None."""
    try:
        return datetime.date.fromtimestamp(os.path.getmtime(os.path.join(STATE, "cluster-jobs", tag))).isoformat()
    except OSError:
        return None


def sherlock_state(plan_text):
    """(ready, collect): ready = [(tag, held date, manifest or None)] oldest first, for Sherlock items held ready to
    submit with nothing in the ledger, or `finished` from an earlier stage; collect = [(tag, since)] for Sherlock items
    whose jobs are `submitted`."""
    ready, collect = [], []
    for line in plan_text.splitlines():
        m = OPEN_ITEM.match(line)
        if not m or cluster_of(line) != "sherlock":
            continue
        tag, state = m.group(1), ledger(m.group(1))
        if state == "submitted":
            collect.append((tag, ledger_since(tag) or "?"))
        elif state in (None, "finished"):
            since = held_ready(line)
            if since:
                ready.append((tag, since, manifest(tag)))
    ready.sort(key=lambda r: r[1])
    collect.sort(key=lambda r: r[1])
    return ready, collect


def _days(since, today):
    try:
        return (datetime.date.fromisoformat(today) - datetime.date.fromisoformat(since)).days
    except ValueError:
        return 0


def batch_due(ready, collect, today):
    """Why a batch is due today, or None."""
    if len(ready) >= BATCH_READY:
        return "%d packs are ready" % len(ready)
    if ready and _days(ready[0][1], today) >= BATCH_WAIT_DAYS:
        return "the oldest ready pack has waited %d days" % _days(ready[0][1], today)
    if collect and _days(collect[0][1], today) >= BATCH_COLLECT_DAYS:
        n = _days(collect[0][1], today)
        return "a submission has waited %d day%s to be collected" % (n, "" if n == 1 else "s")
    return None


def batch_ask_text(ready, collect, today):
    """The `[Sherlock batch]` entry, or None when no batch is due. Without the words that mark a mention: the owner is
    emailed, because only he can start the session."""
    why = batch_due(ready, collect, today)
    if why is None:
        return None
    packs = []
    for tag, since, man in ready:
        if man is None:
            packs.append("%s (ready since %s; no manifest packs/%s.json, so the batch leaves it out)" % (tag, since, tag))
        else:
            packs.append("%s (%s jobs, at most %s GPU-hours, ready since %s)"
                         % (tag, man.get("jobs", "?"), man.get("gpu_hours", "?"), since))
    total = sum(float(m.get("gpu_hours") or 0) for _, _, m in ready if m)
    parts = ["%d pack%s ready to submit, at most %g GPU-hours in all: %s"
             % (len(ready), "" if len(ready) == 1 else "s", total, "; ".join(packs))] if ready else []
    if collect:
        parts.append("to collect: " + "; ".join("%s (submitted %s)" % c for c in collect))
    return ("- **[Sherlock batch]** (%s) — please start one Sherlock session for this batch (%s): %s. The session "
            "follows execution-plans/sherlock-access.md \"Batches\" (ArchiveProcessor/scripts/segbench/sherlock/"
            "batch_mac.py plan, then send, submit and mark; fetch for collections). Asked once per batch."
            % (today, why, ". ".join(parts)))


def batch_ask(plan_text, today=None):
    """Write batch_ask_text to the Daemon Report when a batch is due and this set of packs was not asked about in the
    last BATCH_WAIT_DAYS days. The stamp `sherlock-batch-ask` holds the day and the tags asked about; it is written
    with O_EXCL under a lock file, so two upkeep runs cannot both ask."""
    today = today or datetime.date.today().isoformat()
    ready, collect = sherlock_state(plan_text)
    text = batch_ask_text(ready, collect, today)
    if text is None:
        return None
    tags = sorted(t for t, _, _ in ready) + sorted(t for t, _ in collect)
    stamp = os.path.join(STATE, "sherlock-batch-ask")
    try:
        with open(stamp) as f:
            last = json.load(f)
        if _days(last["day"], today) < BATCH_WAIT_DAYS and set(tags) <= set(last["tags"]):
            return None                        # asked already about every pack in this batch
    except (OSError, ValueError, KeyError, TypeError):
        pass
    lock = stamp + ".lock"
    try:
        os.close(os.open(lock, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o644))
    except FileExistsError:
        if time.time() - os.path.getmtime(lock) < 600:
            return None
        os.remove(lock)                        # a run that died holding it
        return None
    previous = None
    try:
        # The stamp first, so a report that is written cannot be followed by a stamp that is not (which would email
        # again at the next upkeep); a failed report puts the previous stamp back.
        try:
            with open(stamp) as f:
                previous = f.read()
        except OSError:
            pass
        fd, tmp = tempfile.mkstemp(dir=STATE, prefix="sherlock-batch-ask.")
        with os.fdopen(fd, "w") as f:
            json.dump({"day": today, "tags": tags}, f)
        os.replace(tmp, stamp)
        p = subprocess.run(["/bin/bash", os.path.join(HERE, "plan-edit.sh"), PLAN, "report", text],
                           capture_output=True, text=True, errors="replace", timeout=120)
        if p.returncode != 0:
            raise RuntimeError("report failed (%d): %s" % (p.returncode, p.stderr.strip()[:200]))
    except BaseException:
        if previous is None:
            try:
                os.remove(stamp)
            except OSError:
                pass
        else:
            with open(stamp, "w") as f:
                f.write(previous)
        raise
    finally:
        os.remove(lock)
    return text


def read_plan():
    with open(PLAN, errors="replace") as f:
        return f.read()


def queue_rows():
    p = subprocess.run(["/usr/bin/python3", os.path.join(HERE, "..", "agent", "hooks.py"), "queue"],
                       capture_output=True, text=True, errors="replace", timeout=240)
    if p.returncode not in (0, 2, 3):
        raise RuntimeError("queue hook exited %d: %s" % (p.returncode, p.stderr.strip()[:200]))
    return [json.loads(ln) for ln in p.stdout.splitlines() if ln.strip()]


def main(argv):
    if len(argv) == 3 and argv[1] == "check":
        ok, why = reachable(argv[2])
        print(why)
        return 0 if ok else 1
    if len(argv) == 4 and argv[1] == "mark" and re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._-]*", argv[2]):
        path = os.path.join(STATE, "cluster-jobs", argv[2])
        if argv[3] == "clear":
            try:
                os.remove(path)
            except FileNotFoundError:
                pass
            return 0
        if argv[3] in LEDGER_STATES:
            os.makedirs(os.path.dirname(path), exist_ok=True)
            with open(path, "w") as f:
                f.write(argv[3] + "\n")
            return 0
    if len(argv) == 2 and argv[1] == "ask":
        text = ask(queue_rows())
        print("cluster-reach: asked the owner to log in" if text else "cluster-reach: nothing to ask")
        text = batch_ask(read_plan())
        print("cluster-reach: asked for a Sherlock batch" if text else "cluster-reach: no Sherlock batch due")
        return 0
    if len(argv) == 2 and argv[1] == "ready":
        ready, collect = sherlock_state(read_plan())
        for tag, since, man in ready:
            print("ready\t%s\t%s\t%s" % (tag, since, "manifest" if man else "no-manifest"))
        for tag, since in collect:
            print("collect\t%s\t%s" % (tag, since))
        return 0
    print(__doc__.split("\n\n")[1], file=sys.stderr)
    return 64


if __name__ == "__main__":
    sys.exit(main(sys.argv))
