#!/usr/bin/env python3
"""Run seeded capture recovery probes against a disposable phone and a real Mac receiver."""

import argparse
from contextlib import contextmanager, nullcontext
from dataclasses import dataclass
from email import policy
from email.parser import BytesParser
import hashlib
from http.client import HTTPConnection
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import plistlib
import random
import re
import secrets
import shutil
import subprocess
import sys
import tempfile
import threading
import time
from urllib.parse import parse_qs, urlsplit

HERE = Path(__file__).resolve().parent
APP = HERE / "../macOS/build/DD/Build/Products/Debug/ArchiveProcessor.app/Contents/MacOS/ArchiveProcessor"
APK = HERE / "../ArchiveCapture/app/build/outputs/apk/debug/app-debug.apk"
ANDROID_BUNDLE = "com.archivelabapp.capture"
ANDROID_ACTIVITY = f"{ANDROID_BUNDLE}/com.archiveprocessor.capture.MainActivity"
ALPHABET = "ABCDEFGHJKMNPQRSTUVWXYZ23456789"
IOS_APP = HERE / "../ArchiveCaptureiOS/build/DD/Build/Products/Debug-iphonesimulator/ArchiveCaptureiOS.app"


def digest(data):
    return hashlib.sha256(data).hexdigest()


def until(label, condition, timeout=45):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        result = condition()
        if result:
            return result
        time.sleep(0.2)
    raise RuntimeError(f"timed out after {timeout}s waiting for {label}")


def command(*args, timeout=45, stdin=None, env=None):
    result = subprocess.run(args, input=stdin, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                            timeout=timeout, env=env)
    if result.returncode:
        raise RuntimeError(f"{args[0]} {args[1]} exited {result.returncode}: "
                           f"{result.stdout.decode(errors='replace')[-2000:]}")
    return result.stdout


@contextmanager
def child(args, log, env=None):
    with log.open("ab") as output:
        process = subprocess.Popen(args, env=env, stdin=subprocess.DEVNULL,
                                   stdout=output, stderr=subprocess.STDOUT)
        try:
            yield process
        finally:
            if process.poll() is None:
                process.terminate()
                try:
                    process.wait(timeout=6)
                except subprocess.TimeoutExpired:
                    process.kill()
                    process.wait(timeout=6)


class Mac:
    def __init__(self, root, token):
        self.root = root
        self.ready = root / "ready.txt"
        self.env = {
            "PATH": os.environ["PATH"],
            "HOME": os.environ["HOME"],
            "LIVECAPTURE_AUTOSTART": "1",
            "LIVECAPTURE_TRANSPORT": "lan",
            "LIVECAPTURE_READYFILE": str(self.ready),
            "CAPTURE_CHAOS_TOKEN": token,
            "ANDROID_SERIAL": "capture-chaos-no-device",
        }

    @contextmanager
    def wired(self):
        mux = self.root / "usbmuxd"
        self.env["ARCHIVE_USBMUX_SOCKET"] = str(mux)
        with child([sys.executable, HERE / "fake-usbmuxd.py", mux, "--attach", "1:USB"],
                   self.root / "usbmuxd.log"):
            until("scratch usbmuxd socket", mux.is_socket)
            yield

    @contextmanager
    def start(self):
        self.ready.unlink(missing_ok=True)
        with child([APP, "--capture-chaos", self.root], self.root / "mac.log", self.env) as process:
            def ready_port():
                if process.poll() is not None:
                    raise RuntimeError(f"scratch Mac exited {process.returncode}; see mac.log")
                if not self.ready.exists():
                    return None
                match = re.fullmatch(r"LIVECAPTURE_READY port=(\d+) token=(\S+) folder=(.+)\n",
                                     self.ready.read_text())
                if not match or match[2] != self.env["CAPTURE_CHAOS_TOKEN"]:
                    raise RuntimeError("Mac did not report the isolated run bearer")
                self.folder = Path(match[3])
                if self.folder.resolve().parent != self.root / "backup":
                    raise RuntimeError("Mac receiver is outside scratch backup")
                return int(match[1])

            self.port = until("scratch Mac receiver readiness", ready_port)
            self.ready.unlink()
            yield process

    def manifest(self):
        manifests = sorted((self.root / "backup").glob("*/manifest.json"))
        if not manifests:
            return []
        result = []
        for path in manifests:
            data = json.loads(path.read_bytes())
            result.append((path.parent, data["photos"], data["completedDocGroups"]))
        return result


def request(port, method, path, headers, body=None):
    conn = HTTPConnection("127.0.0.1", port, timeout=8)
    try:
        conn.request(method, path, body, headers)
        response = conn.getresponse()
        return response.status, response.read()
    finally:
        conn.close()


