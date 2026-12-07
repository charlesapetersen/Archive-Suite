#!/usr/bin/env python3
"""Offline unit tests for `note_link_fresh_ref_builder.py` (Phase 6C independent pixel-only builder).

Uses ONLY synthetic PDFs and synthetic fixtures — NEVER opens, reads, or touches any real Zotero
or sealed-split PDF or metadata file.
"""
from __future__ import annotations

import ast
import hashlib
import json
from pathlib import Path
import sys
import tempfile
import unittest

from PIL import Image, ImageDraw

SCRIPT_DIR = Path(__file__).resolve().parent
if str(SCRIPT_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPT_DIR))

import note_link_exact_replay as exact_replay
import note_link_fresh_ref_builder as ref_builder


def _build_synthetic_pdf(
    path: Path,
    pages_spec: list[dict],
) -> Path:
    """Create a minimal valid multi-page PDF with exact MediaBox, CropBox, Rotate, and black rectangles."""
    objs: list[bytes] = []
    # 1: Catalog, 2: Pages
    objs.append(b"<< /Type /Catalog /Pages 2 0 R >>")
    page_obj_ids = [3 + 2 * i for i in range(len(pages_spec))]
    kids = " ".join(f"{pid} 0 R" for pid in page_obj_ids).encode("ascii")
    objs.append(b"<< /Type /Pages /Kids [" + kids + b"] /Count " + str(len(pages_spec)).encode("ascii") + b" >>")

    for i, spec in enumerate(pages_spec):
        media = spec["media"]
        crop = spec.get("crop", media)
        rot = int(spec.get("rotate", 0))
        content_id = 4 + 2 * i
        cmds = ["1 1 1 rg", f"{media[0]} {media[1]} {media[2] - media[0]} {media[3] - media[1]} re f", "0 0 0 rg"]
        for rect in spec.get("rects", []):
            x0, y0, x1, y1 = rect
            cmds.append(f"{x0} {y0} {x1 - x0} {y1 - y0} re f")
        stream = ("\n".join(cmds) + "\n").encode("ascii")
        page_dict = (
            f"<< /Type /Page /Parent 2 0 R /Resources << >> "
            f"/MediaBox [{media[0]} {media[1]} {media[2]} {media[3]}] "
            f"/CropBox [{crop[0]} {crop[1]} {crop[2]} {crop[3]}] "
            f"/Rotate {rot} /Contents {content_id} 0 R >>"
        ).encode("ascii")
        objs.append(page_dict)
        objs.append(b"<< /Length " + str(len(stream)).encode("ascii") + b" >>\nstream\n" + stream + b"endstream")

    out = bytearray(b"%PDF-1.4\n")
    offs = [0]
    for idx, body in enumerate(objs, start=1):
        offs.append(len(out))
        out += f"{idx} 0 obj\n".encode("ascii") + body + b"\nendobj\n"
    xref_pos = len(out)
    out += f"xref\n0 {len(objs) + 1}\n0000000000 65535 f \n".encode("ascii")
    for off in offs[1:]:
        out += f"{off:010d} 00000 n \n".encode("ascii")
    out += f"trailer\n<< /Size {len(objs) + 1} /Root 1 0 R >>\nstartxref\n{xref_pos}\n%%EOF\n".encode("ascii")
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(out)
    return path


def _glyph_stroke_rects(box: list[float]) -> list[list[float]]:
    """Return thin-stroke sub-rectangles forming a realistic glyph silhouette inside `box` (not a solid block)."""
    x0, y0, x1, y1 = box
    w, h = x1 - x0, y1 - y0
    t = max(0.9, min(w, h) * 0.20)
    # Draw an 'H'/'+' style cross-bar + outer frame strokes so bounding box is exact `box` with ~35% ink density
    return [
        [x0, y0, x0 + t, y1],
        [x1 - t, y0, x1, y1],
        [x0, y0 + 0.5 * (h - t), x1, y0 + 0.5 * (h + t)],
    ]


