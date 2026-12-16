# Apple Vision on the Ål parish register

December 16, 2026 · L15 · Danish handwriting, 1692–1720

Apple Vision returned text on all 40 openings in 8.18 seconds (0.20 seconds
per opening). It averaged **14.70% character similarity** and **4.83% word
F1**. Two openings had no exact word overlap.

| Reader | Openings with text | Character similarity | Word F1 |
|---|---:|---:|---:|
| Apple Vision, automatic language | 40/40 | 14.70% | 4.83% |
| GPT-6.2 Sol Low, cached subscription readings | 40/40 | 69.91% | 65.89% |
| PaddleOCR-VL 1.6 bf16, cached Mac MLX readings | 0/40 | 0.00% | 0.00% |

Sol scored higher on both metrics on every opening. Vision scored 55.21
percentage points lower in character similarity (95% paired interval
50.37–59.58 points lower) and 61.06 points lower in word F1
(58.46–63.39 points lower). All 40 PaddleOCR replies reached the output cap
and scored zero. [Aggregate scores](ext-l15-apple-vision-20261216.json) ·
[Sol measurement](ext-l15-gpt-6.2-sol.md) ·
[PaddleOCR measurement](ext-paddle-cached-mlx.md).

## Measurement card

- **Truth and selection.** All 40 consecutive frozen openings of one Ål
  register, each paired with its independently published volunteer
  transcription from the Danish National Archives’ DiEm HTR release.
  The references preserve historical abbreviations and transcription
  marks. All 40 scan and 40 reference SHA-256 digests matched the active
  manifest. [Source and rights](README.md#l15--danish-parish-register-16921720).
- **Comparison.** Apple Vision read each whole scan in accurate mode with
  automatic language detection, language correction and the system default
  request revision on macOS 27.2.1 (26B131). The extension scorer joined
  the observations in Vision’s returned order. The saved Sol and PaddleOCR
  results use the same openings with their original OCR prompts. Timing
  covers recognition and saving the observations. The run used no paid API
  calls, subscription OCR requests or Colab compute units.
- **Variation.** The 95% page-bootstrap intervals for Vision were
  12.62%–16.78% for character similarity and 3.76%–5.93% for word F1.
  Intervals use 10,000 opening or paired-opening resamples, seed 52.
  Each route has one reading per opening. Rescoring Vision’s saved
  observations reproduced the aggregate byte for byte.
- **Scope.** Character similarity measures sequence agreement. Word F1
  measures exact word overlap regardless of order. The low word overlap
  makes automated keyword search unreliable on these scans. Names and
  dates were scored as part of the full text and had no separate evaluation.
  The result covers one register and one Vision configuration.

For replay, verify L15 with the [frozen-page loader](../../scripts/segbench/corpus/n7_sol.py)
and the retained pairs. Run the [Vision helper](../../scripts/segbench/ocr_auto_boxes.swift)
on their image/output TSV with automatic language detection under the Mac
heavy lock. Use the [extension scorer](../../scripts/segbench/corpus/ext_vision_sweep.py)
to score observations in their returned order and pair the two saved
comparisons by opening ID. The private cache retains the runner, timing,
observations and replay receipt.