class Relay:
    """An authenticated, loopback-only fault seam between the scratch phone and scratch Mac."""

    def __init__(self, token, report):
        self.token = token
        self.report = report
        self.target = None
        self.lock = threading.Lock()
        self.drop = False
        self.drop_photo = None
        self.replay = False
        self.receipts = {}
        self.refused = set()
        self.dropped = set()
        self.photo_attempts = {}
        self.replaying = set()
        self.replayed = set()
        self.drive = ScratchDrive()

    @contextmanager
    def start(self):
        relay = self

        class Handler(BaseHTTPRequestHandler):
            do_GET = do_POST = lambda self: relay.handle(self)
            do_PATCH = do_DELETE = do_POST

            def setup(self):
                self.request.settimeout(10)
                super().setup()

            def log_message(self, *_):
                pass

        with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
            thread = threading.Thread(target=server.serve_forever, daemon=True)
            thread.start()
            try:
                yield server.server_port
            finally:
                server.shutdown()
                thread.join(timeout=2)

    def handle(self, handler):
        path = urlsplit(handler.path).path
        drive = path.startswith(("/drive/v3/", "/upload/drive/v3/"))
        token = "scratch-drive" if drive else self.token
        if handler.headers.get("Authorization") != f"Bearer {token}":
            handler.send_error(401)
            return
        headers = {key: value for key, value in handler.headers.items()
                   if key.lower().startswith("x-") or key.lower() in {"authorization", "content-type"}}
        try:
            size = int(handler.headers.get("Content-Length", 0))
        except ValueError:
            handler.send_error(400)
            return
        if not 0 <= size <= 32 * 1024 * 1024:
            handler.send_error(413)
            return
        body = handler.rfile.read(size)
        if drive:
            status, payload = self.drive.handle(handler.command, handler.path, handler.headers, body)
            self.respond(handler, status, payload)
            return
        fingerprint = digest(body) if path == "/photo" else None
        with self.lock:
            target = self.target
            if fingerprint:
                self.photo_attempts[fingerprint] = self.photo_attempts.get(fingerprint, 0) + 1
            if fingerprint and (self.drop or fingerprint == self.drop_photo):
                self.dropped.add(fingerprint)
                handler.close_connection = True
                return
            replay = (self.replay and fingerprint and fingerprint not in self.replayed
                      and fingerprint not in self.replaying)
            if replay:
                self.replaying.add(fingerprint)
        try:
            status, payload = request(target, handler.command, path, headers, body)
            with self.lock:
                if fingerprint:
                    if status == 200:
                        identity = (handler.headers["X-Group"], int(handler.headers["X-Seq"]))
                        self.receipts.setdefault(fingerprint, set()).add(identity)
                    else:
                        self.refused.add((fingerprint, status))
            if replay:
                duplicate_status, _ = request(target, handler.command, path, headers, body)
                self.report(f"duplicate photo request: original HTTP {status}, replay HTTP {duplicate_status}")
                if status == 200 and duplicate_status == 200:
                    with self.lock:
                        self.replayed.add(fingerprint)
            self.respond(handler, status, payload)
        except (OSError, ValueError):
            handler.close_connection = True
        finally:
            if replay:
                with self.lock:
                    self.replaying.remove(fingerprint)

    @staticmethod
    def respond(handler, status, payload):
        handler.send_response(status)
        handler.send_header("Content-Type", "application/json")
        handler.send_header("Content-Length", str(len(payload)))
        handler.end_headers()
        handler.wfile.write(payload)


class ScratchDrive:
    """In-memory subset of Drive v3 used by the three real relay clients."""

    def __init__(self):
        self.lock = threading.Lock()
        self.objects = {}
        self.revision = 0
        self.published = set()

    def handle(self, method, url, headers, body):
        parts = urlsplit(url)
        route = parts.path.removeprefix("/upload").removeprefix("/drive/v3/")
        query = parse_qs(parts.query)
        with self.lock:
            status, result = self.serve(method, route, query, headers, body)
        return status, result if isinstance(result, bytes) else json.dumps(result).encode()

    def serve(self, method, route, query, headers, body):
        if method == "GET" and route == "changes/startPageToken":
            return 200, {"startPageToken": str(self.revision)}
        if method == "GET" and route == "changes":
            start = int(query.get("pageToken", ["0"])[0])
            return 200, {"newStartPageToken": str(self.revision), "changes": [
                {"fileId": meta["id"], "file": meta}
                for meta, _, revision in self.objects.values() if revision > start
            ]}
        if method == "GET" and route == "files":
            expr = query.get("q", [""])[0]
            return 200, {"files": [meta for meta, _, _ in self.objects.values() if self.matches(meta, expr)]}
        if method == "POST" and route == "files":
            media = b""
            if query.get("uploadType") == ["multipart"]:
                mime = f"Content-Type: {headers['Content-Type']}\r\n\r\n".encode()
                parts = list(BytesParser(policy=policy.default).parsebytes(mime + body).iter_parts())
                if len(parts) != 2:
                    return 400, {}
                meta = json.loads(parts[0].get_payload(decode=True))
                media = parts[1].get_payload(decode=True)
            else:
                meta = json.loads(body)
            file_id = f"scratch-{self.revision + 1}"
            meta["id"] = file_id
            self.save(meta, media)
            return 200, {"id": file_id}
        if not route.startswith("files/") or route[6:] not in self.objects:
            return 404, {}
        file_id = route[6:]
        meta, media, _ = self.objects[file_id]
        if method == "GET" and query.get("alt") == ["media"]:
            return 200, media
        if method == "PATCH":
            if query.get("uploadType") == ["media"]:
                media = body
            else:
                meta = {**meta, **json.loads(body)}
            self.save(meta, media)
            return 200, {"id": file_id}
        if method == "DELETE":
            del self.objects[file_id]
            self.revision += 1
            return 204, b""
        return 405, {}

    def save(self, meta, media):
        self.revision += 1
        self.objects[meta["id"]] = (meta, media, self.revision)
        self.published.add(meta.get("name"))

    @staticmethod
    def matches(meta, query):
        parent = re.search(r"'([^']+)' in parents", query)
        mime = re.search(r"mimeType\s*=\s*'([^']+)'", query)
        properties = re.findall(r"key\s*=\s*'([^']+)'\s+and value\s*=\s*'([^']+)'", query)
        return ((not parent or parent[1] in meta.get("parents", []))
                and (not mime or mime[1] == meta.get("mimeType"))
                and all(meta.get("appProperties", {}).get(key) == value for key, value in properties))


