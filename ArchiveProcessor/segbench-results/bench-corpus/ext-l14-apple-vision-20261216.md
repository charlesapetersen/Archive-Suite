# Apple Vision on early twentieth-century Hawaiian print

December 16, 2026 · L14 · 35 pages from the *Fornander Collection*, Honolulu, 1916–1917

Apple Vision read all 35 pages in **8.36 seconds** and averaged **97.19% character
similarity** and **98.63% exact-word F1**. Of the two Mac-local readers, PaddleOCR-VL
1.6 had higher character similarity (97.93%) and Vision had higher word F1 (98.63%).

| Reader | Pages with text | Character similarity | Exact-word F1 |
|---|---:|---:|---:|
| Apple Vision, automatic language | 35/35 | 97.19% | 98.63% |
| PaddleOCR-VL 1.6 on Mac (MLX), saved readings | 35/35 | 97.93% | 97.87% |
| GPT-6.2 Sol Low, saved readings | 35/35 | 99.63% | 99.93% |

Sol scored higher on both measures on all 35 pages. Its lead averaged 2.44
percentage points for character similarity (95% paired interval 2.09 to 2.83 points)
and 1.30 points for exact-word F1 (1.12 to 1.49 points).
[Aggregate scores](ext-l14-apple-vision-20261216.json) ·
[PaddleOCR-VL measurement](ext-paddle-cached-mlx.md) ·
[Sol measurement](ext-l14-gpt-6.2-sol.md).

## Measurement card

- **Truth and selection.** The active draw contains 35 Hawaiian prose pages and
  uses the page divisions published by Distributed Proofreaders. Five earlier
  pages were excluded from the draw during the ground-truth audit. All 35 image
  hashes and 35 reference hashes matched the active manifest before inference.
  [Source and reconstruction](README.md#six-rebuilt-print-draws) ·
  [Ground-truth audit](gt-audit.md#batch-1-rebuilt-draws).
- **Configuration.** Apple Vision used accurate mode, automatic language
  detection, language correction and the system default request revision on
  macOS 27.2.1 (26B131). It received each complete frozen page. The scorer joins
  the text in Vision observation order. The 8.36 seconds cover the batch
  subprocess, including image decoding and observation writes. API spend,
  new subscription OCR requests and Colab use were zero.
- **Uncertainty.** The Vision 95% interval was 96.75% to 97.60% for character
  similarity and 98.45% to 98.80% for word F1. Intervals resample pages within
  this volume 10,000 times with seed 52. Comparisons to Sol keep the Vision
  and Sol readings for each page paired. These intervals describe variation
  within the draw. Character similarity is sensitive to order, and exact-word
  F1 measures word overlap regardless of order.
- **Replay.** Rebuild L14 with the published [clean-print procedure](README.md#six-rebuilt-print-draws)
  and validate the pairs with [the frozen-pair loader](../../scripts/segbench/corpus/n7_sol.py).
  Run [the Vision helper](../../scripts/segbench/ocr_auto_boxes.swift) with
  automatic language detection under the Mac heavy-work lock. Use
  [the extension scorer](../../scripts/segbench/corpus/ext_vision_sweep.py) on
  the saved observations and pair Sol scores by page ID. Offline replay of
  the observations reproduced the aggregate byte for byte.
