#!/usr/bin/env python3
"""Exercise real heavy helper, entry wrappers, watchdog and gate execution cap."""
import json
import importlib.util
import os
from pathlib import Path
import shlex
import shutil
import signal
import subprocess
import sys
import tempfile
import time

HERE = Path(__file__).resolve().parent.parent
ROOT = HERE.parent.parent
HELPER = HERE / "heavy-run.py"
spec = importlib.util.spec_from_file_location("heavy_helper", HELPER)
helper = importlib.util.module_from_spec(spec)
spec.loader.exec_module(helper)
PASS = 0

# Codex can pass down a blocked signal mask. This proof starts and cancels only its own
# scratch processes, which must be able to receive the signals it is testing.
signal.pthread_sigmask(signal.SIG_UNBLOCK, {signal.SIGTERM, signal.SIGINT, signal.SIGHUP})


def check(value, label):
    global PASS
    assert value, label
    PASS += 1
    print("PASS " + label, flush=True)


def until(predicate, seconds=8):
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        if predicate():
            return True
        time.sleep(.05)
    return False


with tempfile.TemporaryDirectory(prefix="heavy work [scratch] ") as scratch:
    root = Path(scratch)
    state = root / "state with space"
    env = dict(os.environ, AUTONOMOUS_HEAVY_STATE=str(state), ARCHIVE_UNATTENDED="1", AUTONOMOUS_HEAVY_ENABLED="1",
               MAC_HEAVY_LOCK=str(root / "mac-heavy.lock"))
    env.pop("ARCHIVE_HEAVY_TOKEN", None)
    env.pop("MAC_HEAVY_HELD", None)
    for name in ("AGENT_MANAGER_STATE", "HEAVY_LOCK_FILE", "AUTONOMOUS_WORKER_STATE"):
        env.pop(name, None)  # the manager's real heavy-jobs.log is never a fixture
    # No proof below reaches the installed Agent Manager unless it names a scratch copy (a guard mutant that
    # skipped this once wrote 22 fixture jobs into the owner's real heavy-jobs.log, 7 Oct 2026).
    env["AGENT_MANAGER_HEAVY_LOCK"] = str(root / "no manager installed")
    children = []
    groups = []
    survivor_pids = root / "survivor-pids"

    def spawn(*command, extra=None, ready=None):
        args = [sys.executable, str(HELPER), "--state", str(state)]
        if ready:
            args += ["--ready", str(ready)]
        p = subprocess.Popen([*args, "run", "--", *command], env=dict(env, **(extra or {})),
                             stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        children.append(p)
        return p

    def owner():
        r = json.loads((state / "owner.json").read_text())
        if (r["child"], r["child_start"]) not in groups:
            groups.append((r["child"], r["child_start"]))
        return r

    def probe(action, *args, extra=None):
        return subprocess.run([sys.executable, str(HELPER), "--state", str(state), action, *map(str, args)],
                              env=dict(env, **(extra or {})), capture_output=True, text=True)

    def finish(p, expected=0):
        out, err = p.communicate(timeout=10)
        assert p.returncode == expected, (p.returncode, out, err)
        return out

    try:
        check(probe("held").returncode == 1 and not state.exists(), "ownership query is read-only")
        # The output-file test now launches through require-unsandboxed.sh, which takes the lock
        # on its behalf. Run the real wrapper with a stand-in for the app in an isolated tree.
        processor = root / "output-file proof" / "ArchiveProcessor"
        scripts = processor / "scripts"
        scripts.mkdir(parents=True)
        (processor.parent / "ops").symlink_to(ROOT / "ops", target_is_directory=True)
        for script in ("test-output-file-safety.sh", "require-unsandboxed.sh", "test-child.sh", "test-report-wait.sh"):
            shutil.copyfile(ROOT / "ArchiveProcessor" / "scripts" / script, scripts / script)
        stand_in = processor / "macOS/build/DD/Build/Products/Debug/ArchiveProcessor.app/Contents/MacOS/ArchiveProcessor"
        stand_in.parent.mkdir(parents=True)
        stand_in.write_text(
            "#!/bin/bash\nset -e\n"
            f"{shlex.quote(sys.executable)} {shlex.quote(str(HELPER))} held\n"
            'printf "ALL PASS\\n" > "$OUTPUT_FILE_SAFETY_TEST_OUT"\n'
        )
        stand_in.chmod(0o755)
        command = ["bash", str(scripts / "test-output-file-safety.sh")]
        p = subprocess.run(command, env=dict(env, CODEX_SANDBOX="seatbelt"), capture_output=True, text=True, timeout=15)
        check(p.returncode == 3 and "Nothing was launched" in p.stderr and not state.exists(),
              "output-file-safety refuses a sandboxed launch before entering the lock")
        p = subprocess.run(command, env=dict(env, CODEX_SANDBOX=""), capture_output=True, text=True, timeout=15)
        check(p.returncode == 0 and "ALL PASS" in p.stdout,
              "output-file-safety launches its scratch stand-in under the heavy lock: " + p.stderr)
        log = root / "events"
        command = ("from pathlib import Path; import time; "
                   f"p=Path({str(log)!r}); "
                   "f=p.open('a'); f.write('start\\n'); f.flush(); time.sleep(.2); "
                   "f.write('end\\n'); f.close()")
        racers = [spawn(sys.executable, "-c", command) for _ in range(8)]
        for p in racers:
            finish(p)
        check(log.read_text().splitlines() == ["start", "end"] * 8, "eight competing workers serialize")
        check(not (state / "owner.json").exists(), "normal exit retires ownership")
        nested = root / "nested.sh"
        nested.write_text(f'''set -e
. {shlex.quote(str(HERE / 'heavy-enter.sh'))}
python3 {shlex.quote(str(HELPER))} held
python3 {shlex.quote(str(HELPER))} run -- python3 {shlex.quote(str(HELPER))} held
echo nested-ok
''')
        check("nested-ok" in finish(spawn("bash", str(nested))), "nested scripts and tools reuse validated ownership")
        finish(spawn("bash", "-c", "exit 7"), 7)
        check(True, "command failure preserves exit status and releases lock")
        finish(spawn(str(root / "missing")), 127)
        check(True, "missing executable fails and releases lock")
        held_ready = root / "held-ready"
        holder = spawn(sys.executable, "-c", "import time; time.sleep(60)", ready=held_ready)
        check(until(held_ready.exists), "holder acquired lock")
        r = owner()
        old = time.time() - 100000
        os.utime(state / "heavy.lock", (old, old))
        waiting_ready = root / "waiting-ready"
        waiter = spawn("true", ready=waiting_ready)
        check(until(lambda: probe("waiting", waiter.pid).returncode == 0), "fresh validated waiter is watchdog work")
        check(not waiting_ready.exists(), "live owner remains protected regardless of age")
        source = (HERE / "archive-suite-autonomous.sh").read_text()
        watchdog_fn = source[source.index("health_watchdog() {"):source.index("\ntick() {")]
        watchdog = root / "watchdog.sh"
        watchdog.write_text(f'''set -uo pipefail
HEAVY_CMD={shlex.quote(str(HELPER))}
HEAVY_STATE={shlex.quote(str(state))}
HB_POLL=.1; HB_STALL=1; HB_IDLE_N=1; HB_HARD=2; HB_CPU=3; AGENT=claude
LOG={shlex.quote(str(root / 'watchdog.log'))}
KILLED={shlex.quote(str(root / 'killed'))}
_meaningful_bytes() {{ echo 0; }}
_has_claude_descendant() {{ return 1; }}
_tree_cpu() {{ echo 0; }}
_terminate_tree() {{ echo killed >> "$LOG"; }}
{watchdog_fn}
health_watchdog {waiter.pid} /dev/null 0
''')
        monitor = subprocess.Popen(["bash", str(watchdog)], env=env, stdout=subprocess.PIPE,
                                   stderr=subprocess.PIPE, text=True)
        children.append(monitor)
        time.sleep(2.2)
        check(monitor.poll() is None and not (root / "killed").exists(),
              "real watchdog spares a quiet CPU-idle session waiting for heavy work")

        check(probe("waiting", os.getpid() + 10000000).returncode == 1, "unrelated session gains no waiter liveness")
        check(probe("held", extra={"ARCHIVE_HEAVY_TOKEN": r["token"]}).returncode == 1,
              "a copied token in an unrelated session cannot bypass the lock")
        waiter.send_signal(signal.SIGTERM)
        finish(waiter, 143)
        check(not list((state / "waiters").glob("*.json")), "cancelled waiter retires its heartbeat")
        finish(monitor)
        check(True, "watchdog exits when its waiting session exits")
        holder.send_signal(signal.SIGTERM)
        finish(holder, 143)
        check(probe("waiting", os.getpid()).returncode == 1, "no owner means no waiting liveness")
        # Child deliberately closes inherited descriptors. The durable session
        # record must protect it even after the supervisor suffers SIGKILL.
        surviving = root / "surviving-ready"
        release_survivor = root / "release-survivor"
        holder = spawn(sys.executable, "-c",
                       "import os,time; from pathlib import Path; os.closerange(3,256); " +
                       f"p=Path({str(release_survivor)!r})\nwhile not p.exists(): time.sleep(.05)", ready=surviving)
        check(until(surviving.exists), "crash fixture acquired lock")
        r = owner()
        time.sleep(.15)
        holder.kill()
        holder.wait()
        after = root / "after-crash"
        waiter = spawn("true", ready=after)
        time.sleep(.4)
        check(not after.exists(), "surviving child protects work after supervisor death and fd closure")
        release_survivor.touch()
        finish(waiter)
        check(after.exists(), "dead child session is reclaimed without an age override")
        waits = [line.split("\t") for line in (state / "waits.log").read_text().splitlines()]
        # Up to 7 of the 8 racers block (fewer if one starts after its predecessor ends); nothing else does.
        check(waits[-1][2] == "true" and float(waits[-1][1]) >= .4 and 1 <= len(waits) - 1 <= 7
              and all("events" in w[2] for w in waits[:-1]),
              "only blocked entries are recorded in waits.log, with their wait time")
        holder.communicate()
        # A non-UTF-8 argument must not turn the wait record into "heavy work refused".
        bytes_ready = root / "bytes-ready"
        holder = spawn(sys.executable, "-c", "import time; time.sleep(.6)", ready=bytes_ready)
        check(until(bytes_ready.exists), "byte-argument fixture acquired lock")
        r = subprocess.run([os.fsencode(sys.executable), os.fsencode(HELPER), b"--state", os.fsencode(state),
                            b"run", b"--", b"true", b"a\xffb"], env=env, capture_output=True)
        finish(holder)
        check(r.returncode == 0 and "a\\udcffb" in (state / "waits.log").read_text(),
              "a waited entry with a non-UTF-8 argument still runs, and is logged escaped")
        detached_ready = root / "detached-ready"
        release_detached = root / "release-detached"
        detached_result = root / "detached-result"
        nested_command = (f"from pathlib import Path; import time,subprocess,sys\np=Path({str(release_detached)!r})\n"
                          "while not p.exists(): time.sleep(.05)\n" +
                          f"r=subprocess.run([sys.executable,{str(HELPER)!r},'run','--','true'])\n" +
                          f"Path({str(detached_result)!r}).write_text(str(r.returncode))")
        detached = spawn(sys.executable, "-c",
                         "import subprocess,sys; p=subprocess.Popen([sys.executable," + repr(str(HELPER)) +
                         ", 'run','--',sys.executable,'-c'," + repr(nested_command) +
                         "],start_new_session=True); p.wait()", ready=detached_ready)
        check(until(detached_ready.exists), "detached nested fixture acquired ownership")
        r = owner()
        check(until(lambda: bool(list((state / "members").glob(r["token"] + "-*.json")))),
              "nested helper durably protects its separate session")
        detached.kill()
        detached.wait()
        if helper.identity(r["child"]) == r["child_start"]:
            os.killpg(r["child"], signal.SIGTERM)
        after_detached = root / "after-detached"
        waiter = spawn("true", ready=after_detached)
        time.sleep(.35)
        check(not after_detached.exists(), "separate nested session survives original owner/group death without overlap")
        release_detached.touch()
        finish(waiter)
        detached.communicate()
        check(after_detached.exists(), "detached nested ownership retires after its real process exits")
        check(detached_result.read_text() == "0", "surviving registered session can nest after its original ancestor exits")
        # W40.fix-heavy-run-xcode-helpers: an Xcode helper left in the session (DTServiceHub, 2026-10-22) is
        # ended once the command has exited and nothing else survives; any other survivor still holds the lock.
        fake_bin = root / "xcode helpers"
        fake_bin.mkdir()
        fake_hub = fake_bin / "DTServiceHub"
        # A real executable with that basename, as ps reports it. A copy of /bin/sleep is killed at launch (its
        # platform signature does not survive the copy), so build one.
        source_c = fake_bin / "hub.c"
        source_c.write_text("#include <stdlib.h>\n#include <unistd.h>\n"
                            "int main(int c, char **v) { sleep(c > 1 ? atoi(v[1]) : 600); return 0; }\n")
        subprocess.run(["cc", "-o", str(fake_hub), str(source_c)], check=True, capture_output=True)
        quiet = " >/dev/null 2>&1 </dev/null & echo $! >> " + shlex.quote(str(survivor_pids))

        def alive(pid):
            try:
                os.kill(pid, 0)
                return True
            except ProcessLookupError:
                return False

        def pids():
            return [int(x) for x in survivor_pids.read_text().split()]
        survivor_pids.write_text("")
        helpers_log = state / "helpers.log"
        started = time.monotonic()
        p = spawn("bash", "-c", shlex.quote(str(fake_hub)) + " 600" + quiet + "; exit 0")
        check(until(lambda: p.poll() is not None, 30), "the helper fixture's supervisor exits")
        finish(p, 0)
        hub = pids()[-1]
        check(not alive(hub) and time.monotonic() - started < 25
              and not (state / "owner.json").exists(),
              "a DTServiceHub left in the finished command's session is ended and the lock released")
        check(helpers_log.exists() and "DTServiceHub" in helpers_log.read_text() and str(hub) in helpers_log.read_text(),
              "the ended helper is logged with its pid and name")
        survivor_ready = root / "survivor-ready"
        p = spawn("bash", "-c", shlex.quote(str(fake_hub)) + " 600" + quiet + "; sleep 600" + quiet + "; exit 0",
                  ready=survivor_ready)
        check(until(survivor_ready.exists), "survivor fixture acquired lock")
        owner()
        check(until(lambda: len(pids()) == 3), "survivor fixture started its helper and its ordinary survivor")
        hub, other = pids()[1:3]
        after_survivor = root / "after-survivor"
        waiter = spawn("true", ready=after_survivor)
        time.sleep(helper.HELPER_GRACE + helper.HELPER_TERM + 2)
        check(p.poll() is None and alive(hub) and alive(other) and not after_survivor.exists(),
              "an ordinary background survivor still holds the lock, and its session's helper is left alone")
        os.kill(other, signal.SIGTERM)
        check(until(lambda: p.poll() is not None, 30) and not alive(hub), "once only the helper is left it is ended")
        finish(p, 0)
        finish(waiter)
        check(after_survivor.exists(), "the waiter then takes the lock")
        # A supervisor killed during the grace leaves only a helper, which holds heavy.lock's inherited descriptor:
        # the next job's waiter ends it rather than waiting for ever.
        crash_ready = root / "crash-helper-ready"
        p = spawn("bash", "-c", shlex.quote(str(fake_hub)) + " 600" + quiet + "; exit 0", ready=crash_ready)
        check(until(crash_ready.exists) and until(lambda: len(pids()) == 4), "crash-helper fixture acquired lock")
        owner()
        time.sleep(1)
        p.kill()
        p.wait()
        hub = pids()[-1]
        after_crash_helper = root / "after-crash-helper"
        waiter = spawn("true", ready=after_crash_helper)
        check(until(lambda: waiter.poll() is not None, 30), "the next job is not held for ever by an orphaned helper")
        finish(waiter)
        check(after_crash_helper.exists() and not alive(hub) and "owner pid" in helpers_log.read_text(),
              "a helper orphaned by a dead supervisor is ended and logged by the next job's waiter")
        p.communicate()
        # A poisoned record refuses, rather than silently admitting two owners.
        (state / "owner.json").write_text("not json")
        finish(spawn("true"), 2)
        check(True, "corrupt ownership fails closed")
        (state / "owner.json").unlink()
        # Refusals must happen before lock waiting; stubs never reach Xcode/app.
        blockready = root / "guard-holder"
        holder = spawn("sleep", "60", ready=blockready)
        check(until(blockready.exists), "guard fixture owns lock")
        owner()
        fake = root / "fake-xcodebuild"
        fake.write_text("#!/bin/bash\necho real-ran\n")
        fake.chmod(0o755)
        # macOS assesses a newly written executable on its first exec; measured 0.9-3.4 s here (later execs
        # 0.05 s), which tripped the 3 s bounds below on half the gate runs (29 Oct). Pay it once, outside them.
        subprocess.run([str(fake)], capture_output=True, timeout=60)
        shim = HERE / "bin/xcodebuild"
        for args, extra, expected in ((["test"], {"CODEX_SANDBOX": "seatbelt"}, 3),
                                     (["test"], {"CODEX_SANDBOX": ""}, 74)):
            p = subprocess.run(["bash", str(shim), *args], env=dict(env, ARCHIVE_REAL_TOOL=str(fake), **extra),
                               capture_output=True, text=True, timeout=3)
            check(p.returncode == expected and "real-ran" not in p.stdout, "GUI/sandbox refusal precedes heavy waiting")
        # Build-free queries skip the lock; anything that compiles still waits for it (efficiency plan round 1).
        for query in (["-list"], ["-showBuildSettings", "-scheme", "X"], ["-version"], ["-showsdks"]):
            p = subprocess.run(["bash", str(shim), *query], env=dict(env, ARCHIVE_REAL_TOOL=str(fake)),
                               capture_output=True, text=True, timeout=3)
            check(p.returncode == 0 and "real-ran" in p.stdout, "xcodebuild %s runs while the lock is held" % query[0])
        try:
            subprocess.run(["bash", str(shim), "-scheme", "X", "build"], env=dict(env, ARCHIVE_REAL_TOOL=str(fake)),
                           capture_output=True, text=True, timeout=2)
            waited = False
        except subprocess.TimeoutExpired:
            waited = True
        check(waited, "a build still waits for the held lock")
        # Older supervisors may omit the activation flag. Neither entry point may skip the lock.
        entry = root / "entry.sh"
        entry_marker = root / "entry-marker"
        entry_cleanup = root / "entry-cleanup"
        entry.write_text(f'''set -e
. {shlex.quote(str(HERE / 'heavy-enter.sh'))}
trap {shlex.quote("touch " + shlex.quote(str(entry_cleanup)))} EXIT
printf '%s' "$1" > {shlex.quote(str(entry_marker))}
''')
        queued_entries = []
        queued_builds = []
        for setting in (None, "0"):
            legacy_env = dict(env)
            if setting is None:
                legacy_env.pop("AUTONOMOUS_HEAVY_ENABLED")
            else:
                legacy_env["AUTONOMOUS_HEAVY_ENABLED"] = setting
            legacy_entry = subprocess.Popen(["bash", str(entry), "sentinel value"], env=legacy_env,
                                            stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
            children.append(legacy_entry)
            queued_entries.append(legacy_entry)
            legacy_build = subprocess.Popen(["bash", str(shim), "build"],
                                            env=dict(legacy_env, ARCHIVE_REAL_TOOL=str(fake)),
                                            stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
            children.append(legacy_build)
            queued_builds.append(legacy_build)
            check(until(lambda: probe("waiting", legacy_entry.pid).returncode == 0) and not entry_marker.exists(),
                  f"unattended script waits before doing work with activation flag {setting!r}")
            check(until(lambda: probe("waiting", legacy_build.pid).returncode == 0),
                  f"unattended xcodebuild waits with activation flag {setting!r}")
        holder.terminate()
        finish(holder, 143)
        for legacy_entry in queued_entries:
            finish(legacy_entry)
        for legacy_build in queued_builds:
            check("real-ran" in finish(legacy_build), "waiting build reaches the real tool when the lock is free")
        check(entry_marker.read_text() == "sentinel value" and entry_cleanup.exists(),
              "waiting entry runs after contention and preserves its arguments and traps")
        p = subprocess.run(["bash", str(shim), "build"], env=dict(env, ARCHIVE_REAL_TOOL=str(fake)),
                           capture_output=True, text=True, timeout=5)
        check(p.returncode == 0 and "real-ran" in p.stdout, "safe shim build still reaches the real tool")
        # Extract the real gate function, retaining every timer branch. A
        # competing lock lasts longer than the execution cap; instant gate passes.
        source = (HERE / "archive-suite-autonomous.sh").read_text()
        gate_fn = source[source.index("_run_gate_once() {"):source.index("\n# Classify the gate's RED")]
        gate = root / "gate.sh"
        light = root / "gate-light-ran"
        # A gate whose light part runs unlocked and whose one heavy step queues for the held lock.
        gate.write_text("#!/bin/bash\ntouch %s\npython3 %s --state %s run -- true || exit 1\necho gate-ran\n"
                        % (shlex.quote(str(light)), shlex.quote(str(HELPER)), shlex.quote(str(state))))
        gate.chmod(0o755)
        timing = root / "timing.sh"
        timing.write_text(f'''set -uo pipefail
STATE={shlex.quote(str(root))}
HEAVY_CMD={shlex.quote(str(HELPER))}
HEAVY_STATE={shlex.quote(str(state))}
GATE_CMD={shlex.quote(str(gate))}
glog={shlex.quote(str(root / 'gate.log'))}
GATE_MAXRUN=10
_terminate_tree() {{ kill -TERM "$1"; }}
{gate_fn}
_run_gate_once
echo "gate-rc=$GATE_RC"
''')
        ready = root / "timer-holder"
        holder = spawn("sleep", "30", ready=ready)
        check(until(ready.exists), "timer fixture owns lock")
        owner()
        gate_run = subprocess.Popen(["bash", str(timing)], env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        children.append(gate_run)
        check(until(light.exists) and holder.poll() is None,
              "the gate's light steps run while another job holds the heavy lock (no whole-gate lock)")
        # The REAL health gate takes no whole-gate lock: a light step runs to completion while the lock is held.
        real_gate = subprocess.run(["bash", str(HERE / "health-gate.sh")], env=dict(env, AUTONOMOUS_GATE_ONLY="context-budget"),
                                   capture_output=True, text=True, timeout=60)
        check(holder.poll() is None and "✓ context-budget" in real_gate.stdout and "HEALTH GATE: GREEN (re-ran only" in real_gate.stdout,
              "health-gate.sh runs its light steps while another job holds the lock")
        out, _ = gate_run.communicate(timeout=90)
        check(gate_run.returncode == 0 and "gate-rc=0" in out and "gate-ran" in (root / "gate.log").read_text(),
              "gate execution cap excludes a step's lock wait longer than the cap")
        if holder.poll() is None:
            holder.terminate()
        holder.communicate(timeout=10)
        gate.write_text("#!/bin/bash\nsleep 25\necho gate-ran\n")
        p = subprocess.run(["bash", str(timing)], env=env, capture_output=True, text=True, timeout=60)
        check("gate-rc=2" in p.stdout, "a gate that really runs past the cap is still stopped")
        # The light-block harnesses that drive the real shim or the real VM gate (vm-lane-proof, gui-vm-proof)
        # must use a scratch lock of their own. Inheriting the gate's lock, they queued behind real work inside
        # the unlocked light block, then held the Mac-wide lock for a fake tool (7 Oct 2026, pid 17075).
        holds = state / "holds.log"
        holds_before = holds.read_text() if holds.exists() else ""
        waiters_before = {w.name for w in (state / "waiters").glob("*.json")}
        # Sized from gui-vm-proof's own 300 s cap (prove-gui-vm.sh), not from its run time: W40.vm-gate-unpause
        # took it to about 150 s, past the old 120 s timeout and 150 s holder, and this check went red with no
        # queueing at all. The holder outlives the step's cap and is ended as soon as the check is made.
        light_cap = 300 + 60
        ready = root / "light-harness-holder"
        holder = spawn("sleep", str(light_cap + 60), ready=ready)
        check(until(ready.exists), "light-harness fixture owns the lock")
        owner()
        try:
            light_gate = subprocess.run(["bash", str(HERE / "health-gate.sh")],
                                        env=dict(env, AUTONOMOUS_GATE_ONLY="vm-lane-proof gui-vm-proof"),
                                        capture_output=True, text=True, timeout=light_cap)
            light_out = light_gate.stdout
        except subprocess.TimeoutExpired as e:
            partial = e.stdout or b""
            light_out = "TIMED OUT (queued on the held lock?)\n" + (
                partial.decode(errors="replace") if isinstance(partial, bytes) else partial)
        check(holder.poll() is None and "✓ vm-lane-proof" in light_out and "✓ gui-vm-proof" in light_out
              and "HEALTH GATE: GREEN (re-ran only" in light_out,
              "vm-lane-proof and gui-vm-proof finish while another job holds the gate's lock: " + light_out[-600:])
        check({w.name for w in (state / "waiters").glob("*.json")} <= waiters_before
              and (holds.read_text() if holds.exists() else "") == holds_before,
              "the light harnesses neither queue on nor hold the gate's lock: %r %r" % (
                  sorted({w.name for w in (state / "waiters").glob("*.json")} - waiters_before),
                  (holds.read_text() if holds.exists() else "")[len(holds_before):]))
        holder.terminate()
        holder.communicate(timeout=10)
        check('waiting "$cpid"' in source and 'quiet_since=0; idle_streak=0; continue' in source,
              "watchdog consults validated heavy waiters and resets idle budget")
        vm_lock = root / "old-live-vm-lock"
        vm_lock.mkdir()
        (vm_lock / "pid").write_text(str(os.getpid()))
        os.utime(vm_lock, (old, old))
        vm_probe = subprocess.run(["bash", "-c", '. "$1"; tart_lock_acquire 0; echo "vm-rc=$?"',
                                   "vm-proof", str(ROOT / "ops/gui/tart-lib.sh")],
                                  env=dict(env, TART_LOCK_DIR=str(vm_lock), TART_LOCK_STALE="1"),
                                  capture_output=True, text=True, timeout=3)
        check("vm-rc=1" in vm_probe.stdout and vm_lock.exists(),
              "old VM lock never evicts its live owner")
        # Pin whole-script coverage before any cwd changes or VM acquisition.
        entries = ("test-smoke.sh", "ops/autonomous/health-gate.sh", "ops/autonomous/gui-vm-gate.sh",
                   "ops/gui/vm-gui-runner.sh", "ArchiveReader/test-smoke.sh", "ArchiveNotes/test-smoke.sh",
                   "ArchiveProcessor/test-smoke.sh", "ArchiveProcessor/scripts/require-unsandboxed.sh",
                   "ArchiveProcessor/scripts/android-ui-drive.sh", "ArchiveProcessor/scripts/test-relay-golden.sh",
                   "ArchiveProcessor/scripts/test-relay-fuzz.sh",
                   "ArchiveProcessor/scripts/test-android-unit.sh",
                   "ArchiveProcessor/scripts/test-tag-vocabulary.sh", "ops/scale/run-scale-verify.sh",
                   "ops/gui/vm-seed-accessibility.sh",
                   "ArchiveProcessor/scripts/test-controlled-vocabulary.sh",
                   "ArchiveProcessor/scripts/test-thinking-budgets.sh",
                   "ArchiveProcessor/scripts/test-vision-ocr.sh",
                   "ArchiveProcessor/scripts/test-drive-store.sh",
                   "ArchiveProcessor/scripts/test-drive-transport.sh",
                   "ArchiveProcessor/scripts/test-relay-transport.sh",
                   "ArchiveProcessor/scripts/test-drive-live.sh")
        for path in entries:
            text = (ROOT / path).read_text()
            check("heavy-enter.sh" in text, "whole-script ownership wired: " + path)
        for path in ("ops/autonomous/gui-vm-gate.sh", "ops/gui/vm-gui-runner.sh",
                     "ops/gui/vm-seed-accessibility.sh"):
            text = (ROOT / path).read_text()
            check(text.index("heavy-enter.sh") < text.index("tart_lock_acquire"), "heavy-before-VM ordering: " + path)
        # Hold time and the Agent Manager's load record (efficiency plan round 1, unit 5).
        hold_state = root / "hold state"
        mstate = root / "manager state"

        def held_run(extra):
            p = subprocess.Popen([sys.executable, str(HELPER), "--state", str(hold_state), "run", "--", "sleep", "0.4"],
                                 env=dict(env, **extra), stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
            p.communicate(timeout=60)
            return p
        p = held_run({"AGENT_MANAGER_HEAVY_LOCK": str(root / "no manager")})
        holds = (hold_state / "holds.log").read_text().splitlines()
        f = holds[-1].split("\t")
        check(p.returncode == 0 and len(holds) == 1 and len(f) == 5 and float(f[2]) >= .4
              and f[3] == "interactive:" + str(p.pid) and f[4] == "sleep 0.4",
              "each held job logs start, end, seconds held, holder and command")
        check(not mstate.exists(), "with no manager installed the job runs and records nothing else")
        p = held_run({"AGENT_MANAGER_HEAVY_LOCK": str(root / "no manager"), "AUTONOMOUS_WORKER_STATE": "/s/worker-2"})
        check(p.returncode == 0 and (hold_state / "holds.log").read_text().splitlines()[-1].split("\t")[3]
              == "worker-2:" + str(p.pid), "a worker's held job names that worker")
        source = Path(os.environ.get("AGENT_MANAGER_HEAVY_LOCK_SOURCE",
                                     str(Path.home() / "Claude/Agent Manager/bin/heavy-lock")))
        if source.is_file():
            manager = root / "manager" / "heavy-lock"
            manager.parent.mkdir()
            shutil.copy2(source, manager)
            jobs = mstate / "heavy-jobs.log"
            mstate.mkdir()
            p = held_run({"AGENT_MANAGER_HEAVY_LOCK": str(manager), "AGENT_MANAGER_STATE": str(mstate),
                          "HEAVY_LOCK_SAMPLE_EVERY": "0.1"})
            check(p.returncode == 0 and until(lambda: jobs.exists() and jobs.read_text().strip(), 30),
                  "a held job reaches the manager's heavy-jobs.log")
            rec = json.loads(jobs.read_text().splitlines()[-1])
            check(rec["project"] == "archive-suite" and rec["command"] == "sleep 0.4" and rec["rc"] == 0
                  and rec["duration"] >= .4 and rec["samples"] >= 2,
                  "the manager's record names the project, the command, its status, duration and samples")
            before = jobs.read_text()
            # HOME is scratch here, so even a broken guard writes only to scratch-home's default manager state.
            home = root / "scratch home"
            (home / ".local/state/agent-manager").mkdir(parents=True)  # so a broken guard WOULD leave a record
            p = held_run({"AGENT_MANAGER_HEAVY_LOCK": str(manager), "HEAVY_LOCK_SAMPLE_EVERY": "0.1", "HOME": str(home)})
            time.sleep(2)
            check(p.returncode == 0 and jobs.read_text() == before
                  and not (home / ".local/state/agent-manager/heavy-jobs.log").exists(),
                  "a scratch Mac lock without a scratch manager state never samples into a manager log")
            # The manager's memory guard (2026-10-31): a job past its limit is stopped and the note reaches stderr.
            hog = ("/usr/bin/python3 -c 'import time; b = b\"x\" * (300 << 20); time.sleep(30)'")
            warning = root / "sysctl-warning"   # the guard also needs memory pressure at warning or worse
            warning.write_text('#!/bin/sh\ncase "$2" in kern.memorystatus_vm_pressure_level) echo 2 ;; '
                               '*) exec /usr/sbin/sysctl "$@" ;; esac\n')
            warning.chmod(0o755)
            t0 = time.monotonic()
            p = subprocess.Popen([sys.executable, str(HELPER), "--state", str(hold_state), "run", "--", "/bin/sh", "-c",
                                  hog], env=dict(env, AGENT_MANAGER_HEAVY_LOCK=str(manager),
                                                 AGENT_MANAGER_STATE=str(mstate), HEAVY_LOCK_SAMPLE_EVERY="0.2",
                                                 HEAVY_LOCK_MEM_LIMIT_MB="150", HEAVY_LOCK_SYSCTL=str(warning)),
                                 stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
            _, err = p.communicate(timeout=60)
            if "take_killed_note" in manager.read_text():
                check(p.returncode != 0 and time.monotonic() - t0 < 20 and "heavy-lock: stopped" in err,
                      "the manager's memory guard stops a held job past its limit and says why on stderr")
            else:
                print("SKIP memory guard: the Agent Manager heavy-lock at " + str(source) + " has none", flush=True)
            # The memory-budgeted lock (Agent Manager pilot, 2026-11-12): with the project's heavy_share on, a second
            # job whose expected peak fits runs beside the holder, in heavy.2.lock / owner.2.json; with it off, it waits.
            policy_src = source.parent.parent / "policy.py"
            if "def share_slots" in manager.read_text() and policy_src.is_file():
                shutil.copy2(policy_src, root / "policy.py")   # heavy-lock reads the switch through ../policy.py
                registry = root / "share-registry.json"
                calm = root / "sysctl-calm"
                calm.write_text('#!/bin/sh\ncase "$2" in kern.memorystatus_vm_pressure_level) echo 1 ;; '
                                'vm.swapusage) echo "total = 1024.00M  used = 0.00M  free = 1024.00M" ;; '
                                '*) exec /usr/sbin/sysctl "$@" ;; esac\n')
                calm.chmod(0o755)
                share_state = root / "share state"
                # The manager does not treat "sleep 3" as a job kind. Use named scripts with short labels
                # so the history matches regardless of the length and spaces in the scratch path.
                release = root / "release-share-holder"
                (root / "share-holder.sh").write_text('while [ ! -f release-share-holder ]; do sleep .05; done\n')
                holder_command = ["/bin/sh", "share-holder.sh"]
                nested_command = ["/bin/sh", "share-nest.sh"]
                # The second job nests a heavy-run inside itself: it must find its own token in owner.2.json.
                (root / "share-nest.sh").write_text(
                    f"exec {shlex.quote(sys.executable)} {shlex.quote(str(HELPER))} "
                    f'--state {shlex.quote(str(share_state))} run -- /bin/test -f "$SHARE_EXPECTED_OWNER"\n'
                )
                with jobs.open("a") as f:   # three small runs of each kind, so both have an expected peak
                    for command in (holder_command, nested_command):
                        for _ in range(3):
                            f.write(json.dumps({"label": " ".join(command), "project": "archive-suite",
                                                "tree_footprint_peak_mb": 50}) + "\n")
                share_env = dict(env, AGENT_MANAGER_HEAVY_LOCK=str(manager), AGENT_MANAGER_STATE=str(mstate),
                                 AGENT_MANAGER_REGISTRY=str(registry), HEAVY_LOCK_SYSCTL=str(calm))

                def start_share(command, ready, **extra):
                    p = subprocess.Popen([sys.executable, str(HELPER), "--state", str(share_state),
                                          "--ready", str(ready), "run", "--", *command],
                                         cwd=root, env=dict(share_env, **extra), stdout=subprocess.PIPE,
                                         stderr=subprocess.PIPE, text=True)
                    children.append(p)
                    return p

                for on in (True, False):
                    registry.write_text(json.dumps({"projects": [{"name": "Archive Suite",
                                                                  "policy": {"heavy_share": on}}]}))
                    first_ready = root / f"share-first-{on}"
                    second_ready = root / f"share-second-{on}"
                    release.unlink(missing_ok=True)
                    first = start_share(holder_command, first_ready)
                    try:
                        assert until(first_ready.exists), "sharing fixture did not acquire slot 1"
                        expected_owner = share_state / ("owner.2.json" if on else "owner.json")
                        second = start_share(nested_command, second_ready, SHARE_EXPECTED_OWNER=str(expected_owner))
                        if on:
                            finish(second)
                            check(second_ready.exists() and first.poll() is None and (share_state / "owner.json").is_file(),
                                  "with heavy_share on, a second job that fits runs beside the holder in slot 2, and nests there")
                        else:
                            check(until(lambda: any((share_state / "waiters").glob("*.json")))
                                  and not second_ready.exists() and second.poll() is None,
                                  "with heavy_share off, the second job waits for the holder as before")
                    finally:
                        release.touch()
                    finish(first)
                    if not on:
                        finish(second)
                        assert second_ready.exists(), "waiting job did not acquire slot 1 after release"
                    check(not (share_state / "owner.2.json").exists() and not (share_state / "owner.json").exists(),
                          "both slots' owner records are gone once their jobs end")
                # Slot 2 names a live session whose supervisor is gone (its kernel lock is free): no job may start
                # in slot 1 beside it, as the single slot always waited for such a session.
                registry.write_text(json.dumps({"projects": [{"name": "Archive Suite", "policy": {"heavy_share": True}}]}))
                orphan = subprocess.Popen(["sleep", "3"], start_new_session=True)
                children.append(orphan)
                helper.publish(share_state / "owner.2.json", {
                    "token": "c" * 32, "owner": orphan.pid, "owner_start": helper.identity(orphan.pid),
                    "child": orphan.pid, "child_start": helper.identity(orphan.pid)})
                t0 = time.monotonic()
                late = subprocess.run([sys.executable, str(HELPER), "--state", str(share_state), "run", "--", "sleep", "1"],
                                      env=share_env, capture_output=True, text=True, timeout=60)
                check(late.returncode == 0 and time.monotonic() - t0 >= 2.5 and orphan.poll() is not None,
                      "a session left running in slot 2 by a dead supervisor holds back a job in slot 1")
                (share_state / "owner.2.json").unlink(missing_ok=True)
            else:
                print("SKIP shared lock: the Agent Manager heavy-lock at " + str(source) + " cannot share", flush=True)
        else:
            print("SKIP manager load record: no Agent Manager heavy-lock at " + str(source), flush=True)
    finally:
        # Release crash fixtures even if an assertion interrupted the proof.
        for name in ("release-survivor", "release-detached"):
            (root / name).touch()
        for pid in (survivor_pids.read_text().split() if survivor_pids.exists() else ()):
            try:
                os.kill(int(pid), signal.SIGKILL)
            except ProcessLookupError:
                pass
        for pid, birth in groups:
            try:
                if helper.identity(pid) == birth:
                    os.killpg(pid, signal.SIGTERM)
            except ProcessLookupError:
                pass
        for p in children:
            if p.poll() is None:
                p.terminate()
            try:
                p.communicate(timeout=5)
            except subprocess.TimeoutExpired:
                p.kill()
                p.communicate()
print(f"Heavy work proof: {PASS} passed, 0 failed")