class Android:
    def __init__(self, root):
        self.sdk = Path(os.environ.get("ANDROID_HOME", "/opt/homebrew/share/android-commandlinetools"))
        self.adb = self.sdk / "platform-tools/adb"
        self.root = root
        self.serial = "emulator-5584"
        self.env = dict(os.environ, OUT=str(root / "shots"), ANDROID_SERIAL=self.serial,
                        ANDROID_HOME=str(self.sdk))
        self.env.pop("E2E_ANDROID_RELEASE_APK", None)

    def shell(self, *args, timeout=45):
        return command(self.adb, "-s", self.serial, *args, timeout=timeout, env=self.env)

    def driver(self, *args, stdin=None):
        return command("bash", HERE / "android-ui-drive.sh", *args, timeout=75,
                       stdin=stdin, env=self.env)

    @contextmanager
    def start(self):
        aapt = max(self.sdk.glob("build-tools/*/aapt2"), default=None)
        if aapt is None:
            raise RuntimeError("Android SDK Build Tools are needed to verify the scratch APK identity")
        badging = command(aapt, "dump", "badging", APK).decode()
        package = badging.partition("\n")[0]
        if not package.startswith(f"package: name='{ANDROID_BUNDLE}' "):
            raise RuntimeError(f"expected an APK for {ANDROID_BUNDLE}, got {package!r}")
        if "application-debuggable" not in badging.splitlines():
            raise RuntimeError("capture chaos requires the debuggable Android APK")
        # adb's server is shared. Start it without the caller's heavy-lock descriptors.
        subprocess.run([self.adb, "start-server"], check=True, start_new_session=True,
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=15)
        until("no other Android emulator", self.emulator_slot_free, timeout=12)
        emulator = self.sdk / "emulator/emulator"
        args = [emulator, "-avd", "ap_test36", "-read-only", "-port", "5584",
                "-no-window", "-no-audio", "-no-boot-anim", "-no-snapshot", "-gpu", "swiftshader_indirect"]
        with child(args, self.root / "emulator.log") as process:
            self.env["E2E_CHAOS_EMULATOR_PID"] = str(process.pid)
            def booted():
                if process.poll() is not None:
                    raise RuntimeError(f"scratch emulator exited {process.returncode}; see emulator.log")
                try:
                    return self.shell("shell", "getprop", "sys.boot_completed", timeout=4).strip() == b"1"
                except (RuntimeError, subprocess.TimeoutExpired):
                    return False

            until("headless Android boot", booted, 150)
            self.shell("shell", "input", "keyevent", "82")
            self.shell("shell", "settings", "put", "secure", "show_ime_with_hard_keyboard", "0")
            self.shell("install", "-r", APK, timeout=90)
            if self.shell("shell", "pm", "clear", ANDROID_BUNDLE).strip() != b"Success":
                raise RuntimeError(f"could not clear scratch Android app {ANDROID_BUNDLE}")
            yield

    def emulator_slot_free(self):
        attached = command(self.adb, "devices")
        listeners = subprocess.run(
            ["/usr/sbin/lsof", "-nP", "-iTCP:5584", "-iTCP:5585", "-sTCP:LISTEN"],
            capture_output=True, timeout=5
        )
        return (not re.search(rb"(?m)^emulator-", attached) and listeners.returncode == 1)

    def pair(self, port, token):
        self.driver("pair", str(port), stdin=f"{token}\n".encode())

    def switch_to_cable(self, port, token):
        self.driver("switch-to-cable", str(port), stdin=f"{token}\n".encode())

    def switch_to_cloud(self, port):
        self.restart("--ei", "scratchDrivePort", str(port))

    def capture(self, fixture):
        self.driver("capture-one", fixture)

    def end(self):
        self.driver("end-segment")

    def restart(self, *extras):
        self.shell("shell", "am", "force-stop", ANDROID_BUNDLE)
        result = self.shell("shell", "am", "start", "-W", "-n", ANDROID_ACTIVITY, *extras)
        if b"Status: ok" not in result:
            raise RuntimeError(f"Android did not relaunch {ANDROID_ACTIVITY}: {result.decode(errors='replace').strip()}")

    def recovery_status(self):
        view = self.driver("view-state").decode()
        if "recovered photo(s) held" in view and 'text="Review"' in view:
            (self.root / "phone-recovery.xml").write_text(view)
            return "recovered photo held with Review visible"
        return None

    def corrupt_queue(self):
        self.shell("shell", "am", "force-stop", ANDROID_BUNDLE)
        command(self.adb, "-s", self.serial, "shell", "run-as", ANDROID_BUNDLE, "tee", "files/session.json",
                stdin=b"malformed\n", env=self.env)
        self.restart()

    def originals(self):
        names = self.shell("shell", "run-as", ANDROID_BUNDLE, "ls", "files/capture").decode().splitlines()
        return {digest(self.shell("exec-out", "run-as", ANDROID_BUNDLE, "cat", f"files/capture/{name}"))
                for name in names if re.fullmatch(r"img_[A-Za-z0-9_.-]+", name)}

    def saved_identity(self, fingerprint):
        data = self.shell("exec-out", "run-as", ANDROID_BUNDLE, "cat", "files/session.json")
        if not data or data.startswith(b"cat: files/session.json: No such file"):
            return None
        if not data.startswith(b"{"):
            raise RuntimeError("could not read the Android scratch queue as JSON")
        for item in json.loads(data)["items"]:
            name = Path(item["path"]).name
            if not re.fullmatch(r"img_[A-Za-z0-9_.-]+", name):
                raise RuntimeError("unexpected path in Android's scratch queue")
            raw = self.shell("exec-out", "run-as", ANDROID_BUNDLE, "cat", f"files/capture/{name}")
            if digest(raw) == fingerprint:
                return item["groupId"], item["seq"]
        return None


