# Apple Vision on handwritten Hausa Ajami

December 16, 2026 · N15 · *Infiraji 4*, northern Nigeria

Apple Vision returned Arabic-script letters on all 40 pages. It averaged
**26.51% character similarity** and **0.21% word F1**, with only five pages
showing any exact word overlap. Recognition and saving the observations took
6.37 seconds (0.16 seconds per page).

| Mac reader | Pages with text | Strict NES (95% interval) | Strict word F1 (95% interval) |
|---|---:|---:|---:|
| Apple Vision, automatic language | 40/40 | 26.51% (25.63%–27.45%) | 0.21% (0.04%–0.41%) |
| PaddleOCR-VL 1.6 bf16, MLX | 12/40 | 4.07% (2.05%–6.24%) | 0.00% (0.00%–0.00%) |

Vision scored higher in character similarity on all 40 paired pages, by an
average of 22.44 percentage points (95% interval 20.01–24.70). Its average
word F1 lead was 0.21 points (0.04–0.41), and the readers tied at zero on
35 pages. [Aggregate scores](ext-n15-apple-vision-20261216.json) ·
[Cached PaddleOCR run](ext-paddle-cached-mlx.md).

## Measurement card

- **Truth and selection.** All 40 frozen, full-page photographs of the
  handwritten Hausa Ajami work *Infiraji 4*, with the published manual ALTO
  transcriptions from Ajami HTR v2. All 40 image and 40 reference SHA-256
  digests matched before recognition and scoring. [Source and rights](README.md#n15--hausa-ajami-poetry).
- **Comparison.** Vision read each original 4,167 × 2,767 PNG in accurate mode
  with automatic language detection, language correction, and the default
  request revision on macOS 27.2.1 (26B131). The scorer joined text in Vision
  observation order. The cached PaddleOCR run used the same full pages with
  its native OCR prompt. Its 28 capped replies scored zero on both metrics.
  The Vision pass spent $0 in API fees and used zero Colab compute units.
- **Noise.** The intervals come from 10,000 resamples of pages or paired
  pages, using seed 52. Each reader has one observation per page. Vision
  timing excludes compilation and scoring.
- **Scope.** Strict NES measures normalized character edit similarity.
  Word F1 measures exact token overlap regardless of order. Arabic-script
  output alone gives little evidence of searchable Hausa. This draw covers
  one manuscript and one reading configuration.

For replay, load N15 with the [frozen-page loader](../../scripts/segbench/corpus/n7_sol.py),
pointing it at the retained pairs. Compile [the Vision helper](../../scripts/segbench/ocr_auto_boxes.swift)
and run its image/output TSV with automatic language detection under the Mac
heavy lock. Score the saved observations in their original order with the
[extension scorer](../../scripts/segbench/corpus/ext_vision_sweep.py). Pair by
source and page ID with the cached PaddleOCR scores, including capped pages.
The private cache retains the runner, timing and observations. Offline
scoring reproduced the report JSON byte for byte.
