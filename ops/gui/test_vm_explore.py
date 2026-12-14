"""Lightweight checks that never boot a VM or use the host screen."""
import hashlib
import importlib.util
import io
import json
import os
from pathlib import Path
import struct
import subprocess
import sys
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch

SPEC = importlib.util.spec_from_file_location("vm_explore", Path(__file__).with_name("vm-explore.py"))
vm = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(vm)


def action(kind, **fields):
    return {"kind": kind, "intent": "Exercise the named control", **fields}


class Actions(unittest.TestCase):
    def commands(self, kind, **fields):
        return vm.vnc_action(action(kind, **fields), (1024, 768))

    def test_click_buttons_and_timing(self):
        self.assertEqual(self.commands("click", x=15, y=27), ["move", "15", "27", "click", "1"])
        self.assertEqual(self.commands("right-click", x=15, y=27)[-2:], ["click", "3"])
        self.assertEqual(self.commands("double-click", x=15, y=27)[3:],
                         ["click", "1", "pause", "0.08", "click", "1"])

    def test_resize_holds_button_across_moves_and_releases_at_target(self):
        commands = self.commands("resize", x=400, y=400, to_x=240, to_y=320)
        self.assertEqual(commands[:5], ["move", "400", "400", "mousedown", "1"])
        self.assertEqual(commands[5:8], ["move", "380", "390"])
        self.assertEqual(commands[-5:], ["move", "240", "320", "mouseup", "1"])

    def test_key_and_literal_type(self):
        self.assertEqual(self.commands("key", key="alt-super-i"), ["key", "alt-super-i"])
        self.assertEqual(self.commands("key", key="super-bsp"), ["key", "super-bsp"])
        self.assertEqual(self.commands("type", text="click 3; 00002"), ["type", "click 3; 00002"])

    def test_unknown_actions_extras_wrong_coordinates_and_invalid_keys_are_refused(self):
        for event in (
            action("shell", command="open"),
            action("click", x=0, y=1, extra="draw"),
            action("click", x=True, y=0),
            action("click", x=1024, y=0),
            action("click", x=1, y=1, settle=30),
            action("resize", x=1, y=1, to_x=0, to_y=-1),
            action("key", key="super-unknown"),
            action("type", text="contains\na line break"),
            {"kind": "click", "x": 0, "y": 0},
            {"kind": []},
        ):
            with self.subTest(event=event), self.assertRaises(vm.RunError):
                vm.vnc_action(event, (1024, 768))

    def test_action_budget_and_no_automatic_replay(self):
        event = action("click", x=1, y=1)
        lines = ((json.dumps(event) + "\n") * 2).encode()
        with tempfile.TemporaryDirectory() as temp, tempfile.TemporaryFile() as input_file:
            run = vm.Exploration("reader", Path(temp))
            run.size = (1024, 768)
            input_file.write(lines)
            input_file.seek(0)
            with patch.object(vm.sys, "stdin", input_file), \
                    patch.object(run, "snapshot") as snapshot:
                with self.assertRaisesRegex(vm.RunError, "limit exceeded"):
                    run.interact(SimpleNamespace(limit=1, seconds=30))
                snapshot.assert_called_once()
            self.assertEqual(run.report["actions"], 1)
            self.assertEqual(len((run.out / "actions.jsonl").read_text().splitlines()), 1)

    def test_png_and_log_redaction(self):
        with tempfile.TemporaryDirectory() as temp:
            shot = Path(temp) / "guest.png"
            shot.write_bytes(vm.PNG + b"\0\0\0\rIHDR" + struct.pack(">II", 1024, 768))
            self.assertEqual(vm.png_size(shot), (1024, 768))
            shot.write_bytes(b"interrupted")
            with self.assertRaises(vm.RunError):
                vm.png_size(shot)
        self.assertEqual(vm.safe_log("VNC at vnc://:example@127.0.0.1:50001"),
                         "VNC at vnc://[redacted]")