class SimulatorUnavailable(RuntimeError):
    pass


@dataclass
class SimulatorDevice:
    udid: str
    installed: bool = False


class IOS:
    def __init__(self, root, device):
        self.root = root
        self.device = device.udid
        self.device_state = device
        with (IOS_APP / "Info.plist").open("rb") as plist:
            self.bundle_id = plistlib.load(plist)["CFBundleIdentifier"]
        self.launch_env = dict(os.environ, SIMCTL_CHILD_ARCHIVECAP_CAPTURE_CHAOS="1")

    @staticmethod
    def sim(*args, timeout=90, env=None):
        try:
            return command("xcrun", "simctl", *args, timeout=timeout, env=env)
        except RuntimeError as exc:
            raise RuntimeError(f"simctl {args[0]} failed: {exc}") from exc

    @classmethod
    @contextmanager
    def simulator(cls):
        model = command("/usr/sbin/sysctl", "-n", "hw.model").decode().strip()
        if not model.startswith("VirtualMac"):
            raise RuntimeError("the iPhone simulator lane runs inside the off-screen Tart guest")
        runtimes = json.loads(cls.sim("list", "runtimes", "-j"))["runtimes"]
        runtimes = [r for r in runtimes if r["platform"] == "iOS" and r["isAvailable"]]
        if not runtimes:
            raise RuntimeError("the Tart guest has no available iOS runtime")
        runtime = runtimes[-1]
        device_type = next(t["identifier"] for t in runtime["supportedDeviceTypes"]
                           if t["productFamily"] == "iPhone")
        name = "ap-capture-chaos-" + secrets.token_hex(5)
        device = cls.sim("create", name, device_type, runtime["identifier"], timeout=120).decode().strip()
        if not re.fullmatch(r"[0-9a-fA-F-]{36}", device):
            raise RuntimeError("simctl did not return a disposable device ID")
        print(f"Booting scratch iPhone simulator {name}", flush=True)
        completed = False
        try:
            cls.sim("boot", device, timeout=120)
            cls.sim("bootstatus", device, "-b", timeout=240)
            yield SimulatorDevice(device)
            completed = True
        finally:
            failures = []
            for operation in ("shutdown", "delete"):
                try:
                    cls.sim(operation, device, timeout=120)
                except (RuntimeError, subprocess.SubprocessError) as exc:
                    failures.append(operation)
                    print(f"Simulator cleanup {operation} failed: {exc}", file=sys.stderr)
            if completed and failures:
                raise RuntimeError(f"simulator cleanup failed at {', '.join(failures)}")

    @contextmanager
    def start(self):
        try:
            if self.device_state.installed:
                self.sim("uninstall", self.device, self.bundle_id)
            # The cold Tart guest can exceed two minutes in CoreSimulator setup.
            self.sim("install", self.device, IOS_APP.resolve(), timeout=240)
            self.device_state.installed = True
            self.data = Path(self.sim("get_app_container", self.device, self.bundle_id, "data").decode().strip())
        except subprocess.TimeoutExpired as exc:
            raise SimulatorUnavailable(f"CoreSimulator did not complete app setup: {exc}") from exc
        try:
            self.documents = self.data / "Documents"
            self.documents.mkdir(exist_ok=True)
            self.support = self.data / "Library/Application Support"
            yield
        except (RuntimeError, OSError, ValueError, KeyError, subprocess.SubprocessError):
            try:
                self.sim("io", self.device, "screenshot", self.root / "phone-failure.png", timeout=10)
            except (RuntimeError, OSError, subprocess.SubprocessError):
                pass
            raise

    def pair(self, port, token, cable=False):
        payload = json.dumps({"host": "" if cable else "127.0.0.1", "port": port,
                              "token": token, "name": "Scratch Mac"})
        env = dict(self.launch_env, SIMCTL_CHILD_ARCHIVECAP_E2E_PAIR=payload,
                   SIMCTL_CHILD_ARCHIVECAP_E2E_CABLE="1" if cable else "0")
        for attempt in range(3):
            (self.documents / "e2e-status.txt").unlink(missing_ok=True)
            self.sim("launch", self.device, self.bundle_id, env=env)
            status = until("iOS scratch pairing", lambda: self.read_documents("e2e-status.txt")).strip()
            if status == "paired":
                return
            if attempt == 2 or ("unreachable" not in status.lower() and "unavailable" not in status.lower()):
                raise RuntimeError(f"iOS pairing attempt {attempt + 1}: {status}")
            self.sim("terminate", self.device, self.bundle_id)

    def switch_to_cable(self, port, token):
        self.action("disconnect")
        self.sim("terminate", self.device, self.bundle_id)
        self.pair(port, token, cable=True)

    def switch_to_cloud(self, port):
        self.action("disconnect")
        self.sim("terminate", self.device, self.bundle_id)
        (self.documents / "e2e-status.txt").unlink(missing_ok=True)
        self.sim("launch", self.device, self.bundle_id,
                 env=dict(self.launch_env, SIMCTL_CHILD_ARCHIVECAP_CHAOS_DRIVE_PORT=str(port)))
        until("iOS scratch Cloud pairing", lambda: self.read_documents("e2e-status.txt") == "paired\n")

    def read_documents(self, name):
        path = self.documents / name
        return path.read_text() if path.exists() else ""

    def action(self, name):
        reply = self.documents / "chaos-reply"
        reply.unlink(missing_ok=True)
        pending = self.documents / "chaos-command.pending"
        pending.write_text(name)
        pending.replace(self.documents / "chaos-command")
        until(f"iOS {name} reply", reply.exists)
        return reply.read_text()

    def capture(self, fixture):
        shutil.copyfile(fixture, self.documents / "test_inject.jpg")
        reply = self.action("capture")
        if reply != "ok":
            raise RuntimeError(reply)

    def end(self):
        reply = self.action("end")
        if reply != "ok":
            raise RuntimeError(reply)

    def restart(self):
        self.sim("terminate", self.device, self.bundle_id)
        self.sim("launch", self.device, self.bundle_id, env=self.launch_env)

    def recovery_status(self):
        status = self.action("status")
        if "recovered" not in status.lower() or "review" not in status.lower():
            return None
        self.sim("io", self.device, "screenshot", self.root / "phone-recovery.png")
        return status

    def corrupt_queue(self):
        self.sim("terminate", self.device, self.bundle_id)
        (self.support / "capture-session.json").write_bytes(b"malformed")
        self.sim("launch", self.device, self.bundle_id, env=self.launch_env)

    def originals(self):
        return {digest(path.read_bytes()) for path in (self.support / "capture").glob("img_*.jpg")}

    def saved_identity(self, fingerprint):
        manifest = self.support / "capture-session.json"
        if not manifest.exists():
            return None
        for item in json.loads(manifest.read_bytes())["items"]:
            name = item["fileName"]
            if not re.fullmatch(r"img_[A-Za-z0-9_.-]+", name):
                raise RuntimeError("unexpected path in iOS's scratch queue")
            path = self.support / "capture" / name
            if path.exists() and digest(path.read_bytes()) == fingerprint:
                return item["groupId"], item["seq"]
        return None


