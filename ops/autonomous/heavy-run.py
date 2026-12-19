#!/usr/bin/env python3
"""Serialize heavy work across worktrees, with validated nesting and wait liveness.

After heavy.lock it also takes the Mac-wide lock shared with Vision OCR (W35.machine-lock), held
until the child session ends. That lock is the Agent Manager's bin/heavy-lock when it is installed
(AGENT_MANAGER_HEAVY_LOCK, default ~/Claude/Agent Manager/bin/heavy-lock, as mac-heavy-lock.py resolves
it): this file loads it as a module and drives one Taker per job, because it may only TRY the Mac lock
while holding heavy.lock, and `heavy-lock run` waits. The holder is then visible to `heavy-lock status`,
a waiter here is in its queue, and the queue is first come, first served across projects. Without the
manager, or on a scratch MAC_HEAVY_LOCK with no scratch AGENT_MANAGER_STATE (a harness), it falls back
to mac-heavy-lock.py's mkdir protocol, which bin/heavy-lock also takes and honours (Agent Manager R6).

When the manager shares its lock with this project (policy heavy_share, a pilot from 2026-11-12), there are two
slots: heavy.lock/owner.json and heavy.2.lock/owner.2.json. A job takes whichever is free; the manager's Taker
then admits it beside another job only when their expected memory peaks fit its budget (SLOTS, slot_count).

The kernel lock has no age expiry. A published child session protects work even
if the supervisor is killed and a tool closes its inherited lock descriptor.
Unknown/corrupt ownership fails closed. All proofs use an explicit scratch state.
"""
import argparse
import contextlib
import fcntl
import importlib.machinery
import importlib.util
import json
import os
import re
from pathlib import Path
import shlex
import signal
import subprocess
import sys
import time
import uuid

_spec = importlib.util.spec_from_file_location("mac_heavy_lock", Path(__file__).with_name("mac-heavy-lock.py"))
mac_lock = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(mac_lock)


def manager_lock():
    """bin/heavy-lock loaded as a module, or None: no manager, a scratch run, or a helper that will not load.

    A scratch Mac lock (every harness) uses the manager only if it names a scratch manager state too, so a
    harness never takes the real manager lock. None means the mkdir fallback: fail open, as Vision OCR does."""
    helper = mac_lock.manager_helper()
    if not helper or (os.environ.get("MAC_HEAVY_LOCK") and not os.environ.get("AGENT_MANAGER_STATE")):
        return None
    try:
        loader = importlib.machinery.SourceFileLoader("agent_manager_heavy_lock", helper)
        module = importlib.util.module_from_spec(importlib.util.spec_from_loader(loader.name, loader))
        loader.exec_module(module)
        for name in ("attempt", "register", "unregister", "release"):
            getattr(module.Taker, name)
        return module
    except Exception:
        return None


# Two slots when the Agent Manager shares the Mac lock with this project (its policy heavy_share, a pilot from
# 2026-11-12): heavy.lock/owner.json as before, and heavy.2.lock/owner.2.json for a second job that heavy-lock
# admits beside the first only when their expected memory peaks fit its budget. Without sharing there is one slot
# and nothing here changes.
SLOTS = (("heavy.lock", "owner.json"), ("heavy.2.lock", "owner.2.json"))


def slot_count(manager):
    """2 when the manager shares its lock with this project now, else 1. A fault is 1."""
    try:
        return 2 if manager is not None and manager.share_slots("archive-suite") == 2 else 1
    except Exception:
        return 1


def owner_paths(state):
    """Every slot's owner record path (one may name a job from before sharing was turned off)."""
    return [state / owner for _, owner in SLOTS]