class GeometryAndPureRenderTests(unittest.TestCase):
    def test_cropbox_and_all_four_rotations_real_pdftoppm_roundtrip(self) -> None:
        media = [0, 0, 500, 700]
        crop = [36, 54, 436, 654]
        glyph_pdf = [180.0, 420.0, 188.0, 429.0]       # 8x9 pt marker
        note_pdf_0_180 = [80.0, 110.0, 320.0, 122.0]   # 240x12 pt horizontal note line for rot 0 / 180
        note_pdf_90_270 = [110.0, 120.0, 122.0, 360.0] # 12x240 pt in PDF -> 240x12 pt horizontal in rot 90 / 270

        with tempfile.TemporaryDirectory() as tmp_s:
            tmp = Path(tmp_s)
            pages_spec = []
            expected_notes = []
            for rot in (0, 90, 180, 270):
                n_pdf = note_pdf_90_270 if rot in (90, 270) else note_pdf_0_180
                expected_notes.append(n_pdf)
                pages_spec.append({
                    "media": media,
                    "crop": crop,
                    "rotate": rot,
                    "rects": _glyph_stroke_rects(glyph_pdf) + [n_pdf],
                })
            pdf = _build_synthetic_pdf(tmp / "rotations.pdf", pages_spec)
            geoms = ref_builder.load_pdf_geometries(pdf)
            self.assertEqual(len(geoms), 4)

            for page_idx, (rot, note_pdf) in enumerate(zip((0, 90, 180, 270), expected_notes)):
                self.assertEqual(geoms[page_idx]["bounds"], crop)
                self.assertEqual(geoms[page_idx]["rotation"], rot)
                png = ref_builder.render_pdf_page_png(pdf, page_idx, tmp / f"p{page_idx}.png", dpi=300)
                with Image.open(png) as im:
                    gray = im.convert("L")

                # Project expected PDF rects -> pixels -> tighten onto real rendered ink -> back to PDF!
                g_px_expected = ref_builder.pdf_to_pixel_box(glyph_pdf, gray.size, crop, rot)
                tight_g, g_reason = ref_builder.tighten_glyph_box_px(
                    [g_px_expected[0] - 6, g_px_expected[1] - 6, g_px_expected[2] + 6, g_px_expected[3] + 6],
                    gray,
                    dpi=300.0,
                )
                self.assertIsNotNone(tight_g, f"rot={rot} glyph tighten failed: {g_reason}")
                got_g_pdf = ref_builder.assert_roundtrip_geometry(tight_g, gray.size, crop, rot)
                g_err = max(abs(a - b) for a, b in zip(got_g_pdf, glyph_pdf))
                self.assertLess(g_err, 0.5, f"rot={rot} glyph PDF err={g_err:.3f}pt")

                n_px_expected = ref_builder.pdf_to_pixel_box(note_pdf, gray.size, crop, rot)
                tight_n, n_reason = ref_builder.verify_note_first_line_ink_box(
                    [n_px_expected[0] - 5, n_px_expected[1] - 5, n_px_expected[2] + 5, n_px_expected[3] + 5],
                    gray,
                    dpi=300.0,
                )
                self.assertIsNotNone(tight_n, f"rot={rot} note tighten failed: {n_reason}")
                got_n_pdf = ref_builder.assert_roundtrip_geometry(tight_n, gray.size, crop, rot)
                n_err = max(abs(a - b) for a, b in zip(got_n_pdf, note_pdf))
                self.assertLess(n_err, 0.5, f"rot={rot} note PDF err={n_err:.3f}pt")

    def test_independence_no_vision_abbyy_or_qwen_imports(self) -> None:
        src = (SCRIPT_DIR / "note_link_fresh_ref_builder.py").read_text(encoding="utf-8")
        tree = ast.parse(src)
        imported = set()
        for node in ast.walk(tree):
            if isinstance(node, ast.Import):
                for alias in node.names:
                    imported.add(alias.name.split(".")[0])
            elif isinstance(node, ast.ImportFrom) and node.module:
                imported.add(node.module.split(".")[0])
        forbidden = {"note_link_strip_compare", "Vision", "Quartz", "torch", "mlx", "mlx_vlm", "transformers"}
        self.assertEqual(imported & forbidden, set())


