# Cached OCR on the third batch of rebuilt print draws

On December 16, 2026, 387 saved replies were rescored on 153 pages.
All four rebuilt draws meet the 20-page minimum. The
[draw audit](gt-audit.md#batch-3-rebuilt-draws) records the source exclusions.
The Meiji vertical-print comparison (N7) stays withdrawn pending a new
independent draw.

On these Korean pages the same cached Sol outputs reach 73.64% character
similarity (NES) and 91.91% word F1. NES is sensitive to reading order.
Word F1 measures word overlap regardless of order. PaddleOCR hit the
output cap on 18 of 37 Persian pages and 23 of 40 Korean pages. These
replies contribute zero to both scores.

| Draw | Reader | Setting | With text | Strict NES (95% interval) | Strict word F1 |
|---|---|---|---:|---:|---:|
| N8 | GPT-6.2 Sol (Codex subscription) | Panel prompt, low effort | 37/37 | 87.28% (82.34%–90.63%) | 80.21% |
| N8 | PaddleOCR-VL 1.6 bf16 (Mac, MLX) | Card prompt OCR:, temperature 0 | 19/37 | 35.91% (23.76%–48.10%) | 20.05% |
| N8 | Apple Vision | Automatic language (macOS 27.2.1) | 37/37 | 55.06% (46.54%–63.30%) | 16.62% |
| N9 | GPT-6.2 Sol (Codex subscription) | Panel prompt, low effort | 40/40 | 73.64% (69.40%–78.05%) | 91.91% |
| N9 | PaddleOCR-VL 1.6 bf16 (Mac, MLX) | Card prompt OCR:, temperature 0 | 17/40 | 30.76% (19.33%–42.64%) | 34.76% |
| N9 | Apple Vision | Automatic language (macOS 27.2.1) | 33/40 | 2.06% (1.38%–2.74%) | 8.60% |
| N9 | Apple Vision | Korean ko-KR (macOS 27.2.1) | 34/40 | 2.18% (1.50%–2.87%) | 9.00% |
| N16 | GPT-6.2 Sol (Codex subscription) | Panel prompt, low effort | 40/40 | 90.09% (88.51%–91.53%) | 81.69% |
| N16 | Apple Vision | Automatic language (macOS 27.2.1) | 38/40 | 7.45% (5.83%–9.06%) | 0.00% |
| N20 | GPT-6.2 Sol (Codex subscription) | Panel prompt, low effort | 36/36 | 63.90% (54.32%–73.45%) | 77.58% |

## Measurement card

- **Ground-truth tier (2026-12-17 Hybrid rule).** N16 (Armenian Wikisource, 5 validated and 35 proofread) and N20 (Tamil Wikisource, 36 mixed proofread/validated leaves) are **Tier 2** (`external-human-unreviewed`); N8 and N9 are **Tier 1** (`external-human-verified`, level-4 validated).
- **Truth.** Publisher revisions from the Persian, Korean, Armenian and
  Tamil Wikisource editions. Human proofreaders validated or proofread each
  retained leaf. A deterministic renderer produces the text from those
  revisions. The [reconstruction](README.md#third-batch-of-rebuilt-print-draws)
  identifies the inputs and rules.
- **Selection.** The historical image IDs provide the candidate sets.
  Exclusions follow the provenance of the references. The 153 rebuilt
  images match their historical hashes. Routes appear only with complete
  receipt coverage for a draw.
- **Comparison.** The extension-v1 scorer uses each route's saved whole-scan
  outputs. Sol receipts pin the image and prompt. Vision jobs record the
  source path whose bytes match the frozen image. The PaddleOCR collector
  verified the input hash before inference and keyed the receipt by source
  and page. Capped and empty replies score zero.
- **Noise.** The intervals use 10,000 page bootstrap resamples within each
  draw (seed 52). Two independent staging runs produced the same manifest
  and [score data](ext-clean-print-b3.json). Each page has one saved
  inference attempt per route, so this does not measure repeat-run variance.
- **Scope.** Editions, page conventions and available routes differ across
  draws. The rebuilt references sometimes omit page furniture returned by
  a reader. Undisclosed training exposure is unknown. This replay spent $0
  and ran no new OCR.
