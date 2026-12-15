# PaddleOCR-VL 1.6 on historical Greek and Hebrew print

December 14, 2026 PT · Apple Silicon Mac, MLX bf16 · Offline scoring of `wave3a-l4` and `wave2b-l4` replies

On polytonic Greek print, PaddleOCR-VL finished every page and reached 88.46% strict character similarity.
Word F1 was 60.13%, so the reading still requires correction. On Hebrew print, 34 of 40 pages
hit the output limit. The six finished pages averaged 26.84% NES. Across all 40 pages, strict NES was 4.03%.

| Stratum | Finished | Capped | Strict NES (95% interval) | Strict word F1 (95% interval) | Median seconds, all pages | MLX peak GiB |
|---|---:|---:|---:|---:|---:|---:|
| E8 · Polytonic Greek print | 40/40 | 0 | 88.46% (85.47–90.32) | 60.13% (55.53–63.98) | 7.87 | 2.60 |
| E9 · Hebrew print | 6/40 | 34 | 4.03% (0.42–8.97) | 2.86% (0.00–7.34) | 82.74 | 2.86 |

NES is normalized edit similarity. Word F1 compares token counts. Both are averages over all
frozen pages, assigning zero to capped, empty, or errored replies. Neither stratum had an empty
or errored reply. The cache identifies output-cap failures but does not establish how many were
repetition loops. Summed cached inference times were 5.81 minutes for E8 and 50.51 for E9.
Reading and scoring this cache cost $0 and used zero Colab compute units.

## Measurement card

- **Truth.** The [extension manifest](manifest-ext-v1.jsonl) records the independently published
  transcriptions, source editions, and digests for the two Greek editions and nine Hebrew editions.
  Neither PaddleOCR nor another scored reader wrote these references. All 120 unique cached input
  image and truth SHA-256 pairs matched the manifest for E8, E9, and N9.
- **Selection.** Both complete 80-page packs were checked by frozen page identity before scoring.
  `wave3a-l4` contains E8 and E9, and `wave2b-l4` contains E9 and N9. Both use the same 40 E9
  pages and cache entries. All 40 N9 per-page NES and word F1 scores reproduced the
  [published wave4a result](ext-wave4a-paddleocr-vl-mlx-20261214.md). The aggregate file adds one row
  each for E8 and E9.
- **Comparison.** Full-page cached execution of [the Mac route](../../scripts/segbench/ocr_mac_local.py),
  using `PaddlePaddle/PaddleOCR-VL-1.6` at `c5630abae1d940eafe0697512a0325494b02ab42`,
  `mlx-vlm 0.7.4`, `OCR:`, 8,192 tokens, temperature zero, thinking disabled, and plain-text
  reduction. To reproduce the cache replay, use `ext_vision_sweep.load_verified_pages(["E8", "E9", "N9"])`
  to check the frozen input files, match the route's cache by `<stratum>__<image.stem>.json`,
  verify the saved route, revision and finish metadata, and pass the parsed text for successful
  stops and an empty reading otherwise to `ocr_panel_score.score(truth, text, "extension-v1")`.
  Aggregate by stratum with failures set to zero. The [aggregate JSON](ext-wave3a-paddleocr-vl-mlx-20261214.json)
  feeds both benchmark views. The owner 96 Mac run and the frozen public 895 Sherlock run were measured separately.
  [Mac OCR panel](../ocr-mac-local-hw.md) · [frozen public panel](new-open-sherlock-20261024.md)
- **Noise.** Forty pages per stratum, with percentile 95% intervals from 10,000 page-level
  bootstrap draws (seed 52, same helper as the [Vision sweep](../../scripts/segbench/corpus/ext_vision_sweep.py)).
  Two offline scoring passes produced byte-identical aggregate JSON. Inference was not rerun.
  These intervals concern pages in these editions. No paired claim or inference rerun floor was estimated.
- **Scope.** Full-page OCR only. The results do not measure cropped Hebrew columns, correct handling
  of marginalia as a separate output, or performance on other script periods or hands.
  Exposure to the source editions in PaddleOCR's training is unknown.

The scan bytes, transcriptions, and raw model responses remain in the private benchmark cache.
