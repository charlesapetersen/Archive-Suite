"""Scope, destination refusal and estimate tests using synthetic data only."""

import json
from pathlib import Path
import sqlite3
import subprocess
import tempfile
import unittest
from unittest.mock import patch

from PIL import Image

from assemble import preflight_output
from convert import estimate, estimate_vision_fallback, measured_projection, model_need, pilot_scope, transcribe
from pages import (
    ASSEMBLY_SECONDS_PER_PAGE, CLASSIFY_TIMEOUT, NATIVE_TIMEOUT, classify_batch, load_vision_fallback,
    native, page_calls, prepare_vision_fallback, recheck_unknown,
)
import rolling
from inventory import label_kind, private_destination
from test_rolling import page


class ScopeTest(unittest.TestCase):
    def test_native_assembly_replays_the_exact_request_after_a_timeout(self):
        with tempfile.TemporaryDirectory() as directory:
            state = Path(directory).resolve()
            value = {"operationID": "unchanged", "root": str(state), "pages": [{}]}
            requests = []

            def run(command, *, capture_output, timeout):
                self.assertTrue(capture_output)
                self.assertEqual(timeout, ASSEMBLY_SECONDS_PER_PAGE)
                requests.append((command[-1], json.loads(command[-1].read_bytes())))
                if len(requests) == 1:
                    raise subprocess.TimeoutExpired(command, timeout)
                return subprocess.CompletedProcess(command, 0, stdout=b'{"physicalPages": 2}', stderr=b"")

            with patch("pages.subprocess.run", side_effect=run), patch("sys.stderr"):
                self.assertEqual(native("scratch", state, "assemble", value), {"physicalPages": 2})
            self.assertEqual(requests, [(requests[0][0], value)] * 2)
            self.assertEqual(list(state.iterdir()), [])

    def test_native_assembly_stops_after_two_timeouts(self):
        with tempfile.TemporaryDirectory() as directory:
            state = Path(directory).resolve()
            expired = subprocess.TimeoutExpired("scratch", NATIVE_TIMEOUT)
            with patch("pages.subprocess.run", side_effect=expired) as run, patch("sys.stderr"):
                with self.assertRaisesRegex(RuntimeError, "assemble timed out"):
                    native("scratch", state, "assemble", {"root": str(state), "pages": [{}] * 40})
            self.assertEqual(run.call_count, 2)
            self.assertEqual([call.kwargs["timeout"] for call in run.call_args_list], [NATIVE_TIMEOUT] * 2)
            self.assertEqual(list(state.iterdir()), [])

    def test_native_assembly_scales_timeout_for_very_large_books(self):
        with tempfile.TemporaryDirectory() as directory:
            state = Path(directory).resolve()
            seen = []

            def run(command, *, capture_output, timeout):
                seen.append(timeout)
                return subprocess.CompletedProcess(command, 0, stdout=b'{"physicalPages": 1330}', stderr=b"")

            with patch("pages.subprocess.run", side_effect=run):
                native("scratch", state, "assemble", {"root": str(state), "pages": [{}] * 665})
            self.assertEqual(seen, [665 * 12])

    def test_native_assembly_requires_revalidation_if_the_destination_changes(self):
        with tempfile.TemporaryDirectory() as directory:
            state = Path(directory).resolve()
            output = state / "output"
            output.mkdir()

            def run(command, *, capture_output, timeout):
                output.rename(state / "previous-output")
                output.mkdir()
                raise subprocess.TimeoutExpired(command, timeout)

            with patch("pages.subprocess.run", side_effect=run) as attempt:
                with self.assertRaisesRegex(RuntimeError, "directories changed"):
                    native("scratch", state, "assemble", {"root": str(output), "pages": [{}]})
            attempt.assert_called_once()

    def test_native_signal_is_reported_even_without_stderr(self):
        with tempfile.TemporaryDirectory() as directory:
            state = Path(directory).resolve()
            interrupted = subprocess.CompletedProcess(["scratch"], -9, stdout=b"", stderr=b"")
            with patch("pages.subprocess.run", return_value=interrupted) as run:
                with self.assertRaisesRegex(RuntimeError, "Processor assemble killed by signal 9"):
                    native("scratch", state, "assemble", {"root": str(state), "pages": [{}]})
            run.assert_called_once()
            self.assertIn("Processor assemble killed by signal 9", (state / "native-errors.log").read_text())

    def test_native_status_survives_an_unwritable_log(self):
        with tempfile.TemporaryDirectory() as directory:
            state = Path(directory).resolve()
            (state / "native-errors.log").mkdir()
            failed = subprocess.CompletedProcess(["scratch"], 1, stdout=b"", stderr=b"private detail")
            with patch("pages.subprocess.run", return_value=failed):
                with self.assertRaisesRegex(RuntimeError, "Processor assemble exited with status 1"):
                    native("scratch", state, "assemble", {"root": str(state), "pages": [{}]})

    def test_classification_uses_a_bounded_native_call(self):
        with tempfile.TemporaryDirectory() as directory:
            state = Path(directory).resolve()
            with patch("pages.subprocess.run", side_effect=subprocess.TimeoutExpired("scratch", CLASSIFY_TIMEOUT)) as run:
                with self.assertRaisesRegex(RuntimeError, "classify timed out"):
                    native("scratch", state, "classify", [])
            self.assertEqual(run.call_args.kwargs["timeout"], CLASSIFY_TIMEOUT)
            self.assertEqual(list(state.iterdir()), [])

    def test_page_lookup_closes_its_database_connection(self):
        with tempfile.TemporaryDirectory() as directory:
            state = Path(directory).resolve()
            with sqlite3.connect(state / "page-kinds.sqlite") as db:
                db.execute("CREATE TABLE pages (relative TEXT, page INTEGER, call TEXT)")
                db.execute("INSERT INTO pages VALUES ('synthetic.pdf', 0, '{}')")
            with patch("pages.sqlite3.connect", return_value=db):
                self.assertEqual(page_calls(state, {"relativePath": "synthetic.pdf", "pageCount": 1}), [{}])
            with self.assertRaisesRegex(sqlite3.ProgrammingError, "closed"):
                db.execute("SELECT * FROM pages")

    def test_classification_retries_only_unknown_pages_in_a_new_native_call(self):
        first = [dict(kind="unknown", clockwise=0), dict(kind="printed", clockwise=0)]
        second = [dict(kind="typewritten", clockwise=90)]
        with tempfile.TemporaryDirectory() as directory:
            state = Path(directory).resolve()
            batch = [({"tags": []}, name, 0, state / name) for name in ("a.pdf", "b.pdf")]
            with patch("pages.pixels", return_value=Image.new("RGB", (8, 4))), \
                 patch("pages.native", side_effect=[first, second]) as native:
                updated = classify_batch(batch, state, None)
        self.assertEqual([len(args.args[3]) for args in native.call_args_list], [2, 1])
        self.assertEqual([(call["kind"], call["clockwise"]) for _, _, call in updated],
                         [("typewritten", 90), ("printed", 0)])

    def test_recheck_keeps_the_original_call_and_refuses_to_change_read_pages(self):
        with tempfile.TemporaryDirectory() as directory:
            state = Path(directory).resolve()
            old = {"kind": "unknown", "route": "hard", "clockwise": 0}
            new = {"kind": "typewritten", "route": "routine", "clockwise": 0}
            with sqlite3.connect(state / "page-kinds.sqlite") as db:
                db.execute("CREATE TABLE pages (relative TEXT, page INTEGER, call TEXT, PRIMARY KEY (relative, page))")
                db.execute("INSERT INTO pages VALUES ('a.pdf', 0, ?)", (json.dumps(old),))
            manifest = {"entries": [{"relativePath": "a.pdf"}], "summary": {"pages": 1}}
            with patch("pages.verify_source", return_value=state / "a.pdf"), \
                 patch("pages.classify_batch", return_value=[("a.pdf", 0, new)]) as classify:
                self.assertEqual(recheck_unknown(manifest, state, None)["recovered"], 1)
                self.assertEqual(recheck_unknown(manifest, state, None)["retried"], 0)
                classify.assert_called_once()
            with sqlite3.connect(state / "page-kinds.sqlite") as db:
                self.assertEqual(json.loads(db.execute("SELECT call FROM pages").fetchone()[0]), new)
                self.assertEqual(json.loads(db.execute("SELECT previous FROM page_kind_rechecks").fetchone()[0]), old)
            (state / "usage.jsonl").write_text("prior synthetic runtime\n")
            with self.assertRaisesRegex(ValueError, "work starts"):
                recheck_unknown(manifest, state, None)

    def test_labels_require_reserved_names_or_a_finder_label(self):
        self.assertEqual(label_kind({"folder"}, None), "item")
        self.assertEqual(label_kind({"Box", "Folder"}, None), "ambiguous-label")
        self.assertEqual(label_kind({"Purple"}, None), "folder")
        self.assertEqual(label_kind(set(), "red"), "box")

    def test_state_never_resolves_through_a_source_alias(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            source = root / "OriginalSources"
            source.mkdir()
            alias = root / "Alias"
            alias.symlink_to(source, target_is_directory=True)
            for destination in (source, source / "state", root, alias / "state", root / "oRIGINALsOURCES/state"):
                with self.subTest(destination=destination), self.assertRaises(ValueError):
                    private_destination(destination, source)
            self.assertEqual(private_destination(root / "state", source), root / "state")

    def test_phase1_sends_only_items_that_need_a_date_or_label_to_the_model(self):
        def need(tags, item="document"):
            return model_need({"tags": tags, "colour": None, "itemType": item})
        self.assertIsNone(need(["1952"]))
        self.assertIsNone(need(["1952", "March"]))
        self.assertEqual(need([]), (None, True))
        self.assertEqual(need(["1950s"]), (None, False))
        self.assertEqual(need(["1952"], "folder"), ("folder", False))
        self.assertEqual(need([], "box"), ("box", True))

    def test_reprojection_counts_only_the_work_full_would_still_do(self):
        import hashlib
        from convert import remaining_work
        sha = {name: hashlib.sha256(name.encode()).hexdigest() for name in ("s1", "s2", "s3", "s4", "s5")}
        calls = {"F/e1.pdf": ("s1", "typewritten"), "F/e2.pdf": ("s2", "typewritten"), "F/e3.pdf": ("s3", "typewritten"),
                 "F/e4.pdf": ("s4", "typewritten"), "F/e5.pdf": ("s5", "broadsheet")}
        tags = {"F/e1.pdf": [], "F/e2.pdf": ["1952"], "F/e3.pdf": [], "F/e4.pdf": ["1950s"], "F/e5.pdf": ["1952"]}
        manifest = {"entries": [{"relativePath": path, "sha256": sha[calls[path][0]], "tags": tags[path], "colour": None,
                                 "itemType": "item", "pageCount": 1} for path in calls]}
        model = rolling.RUNTIME_ROUTES["routine"].model
        cluster = rolling.ColabTransport.cluster
        with tempfile.TemporaryDirectory() as directory:
            state = Path(directory).resolve()
            with rolling.private_file(state / "transcripts.jsonl") as handle:
                rolling.append_row(handle, {"sha256": sha["s1"], "text": "one", "route": "routine", "model": model,
                                            "cluster": cluster})
            with rolling.private_file(state / "failures.jsonl") as handle:
                # s2 timed out once and gets a retry; s3's reply would not parse, so the run files it unread.
                for key, reason in (("s2", "timeout"), ("s3", "unparsed")):
                    rolling.append_row(handle, {"sha256": sha[key], "route": "routine", "model": model,
                                                "cluster": cluster, "failed": reason})
            e1 = json.dumps([sha["s1"], "F/e1.pdf", "one", [["N1", ""]]], ensure_ascii=True)
            with rolling.private_file(state / "metadata.jsonl") as handle:
                rolling.append_row(handle, {"id": hashlib.sha256(e1.encode()).hexdigest(), "result": {}})
                rolling.append_row(handle, {"id": "f" * 64, "result": {}})  # a pilot item outside this manifest
            with patch("convert.page_calls", lambda state, entry: [{"sha256": sha[calls[entry["relativePath"]][0]],
                                                                     "kind": calls[entry["relativePath"]][1]}]):
                pending, items = remaining_work(manifest, state, {sha["s4"]: {"text": "four"}})
        # s1 is read, s3 is exhausted, s4 is Vision's; the broadsheet page is read whole on the hard route.
        self.assertEqual(pending, {"routine": 1, "hard": 1})
        # e1's request is journaled; e3 (undated) and e4 (decade only) still go to the model.
        self.assertEqual(items, 2)

    def test_probe_projection_uses_read_pages_a_margin_and_the_deadlines(self):
        import probe
        with tempfile.TemporaryDirectory() as directory:
            state = Path(directory).resolve()
            with rolling.private_file(state / "usage.jsonl") as ledger:
                rolling.append_row(ledger, {"session": "as-w49-" + "0" * 16, "route": "probe-l4", "count": 1})
                rolling.append_row(ledger, {"session": "as-w49-" + "0" * 16, "charge": 2.0, "elapsedSeconds": 1})
            measures = {"upload": {"seconds": 0, "pages": 1, "bytes": 1_000}, "setupSeconds": 600, "overheadSeconds": 0,
                        "routine": {"pages": 10, "ok": 5, "seconds": 10}, "hard": {"pages": 2, "ok": 2, "seconds": 4},
                        "metadata": {"items": 4, "seconds": 8}, "metadataStatus": {"ok": 4},
                        "agreement": {"routine": {"compared": 5}, "hard": {"compared": 2}}}
            journal = {"a" * 64: {"route": "routine", "cluster": rolling.ColabTransport.cluster}}
            result = probe.probe_projection(state, {"routes": {"routine": 3601, "hard": 0, "broadsheet": 1}}, 100,
                                            measures, journal)
        # Two seconds a read page (failed attempts are not reads); 3,600 routine pages are two 2,500-page
        # runtimes, then one hard and one metadata runtime, each paying the probe's setup.
        self.assertEqual(result["routes"]["routine"]["count"], 3600)
        self.assertEqual(result["routes"]["routine"]["runtimes"], 2)
        self.assertEqual(result["routes"]["routine"]["secondsPerUnit"], 2.0)
        self.assertEqual(result["routes"]["hard"]["count"], 1)
        seconds = 4 * 600 + 3600 * 2 + 1 * 2 + 100 * 2
        expected = 2.0 + probe.MARGIN * (seconds * 3.0 / 3600 + 4 * 0.02)
        self.assertAlmostEqual(result["projectedTotalCU"], round(expected, 3), places=3)
        self.assertTrue(result["deadlinesFit"])
        self.assertEqual(result["withinCap"], result["reserveFits"] and result["projectedTotalCU"] <= rolling.CAP)

    def test_projected_bill_and_clock_use_the_l4_metadata_route(self):
        projection = estimate({"routes": {"routine": 1800, "hard": 500, "broadsheet": 500},
                               "classifiedPages": 2800, "inventoryPages": 2800}, 1200)
        self.assertTrue(projection["complete"])
        # Each route's pages at its rate, all on an L4, with the 500 broadsheet pages read whole on the hard
        # route, and the 1,200 items at the metadata route's rate.
        routes = rolling.RUNTIME_ROUTES
        ocr_hours = 1800 / routes["routine"].pages_per_hour + 1000 / routes["hard"].pages_per_hour
        self.assertAlmostEqual(projection["ocrHours"], round(ocr_hours, 2))
        self.assertAlmostEqual(projection["ocrCU"], ocr_hours * rolling.ROUTES["routine"].units_per_hour, places=1)
        self.assertAlmostEqual(projection["l4MetadataTotalHours"],
                               round(ocr_hours + 1200 / routes["metadata-l4"].pages_per_hour, 2), places=1)
        self.assertNotIn("cpuMetadataTotalCU", projection)

    def test_vision_fallback_saves_only_the_projected_eligible_routine_reads(self):
        summary = {"routes": {"routine": 80, "hard": 20}, "classifiedPages": 100, "inventoryPages": 10000}
        observed = {"candidatePages": 50, "sampledPages": 40, "eligiblePages": 10}
        result = estimate_vision_fallback(summary, 7000, observed)
        estimate_without_vision = estimate(summary, 7000)
        self.assertEqual(result["projectedLocalPages"], 1250)
        routine = rolling.ROUTES["routine"]
        saved = round(1250 * routine.units_per_hour / routine.pages_per_hour, 2)
        self.assertEqual(result["nominalSavedCU"], saved)
        self.assertAlmostEqual(
            result["nominalL4FallbackTotalCU"], estimate_without_vision["l4MetadataTotalCU"] - saved)

    def test_vision_preparation_resumes_and_uses_the_strictest_duplicate_classification(self):
        with tempfile.TemporaryDirectory() as directory:
            state = Path(directory).resolve()
            with sqlite3.connect(state / "page-kinds.sqlite") as db:
                db.execute("CREATE TABLE pages (relative TEXT, page INTEGER, call TEXT)")
                db.executemany("INSERT INTO pages VALUES (?, 0, ?)", [
                    (relative, json.dumps(dict(sha256=sha * 64, kind=kind, route="routine", confidence=confidence)))
                    for relative, sha, kind, confidence in (
                        ("a.pdf", "a", "typewritten", 0.9),
                        ("b.pdf", "b", "typewritten", 0.9),
                        ("c.pdf", "b", "typewritten", 0.7),
                        ("d.pdf", "c", "typewritten", 0.9),
                        ("e.pdf", "c", "printed", 0.9),
                    )
                ])
            seen = []

            def read(_entries, _manifest, _state, _tool, candidates):
                seen.extend(relative for relative, _, _ in candidates)
                return ["synthetic typed OCR" if call["confidence"] >= 0.8 else None for _, _, call in candidates]

            with patch("pages.read_vision_candidates", side_effect=read):
                first = prepare_vision_fallback({"entries": []}, state, None, limit=1)
                self.assertEqual((first["candidateImages"], first["checkedImages"], first["complete"]), (2, 1, False))
                with self.assertRaisesRegex(ValueError, "incomplete"):
                    load_vision_fallback(state)
                finished = prepare_vision_fallback({"entries": []}, state, None)
                self.assertEqual((finished["eligibleImages"], finished["complete"]), (1, True))
                self.assertEqual(prepare_vision_fallback({"entries": []}, state, None), finished)
            self.assertEqual(seen, ["a.pdf", "c.pdf"])
            readings, remaining, digest = load_vision_fallback(state)
            self.assertEqual(set(readings), {"a" * 64})
            self.assertEqual(remaining, {"routine": 4})
            self.assertEqual(load_vision_fallback(state)[2], digest)

    def test_hybrid_ocr_reuses_local_text_without_building_its_cloud_image(self):
        def would_upload_local_image():
            self.fail("the local image was passed to cloud OCR")

        cloud = page(42, kind="printed")
        local = {**page(43), "image": would_upload_local_image}
        vision = {local["sha256"]: {"sha256": local["sha256"], "text": "synthetic Vision text",
                                    "route": "vision-fallback", "model": "Apple Vision", "cluster": "Mac"}}
        with tempfile.TemporaryDirectory() as directory:
            state = Path(directory) / "private"
            transport = rolling.LocalTransport(lambda *_: "synthetic cloud text")
            with patch("convert.upload_rows", return_value=[local, cloud]):
                results = transcribe({}, state, transport, cap=50, vision=vision)
                self.assertEqual(transcribe({}, state, transport, cap=50, vision=vision), results)
            self.assertEqual(results[local["sha256"]], vision[local["sha256"]])
            self.assertEqual(results[cloud["sha256"]]["text"], "synthetic cloud text")
            self.assertNotIn(local["sha256"], (state / "transcripts.jsonl").read_text())

    def test_pilot_keeps_whole_pdfs_and_rare_route(self):
        entries = [{"relativePath": f"{i:03}.pdf", "pageCount": 3 if i == 0 else 1,
                    "itemType": "item", "colour": None, "tags": ["Unread", "P10"]} for i in range(120)]
        def calls(_state, row):
            route, kind = ("broadsheet", "newspapers") if row["pageCount"] > 1 else ("routine", "printed")
            return [dict(route=route, kind=kind)] * row["pageCount"]
        with patch("convert.page_calls", side_effect=calls):
            scope = pilot_scope({"entries": entries}, None, 100)
        self.assertEqual(len(scope["entries"]), 100)
        self.assertEqual(sum(row["pageCount"] for row in scope["entries"]), 102)
        self.assertIn(entries[0], scope["entries"])


    def test_destination_is_refused_before_assembly_for_a_new_nonempty_output(self):
        with tempfile.TemporaryDirectory(dir="/tmp") as directory:
            root = Path(directory).resolve()
            output = root / "output"
            output.mkdir()
            (output / "existing").touch()
            manifest = {"pdfRoot": str(root / "source"), "jpegRoot": str(root / "jpeg"), "entries": [{}]}
            with self.assertRaisesRegex(ValueError, "empty dedicated output"):
                preflight_output(manifest, root / "state", output, scratch=True)

    def test_pilot_projection_credits_verified_reads_and_projects_all_full_metadata(self):
        with tempfile.TemporaryDirectory() as directory:
            state = Path(directory).resolve()
            with rolling.private_file(state / "usage.jsonl") as ledger:
                for index, (route, charge) in enumerate((("routine", 2), ("routine", 1), ("metadata-l4", 3))):
                    session = f"as-w49-{index:016x}"
                    rolling.append_row(ledger, {"session": session, "route": route, "count": 20})
                    rolling.append_row(ledger, {"session": session, "charge": charge, "elapsedSeconds": 3600})
            transcripts = {str(i): {"route": "routine"} for i in range(2)}
            model_fields = {str(i): {"route": rolling.RUNTIME_ROUTES["metadata-l4"].model} for i in range(4)}
            metrics = measured_projection(state, {"routes": {"routine": 10}}, 5, "metadata-l4",
                                          transcripts, model_fields)
            self.assertEqual(metrics["sampleCounts"], {"routine": 2, "metadata-l4": 4})
            self.assertAlmostEqual(metrics["projectedTotalCU"], 21.75)

    @patch.dict(rolling.PHASE1_FOLD, clear=True)
    def test_pilot_projection_charges_escalated_pages_to_the_hard_route(self):
        with tempfile.TemporaryDirectory() as directory:
            state = Path(directory).resolve()
            with rolling.private_file(state / "usage.jsonl") as ledger:
                for index, route in enumerate(("broadsheet", "hard", "metadata-l4")):
                    session = f"as-w49-{index:016x}"
                    rolling.append_row(ledger, {"session": session, "route": route, "count": 10})
                    rolling.append_row(ledger, {"session": session, "charge": 1,
                                                "elapsedSeconds": 100, "variableSeconds": 100})
            colab = rolling.ColabTransport.cluster
            with rolling.private_file(state / "failures.jsonl") as failures:
                rolling.append_row(failures, {"sha256": "e" * 64, "route": "broadsheet", "failed": "loop",
                                              "model": rolling.ROUTES["broadsheet"].model, "cluster": colab})
                rolling.append_row(failures, {"sha256": "f" * 64, "route": "broadsheet", "failed": "error",
                                              "model": rolling.ROUTES["broadsheet"].model, "cluster": colab})
            transcripts = {str(i): {"route": "broadsheet", "cluster": colab} for i in range(9)}
            transcripts["e" * 64] = {"route": "hard", "cluster": colab}
            fields = {str(i): {"route": rolling.RUNTIME_ROUTES["metadata-l4"].model} for i in range(10)}
            metrics = measured_projection(state, {"routes": {"broadsheet": 100, "hard": 0}}, 10, "metadata-l4",
                                          transcripts, fields)
        # One of ten broadsheet pages escalated, so ten of the 100 also need a hard read; a single transient
        # failure is a retry, not an escalation.
        self.assertEqual(metrics["escalations"], {"broadsheet": 1})
        # Both failed pages took broadsheet time too, so the route has 11 timing samples, not 9.
        self.assertAlmostEqual(metrics["projectedTotalCU"], 3 + 89 / 11 + 9 + 1, places=3)

    @patch.dict(rolling.PHASE1_FOLD, clear=True)
    def test_pilot_projection_times_a_route_whose_every_page_escalated(self):
        with tempfile.TemporaryDirectory() as directory:
            state = Path(directory).resolve()
            with rolling.private_file(state / "usage.jsonl") as ledger:
                for index, route in enumerate(("broadsheet", "hard", "metadata-l4")):
                    session = f"as-w49-{index:016x}"
                    rolling.append_row(ledger, {"session": session, "route": route, "count": 1})
                    rolling.append_row(ledger, {"session": session, "charge": 1,
                                                "elapsedSeconds": 100, "variableSeconds": 100})
            colab = rolling.ColabTransport.cluster
            with rolling.private_file(state / "failures.jsonl") as failures:
                rolling.append_row(failures, {"sha256": "e" * 64, "route": "broadsheet", "failed": "failed",
                                              "model": rolling.ROUTES["broadsheet"].model, "cluster": colab})
            transcripts = {"e" * 64: {"route": "hard", "cluster": colab}}
            fields = {"0": {"route": rolling.RUNTIME_ROUTES["metadata-l4"].model}}
            metrics = measured_projection(state, {"routes": {"broadsheet": 2, "hard": 0}}, 1, "metadata-l4",
                                          transcripts, fields)
        self.assertEqual(metrics["sampleCounts"]["broadsheet"], 1)
        self.assertEqual(metrics["escalations"], {"broadsheet": 1})
        # One more broadsheet attempt, and both broadsheet pages need a hard read (one already done).
        self.assertAlmostEqual(metrics["projectedTotalCU"], 3 + 1 + 1 + 1, places=3)

    def test_pilot_projection_counts_runtime_setup_once_per_future_batch(self):
        with tempfile.TemporaryDirectory() as directory:
            state = Path(directory).resolve()
            with rolling.private_file(state / "usage.jsonl") as ledger:
                for index, (route, work) in enumerate((("routine", 20), ("metadata-l4", 50))):
                    session = f"as-w49-{index:016x}"
                    rolling.append_row(ledger, {"session": session, "route": route, "count": 10})
                    rolling.append_row(ledger, {"session": session, "charge": 1,
                                                "elapsedSeconds": 100, "variableSeconds": work})
            transcripts = {str(i): {"route": "routine"} for i in range(10)}
            fields = {str(i): {"route": rolling.RUNTIME_ROUTES["metadata-l4"].model} for i in range(10)}
            metrics = measured_projection(state, {"routes": {"routine": 110}}, 20, "metadata-l4",
                                          transcripts, fields)
            self.assertEqual(metrics["projectedTotalCU"], 6.30)
            self.assertEqual(metrics["projectedRemainingHours"], 0.12)