class OtsuInkTighteningTests(unittest.TestCase):
    def test_tighten_glyph_and_note_reject_blank_and_oversized(self) -> None:
        img = Image.new("L", (1200, 1600), 255)
        draw = ImageDraw.Draw(img)
        # Draw a realistic 2-digit superscript marker (~32x24 px = 7.7x5.8 pt at 300 DPI)
        draw.rectangle([300, 220, 312, 244], fill=20)
        draw.rectangle([318, 220, 332, 244], fill=20)
        # Draw a note first line (~600x34 px = 144x8.2 pt at 300 DPI)
        draw.rectangle([120, 1400, 720, 1434], fill=25)
        # Draw an oversized black block (~140x120 px = 33.6x28.8 pt > 18x14 pt)
        draw.rectangle([800, 400, 940, 520], fill=10)

        # Slightly padded & offset proposal around 2-digit glyph snaps tightly onto [300, 220, 333, 245]
        tight, _ = ref_builder.tighten_glyph_box_px([292, 212, 340, 252], img, dpi=300.0)
        self.assertIsNotNone(tight)
        self.assertLessEqual(abs(tight[0] - 300.0), 2.0)
        self.assertLessEqual(abs(tight[1] - 220.0), 2.0)
        self.assertLessEqual(abs(tight[2] - 333.0), 2.0)
        self.assertLessEqual(abs(tight[3] - 245.0), 2.0)

        # Blank whitespace is rejected
        blank_res, _ = ref_builder.tighten_glyph_box_px([50, 50, 90, 90], img, dpi=300.0)
        self.assertIsNone(blank_res)

        # Oversized ink block (>18x14pt) is rejected
        big_res, _ = ref_builder.tighten_glyph_box_px([795, 395, 945, 525], img, dpi=300.0)
        self.assertIsNone(big_res)

        # Note first line snaps cleanly
        note_box, reason = ref_builder.verify_note_first_line_ink_box([110, 1390, 735, 1445], img, dpi=300.0)
        self.assertIsNotNone(note_box, reason)
        self.assertLessEqual(abs(note_box[0] - 120.0), 2.0)
        self.assertLessEqual(abs(note_box[2] - 721.0), 2.0)


