# Writer over PP-OCRv6 det lines on the 40 typed pages (`W46.place-print-pp-lines`)

Paired comparison of the shipped `SearchableWriter` (`place_geom_writer`) placing readings onto **PP-OCRv6 det** line boxes (`place-truth-lines/lines/ppocrv6`, 40 typed pages) vs. **Apple Vision `.accurate`** lines (`place-print/vision/accurate`), scored on **both folded and unfolded** truth lines via `place_functional` (PDFKit line-drag pass rate and Find recall, paired page bootstrap 2,000 draws, seed 46).

> **Writer note (2026-12-04):** Measured against the shipped `Helvetica` `SearchableWriter` (`place_geom_writer`). If the fixed-pitch glyphless `Tz` writer measured in `W49.proc-glyphless-font-measure` is adopted, re-run this script against that writer.

## Results (40 typed pages, folded vs. unfolded truth)

| reading | truth | n | Vision line pass | PP-OCRv6 det line pass | Δ line pass (PP − Vis, 95% CI) | Vision Find | PP-OCRv6 Find | Δ Find (95% CI) |
|---|---|---:|---:|---:|---|---:|---:|---|
| `truth` | folded | 40 | 58.19% | 25.41% | -32.78 (-45.45 to -20.43) | 93.08% | 98.52% | +5.44 (+1.44 to +10.13) |
| `truth` | unfolded | 40 | 56.62% | 25.39% | -31.23 (-43.82 to -19.17) | 93.08% | 98.52% | +5.44 (+1.44 to +10.13) |
| `qwen3.6-27b` | folded | 39 | 57.88% | 22.98% | -34.90 (-47.25 to -22.35) | 93.34% | 98.74% | +5.39 (+1.78 to +9.76) |
| `qwen3.6-27b` | unfolded | 39 | 56.64% | 22.83% | -33.81 (-46.07 to -21.40) | 93.34% | 98.74% | +5.39 (+1.78 to +9.76) |

**Verdict:** Keep Apple Vision `.accurate` lines for typed/printed placement. Geometry-only PP-OCRv6 det lines gain +5.4 pts on Find recall (because proportional placement drops fewer unanchored words than `alignedReading`), but lose **−31.2 to −34.9 pts** on PDFKit line-drag pass rate across both folded and unfolded truth.

## Local 16 GB max-side probe

- Local PP-OCRv6 / ONNX runtime available: `False` — Neither paddleocr nor rapidocr_onnxruntime is installed in the local offline uv/python environment; the 40 typed pages' PP-OCRv6 det polygons come from the pinned FarmShare cache (place-truth-lines/lines/ppocrv6, 2400 px ceiling). Peak Mac 16 GB max-side sweep requires a local PaddleOCR/ONNX runtime install.

## Measurement card

- **Truth.** The 40 typed pages of the frozen placement truth (`place_truth`), evaluated both folded (`place_geom.fold_lines` with owner rulings) and unfolded.
- **Selection.** All 40 typed pages with cached PP-OCRv6 det polygons (`place-truth-lines/lines/ppocrv6`) and Vision `.accurate` lines; no page chosen by score.
- **Comparison.** Same `place_geom_writer` PDF writer, same `place_functional` PDFKit drag/Find scorer, same readings (`truth`, `qwen3.6-27b`, `gemini3.7-flash-gw`), paired page bootstrap (2,000 draws, seed 46).
- **Scope.** Mac-local, `$0`, zero network calls, zero new model inference.