class Integrity(unittest.TestCase):
    def manifest(self, root):
        result = subprocess.run([sys.executable, "-c", vm.MANIFEST, str(root)], capture_output=True, text=True)
        return result

    def test_manifest_covers_unicode_nested_pdfs_and_detects_mutation(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp).resolve()
            (root / "Box 2").mkdir()
            changed = root / "Box 2" / "Étude.PDF"
            changed.write_bytes(b"original")
            (root / "Missing.pdf").write_bytes(b"missing")
            (root / "tag.json").write_text("{}")
            before = vm.read_manifest(self.manifest(root).stdout)
            self.assertEqual(before["Box 2/Étude.PDF"], hashlib.sha256(b"original").hexdigest())

            changed.write_bytes(b"replacement")
            (root / "Missing.pdf").unlink()
            (root / "Added.pdf").write_bytes(b"added")
            after = vm.read_manifest(self.manifest(root).stdout)
            self.assertEqual(vm.compare(before, after), {
                "changed": ["Box 2/Étude.PDF"], "added": ["Added.pdf"], "missing": ["Missing.pdf"],
            })

    def test_manifest_fails_closed_on_empty_or_linked_tree(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp).resolve()
            self.assertNotEqual(self.manifest(root).returncode, 0)
            actual = root / "a.pdf"
            actual.write_bytes(b"local")
            link = root / "other"
            link.symlink_to(actual)
            self.assertIn("symlink", self.manifest(root).stderr)
            link.unlink()
            os.link(actual, root / "alias.pdf")
            self.assertIn("private regular file", self.manifest(root).stderr)