def orphaned_elsewhere(state, locks, slot_paths, mine):
    """True when a slot other than mine has a live owner record but a free kernel lock: its supervisor died and
    its session runs on unguarded by the Mac lock, so no job may start beside it (one slot always waited for it)."""
    for i, (other_lock, (_, other_owner)) in enumerate(zip(locks, slot_paths)):
        if i == mine:
            continue
        try:
            fcntl.flock(other_lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            continue   # held: its supervisor is alive, and the Mac lock speaks for it
        try:
            r = read(other_owner)
            if r and active(state, r):
                return True
        finally:
            fcntl.flock(other_lock, fcntl.LOCK_UN)
    return False


def try_mac(taker, label):
    """One try at the Mac-wide lock: 'taken' (release it), 'nested', or the record of what blocks it."""
    if taker is None:
        return mac_lock.attempt("archive-suite", label)
    got = taker.attempt()
    if got is not None:
        return got
    # Held: the manager's kernel lock and the old mkdir lock, or nested under an ancestor that holds them.
    return "taken" if taker.fd is not None or taker.old == "taken" else "nested"


def identity(pid):
    if type(pid) is not int or pid <= 0:
        return ""
    p = subprocess.run(["ps", "-p", str(pid), "-o", "stat=,lstart="],
                       capture_output=True, text=True)
    if p.stderr.strip():
        raise RuntimeError("cannot inspect heavy owner: " + p.stderr.strip())
    fields = p.stdout.strip().split(maxsplit=1)
    return fields[1] if p.returncode == 0 and len(fields) == 2 and "Z" not in fields[0] else ""


def read(path):
    if not path.exists():
        return None
    r = json.loads(path.read_text())
    if not isinstance(r, dict) or not isinstance(r.get("token"), str) or not re.fullmatch(r"[a-f0-9]{32}", r["token"]):
        raise RuntimeError("invalid heavy ownership record")
    for key in ("owner", "child"):
        if type(r.get(key)) is not int or r[key] <= 0 or not isinstance(r.get(key + "_start"), str):
            raise RuntimeError("invalid heavy process identity")
    return r


def publish(path, record):
    tmp = path.with_name(path.name + "." + str(os.getpid()) + ".tmp")
    tmp.write_text(json.dumps(record))
    os.replace(tmp, path)


def session_live(r):
    # Child PID is also its session ID. A new process reusing that PID is
    # conservatively protected; there is never a reason to evict a live group.
    # Xcode helpers alone do not count, so a supervisor that died before ending them leaves no lock behind.
    return any(not xcode_helper(comm) for _, comm in session_members(r["child"]))


# Xcode and CoreSimulator daemons that a finished xcodebuild leaves in its session (W40.fix-heavy-run-xcode-helpers:
# DTServiceHub, reparented to launchd, held the Mac lock for 8.5 h on 2026-10-22). Matched by executable basename.
XCODE_HELPERS = frozenset(("DTServiceHub", "SimulatorTrampoline", "XCBBuildService", "SWBBuildService"))
HELPER_GRACE = 5.0    # seconds only helpers are left before they are ended: one that is exiting by itself may
HELPER_TERM = 5.0     # seconds from SIGTERM to SIGKILL
ORPHAN_CHECK_EVERY = 5.0  # a waiter blocked on heavy.lock checks this often for helpers a dead supervisor left


def xcode_helper(comm):
    return os.path.basename(comm) in XCODE_HELPERS


def session_members(sid):
    """(pid, executable) of every live, non-zombie process in session sid."""
    p = subprocess.run(["ps", "-ax", "-o", "pid=,stat=,comm="], capture_output=True, text=True)
    if p.returncode != 0 or p.stderr.strip():
        raise RuntimeError("cannot inspect heavy child session")
    found = []
    for line in p.stdout.splitlines():
        fields = line.split(None, 2)
        if len(fields) == 3 and "Z" not in fields[1]:
            try:
                if os.getsid(int(fields[0])) == sid:
                    found.append((int(fields[0]), fields[2]))
            except ProcessLookupError:
                continue
    return found


def end_helpers(state, sid, survivors, command):
    """End Xcode helpers left in the finished command's session, and log each one signalled."""
    if any(pid == sid for pid, _ in survivors):
        return  # a live leader: the session ID was reused by a service of its own, not left by the command
    ended = []

    def signal_helpers(signum):
        # Re-check right before signalling: the pid must still be that helper, in this session.
        live = dict(session_members(sid))
        for pid, comm in survivors:
            if pid in live and xcode_helper(live[pid]):
                try:
                    os.kill(pid, signum)
                    if signum == signal.SIGTERM:
                        ended.append((pid, comm))
                except (ProcessLookupError, PermissionError):
                    pass
    signal_helpers(signal.SIGTERM)
    deadline = time.monotonic() + HELPER_TERM
    while time.monotonic() < deadline and any(p in dict(session_members(sid)) for p, _ in ended):
        time.sleep(.25)
    signal_helpers(signal.SIGKILL)
    for pid, comm in ended:
        note = "ended Xcode helper %d %s left in the session of '%s' after it exited" % (
            pid, comm, " ".join(command)[:200])
        print("heavy-run: " + note, file=sys.stderr, flush=True)
        try:
            with metadata_lock(state), (state / "helpers.log").open("a", errors="backslashreplace") as log:
                log.write("%s\t%s\n" % (time.strftime("%F %T"), note.replace("\t", " ").replace("\n", " ")))
        except (OSError, ValueError):
            pass


def end_orphaned_helpers(state):
    """For a waiter: helpers whose supervisor died after its command exited hold heavy.lock's inherited
    descriptor, so the kernel lock never frees. With the owner otherwise gone, end them. Best effort: the
    record can vanish or change under a waiter (the owner unlinks it holding heavy.lock), and the decision
    that counts is still made under the flock."""
    for path in owner_paths(state):
        try:
            r = read(path)
            if not r or active(state, r):
                continue
            survivors = session_members(r["child"])
            if survivors and all(xcode_helper(comm) for _, comm in survivors):
                end_helpers(state, r["child"], survivors, ["(owner pid %d, gone)" % r["owner"]])
        except (OSError, ValueError, RuntimeError):
            pass


def basic_active(r):
    return (bool(r["owner_start"]) and identity(r["owner"]) == r["owner_start"] or
            bool(r["child_start"]) and identity(r["child"]) == r["child_start"] or session_live(r))


def members_live(state, token):
    for path in (state / "members").glob(token + "-*.json"):
        r = read(path)
        if r and r["token"] == token and basic_active(r):
            return True
    return False


def active(state, r):
    return basic_active(r) or members_live(state, r["token"])


@contextlib.contextmanager
def metadata_lock(state):
    with (state / "metadata.lock").open("a+") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        yield


def protect(state, pid):
    # Serialize with stale-owner replacement. An ancestor can die between the
    # initial nesting query and publication; revalidate under this short lock.
    with metadata_lock(state):
        if not held(state):
            raise RuntimeError("ownership changed before nested entry")
        r = token_record(state, os.environ.get("ARCHIVE_HEAVY_TOKEN", ""))
        sid = os.getsid(pid)
        members = state / "members"
        members.mkdir(exist_ok=True)
        publish(members / (r["token"] + "-" + str(pid) + ".json"),
                {"token": r["token"], "owner": pid, "owner_start": identity(pid),
                 "child": sid, "child_start": identity(sid)})


def retire_members(state, token):
    for path in (state / "members").glob(token + "-*.json"):
        r = read(path)
        if r and r["token"] == token and not basic_active(r):
            path.unlink(missing_ok=True)


def descendant(pid, root):
    p = subprocess.run(["ps", "-ax", "-o", "pid=,ppid="], capture_output=True, text=True)
    if p.returncode != 0 or p.stderr.strip():
        raise RuntimeError("cannot inspect heavy ancestry")
    parents = {int(a): int(b) for a, b in (line.split() for line in p.stdout.splitlines())}
    seen = set()
    while pid > 0 and pid not in seen:
        if pid == root:
            return True
        seen.add(pid)
        pid = parents.get(pid, 0)
    return False


def belongs(r):
    leader = identity(r["child"])
    if os.getsid(0) == r["child"] and (not leader or leader == r["child_start"]):
        return True
    return bool(r["owner_start"] and identity(r["owner"]) == r["owner_start"] and
                descendant(os.getpid(), r["owner"]))


def token_record(state, token):
    """The slot owner record that carries token, or None."""
    for path in owner_paths(state):
        r = read(path)
        if r and token and r["token"] == token:
            return r
    return None


def held(state):
    token = os.environ.get("ARCHIVE_HEAVY_TOKEN", "")
    if not token:
        return False
    r = token_record(state, token)
    if not r or not active(state, r):
        return False
    # A surviving registered session can nest even after the original ancestor
    # exits. Token alone and a reused PID/session leader are never sufficient.
    root_member = dict(r, owner=r["child"], owner_start=r["child_start"])
    if belongs(root_member):
        return True
    for path in (state / "members").glob(token + "-*.json"):
        member = read(path)
        if member and member["token"] == token and belongs(member):
            return True
    return False


def waiting(state, root):
    heavy_busy = False
    for path in owner_paths(state):
        r = read(path)
        heavy_busy = heavy_busy or bool(r and active(state, r))
    m = None if heavy_busy else mac_lock.read_owner(mac_lock.lock_path())
    # A Mac-lock holder inside the session itself is a self-wait, not queued work.
    mac_busy = bool(m and mac_lock.alive(m) and not descendant(m["pid"], root))

    def queue_wait(w):
        # Deferring to an earlier waiter in the manager's queue (both locks free meanwhile) is a Mac wait too,
        # unless that waiter is inside the session itself. R6 review, R6-archive.md finding 1.
        q = w.get("queued")
        return type(q) is int and q > 0 and bool(identity(q)) and not descendant(q, root)

    for path in (state / "waiters").glob("*.json"):
        w = json.loads(path.read_text())
        # With heavy.lock free, only a waiter its last attempt found blocked by the Mac lock counts.
        if (time.time() - w["heartbeat"] < 10 and identity(w["pid"]) == w["start"]
                and (heavy_busy or w.get("mac") and (mac_busy or queue_wait(w))) and descendant(w["pid"], root)):
            return True
    return False


HOLDS_KEEP = 2000             # holds.log keeps its newest lines once it passes HOLDS_MAX_BYTES
HOLDS_MAX_BYTES = 512 * 1024


def log_hold(state, start, end, command):
    """One line per held job: start, end, seconds held, holder, command (efficiency plan, 2026-10-07).

    waits.log says how long work queued for the lock; this says how long the lock was then HELD, so a change
    to what holds it can be measured. Bounded; never a reason to fail the work."""
    worker = os.environ.get("AUTONOMOUS_WORKER_STATE", "")
    holder = (Path(worker).name if worker else "interactive") + ":" + str(os.getpid())
    line = "%s\t%s\t%.1f\t%s\t%s\n" % (time.strftime("%F %T", time.localtime(start)),
                                         time.strftime("%F %T", time.localtime(end)), end - start, holder,
                                         " ".join(command)[:200].replace("\t", " ").replace("\n", " "))
    path = state / "holds.log"
    try:
        with metadata_lock(state), path.open("a", errors="backslashreplace") as log:
            log.write(line)
            log.flush()
            if log.tell() > HOLDS_MAX_BYTES:
                lines = path.read_text(errors="backslashreplace").splitlines(keepends=True)[-HOLDS_KEEP:]
                tmp = path.with_name(path.name + ".tmp")
                tmp.write_text("".join(lines), errors="backslashreplace")
                os.replace(tmp, path)
    except (OSError, ValueError):
        pass


def start_load_sampler(pid, label, command, taker=None):
    """The Agent Manager's load sampler for this held job, when the manager is installed; else None.

    Archive Suite takes the Mac lock in this process (through heavy-lock's Taker, or the mkdir fallback), so
    `heavy-lock run` never wraps its jobs, and a nested `heavy-lock run` under MAC_HEAVY_HELD=1 runs straight
    through without sampling. So the sampler (`heavy-lock _sample`) is started directly: it appends one record per job to the manager's
    heavy-jobs.log and holds no lock. Any failure records nothing and never touches the job."""
    helper = mac_lock.manager_helper()
    # A scratch Mac lock (every harness) records into the real log only if it names a scratch manager state too.
    if not helper or (os.environ.get("MAC_HEAVY_LOCK") and not os.environ.get("AGENT_MANAGER_STATE")):
        return None
    try:
        sampler = subprocess.Popen([helper, "_sample"], stdin=subprocess.PIPE, stdout=subprocess.DEVNULL,
                                   stderr=subprocess.DEVNULL, close_fds=True)
        payload = {"pid": pid, "project": "archive-suite", "label": label,
                   "command": " ".join(command), "start": time.time(), "holder_pid": os.getpid()}
        if taker is not None:
            payload["holder_start"] = getattr(taker, "owner_start", None)
            if hasattr(taker, "priority_info"):
                try:
                    payload["preemptible"] = bool(taker.priority_info()[1])
                except Exception:
                    pass
            kind = getattr(taker, "kind", None)
            if kind:
                payload["kind"] = kind
        sampler.stdin.write((json.dumps(payload) + "\n").encode())
        sampler.stdin.flush()
        return sampler
    except Exception:
        return None


def guard_note(pid):
    """Why the manager's memory guard stopped this job (its sampler leaves a note), or None. The session reads it
    on the job's stderr, so it does not rerun a job that would take the Mac down."""
    module = manager_lock()
    try:
        return module.take_killed_note(pid) if module else None
    except Exception:
        return None


def stop_load_sampler(sampler, rc):
    if sampler is None:
        return
    try:
        sampler.stdin.write(("end %d\n" % rc).encode())
        sampler.stdin.close()
    except Exception:
        pass


def run(state, command, ready):
    if held(state):
        protect(state, os.getpid())
        if ready:
            ready.write_text("ready\n")
        os.execvp(command[0], command)
    state.mkdir(parents=True, exist_ok=True)
    waiters = state / "waiters"
    waiters.mkdir(exist_ok=True)
    token = uuid.uuid4().hex
    waiter = waiters / (token + ".json")
    child = None
    interrupted = 0

    def stop(signum, _frame):
        nonlocal interrupted
        interrupted = signum
        if child is not None and child.poll() is None:
            # An unreaped child cannot have its PID reused. Once it is reaped,
            # surviving registered sessions keep ownership until they exit;
            # never signal a potentially reused process-group ID.
            # Signal only our freshly-created child group, never a lock owner.
            try:
                os.killpg(child.pid, signum)
            except ProcessLookupError:
                pass
            try:
                os.killpg(child.pid, signal.SIGCONT)  # wake if paused by heavy-lock preemption
            except (ProcessLookupError, PermissionError):
                pass

    for sig in (signal.SIGTERM, signal.SIGINT, signal.SIGHUP):
        signal.signal(sig, stop)
    waited_from = None
    machine = None
    session_done = False
    full_command = shlex.join(command)
    label = " ".join(command)[:120]
    mac_logged = False
    held_from = None
    sampler = None
    manager = manager_lock()
    taker = None
    if manager:
        try:
            taker = manager.Taker("archive-suite", label, command=full_command)
        except TypeError as exc:
            if "unexpected keyword argument" not in str(exc):
                raise
            taker = manager.Taker("archive-suite", label)
    # Every slot is opened, so a session orphaned in slot 2 is seen even once sharing is off; only the first
    # slot_count are taken.
    slot_paths = [(state / lock_name, state / owner_name) for lock_name, owner_name in SLOTS]
    takeable = slot_count(manager)
    owner_path = slot_paths[0][1]

    with contextlib.ExitStack() as slot_files:
        locks = [slot_files.enter_context(path.open("a+")) for path, _ in slot_paths]
        lock = locks[0]
        try:
            blocked_by_mac = False
            queued = None  # the pid of the earlier waiter this job deferred to, when that is what blocked it
            orphans_checked = time.monotonic()
            while not interrupted:
                blocker = None
                tried = taken = orphan = False
                for index, (slot_lock, (_, slot_owner)) in enumerate(zip(locks[:takeable], slot_paths)):
                    try:
                        fcntl.flock(slot_lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
                    except BlockingIOError:
                        continue   # another worker's turn at this slot: try the next
                    tried = True
                    with metadata_lock(state):
                        old = read(slot_owner)
                        if old and active(state, old) or orphaned_elsewhere(state, locks, slot_paths, index):
                            orphan = True   # a session whose supervisor is gone still runs: wait, as one slot did
                        else:
                            if old:
                                retire_members(state, old["token"])
                            # W35.machine-lock: then the Mac-wide lock shared with Vision OCR, tried
                            # ONCE. Never wait for it holding heavy.lock: its holder may need heavy.lock
                            # next (a hand-run `mac-heavy-lock.py run`), and that would deadlock.
                            try:
                                if manager is not None and taker is not None and getattr(manager, "pressure_critical", lambda: False)():
                                    taker._clear_preempts()
                                    taker.pressure = True
                                    got = {"pid": "?", "project": "machine", "label": "memory pressure is critical"}
                                else:
                                    if taker is not None:
                                        taker.pressure = False
                                    got = try_mac(taker, label)
                            except Exception as error:
                                if taker is None or taker.fd is not None or taker.old is not None:
                                    raise  # it holds something: refuse, as before
                                # The manager failed holding nothing (an unwritable state, say): this job
                                # takes the mkdir lock instead of being refused (R6-archive.md finding 2).
                                note = "the Agent Manager's heavy-lock failed (%s: %s); this job uses the mkdir lock" % (
                                    type(error).__name__, error)
                                print("heavy-run: " + note, file=sys.stderr, flush=True)
                                mac_lock._log(mac_lock.lock_path(), "archive-suite", note)
                                taker.unregister()
                                taker = manager = None
                                got = try_mac(None, label)
                            if not isinstance(got, dict):
                                machine, lock, owner_path, taken = got, slot_lock, slot_owner, True
                            else:
                                blocker = got
                    if taken:
                        break
                    fcntl.flock(slot_lock, fcntl.LOCK_UN)
                    if blocker or orphan:
                        break   # the Mac lock gives every slot the same answer; an orphaned session waits for all
                if taken:
                    break
                if tried:
                    blocked_by_mac = bool(blocker)
                    queued = (int(blocker["pid"]) if blocker and str(blocker.get("label", "")).endswith(", queued first")
                              and str(blocker.get("pid", "")).isdigit() else None)
                elif time.monotonic() - orphans_checked >= ORPHAN_CHECK_EVERY:
                    # Every slot is another worker's turn: what this one waits on is unchanged. Now and then, check
                    # it is not only Xcode helpers left by a dead supervisor (W40.fix-heavy-run-xcode-helpers).
                    orphans_checked = time.monotonic()
                    end_orphaned_helpers(state)
                if blocker and taker:
                    # In heavy-lock's queue (and its `status`); refreshed only on a poll the Mac lock blocked,
                    # so a wait on this project's heavy.lock alone does not keep a place in the Mac queue.
                    taker.register()
                if blocker and not mac_logged:
                    mac_logged = True
                    mac_lock.log_wait("archive-suite", label, blocker)
                    if manager:
                        manager.log("archive-suite", "'%s' (pid %d) waiting for %s" % (
                            label, os.getpid(), manager.describe(blocker)))
                if waited_from is None:
                    waited_from = time.time()
                # "mac" lets the watchdog tell a Mac-lock wait from a heavy.lock spin.
                publish(waiter, {"pid": os.getpid(), "start": identity(os.getpid()),
                                 "heartbeat": time.time(), "mac": blocked_by_mac, "queued": queued})
                # Each try runs `ps`; behind the Mac lock (minutes, on a loaded Mac) poll gently.
                time.sleep(1 if blocked_by_mac else .25)
            if interrupted:
                return 128 + interrupted
            if taker:
                taker.unregister()
            if mac_logged:
                mac_lock.log_got("archive-suite", label)
                if manager:
                    manager.log("archive-suite", "'%s' took the lock after waiting" % label)
            waiter.unlink(missing_ok=True)
            if waited_from is not None:
                # W35.live counts these waits; the record is never a reason to refuse the work.
                try:
                    with (state / "waits.log").open("a", errors="backslashreplace") as log:
                        log.write("%s\t%.1f\t%s\n" % (time.strftime("%F %T", time.localtime(waited_from)),
                                                      time.time() - waited_from,
                                                      " ".join(command)[:200].replace("\t", " ").replace("\n", " ")))
                except (OSError, ValueError):
                    pass
            # The launcher cannot execute the command before its birth/session
            # identity is durable. EOF on supervisor death makes it exit safely.
            rd, wr = os.pipe()
            # MAC_HEAVY_HELD tells a Vision OCR helper under this command that the Mac lock is covered.
            env = dict(os.environ, ARCHIVE_HEAVY_TOKEN=token, AUTONOMOUS_HEAVY_ENABLED="1",
                       AUTONOMOUS_HEAVY_STATE=str(state), MAC_HEAVY_HELD="1")
            try:
                child = subprocess.Popen([sys.executable, __file__, "--child", str(rd), *command],
                                         env=env, start_new_session=True, pass_fds=(rd, lock.fileno()))
                os.close(rd)
                record = {"token": token, "owner": os.getpid(), "owner_start": identity(os.getpid()),
                          "child": child.pid, "child_start": identity(child.pid)}
                publish(owner_path, record)
                if interrupted:
                    stop(interrupted, None)
                else:
                    if ready:
                        ready.write_text("ready\n")
                    os.write(wr, b"1")
                    held_from = time.time()
                    guard_note(child.pid)   # clears a note left for an earlier job with this pid
                    sampler = start_load_sampler(child.pid, label, command, taker=taker)
            finally:
                os.close(wr)
            if sampler is not None and manager is not None and hasattr(manager, "paused_record"):
                while True:
                    try:
                        rc = child.wait(timeout=1.0)
                        break
                    except subprocess.TimeoutExpired:
                        if sampler.poll() is not None and manager.paused_record(os.getpid()):
                            try:
                                os.killpg(child.pid, signal.SIGCONT)
                            except (ProcessLookupError, PermissionError):
                                pass
                            manager.unlink(os.path.join(manager.paused_dir(), str(os.getpid())))
                            manager.unlink(os.path.join(manager.preempt_dir(), str(os.getpid())))
            else:
                rc = child.wait()
            # A background tool can survive a successful shell. Retain both
            # metadata and kernel ownership until the whole child session ends, except for Xcode helpers: once
            # they are all that is left (no other survivor, no nested member), they are ended, not waited for.
            helpers_since = None
            while True:
                survivors = session_members(record["child"])
                nested = members_live(state, token)
                if not survivors and not nested:
                    break
                if survivors and not nested and all(xcode_helper(comm) for _, comm in survivors):
                    helpers_since = helpers_since or time.monotonic()
                    if time.monotonic() - helpers_since >= HELPER_GRACE:
                        end_helpers(state, record["child"], survivors, command)
                        helpers_since = None
                else:
                    helpers_since = None
                time.sleep(.25)
            session_done = True
            if held_from is not None:
                stop_load_sampler(sampler, 128 - rc if rc < 0 else rc)
                log_hold(state, held_from, time.time(), command)
                note = guard_note(child.pid)
                if note:
                    print(note, file=sys.stderr, flush=True)
            retire_members(state, token)
            owner_path.unlink()
            return 128 + interrupted if interrupted else (128 - rc if rc < 0 else rc)
        finally:
            waiter.unlink(missing_ok=True)
            if taker:
                taker.unregister()
            # Never release while the child session may still run (a failure mid-run). That buys
            # little — this supervisor exits next, and its dead pid makes the lock stale — but an
            # explicit release would hand the Mac over with the work certainly still going.
            if machine == "taken" and (child is None or session_done):
                taker.release() if taker else mac_lock.release()


def main():
    if len(sys.argv) > 1 and sys.argv[1] == "--child":
        fd = int(sys.argv[2])
        granted = os.read(fd, 1)
        os.close(fd)
        if granted != b"1":
            return 125
        try:
            os.execvp(sys.argv[3], sys.argv[3:])
        except FileNotFoundError:
            return 127
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--state", type=Path, default=Path(os.environ.get(
        "AUTONOMOUS_HEAVY_STATE", str(Path(os.environ.get("AUTONOMOUS_STATE",
        str(Path.home() / ".local/state/archive-autonomous"))) / "heavy"))))
    parser.add_argument("--ready", type=Path)
    parser.add_argument("action", choices=("run", "held", "enter", "waiting"))
    parser.add_argument("command", nargs=argparse.REMAINDER)
    args = parser.parse_args()
    state = args.state.resolve()
    if args.action in ("held", "enter"):
        if not held(state):
            return 1
        if args.action == "enter":
            protect(state, os.getppid())
        return 0
    if args.action == "waiting":
        return 0 if waiting(state, int(args.command[0])) else 1
    command = args.command
    if command[:1] == ["--"]:
        command = command[1:]
    if not command:
        parser.error("run requires a command")
    return run(state, command, args.ready)


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, ValueError, RuntimeError) as error:
        print("heavy work refused: " + str(error), file=sys.stderr)
        sys.exit(2)