class DisjointnessAuditTests(unittest.TestCase):
    def _work(self, key: str, sha_char: str, title: str, **extra) -> dict:
        return {
            "attachment_key": key,
            "sha256": sha_char * 64,
            "title": title,
            "doi": extra.get("doi", ""),
            "isbn": extra.get("isbn", ""),
            "attachment_aliases": extra.get("attachment_aliases", []),
            "note_style": extra.get("note_style", "numeric_footnotes"),
            "layout": extra.get("layout", "1col"),
        }

    def test_clean_panel_passes_and_all_collision_layers_fail_loudly(self) -> None:
        train = [self._work("TR000001", "1", "Train Monograph Alpha", doi="10.1000/train1", isbn="9780123456786")]
        val = [self._work("VA000001", "2", "Validation Study Beta")]
        fresh = [self._work("FR000001", "a", "Fresh Unseen Book Gamma")]

        with tempfile.TemporaryDirectory() as tmp_s:
            tmp = Path(tmp_s)
            pdf_fr = tmp / "fr.pdf"
            pdf_fr.write_bytes(b"%PDF-1.4 fresh bytes")
            fresh[0]["sha256"] = ref_builder.file_sha256(pdf_fr)

            # Create distinct rendered images for existing vs fresh
            img_ex_dir = tmp / "existing_imgs"
            img_ex_dir.mkdir()
            im_ex = Image.new("RGB", (128, 128), (255, 255, 255))
            ImageDraw.Draw(im_ex).rectangle([10, 10, 50, 110], fill=(0, 0, 0))
            im_ex.save(img_ex_dir / "ex.png")

            im_fr = Image.new("RGB", (128, 128), (255, 255, 255))
            ImageDraw.Draw(im_fr).ellipse([20, 60, 115, 115], fill=(0, 0, 0))
            ImageDraw.Draw(im_fr).line([(0, 0), (127, 40)], fill=(0, 0, 0), width=6)
            fr_png = tmp / "fr_p0.png"
            im_fr.save(fr_png)

            # 0. Omitting diagnostic keys/works MUST fail closed (never silently return DISJOINT_OK)
            with self.assertRaisesRegex(ValueError, "requires non-empty diagnostic_works or diagnostic_keys"):
                ref_builder.verify_disjointness(
                    fresh,
                    train_works=train,
                    val_works=val,
                    fresh_pdf_map={"FR000001": pdf_fr},
                    fresh_rendered_pages={"FR000001": [fr_png]},
                    existing_image_dirs=[img_ex_dir],
                )

            res = ref_builder.verify_disjointness(
                fresh,
                train_works=train,
                val_works=val,
                diagnostic_keys=("DIAG0001",),
                fresh_pdf_map={"FR000001": pdf_fr},
                fresh_rendered_pages={"FR000001": [fr_png]},
                existing_image_dirs=[img_ex_dir],
            )
            self.assertEqual(res["status"], "DISJOINT_OK")
            self.assertEqual(res["collisions"]["total"], 0)

            # 1. Collision with diagnostic key
            bad_diag = [self._work("DIAG0001", "b", "Unique Title")]
            with self.assertRaisesRegex(ValueError, "Disjointness audit FAILED"):
                ref_builder.verify_disjointness(
                    bad_diag,
                    train_works=train,
                    val_works=val,
                    diagnostic_keys=("DIAG0001",),
                )

            # 2. Collision via DOI
            bad_doi = [self._work("FR000002", "c", "Completely Different Title", doi="10.1000/train1")]
            with self.assertRaisesRegex(ValueError, "doi"):
                ref_builder.verify_disjointness(
                    bad_doi,
                    train_works=train,
                    val_works=val,
                    diagnostic_keys=("DIAG0001",),
                )

            # 3. Collision via normalized title (error must redact plaintext title!)
            bad_title = [self._work("FR000003", "d", "The Validation Study Beta: Second Edition")]
            with self.assertRaises(ValueError) as ctx:
                ref_builder.verify_disjointness(
                    bad_title,
                    train_works=train,
                    val_works=val,
                    diagnostic_keys=("DIAG0001",),
                )
            self.assertIn("title", str(ctx.exception))
            self.assertNotIn("Validation Study Beta", str(ctx.exception))

            # 4. Collision via rendered page image SHA-256 / dHash
            dup_png = tmp / "dup_p0.png"
            im_ex.save(dup_png)
            with self.assertRaisesRegex(ValueError, "page_image_sha256"):
                ref_builder.verify_disjointness(
                    fresh,
                    train_works=train,
                    val_works=val,
                    diagnostic_keys=("DIAG0001",),
                    fresh_pdf_map={"FR000001": pdf_fr},
                    fresh_rendered_pages={"FR000001": [dup_png]},
                    existing_image_dirs=[img_ex_dir],
                )