def check_manifest(mac, fixtures, expected_ids, expected_segments, receipts=None):
    """Verify a bijection from independent shutter fixtures to durable manifest rows and JPEGs."""
    expected = {digest(fixture.read_bytes()) for fixture in fixtures}
    seen = set()
    groups = set()
    keys = set()
    referenced = set()
    completed_groups = set()
    for folder, rows, completed in mac.manifest():
        completed_groups.update(completed)
        paths = set()
        for row in rows:
            name = row["name"]
            if Path(name).name != name:
                raise RuntimeError("manifest contains a path instead of an image name")
            jpeg = folder / name
            if jpeg.is_symlink() or folder.is_symlink():
                raise RuntimeError("symlink in the scratch backup")
            fingerprint = digest(jpeg.read_bytes())
            identity = (row["groupId"], row["seq"])
            if fingerprint not in expected or fingerprint in seen or identity in keys or jpeg in paths:
                raise RuntimeError(f"unexpected or duplicate Mac receipt: {name}")
            if (row["type"] != "document" or expected_ids.get(fingerprint) != identity
                    or (receipts is not None and receipts.get(fingerprint) != {identity})):
                raise RuntimeError(f"wrong page identity or type on Mac: {name}")
            if identity[0] not in completed:
                raise RuntimeError(f"wrong document segment on Mac: {name}")
            seen.add(fingerprint)
            keys.add(identity)
            groups.add(identity[0])
            paths.add(jpeg)
            referenced.add(jpeg)
        if set(folder.glob("*.jpg")) != paths:
            raise RuntimeError("Mac backup JPEGs disagree with its durable manifest")
    if expected != seen:
        raise RuntimeError(f"{len(expected - seen)} captured fixture(s) missing from Mac")
    if set((mac.root / "backup").glob("*/*.jpg")) != referenced:
        raise RuntimeError("Mac backup contains unreferenced JPEGs outside the active roster")
    if len(groups) != expected_segments or completed_groups != groups:
        raise RuntimeError(f"Mac has {len(groups)} document groups; expected {expected_segments}")
    return len(seen)


