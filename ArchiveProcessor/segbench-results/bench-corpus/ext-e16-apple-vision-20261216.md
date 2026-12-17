# Apple Vision on 1960–1965 Indonesian newspapers

December 16, 2026 · E16 · 40 pages from *Bintang Timur*, *Duta Masjarakat* and *Indonesia Merdeka* (1960–1965)

Apple Vision returned text on all 40 dense multi-column newspaper scans in
**20.58 seconds** and averaged **21.77% exact-word F1** and **15.97% character
similarity**. Because the published article order in HistoriKorpus can differ
from printed column order, exact-word F1 is the primary measure of article text
recovery. Vision captured 152,026 characters out of 737,615 reference
characters (20.6%), missing much of the small multi-column body type on
3,600-pixel broadsheet scans, while PaddleOCR-VL 1.6 on Mac returned empty
text on all 40 pages.

| Reader | Pages with text | Character similarity | Exact-word F1 |
|---|---:|---:|---:|
| Apple Vision, automatic language | 40/40 | 15.97% | 21.77% |
| PaddleOCR-VL 1.6 on Mac (MLX), saved readings | 0/40 | 0.00% | 0.00% |
| Gemini 4 Hydrogen Low, saved readings | 40/40 | 34.26% | 79.28% |
| GPT-6.2 Sol Low, saved readings | 40/40 | 35.60% | 86.38% |

| Newspaper | Pages | Vision character similarity | Vision exact-word F1 |
|---|---:|---:|---:|
| *Bintang Timur* | 9 | 8.95% | 11.14% |
| *Duta Masjarakat* | 13 | 7.80% | 9.55% |
| *Indonesia Merdeka* | 18 | 25.39% | 35.92% |

GPT-6.2 Sol scored higher on exact-word F1 on all 40 pages, leading by an
average of 64.60 percentage points (95% paired interval 60.01 to 69.18 points),
and scored higher on character similarity on 37 of 40 pages, leading by 19.63
points (16.18 to 23.09 points).
[Aggregate scores](ext-e16-apple-vision-20261216.json) ·
[PaddleOCR-VL measurement](ext-paddle-cached-mlx.md) ·
[Sol measurement](ext-e16-gpt-6.2-sol.md).

## Measurement card

- **Truth and selection.** The active draw contains 40 full newspaper scans
  from HistoriKorpus v2 (Khastara / Perpusnas, Public Domain Mark 1.0) with
  CC BY 4.0 manual article transcriptions covering titles and bodies while
  omitting advertisements, captions and mastheads. All 40 image hashes and 40
  reference hashes matched the active manifest before inference.
  [Rights and reconstruction](README.md#e16--indonesian-newspapers-19601965).
- **Configuration.** Apple Vision used accurate mode, automatic language
  detection, language correction and the system default request revision on
  macOS 27.2.1 (26B131). It received each complete frozen scan at up to
  3,600 pixels on the long edge. The scorer joins text in Vision observation
  order. The 20.58 seconds cover the batch subprocess, including image decoding
  and observation writes. API spend, new subscription OCR requests and Colab
  use were zero.
- **Uncertainty.** The Vision 95% interval was 13.24% to 18.73% for character
  similarity and 17.59% to 26.02% for exact-word F1. Intervals resample pages
  across the three newspapers 10,000 times with seed 52. Comparisons to Sol
  keep Vision and Sol readings paired by page. These intervals describe
  variation within the draw.
- **Replay.** Validate the 40 E16 pairs with
  [the frozen-pair loader](../../scripts/segbench/corpus/n7_sol.py). Run
  [the Vision helper](../../scripts/segbench/ocr_auto_boxes.swift) with
  automatic language detection under the Mac heavy-work lock. Use
  [the extension scorer](../../scripts/segbench/corpus/ext_vision_sweep.py) on
  the saved observations and pair Sol scores by page ID. Offline replay of the
  observations reproduced the aggregate byte for byte.
