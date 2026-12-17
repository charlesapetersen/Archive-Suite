# Apple Vision on 1893 Spanish scientific periodical prose

December 16, 2026 · L13 · 35 pages from the first four issues of the *Revista del Jardín Zoológico de Buenos Ayres* (1893)

Apple Vision returned text on all 35 pages in **10.40 seconds** and averaged
**89.89% character similarity** and **92.14% exact-word F1**. The median page
scored 97.1%. The average is pulled down by four pages of the zoo's inventory
tables in issue IV (folios 116–119, 29.8%–47.2%): Vision reads their words,
but its observation order does not follow the published column order, which
character similarity penalises and word F1 does not. Apple Vision scored above
saved Mac-local PaddleOCR-VL 1.6 (87.94%) and is the strongest local reader on
this draw; the cloud readers remained ahead.

| Reader | Pages with text | Character similarity | Exact-word F1 |
|---|---:|---:|---:|
| Apple Vision, automatic language | 35/35 | 89.89% | 92.14% |
| PaddleOCR-VL 1.6 on Mac (MLX), saved readings | 32/35 | 87.94% | 85.91% |
| Gemini 4 Hydrogen Low, saved readings | 34/35 | 94.61% | 92.58% |
| GPT-6.2 Sol Low, saved readings | 35/35 | 97.48% | 95.23% |

GPT-6.2 Sol scored higher than Apple Vision on all 35 pages for character
similarity, leading by an average of **7.59 percentage points** (95% paired
interval 2.70 to 13.79 points), and on 34 pages for exact-word F1 (one tie),
leading by **3.09 points** (2.28 to 4.06 points).
[Aggregate scores](ext-l13-apple-vision-20261216.json) ·
[PaddleOCR-VL measurement](ext-paddle-cached-mlx.md) ·
[Sol measurement](ext-l13-gpt-6.2-sol.md).

## Measurement card

- **Truth and selection.** The active draw contains 35 pages of the first four
  1893 issues of the *Revista del Jardín Zoológico de Buenos Ayres*, paired with
  validated Spanish Wikisource revisions. All 35 image hashes and 35 reference
  hashes matched the active manifest before inference. No tested route chose
  the pages. [Rights and reconstruction](README.md).
- **Configuration.** Apple Vision used accurate mode, automatic language
  detection, language correction and the system default request revision on
  macOS 27.2.1 (26B131). It received each complete frozen render (1,234×1,900
  px). The scorer joins text in Vision observation order. The 10.40 seconds
  cover the batch subprocess, including image decoding and observation writes.
  API spend, new subscription OCR requests and Colab use were zero.
- **Uncertainty.** The Vision 95% interval was 82.99% to 95.36% for character
  similarity and 91.17% to 93.04% for exact-word F1. Intervals resample pages
  10,000 times with seed 52. Comparisons to Sol keep Vision and Sol readings
  paired by page. The wide character interval reflects the four table pages;
  these intervals describe variation within this 35-page periodical draw.
- **Scope.** This draw is clean 19th-century Latin-script print with some
  tables. It does not show how Vision handles degraded newspapers, handwriting
  or table structure; the score joins table cells in Vision's order and does
  not measure layout.
- **Replay.** Validate the 35 L13 pairs with
  [the frozen-pair loader](../../scripts/segbench/corpus/n7_sol.py). Run
  [the Vision helper](../../scripts/segbench/ocr_auto_boxes.swift) with
  automatic language detection under the Mac heavy-work lock. Use
  [the extension scorer](../../scripts/segbench/corpus/ext_vision_sweep.py) on
  the saved observations and pair Sol scores by page ID. Offline replay of the
  observations reproduced the aggregate byte for byte.