def run_phone(root, seed, report, phone, scenario):
    token = "".join(secrets.choice(ALPHABET) for _ in range(32))
    randomizer = random.Random(seed)
    fixtures = sorted((HERE / "e2e-fixtures").glob("*.jpg"))
    if len(fixtures) < 3:
        raise RuntimeError("capture chaos needs three independent JPEG fixtures")
    randomizer.shuffle(fixtures)
    fixtures = fixtures[:3]
    kill_receiver = bool(randomizer.randrange(2))
    kill_phone_after_ack = bool(randomizer.randrange(2))
    phone_kill_phase = "after durable ack" if kill_phone_after_ack else "before durable ack"
    report(f"fixture order: {[f.name for f in fixtures]}")
    mac = Mac(root, token)
    relay = Relay(token, report)
    expected_ids = {}
    deny_manifest = root / "deny-manifest"
    wired = mac.wired() if isinstance(phone, IOS) and scenario == "cable" else nullcontext()
    with phone.start(), relay.start() as port, wired:
        with mac.start() as receiver:
            relay.target = mac.port
            if request(port, "GET", "/ping", {"Authorization": f"Bearer {token}"})[0] != 200:
                raise RuntimeError("scratch Wi-Fi proxy did not reach the Mac receiver")
            phone.pair(port, token)
            if scenario == "queue-damage":
                run_queue_damage(mac, phone, relay, fixtures[0], report)
                return
            if scenario in {"cable", "cloud"}:
                run_switch(mac, phone, relay, fixtures[0], port, scenario, report)
                return

            report(f"recovery schedule: phone kill {phone_kill_phase}; "
                   f"Mac restart: {kill_receiver or scenario == 'manifest-damage'}")
            # Disconnect during a real pending upload, then kill the phone before any ack.
            first = digest(fixtures[0].read_bytes())
            relay.drop = True
            phone.capture(fixtures[0])
            until("first photo's dropped request", lambda: first in relay.dropped)
            expected_ids[first] = until("first photo in the durable phone queue",
                                        lambda: phone.saved_identity(first))
            until("Mac heard that the phone is holding a page",
                  lambda: re.search(r"(?m)^LIVECAPTURE_PHONE_PENDING [1-9]", (root / "mac.log").read_text()))
            if complete_session(mac, relay) != 500:
                raise RuntimeError("Mac accepted session completion while the phone still held the only original")
            if kill_phone_after_ack:
                relay.drop = False
                until("first durable photo ack before phone kill", lambda: first in relay.receipts)
            phone.restart()
            until("original restored after phone process kill", lambda: first in phone.originals())
            report(f"network drop and phone process kill {phone_kill_phase} reached; original retained")
            relay.drop = False
            until("first durable photo ack", lambda: first in relay.receipts)
            phone.end()
            until("first segment completed", lambda: any(done for _, _, done in mac.manifest()))
            if scenario == "manifest-damage":
                until("phone retired the acknowledged original", lambda: first not in phone.originals())
                check_manifest(mac, fixtures[:1], expected_ids, 1, relay.receipts)
                damaged = mac.folder / "manifest.json"
            elif not kill_receiver:
                run_remaining(mac, phone, relay, fixtures, expected_ids, deny_manifest, report)
                return
            receiver.kill()
            receiver.wait(timeout=6)
        if scenario == "manifest-damage":
            damaged.with_suffix(".before-damage").write_bytes(damaged.read_bytes())
            damaged.write_bytes(b"malformed")
            time.sleep(1.2)   # The receiver names new backup directories at one-second resolution.
            report("damaged the Mac manifest after the phone's durable acknowledgment and retirement")
            with mac.start():
                relay.target = mac.port
                if mac.folder.name != damaged.parent.name:
                    # S-260: the grouping is lost with the manifest, so the Mac must not guess it. It passes
                    # only by reporting the old session for recovery with both files byte-identical.
                    old = list(damaged.parent.glob("*.jpg"))
                    intact = len(old) == 1 and digest(old[0].read_bytes()) == first
                    marker = f"LIVECAPTURE_DAMAGED_SESSION {damaged.parent.name}\n"
                    reported = marker in (root / "mac.log").read_text()
                    if not (intact and reported and damaged.read_bytes() == b"malformed"):
                        raise RuntimeError(f"Mac left the old document outside the active capture roster; "
                                           f"backup JPEG intact={intact}, reported={reported}, phone copy retired")
                    report("Mac reported the damaged session for recovery; original and damaged manifest intact")
                    return
                check_manifest(mac, fixtures[:1], expected_ids, 1, relay.receipts)
                report("Mac recovered the acknowledged document after manifest damage")
            return
        with mac.start():
            relay.target = mac.port
            check_manifest(mac, fixtures[:1], expected_ids, 1, relay.receipts)
            report("Mac process restart reached; first document recovered")
            run_remaining(mac, phone, relay, fixtures, expected_ids, deny_manifest, report)


