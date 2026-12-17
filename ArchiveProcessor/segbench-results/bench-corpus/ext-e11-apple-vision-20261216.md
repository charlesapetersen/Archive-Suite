# Apple Vision on 1737 Western Yiddish Vaybertaytsh print

December 16, 2026 · E11 · 40 pages from the Amsterdam Ashkenazi community regulations (*Takkanot*, 1737)

Apple Vision returned observations on all 40 single-page scans in **10.67
seconds**, but produced **no Hebrew-script characters on any page** (0/40) and
averaged **1.12% character similarity** and **0.10% exact-word F1**. Because
macOS Apple Vision does not support Hebrew or Yiddish script (and this imprint
uses Vaybertaytsh, a semi-cursive Hebrew typeface), it emitted only sparse
Latin and numeric fragments (1,553 characters out of 50,133 reference
characters, about 3.1%). Saved Mac-local PaddleOCR-VL 1.6 also failed on the
draw (2.12% character similarity, 0.01% exact-word F1), whereas cloud frontier
readers read the imprint cleanly.

| Reader | Pages with text | Character similarity | Exact-word F1 |
|---|---:|---:|---:|
| Apple Vision, automatic language | 40/40 (0 Hebrew) | 1.12% | 0.10% |
| PaddleOCR-VL 1.6 on Mac (MLX), saved readings | 7/40 | 2.12% | 0.01% |
| Gemini 4 Hydrogen Low, saved readings | 40/40 | 87.78% | 60.96% |
| GPT-6.2 Sol Low, saved readings | 40/40 | 90.95% | 69.02% |

GPT-6.2 Sol scored higher than Apple Vision on all 40 pages on both measures,
leading by an average of **89.82 percentage points** on character similarity
(95% paired interval 89.32 to 90.32 points) and **68.92 percentage points** on
exact-word F1 (67.57 to 70.22 points).
[Aggregate scores](ext-e11-apple-vision-20261216.json) ·
[PaddleOCR-VL measurement](ext-paddle-cached-mlx.md) ·
[Sol measurement](ext-e11-gpt-6.2-sol.md).

## Measurement card

- **Truth and selection.** The active draw contains 40 single-page scans of the
  1737 Amsterdam Ashkenazi community regulations printed in Vaybertaytsh, paired
  with the corrected page-level YidTakNL human transcriptions by Ronny Reshef
  and Mirjam Gutschow. All 40 image hashes and 40 reference hashes matched the
  active manifest before inference.
  [Rights and reconstruction](README.md#e11--western-yiddish-vaybertaytsh-print-1737).
- **Configuration.** Apple Vision used accurate mode, automatic language
  detection, language correction and the system default request revision on
  macOS 27.2.1 (26B131). It received each complete frozen scan (2,479×3,508 px).
  The scorer joins text in Vision observation order. The 10.67 seconds cover the
  batch subprocess, including image decoding and observation writes. API spend,
  new subscription OCR requests and Colab use were zero.
- **Uncertainty.** The Vision 95% interval was 0.84% to 1.43% for character
  similarity and 0.02% to 0.21% for exact-word F1. Intervals resample pages
  10,000 times with seed 52. Comparisons to Sol keep Vision and Sol readings
  paired by page. These intervals describe variation within this 40-page imprint
  draw.
- **Replay.** Validate the 40 E11 pairs with
  [the frozen-pair loader](../../scripts/segbench/corpus/n7_sol.py). Run
  [the Vision helper](../../scripts/segbench/ocr_auto_boxes.swift) with
  automatic language detection under the Mac heavy-work lock. Use
  [the extension scorer](../../scripts/segbench/corpus/ext_vision_sweep.py) on
  the saved observations and pair Sol scores by page ID. Offline replay of the
  observations reproduced the aggregate byte for byte.
