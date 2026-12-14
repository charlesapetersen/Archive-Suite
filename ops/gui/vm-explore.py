#!/usr/bin/env python3
"""Drive the scratch Tart guest. See ops/gui/README.md for the JSONL action format."""
import argparse
from datetime import datetime, timezone
import json
import os
from pathlib import Path
import queue
import re
import secrets
import shlex
import shutil
import signal
import struct
import subprocess
import sys
import threading
import time

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[1]
VM = "archive-gui-runner"
GUEST_REPO = "/Volumes/My Shared Files/repo"
VNC = Path.home() / ".tart-mirror/vncenv/bin/vncdotool"
SHAPES = {
    "click": {"x", "y"},
    "double-click": {"x", "y"},
    "right-click": {"x", "y"},
    "resize": {"x", "y", "to_x", "to_y"},
    "type": {"text"},
    "key": {"key"},
}
KEY = re.compile(
    r"(?:(?:super|alt|ctrl|shift)-){0,4}"
    r"(?:[a-z0-9]|f(?:[1-9]|1[0-2])|tab|enter|esc|bsp|del|"
    r"space|left|right|up|down|home|end|pgup|pgdn|minus|=)"
)
PNG = b"\x89PNG\r\n\x1a\n"
VNC_URL = re.compile(r"vnc://:([^@\s]+)@127\.0\.0\.1:(\d+)(?!\d)")
MAX_LINE = 4096

# Xcode writes SwiftPM state beside the generated project. Stage that project on
# the guest disk, with its repo-relative inputs linked to the read-only checkout.
STAGE_PROJECT = """
from pathlib import Path
import json, shutil, sys

repo, root, relative = map(Path, sys.argv[1:4])
dd = Path(sys.argv[4]) if len(sys.argv) > 4 else None
app, platform, project = relative.parts
(root / "packages").symlink_to(repo / "packages", target_is_directory=True)
for parent, child in [(Path(app), platform), (Path(app) / platform, project)]:
    target = root / parent
    target.mkdir()
    for entry in (repo / parent).iterdir():
        if entry.name != child:
            (target / entry.name).symlink_to(entry, target_is_directory=entry.is_dir())
shutil.copytree(repo / relative, root / relative)
ws_state = (dd / "SourcePackages" / "workspace-state.json") if dd else None
resolved = root / relative / "project.xcworkspace" / "xcshareddata" / "swiftpm" / "Package.resolved"
if ws_state and ws_state.is_file() and not resolved.is_file():
    deps = json.loads(ws_state.read_text()).get("object", {}).get("dependencies", [])
    pins = []
    for dep in deps:
        ref = dep.get("packageRef") or {}
        st = (dep.get("state") or {}).get("checkoutState") or {}
        if ref.get("kind") == "remoteSourceControl" and ref.get("identity") and ref.get("location") and st.get("revision"):
            pin_state = {"revision": st["revision"]}
            if st.get("version"):
                pin_state["version"] = st["version"]
            elif st.get("branch"):
                pin_state["branch"] = st["branch"]
            pins.append({"identity": ref["identity"], "kind": "remoteSourceControl", "location": ref["location"], "state": pin_state})
    if pins:
        resolved.parent.mkdir(parents=True, exist_ok=True)
        resolved.write_text(json.dumps({"pins": pins, "version": 2}, indent=2) + "\\n")
        print("PINNED_OFFLINE")
"""


class RunError(Exception):
    pass