def run_queue_damage(mac, phone, relay, fixture, report):
    fingerprint = digest(fixture.read_bytes())
    relay.drop = True
    phone.capture(fixture)
    until("photo saved locally before damaging the queue", lambda: phone.saved_identity(fingerprint))
    phone.corrupt_queue()
    status = until("visible photo recovery status after queue damage", phone.recovery_status)
    attempts = relay.photo_attempts.get(fingerprint, 0)
    relay.drop = False
    # Outlast one auto-retry interval so a falsely released photo can reach the Mac.
    time.sleep(12)
    if relay.photo_attempts.get(fingerprint, 0) != attempts:
        raise RuntimeError("phone attempted to send a recovered page before Review")
    if fingerprint not in phone.originals() or mac.manifest():
        raise RuntimeError("the damaged queue did not keep the only original on the phone")
    report(f"queue damage reached; original recoverable, status: {status}")


def run_switch(mac, phone, relay, fixture, port, route, report):
    fingerprint = digest(fixture.read_bytes())
    relay.drop = True
    phone.capture(fixture)
    identity = until("phone retained a page on Wi-Fi", lambda: phone.saved_identity(fingerprint))
    until("Wi-Fi upload dropped before re-pair", lambda: fingerprint in relay.dropped)
    # The Wi-Fi proxy stays blocked. Only the selected transport can now deliver the queued page.
    if route == "cable":
        phone.switch_to_cable(mac.port, relay.token)
    else:
        pending = mac.root / "cloud-port.pending"
        pending.write_text(str(port))
        pending.replace(mac.root / "start-cloud")
        until("Cloud receiver published its relay epoch", lambda: "_epoch.json" in relay.drive.published)
        phone.switch_to_cloud(port)
    until(f"page delivered after switching to {route}",
          lambda: any(rows for _, rows, _ in mac.manifest()))
    phone.end()
    until(f"segment delivered by {route}", lambda: any(done for _, _, done in mac.manifest()))
    check_manifest(mac, [fixture], {fingerprint: identity}, 1)
    if route == "cloud":
        receipt = f"{identity[0]}__{identity[1]}.receipt.json"
        until("Cloud durable receipt", lambda: receipt in relay.drive.published)
    until(f"Mac accepted completion after the {route} queue drained",
          lambda: complete_session(mac, relay) == 200)
    report(f"verified the queued Wi-Fi original reached the same document over {route}")


def complete_session(mac, relay):
    status, _ = request(mac.port, "POST", "/session/complete",
                        {"Authorization": f"Bearer {relay.token}"})
    return status