class DeterministicSamplingTests(unittest.TestCase):
    def test_deterministic_hash_sampling_and_stratification(self) -> None:
        works = [
            {"attachment_key": f"FR00000{i}", "note_style": style, "layout": "1col"}
            for i, style in enumerate(
                [
                    "symbol_footnotes",
                    "mixed_notes",
                    "numeric_footnotes",
                    "numeric_footnotes",
                    "backmatter_endnotes",
                    "backmatter_endnotes",
                    "numeric_footnotes",
                    "no_notes_control",
                ],
                start=1,
            )
        ]
        counts = {w["attachment_key"]: 200 for w in works}
        plan1 = ref_builder.sample_panel_pages(works, counts, pages_per_note_work=20, pages_per_control_work=30, seed="s1")
        plan2 = ref_builder.sample_panel_pages(works, counts, pages_per_note_work=20, pages_per_control_work=30, seed="s1")
        self.assertEqual(plan1, plan2)
        self.assertEqual(plan1["control_work_pages"], 30)
        self.assertEqual(plan1["total_scored_pages"], 7 * 20 + 30)
        for entry in plan1["works"]:
            self.assertEqual(entry["scored_pages"], sorted(set(entry["scored_pages"])))
            self.assertEqual(set(entry["scored_pages"]) & set(entry["reserve_pages"]), set())
            if entry["note_style"] == "backmatter_endnotes":
                self.assertTrue(all(p < int(round(200 * 0.72)) for p in entry["scored_pages"]))