def vnc_action(action, size):
    if not isinstance(action, dict) or not isinstance(action.get("kind"), str):
        raise RunError("expected a JSON object with a string kind")
    kind = action["kind"]
    if kind not in SHAPES or action.keys() - {"settle"} != SHAPES[kind] | {"kind", "intent"}:
        raise RunError("unknown action or fields; every action needs an intent")
    intent = action["intent"]
    if not isinstance(intent, str) or not intent.strip() or len(intent) > 240:
        raise RunError("intent must contain 1–240 characters")
    settle = action.get("settle", 0.65)
    if type(settle) not in (int, float) or not 0.1 <= settle <= 5:
        raise RunError("settle must be 0.1–5 seconds")
    if kind == "type":
        value = action["text"]
        if not isinstance(value, str) or not re.fullmatch(r"[ -~]{1,160}", value):
            raise RunError("type accepts 1–160 printable ASCII characters")
        return ["type", value]
    if kind == "key":
        value = action["key"]
        if not isinstance(value, str) or not KEY.fullmatch(value):
            raise RunError("unsupported VNC keysym or shortcut")
        return ["key", value]

    def point(x_name, y_name):
        x, y = action[x_name], action[y_name]
        if type(x) is not int or type(y) is not int or not (0 <= x < size[0] and 0 <= y < size[1]):
            raise RunError(f"{x_name}/{y_name} outside {size[0]}×{size[1]} framebuffer")
        return [str(x), str(y)]

    start = ["move", *point("x", "y")]
    if kind == "resize":
        x, y = map(int, start[1:])
        to_x, to_y = map(int, point("to_x", "to_y"))
        drag = [*start, "mousedown", "1"]
        # vncdotool's drag command pauses 0.2s per pixel. Send eight
        # intermediate pointer events with button 1 held instead.
        for part in range(1, 9):
            drag += ["move", str(x + (to_x - x) * part // 8), str(y + (to_y - y) * part // 8)]
        return [*drag, "mouseup", "1"]
    if kind == "double-click":
        return [*start, "click", "1", "pause", "0.08", "click", "1"]
    return [*start, "click", "3" if kind == "right-click" else "1"]


# This code is sent through tart exec and runs on the guest disk. Reject aliases to
# other files, including directories that could hide linked PDFs from the inventory.
MANIFEST = """
import hashlib, json, os, stat, sys
from pathlib import Path

def walk_error(error):
    raise error

root = Path(sys.argv[1])
if not root.is_dir() or root.resolve() != root:
    raise ValueError("scratch root is missing or indirect")
result = {}
for directory, dirs, names in os.walk(root, onerror=walk_error):
    for name in dirs + names:
        path = Path(directory) / name
        info = path.lstat()
        if stat.S_ISLNK(info.st_mode):
            raise ValueError(f"symlink in scratch tree: {path}")
        if path.suffix.lower() != ".pdf" or name in dirs:
            continue
        if not stat.S_ISREG(info.st_mode) or info.st_nlink != 1:
            raise ValueError(f"PDF is not a private regular file: {path}")
        digest = hashlib.sha256()
        with path.open("rb") as pdf:
            for block in iter(lambda: pdf.read(1024 * 1024), b""):
                digest.update(block)
        result[str(path.relative_to(root))] = digest.hexdigest()
if not result:
    raise ValueError("scratch tree contains no PDFs")
print(json.dumps(result, sort_keys=True))
"""


def read_manifest(raw):
    value = json.loads(raw)
    if not isinstance(value, dict) or not value or not all(
        name.casefold().endswith(".pdf") and isinstance(digest, str)
        and re.fullmatch(r"[0-9a-f]{64}", digest) for name, digest in value.items()
    ):
        raise RunError("invalid or empty SHA-256 manifest")
    return value


def compare(before, after):
    return {
        "missing": sorted(before.keys() - after.keys()),
        "added": sorted(after.keys() - before.keys()),
        "changed": sorted(name for name in before.keys() & after.keys() if before[name] != after[name]),
    }


def png_size(path):
    with path.open("rb") as stream:
        header = stream.read(24)
    if len(header) != 24 or header[:16] != PNG + b"\0\0\0\rIHDR":
        raise RunError("invalid VNC PNG header")
    return struct.unpack(">II", header[16:])


def shell(command, *args, timeout=60, check=True):
    script = 'set -eo pipefail; . "$1"; shift; tart_require; ' + command
    return subprocess.run(
        ["/bin/bash", "-c", script, "vm-explore", str(HERE / "tart-lib.sh"), *map(str, args)],
        capture_output=True, text=True, timeout=timeout, check=check,
        env={**os.environ, "GUEST_REPO": GUEST_REPO, "GUEST_HOME": "/Users/admin",
             "TART_GUEST_OUT": "/Volumes/My Shared Files/out"},
    )


def guest(script, timeout=60):
    # tart exec can lose its exit status or truncate output. A complete reply ends
    # with a fresh token and the status of the guest command.
    token = "EXPLORE_" + secrets.token_hex(12)
    wrapped = f"(set -e; {script}\n); printf '\\n{token} %s\\n' \"$?\""
    result = shell('tart exec "$1" /bin/bash -lc "$2"', VM, wrapped, timeout=timeout, check=False)
    lines = result.stdout.rstrip().splitlines()
    end = lines[-1] if lines else ""
    output = "\n".join(lines[:-1]).strip() if end.startswith(token + " ") else result.stdout.strip()
    if end != token + " 0":
        raise RunError(f"guest command failed or reply was truncated ({end if end.startswith(token) else 'no status'})\n"
                       f"{output[-2500:]}\n{result.stderr[-500:]}")
    return output


def safe_log(line):
    return re.sub(r"vnc://\S+", "vnc://[redacted]", line)


class Exploration:
    def __init__(self, app, out):
        self.app, self.out = app, out
        self.process = self.endpoint = self.scratch = self.crash_token = None
        self.before = self.size = self.app_path = None
        self.launch_attempted = False
        self.report = {
            "app": app, "vm": VM, "started": now(), "actions": 0,
            "integrity": "unverified", "crash_harvest": "unverified", "errors": [],
        }

    def log(self, **event):
        with (self.out / "actions.jsonl").open("a", encoding="utf-8") as stream:
            stream.write(json.dumps({"time": now(), **event}, ensure_ascii=False) + "\n")

    def save_json(self, name, value):
        (self.out / name).write_text(json.dumps(value, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")

    def boot(self):
        states = json.loads(shell("tart list --format json").stdout)
        matches = [vm for vm in states if vm["Name"] == VM and vm["Source"] == "local"]
        if not matches or matches[0].get("Running") is not False:
            raise RunError(f"{VM} must be an existing, stopped local scratch VM")
        self.process = subprocess.Popen(
            ["/bin/bash", "-c", '. "$1"; exec tart run "$2" --no-graphics --vnc-experimental '
             '--no-clipboard "--dir=repo:$3:ro" "--dir=out:$4"', "vm-explore",
             str(HERE / "tart-lib.sh"), VM, str(REPO), str(self.out)],
            stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
        )
        endpoints = queue.Queue()

        def read_boot_log():
            with (self.out / "tart.log").open("w", encoding="utf-8") as log:
                for line in self.process.stdout:
                    log.write(safe_log(line))
                    log.flush()
                    match = VNC_URL.search(line)
                    if match and 0 < int(match[2]) < 65536:
                        endpoints.put((match[1], int(match[2])))
            endpoints.put(None)

        threading.Thread(target=read_boot_log, daemon=True).start()
        try:
            self.endpoint = endpoints.get(timeout=90)
        except queue.Empty:
            raise RunError("Tart did not emit a loopback VNC endpoint within 90 seconds") from None
        if self.endpoint is None:
            raise RunError("Tart exited before opening VNC; see tart.log")
        shell('tart_wait_agent "$1" 150', VM, timeout=165)

    def build(self, project):
        scheme = self.fields["scheme"]
        self.app_path = self.fields["appbundle"]
        dd = self.fields["dd"]
        build_root = self.scratch / "build"
        staged = guest(shlex.join(["mkdir", str(build_root)]) + "; "
                       + shlex.join(["python3", "-c", STAGE_PROJECT, GUEST_REPO, str(build_root), project, dd]))
        print(f"Building {scheme} in {VM}…", flush=True)
        # Write the full build log to the output share rather than streaming through vsock.
        build_args = [
            "xcodebuild", "-project", str(build_root / project), "-scheme", scheme,
            "-configuration", "Debug", "-derivedDataPath", dd,
        ]
        if "PINNED_OFFLINE" in staged:
            build_args.append("-disableAutomaticPackageResolution")
        build_args += ["CODE_SIGN_IDENTITY=-", "CODE_SIGNING_REQUIRED=NO", "build"]
        build = shlex.join(build_args)
        (self.out / "guest.txt").write_text(guest("sw_vers; xcodebuild -version") + "\n", encoding="utf-8")
        try:
            guest(f"{build} > '/Volumes/My Shared Files/out/build.log' 2>&1; test -d {shlex.quote(self.app_path)}",
                  timeout=1200)
        except RunError as error:
            raise RunError(f"guest Xcode build failed; see build.log. {error}") from None

    def manifest(self, path):
        return read_manifest(guest(shlex.join(["python3", "-c", MANIFEST, str(path)])))

    def prepare(self):
        root = guest("mktemp -d /Users/admin/ArchiveExplore.XXXXXXXX")
        if not re.fullmatch(r"/Users/admin/ArchiveExplore\.[A-Za-z0-9]{8}", root):
            raise RunError("guest did not return a private scratch directory")
        self.scratch = Path(root)
        seed, work = self.scratch / "seed", self.scratch / "working"
        self.launch_root = work
        if self.app == "notes":
            builder = GUEST_REPO + "/ArchiveNotes/scripts/make-notes-fixture.sh"
            fixture = "/Users/admin/Library/Application Support/ArchiveNotes/AN-GUI-Fixture"
            self.input = work / "reader-corpus"
            guest(shlex.join(["env", "-u", "NOTES_FIXTURE_CORPUS", "-u", "AN_GUI_CORRUPT_INDEX",
                              "/bin/bash", builder]) +
                  " > '/Volumes/My Shared Files/out/fixture.log' 2>&1; "
                  + shlex.join(["ditto", fixture, str(seed)]) + "; "
                  + shlex.join(["ditto", str(seed), str(work)]))
            original = self.manifest(seed / "reader-corpus")
        else:
            builder = GUEST_REPO + "/ArchiveReader/scripts/make-gui-fixture.sh"
            self.input = work if self.app == "reader" else work / "IN"
            if self.app == "processor":
                guest(shlex.join(["mkdir", "-p", str(work / "OUT")]))
            guest(shlex.join(["env", "-u", "AR_FIXTURE_SRC", "-u", "AR_GUI_CORRUPT_INDEX",
                              f"AR_FIXTURE_DST={seed}", "/bin/bash", builder]) +
                  " > '/Volumes/My Shared Files/out/fixture.log' 2>&1; "
                  + shlex.join(["ditto", str(seed), str(self.input)]))
            original = self.manifest(seed)
        before = self.manifest(self.input)
        self.save_json("sha256-seed.json", original)
        self.save_json("sha256-before.json", before)
        if original != before:
            raise RunError(f"scratch copy differs from generated seed: {compare(original, before)}")
        self.before = before
        self.report["scratch_input"] = str(self.input)
        self.report["pdfs"] = len(before)
        self.log(event="verified-scratch", path=str(self.input), pdfs=len(before))

    def launch(self):
        proc = shlex.quote(self.fields["procname"])
        guest(f"if pgrep -x {proc} >/dev/null; then pkill -x {proc}; sleep 2; fi; ! pgrep -x {proc}")
        if self.fields.get("prerun"):
            guest(self.fields["prerun"])
        self.crash_token = shell('tart_crash_mark "$1"; printf "%s" "$TART_CRASH_TOKEN"', VM).stdout
        if not re.fullmatch(r"crashmark-[0-9-]+", self.crash_token):
            raise RunError("guest crash baseline could not be marked")
        self.launch_attempted = True
        guest(f"GUEST_APP_PATH={shlex.quote(self.app_path)}; "
              f"GUEST_FIXTURE_PATH={shlex.quote(str(self.launch_root))}; {self.fields['launchcmd']}")
        guest(f"swiftc {shlex.quote(GUEST_REPO + '/ops/gui/vm-explore-ax.swift')} "
              f"-o {shlex.quote(str(self.scratch / 'ax'))}; "
              f"for i in {{1..15}}; do pgrep -x {proc} && exit 0; sleep 1; done; exit 1", timeout=120)

    def vnc(self, args):
        password, port = self.endpoint
        result = subprocess.run(
            [str(VNC), "-s", f"127.0.0.1::{port}", "-p", password, "-t", "15", *args],
            capture_output=True, text=True, timeout=20,
        )
        # Do not persist VNC authentication or include it in exceptions.
        if result.returncode:
            raise RunError(f"vncdotool returned {result.returncode}; input delivery may be partial")

    def snapshot(self, step, args=(), settle=0.65):
        stem = f"{step:03d}"
        shot = self.out / (stem + ".png")
        self.vnc([*args, "pause", str(settle), "capture", str(shot)])
        self.size = png_size(shot)
        proc = self.fields["procname"]
        ax = self.scratch / "ax"
        try:
            raw = guest(shlex.join([str(ax), proc]), timeout=20)
            summary = json.loads(raw)
            healthy = (summary["trusted"] and summary["windowsStatus"] == 0 and summary["windows"]
                       and summary["targetIsFrontmost"])
        except (RunError, ValueError, KeyError, subprocess.SubprocessError) as error:
            summary = {"probeError": describe(error)}
            healthy = False
        self.save_json(stem + ".ax.json", summary)
        self.log(event="snapshot", step=step, png=shot.name, ax=stem + ".ax.json", framebuffer=self.size)
        print(f"{stem} {shot.name} + {stem}.ax.json"
              f" ({summary.get('frontmost', 'unknown foreground')})", flush=True)
        if not healthy:
            raise RunError(f"{stem} accessibility/app health could not be established; see snapshot and crash harvest")

    def drive(self, args):
        self.report["revision"] = subprocess.check_output(
            ["git", "rev-parse", "HEAD"], cwd=REPO, text=True, timeout=10).strip()
        self.fields = dict(line.split("=", 1) for line in shell(
            'for f in spec proj scheme dd appbundle procname launchcmd prerun; do '
            'printf "%s=%s\\n" "$f" "$(archive_app_field "$1" "$f")"; done', self.app
        ).stdout.splitlines())
        spec, project = (REPO / self.fields[key] for key in ("spec", "proj"))
        subprocess.run(["xcodegen", "generate", "--spec", str(spec)], cwd=spec.parent, check=True, timeout=60)
        if not project.is_dir():
            raise RunError("XcodeGen did not produce the configured project")
        if self.app == "reader":
            preparations = [[str(REPO / "ArchiveReader/scripts/bootstrap-qpdf.sh"), "--build"]]
        elif self.app == "notes":
            preparations = []
        else:
            preparations = [
                [str(REPO / "ArchiveProcessor/scripts/bootstrap-pdfium.sh")],
                [str(REPO / "ArchiveProcessor/scripts/bootstrap-libusb.sh")],
                [sys.executable, str(REPO / "ArchiveProcessor/scripts/bundle-compression-tools.py"),
                 "--prepare-debug-qpdf", str(REPO / "ArchiveProcessor/macOS/Vendor/catalogue-debug-tools")],
            ]
        for command in preparations:
            subprocess.run(command, cwd=REPO, check=True, timeout=600)
        self.boot()
        self.prepare()
        self.build(self.fields["proj"])
        self.launch()
        self.snapshot(0)
        self.interact(args)

    def interact(self, args):
        lines = queue.Queue(maxsize=4)

        def read_actions():
            # The sender can keep its pipe open after finish or a timeout. Avoid
            # holding Python's buffered stdin lock across interpreter shutdown.
            with open(sys.stdin.fileno(), "rb", buffering=0, closefd=False) as stream:
                while True:
                    line = stream.readline(MAX_LINE + 1)
                    lines.put(line)
                    if not line or len(line) > MAX_LINE:
                        return

        threading.Thread(target=read_actions, daemon=True).start()
        end = time.monotonic() + args.seconds
        for step in range(1, args.limit + 2):
            try:
                line = lines.get(timeout=max(0, end - time.monotonic()))
            except queue.Empty:
                raise RunError("action session expired") from None
            if time.monotonic() >= end or len(line) > MAX_LINE:
                raise RunError("action session or line limit exceeded")
            action = json.loads(line) if line else {"kind": "finish"}
            if action == {"kind": "finish"}:
                if self.report["actions"] == 0:
                    raise RunError("no actions supplied")
                return
            if step > args.limit:
                raise RunError("action limit exceeded")
            vnc = vnc_action(action, self.size)
            self.log(event="action", step=step, action=action)
            self.snapshot(step, vnc, action.get("settle", 0.65))
            self.report["actions"] += 1

    def finish(self):
        # Evidence collection is independent: a crash, invalid action or failed
        # screenshot must not suppress the final hash check or guest shutdown.
        if self.launch_attempted:
            self.guard(self.quit_target)
        if self.before is not None:
            self.guard(self.verify_inputs)
        if self.crash_token:
            self.guard(self.harvest)
        if self.scratch and self.report.get("integrity") == "matched" and not self.report["errors"]:
            self.guard(lambda: guest(shlex.join(["rm", "-rf", str(self.scratch)])))
        if self.process is not None and self.process.poll() is None:
            self.guard(self.stop)
        self.report["ended"] = now()
        self.save_json("result.json", self.report)

    def quit_target(self):
        shell('tart_kill_app "$1" "$2"', VM, self.app, timeout=15)
        guest(f'! pgrep -x {shlex.quote(self.fields["procname"])}')

    def verify_inputs(self):
        after = self.manifest(self.input)
        self.save_json("sha256-after.json", after)
        diff = compare(self.before, after)
        self.report["integrity"] = "different" if any(diff.values()) else "matched"
        self.report["pdf_diff"] = diff
        if any(diff.values()):
            raise RunError(f"scratch PDFs changed: {diff}")

    def harvest(self):
        result = shell('TART_CRASH_TOKEN="$2"; status=0; tart_crash_harvest "$1" crashes "$3" || status=$?; '
                       'printf "status=%s\\napp reports:\\n%s\\nother reports:\\n%s\\n" "$status" '
                       '"$TART_CRASH_SUITE" "$TART_CRASH_FOREIGN"; exit "$status"',
                       VM, self.crash_token, self.app, check=False, timeout=45)
        (self.out / "crash-harvest.txt").write_text(result.stdout + result.stderr, encoding="utf-8")
        reports = [name for name in result.stdout.splitlines()[2:] if name != "other reports:"]
        directory = self.out / "crashes"
        if result.returncode not in (0, 1) or any(
            not (directory / name).is_file() for name in reports if name
        ):
            raise RunError("guest crash harvest incomplete")
        self.report["crash_harvest"] = "app reports found" if result.returncode == 1 else "no app reports"
        if result.returncode == 1:
            raise RunError("guest crash harvest found app reports; inspect crashes/")

    def stop(self):
        shell('tart_stop_clean "$1" 35', VM, timeout=60)
        self.process.wait(timeout=10)

    def guard(self, operation):
        try:
            operation()
        except (OSError, ValueError, RunError, subprocess.SubprocessError, KeyboardInterrupt) as error:
            message = describe(error)
            self.report["errors"].append(message)
            self.log(event="error", message=message)
            print(message, file=sys.stderr, flush=True)


def now():
    return datetime.now(timezone.utc).isoformat(timespec="milliseconds")


def describe(error):
    if isinstance(error, subprocess.SubprocessError):
        # argv may contain credentials (VNC) or ephemeral guest commands.
        if isinstance(error, subprocess.TimeoutExpired):
            return f"command timed out after {error.timeout} seconds"
        detail = safe_log(error.stderr or "").strip()[-800:]
        return f"command failed with status {error.returncode}" + (f": {detail}" if detail else "")
    return str(error) or type(error).__name__


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("app", choices=("reader", "notes", "processor"))
    parser.add_argument("--out", type=Path, required=True, help="new directory for VM evidence")
    parser.add_argument("--limit", type=int, default=30, help="action limit (1–60)")
    parser.add_argument("--seconds", type=int, default=900, help="action session timeout (30–1800)")
    args = parser.parse_args()
    if not (1 <= args.limit <= 60 and 30 <= args.seconds <= 1800):
        parser.error("require 1–60 actions and a 30–1800 second session")
    args.out = args.out.resolve()
    if REPO / "build/vm-explore" not in args.out.parents:
        parser.error("evidence directory must be a new child of build/vm-explore")
    if not VNC.is_file() or not shutil.which("xcodegen"):
        parser.error("requires vncdotool in ~/.tart-mirror/vncenv and xcodegen on PATH")
    if os.environ.get("MAC_HEAVY_HELD") != "1":
        # Stay under the Mac lock through build, VM boot, actions and cleanup.
        lock = REPO / "ops/autonomous/mac-heavy-lock.py"
        os.execv(sys.executable, [sys.executable, str(lock), "--label", "vm-explore",
                                  "run", "--", sys.executable, __file__, *sys.argv[1:]])
    # The shell owns the existing GUI-VM lock while the Python child works. It
    # locks after the Mac lock, matching the other VM lane's acquisition order.
    if os.environ.get("ARCHIVE_EXPLORE_VM_LOCK") != str(os.getppid()):
        os.execv("/bin/bash", ["/bin/bash", "-c",
                               '. "$1"; shift; tart_lock_acquire 120 || exit 1; '
                               'trap tart_lock_release EXIT; '
                               """trap 'kill -TERM "$child" 2>/dev/null' TERM INT HUP; """
                               'exec 3<&0; ARCHIVE_EXPLORE_VM_LOCK=$$ "$@" <&3 & child=$!; '
                               'status=0; wait "$child" || status=$?; '
                               'if kill -0 "$child" 2>/dev/null; then wait "$child"; status=$?; fi; exit "$status"',
                               "vm-explore", str(HERE / "tart-lib.sh"), sys.executable, __file__, *sys.argv[1:]])
    args.out.mkdir(mode=0o700, parents=True, exist_ok=False)
    run = Exploration(args.app, args.out)

    def interrupt(*_):
        raise KeyboardInterrupt

    signal.signal(signal.SIGTERM, interrupt)
    try:
        run.guard(lambda: run.drive(args))
    finally:
        run.finish()
    return 1 if run.report["errors"] else 0


if __name__ == "__main__":
    sys.exit(main())