def run_remaining(mac, phone, relay, fixtures, expected_ids, deny_manifest, report):
    # Force the real receiver to decline its manifest write before acknowledgment.
    second = digest(fixtures[1].read_bytes())
    deny_manifest.touch(exist_ok=False)
    phone.capture(fixtures[1])
    until("Mac disk-write refusal", lambda: (second, 500) in relay.refused)
    expected_ids[second] = until("second photo in the durable phone queue",
                                 lambda: phone.saved_identity(second))
    if second in relay.receipts:
        raise RuntimeError("Mac acknowledged the source during the disk-write refusal")
    deny_manifest.unlink()
    until("photo retry after disk-write refusal", lambda: second in relay.receipts)
    phone.end()
    report("Mac manifest write refusal reached; original retained and retried")

    # Give a second page independent JPEG bytes, preserving a valid fixture via the JPEG comment marker.
    third = digest(fixtures[2].read_bytes())
    extra = mac.root / "second-page.jpg"
    data = fixtures[2].read_bytes()
    extra.write_bytes(data[:2] + b"\xff\xfe\x00\x07chaos" + data[2:])
    fourth = digest(extra.read_bytes())
    relay.replay = True
    relay.drop_photo = third
    phone.capture(fixtures[2])
    expected_ids[third] = until("third photo in the durable phone queue",
                                lambda: phone.saved_identity(third))
    until("earlier page blocked", lambda: third in relay.dropped)
    phone.capture(extra)
    until("later page delivered first", lambda: fourth in relay.receipts and fourth in relay.replayed)
    expected_ids[fourth] = until("second page in the durable phone queue",
                                 lambda: phone.saved_identity(fourth))
    if (expected_ids[third][0] != expected_ids[fourth][0]
            or expected_ids[third][1] >= expected_ids[fourth][1] or third in relay.receipts):
        raise RuntimeError("could not establish two ordered pages in the same phone document")
    relay.drop_photo = None
    until("third durable photo ack and duplicate ack",
          lambda: third in relay.receipts and third in relay.replayed)
    phone.end()
    until("three independently completed segments",
          lambda: sum(len(done) for _, _, done in mac.manifest()) == 3)
    until("Mac session completion after phone drain", lambda: complete_session(mac, relay) == 200)
    count = check_manifest(mac, [*fixtures, extra], expected_ids, 3, relay.receipts)
    report(f"verified {count} durable originals in three segments, including two received out of order")
    (mac.root / "refuse-trash").touch(exist_ok=False)
    trash_report = mac.root / "trash-report"
    until("Mac Trash refusal status", trash_report.is_file)
    result = trash_report.read_text()
    if not result.startswith("kept: ") or "Trash" not in result:
        raise RuntimeError(f"unexpected Mac Trash outcome: {result}")
    check_manifest(mac, [*fixtures, extra], expected_ids, 3, relay.receipts)
    report(f"Trash refusal reached; {result}")


def run_case(platform, seed, scenario, device):
    root = Path(tempfile.mkdtemp(prefix="ap-capture-chaos-", dir="/tmp")).resolve()
    token_pattern = re.compile(r"(?<![A-Z2-9])[A-Z2-9]{32}(?![A-Z2-9])")

    def report(message):
        line = token_pattern.sub("[REDACTED]", str(message))
        print(line, flush=True)
        with (root / "REPORT.txt").open("a") as log:
            log.write(f"{time.monotonic():.3f} {line}\n")

    report(f"platform={platform} seed={seed} scenario={scenario} artifacts={root}")
    try:
        phone = Android(root) if platform == "android" else IOS(root, device)
        run_phone(root, seed, report, phone, scenario)
    except SimulatorUnavailable as exc:
        report(f"BLOCKED: {exc}")
        return 2
    except (RuntimeError, OSError, ValueError, KeyError, subprocess.SubprocessError) as exc:
        report(f"FAIL: {exc}")
        return 1
    finally:
        (root / "ready.txt").unlink(missing_ok=True)
    report("PASS")
    return 0


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--seed", type=int, action="append", required=True)
    parser.add_argument("--phone", choices=("android", "ios"), default="android")
    parser.add_argument("--scenario", choices=("recovery", "queue-damage", "manifest-damage", "cable", "cloud"),
                        action="append")
    args = parser.parse_args()
    if os.environ.get("CODEX_SANDBOX"):
        parser.exit(3, "run the capture pilot outside the app-launch sandbox\n")
    if not APP.is_file() or not (APK if args.phone == "android" else IOS_APP).exists():
        parser.error("build the scratch Mac and selected phone Debug apps first")
    verdict = 0
    simulator = IOS.simulator() if args.phone == "ios" else nullcontext()
    try:
        with simulator as device:
            for seed in args.seed:
                for scenario in args.scenario or ["recovery"]:
                    result = run_case(args.phone, seed, scenario, device)
                    if result == 2:
                        return result
                    verdict |= result
    except (RuntimeError, OSError, ValueError, KeyError, subprocess.SubprocessError) as exc:
        print(f"FAIL: scratch simulator setup or cleanup: {exc}", file=sys.stderr)
        return 1
    return verdict


if __name__ == "__main__":
    sys.exit(main())