class Evidence(unittest.TestCase):
    def test_finish_exits_while_input_pipe_is_still_open(self):
        program = """
import resource, runpy, sys
from pathlib import Path
from types import SimpleNamespace

resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
vm = runpy.run_path(sys.argv[1])
run = vm['Exploration']('reader', Path(sys.argv[2]))
run.size = (1024, 768)
run.snapshot = lambda *args: None
run.interact(SimpleNamespace(limit=1, seconds=5))
assert run.report['actions'] == 1
"""
        requests = [action("key", key="esc"), {"kind": "finish"}]
        data = "".join(json.dumps(request) + "\n" for request in requests).encode()
        with tempfile.TemporaryDirectory() as temp, subprocess.Popen(
            [sys.executable, "-c", program, vm.__file__, temp], stdin=subprocess.PIPE, stderr=subprocess.PIPE,
        ) as process:
            try:
                process.stdin.write(data)
                process.stdin.flush()
                status = process.wait(timeout=10)
                self.assertEqual(status, 0, process.stderr.read().decode())
            finally:
                if process.poll() is None:
                    process.kill()

    def test_build_stages_writable_project_and_preserves_relative_inputs(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            repo, stage = root / "checkout", root / "guest"
            stage.mkdir()
            relative = Path("ArchiveReader/macOS/ArchiveReader.xcodeproj")
            (repo / relative).mkdir(parents=True)
            (repo / relative / "project.pbxproj").write_text("project")
            for directory in ("packages", "ArchiveReader/scripts", "ArchiveReader/macOS/Sources"):
                (repo / directory).mkdir()
            subprocess.run([sys.executable, "-c", vm.STAGE_PROJECT, str(repo), str(stage), str(relative)],
                           check=True)
            state = relative / "project.xcworkspace/xcshareddata/swiftpm"
            (stage / state).mkdir(parents=True)
            self.assertFalse((repo / state).exists())
            self.assertEqual((stage / relative / "project.pbxproj").read_text(), "project")
            for directory in ("packages", "ArchiveReader/scripts", "ArchiveReader/macOS/Sources"):
                self.assertEqual((stage / directory).resolve(), (repo / directory).resolve())

    def test_running_vm_is_never_attached_or_stopped(self):
        state = [{"Name": vm.VM, "Source": "local", "Running": True}]
        listed = subprocess.CompletedProcess([], 0, json.dumps(state), "")
        with tempfile.TemporaryDirectory() as temp:
            run = vm.Exploration("reader", Path(temp))
            with patch.object(vm, "shell", return_value=listed), patch.object(vm.subprocess, "Popen") as spawn:
                with self.assertRaisesRegex(vm.RunError, "stopped local scratch VM"):
                    run.boot()
                spawn.assert_not_called()
            self.assertIsNone(run.process)

    def test_guest_requires_its_own_completion_marker(self):
        def complete(_, name, script, **kwargs):
            self.assertEqual(name, vm.VM)
            self.assertIn("EXPLORE_test", script)
            return subprocess.CompletedProcess([], 1, "evidence\nEXPLORE_test 0\n", "")

        with patch.object(vm, "shell", side_effect=complete), patch.object(vm.secrets, "token_hex", return_value="test"):
            self.assertEqual(vm.guest("true"), "evidence")
        with patch.object(vm, "shell", return_value=subprocess.CompletedProcess([], 0, "truncated", "")):
            with self.assertRaisesRegex(vm.RunError, "truncated"):
                vm.guest("true")

    def test_hash_failure_still_harvests_and_stops(self):
        with tempfile.TemporaryDirectory() as temp:
            run = vm.Exploration("reader", Path(temp))
            run.before = {"x.pdf": "a" * 64}
            run.input = Path("/guest/working")
            run.crash_token = "crashmark-1-2-3"
            run.process = SimpleNamespace(poll=lambda: None)
            with patch.object(run, "manifest", return_value={"x.pdf": "b" * 64}), \
                    patch.object(run, "harvest") as harvest, patch.object(run, "stop") as stop, \
                    patch("sys.stderr", io.StringIO()):
                run.finish()
            harvest.assert_called_once()
            stop.assert_called_once()
            report = json.loads((run.out / "result.json").read_text())
            self.assertEqual(report["integrity"], "different")
            self.assertEqual(report["pdf_diff"]["changed"], ["x.pdf"])

    def test_crash_harvest_missing_copy_cannot_pass(self):
        result = subprocess.CompletedProcess([], 0, "status=0\napp reports:\n\nother reports:\nWindowServer.ips\n", "")
        with tempfile.TemporaryDirectory() as temp:
            run = vm.Exploration("reader", Path(temp))
            with patch.object(vm, "shell", return_value=result), self.assertRaisesRegex(vm.RunError, "incomplete"):
                run.harvest()

    def test_notes_prepare_hashes_embedded_reader_corpus_and_runs_prerun(self):
        with tempfile.TemporaryDirectory() as temp:
            run = vm.Exploration("notes", Path(temp))
            calls = []

            def fake_guest(script, timeout=60):
                calls.append(script)
                if script.startswith("mktemp -d"):
                    return "/Users/admin/ArchiveExplore.AbCdEf12"
                return ""

            manifest_paths = []

            def fake_manifest(path):
                manifest_paths.append(str(path))
                return {"doc.pdf": "a" * 64}

            with patch.object(vm, "guest", side_effect=fake_guest), \
                    patch.object(run, "manifest", side_effect=fake_manifest):
                run.prepare()

            self.assertEqual(str(run.launch_root), "/Users/admin/ArchiveExplore.AbCdEf12/working")
            self.assertEqual(str(run.input), "/Users/admin/ArchiveExplore.AbCdEf12/working/reader-corpus")
            self.assertEqual(manifest_paths, [
                "/Users/admin/ArchiveExplore.AbCdEf12/seed/reader-corpus",
                "/Users/admin/ArchiveExplore.AbCdEf12/working/reader-corpus",
            ])
            self.assertTrue(any("make-notes-fixture.sh" in c for c in calls))

            run.fields = {"procname": "ArchiveNotes", "prerun": 'rm -rf "$HOME/Library/Containers/com.archivelabapp.notebook"', "launchcmd": "true"}
            run.app_path = "/Users/admin/dd-notes/Build/Products/Debug/ArchiveNotes.app"
            calls.clear()
            with patch.object(vm, "guest", side_effect=fake_guest), \
                    patch.object(vm, "shell", return_value=subprocess.CompletedProcess([], 0, "crashmark-1-2", "")):
                run.launch()
            self.assertIn(run.fields["prerun"], calls)


if __name__ == "__main__":
    unittest.main()