class DualModelConsensusAndFreezeTests(unittest.TestCase):
    def test_subscription_env_strips_paid_api_keys(self) -> None:
        fake = {
            "PATH": "/usr/bin",
            "OPENAI_API_KEY": "sk-test",
            "ANTHROPIC_API_KEY": "sk-ant-test",
            "GEMINI_API_KEY": "gm-test",
            "GOOGLE_API_KEY": "go-test",
            "OPENROUTER_API_KEY": "or-test",
            "HF_TOKEN": "hf-test",
        }
        cleaned = ref_builder._subscription_env(fake)
        for var in ref_builder.STRIPPED_API_ENV_VARS:
            self.assertNotIn(var, cleaned)
        self.assertEqual(cleaned["PATH"], "/usr/bin")

    def test_dual_model_consensus_annotation_audit_sheets_and_exact_replay_freeze(self) -> None:
        # Build a real 3-page synthetic PDF:
        # Page 0: same-page footnote (glyph '*' at top -> note first line at bottom of page 0)
        # Page 1: backmatter endnote (glyph '12' on page 1 -> note first line on page 2) + control check
        # Page 2: endnote destination page (plus tested as a control page with 0 body callouts!)
        media = [0, 0, 500, 700]
        crop = [20, 20, 480, 680]
        p0_glyph = [220.0, 540.0, 227.0, 548.0]   # 7x8 pt
        p0_note = [70.0, 70.0, 380.0, 82.0]       # 310x12 pt
        p1_glyph = [250.0, 460.0, 260.0, 468.0]   # 10x8 pt
        p2_note = [65.0, 560.0, 390.0, 572.0]     # 325x12 pt

        with tempfile.TemporaryDirectory() as tmp_s:
            tmp = Path(tmp_s)
            pdf = _build_synthetic_pdf(
                tmp / "book.pdf",
                [
                    {"media": media, "crop": crop, "rotate": 0, "rects": _glyph_stroke_rects(p0_glyph) + [p0_note]},
                    {"media": media, "crop": crop, "rotate": 0, "rects": _glyph_stroke_rects(p1_glyph)},
                    {"media": media, "crop": crop, "rotate": 0, "rects": [p2_note]},
                ],
            )
            geoms = ref_builder.load_pdf_geometries(pdf)

            # Pre-compute pixel boxes at 300 DPI so mocked agy/codex return slightly jittered pixel proposals
            p0_png = ref_builder.render_pdf_page_png(pdf, 0, tmp / "probe0.png", dpi=300)
            with Image.open(p0_png) as _im0:
                p0_sz = _im0.size
            p0_g_px = ref_builder.pdf_to_pixel_box(p0_glyph, p0_sz, crop, 0)
            p0_n_px = ref_builder.pdf_to_pixel_box(p0_note, p0_sz, crop, 0)
            p1_g_px = ref_builder.pdf_to_pixel_box(p1_glyph, p0_sz, crop, 0)
            p2_n_px = ref_builder.pdf_to_pixel_box(p2_note, p0_sz, crop, 0)

            call_counts = {"agy": 0, "codex": 0}

            def _mock_runner(teacher: str, jitter: float):
                def _run(ruler_png, full_size, band_bounds, *, page_index, **kwargs):
                    call_counts[teacher] += 1
                    _bx0, by0, _bx1, by1 = band_bounds
                    items = []
                    if page_index == 0:
                        if by0 <= 0.5 * (p0_g_px[1] + p0_g_px[3]) <= by1:
                            items.append({
                                "label": "*",
                                "glyph_bbox_px": [p0_g_px[0] + jitter, p0_g_px[1] - jitter, p0_g_px[2] + jitter, p0_g_px[3] - jitter],
                                "target": 0,
                                "note_first_line_bbox_px": [p0_n_px[0] - 4, p0_n_px[1] - 3, p0_n_px[2] + 4, p0_n_px[3] + 3],
                            })
                    elif page_index == 1:
                        if by0 <= 0.5 * (p1_g_px[1] + p1_g_px[3]) <= by1:
                            items.append({
                                "label": "12",
                                "glyph_bbox_px": [p1_g_px[0] - jitter, p1_g_px[1] + jitter, p1_g_px[2] - jitter, p1_g_px[3] + jitter],
                                "target": 2,
                                "note_first_line_bbox_px": [p2_n_px[0] - 3, p2_n_px[1] - 3, p2_n_px[2] + 3, p2_n_px[3] + 3],
                            })
                    # page 2 returns [] (control page)
                    return {"teacher": teacher, "model": "mock", "ok": True, "items": items, "raw_text": "[]", "error": None}
                return _run

            ann_dir = tmp / "ann"
            draft = ref_builder.annotate_book_pages(
                pdf,
                "FR000001",
                [0, 1, 2],
                ann_dir,
                target_pages_by_source={1: [2]},
                num_bands=2,
                workers=1,
                agy_runner=_mock_runner("agy", +3.0),
                codex_runner=_mock_runner("codex", -3.0),
            )
            self.assertEqual(draft["scored_pages"], [0, 1, 2])
            self.assertEqual(draft["pending_adjudication_pages"], [])
            self.assertEqual(len(draft["references"]), 2)
            self.assertEqual(draft["status_counts"], {"agreed": 2, "agreed_control": 1})

            # Verify resumable cache hits on re-run (0 new teacher calls!)
            prev_calls = dict(call_counts)
            draft2 = ref_builder.annotate_book_pages(
                pdf,
                "FR000001",
                [0, 1, 2],
                ann_dir,
                target_pages_by_source={1: [2]},
                num_bands=2,
                workers=1,
                agy_runner=_mock_runner("agy", +3.0),
                codex_runner=_mock_runner("codex", -3.0),
            )
            self.assertEqual(call_counts, prev_calls)
            self.assertEqual(len(draft2["references"]), 2)

            # Disagreement MUST NEVER be auto-accepted (test count mismatch + target mismatch)
            gray0 = Image.open(ann_dir / "pages/FR000001_p0000.png").convert("L")
            gray2 = Image.open(ann_dir / "pages/FR000001_p0002.png").convert("L")
            dis_count = ref_builder.reconcile_page_references(
                0,
                [{"label": "*", "glyph_bbox_px": p0_g_px, "target": 0, "note_first_line_bbox_px": p0_n_px}],
                [],
                source_gray=gray0,
                target_grays={0: gray0},
                pdf_pages=geoms,
            )
            self.assertEqual(dis_count["status"], "needs_adjudication")
            self.assertEqual(dis_count["references"], [])

            dis_target = ref_builder.reconcile_page_references(
                0,
                [{"label": "*", "glyph_bbox_px": p0_g_px, "target": 0, "note_first_line_bbox_px": p0_n_px}],
                [{"label": "*", "glyph_bbox_px": p0_g_px, "target": 2, "note_first_line_bbox_px": p2_n_px}],
                source_gray=gray0,
                target_grays={0: gray0, 2: gray2},
                pdf_pages=geoms,
            )
            self.assertEqual(dis_target["status"], "needs_adjudication")

            # Render visual audit contact sheets (references + controls + adjudication)
            sheets = ref_builder.render_reference_audit_sheets(
                draft["references"],
                draft["scored_pages"],
                ann_dir / "pages",
                "FR000001",
                geoms,
                tmp / "audit_sheets",
                disagreements=[{
                    "page": 0,
                    "reason": "test_disagreement",
                    "agy_proposals": [{"label": "*", "glyph_bbox_px": p0_g_px, "target": 0}],
                    "codex_proposals": [],
                }],
            )
            self.assertEqual(len(sheets["reference_sheets"]), 1)
            self.assertEqual(len(sheets["control_sheets"]), 1)
            self.assertEqual(len(sheets["adjudication_sheets"]), 1)
            for group in sheets.values():
                for sp in group:
                    self.assertTrue(sp.is_file() and sp.stat().st_size > 1000)

            # Freeze reference and verify full end-to-end compatibility with note_link_exact_replay!
            freeze_dir = tmp / "frozen"
            manifest = ref_builder.validate_and_freeze_reference(
                "FR000001",
                draft["scored_pages"],
                draft["references"],
                geoms,
                freeze_dir,
                pdf_sha256=ref_builder.file_sha256(pdf),
                allow_in_repo=False,
            )
            self.assertEqual(manifest["replay_self_check"], "PASS")
            self.assertEqual(manifest["scored_pages_count"], 3)
            self.assertEqual(manifest["control_pages_count"], 1)
            self.assertEqual(manifest["references_count"], 2)
            self.assertEqual(manifest["symbol_counts"], {"*": 1})
            self.assertEqual(manifest["oracle_strict_box_exact"], 2)
            self.assertEqual(manifest["oracle_strict_box_wrong"], 0)

            ref_path = freeze_dir / manifest["reference_file"]
            self.assertEqual(hashlib.sha256(ref_path.read_bytes()).hexdigest(), manifest["reference_sha256"])

            # Real qpdf scratch PDF link write + reopen + exact_replay.score(..., strict_box=True)!
            pdf_obj = exact_replay.PDF(pdf)
            ref_doc = json.loads(ref_path.read_text(encoding="utf-8"))
            oracle_matches = [
                {
                    "source": r["page"],
                    "target": r["target"],
                    "marker_pdf": exact_replay.xywh(r["glyph"]),
                    "note_pdf": exact_replay.xywh(r["note"]),
                }
                for r in ref_doc["references"]
            ]
            links = exact_replay.annotations(oracle_matches, pdf_obj.pages)
            reopened = pdf_obj.write_scratch(links, tmp / "reopen.pdf")
            scored = exact_replay.score(reopened, ref_doc, pdf_obj.pages, strict_box=True)
            self.assertEqual(scored["counts"]["exact"], 2)
            self.assertEqual(scored["counts"]["wrong"], 0)
            self.assertEqual(scored["counts"]["controls"], 1)

            # Refusing to freeze inside Git repository when allow_in_repo=False
            with self.assertRaisesRegex(ValueError, "Git repository"):
                ref_builder.validate_and_freeze_reference(
                    "FR000001",
                    draft["scored_pages"],
                    draft["references"],
                    geoms,
                    SCRIPT_DIR / "_forbidden_in_repo_out",
                    allow_in_repo=False,
                )


if __name__ == "__main__":
    unittest.main()
