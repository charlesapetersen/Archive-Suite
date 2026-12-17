# Apple Vision on Swahili print from London

December 16, 2026 · E17 · 1870 Bell & Daldy edition

Apple Vision returned text on 40/40 Swahili leaves and averaged
**97.07% character similarity** and **92.28% word F1**.
The recognition pass took 6.02 seconds on this Mac
(0.15 seconds per leaf).

| Local reader | Leaves with text | Strict NES (95% interval) | Strict word F1 (95% interval) |
|---|---:|---:|---:|
| Apple Vision, automatic language | 40/40 | 97.07% (96.69%–97.41%) | 92.28% (91.32%–93.20%) |
| PaddleOCR-VL 1.6 bf16, MLX | 40/40 | 97.32% (96.87%–97.67%) | 94.65% (93.72%–95.54%) |

On paired leaves, Vision minus PaddleOCR was **-0.25 percentage
points** in character similarity (95% interval -0.45 to -0.02) and
**-2.36 points** in word F1 (-3.26 to -1.43).
[Aggregate scores](ext-e17-apple-vision-20261216.json) · [Cached PaddleOCR run](ext-paddle-cached-mlx.md).

## Measurement card

- **Ground-truth tier (2026-12-17 Hybrid rule).** **Tier 2** (`external-human-unreviewed`): all 40 E17 Swahili Wikisource revisions are single-proofreader Proofread (level 3), not Validated (level 4).
- **Truth and selection.** All 40 frozen Swahili leaves from the 1870
  edition of *Swahili Tales*, supplied by Zanzibari storytellers and
  published in London. The pinned human-proofread Wikisource revisions
  cover the body text, headings, verse and riddles. They omit running
  heads, folios and digitization marks. Image and reference SHA-256
  checks passed for every leaf. [Source and rights](README.md#e17--london-swahili-print-1870).
- **Comparison.** Whole frozen PNGs at their stored resolution. Vision
  ran in accurate mode with automatic language detection and language
  correction, using the default request revision and observation order
  on macOS 27.2.1 (26B131). The cached PaddleOCR replies used the native
  OCR prompt and completed without output caps. Both routes use the
  standard extension scorer, pairing on source and printed leaf. API
  spend and Colab usage were zero.
- **Noise.** The intervals resample leaves or paired leaves 10,000 times
  with seed 52. Each route provided one observation per leaf, so the
  intervals describe variation in the draw. Vision's wall time covers
  recognition and writing cached observations, with the Swift build
  excluded.
- **Scope.** Strict NES measures normalized character edit similarity.
  Word F1 measures token overlap without regard to order. Extra text
  such as folios can lower both scores. The draw represents a single
  edition of nineteenth-century typeset Swahili.

For replay, use the [frozen-page loader](../../scripts/segbench/corpus/n7_sol.py)
with E17, compile [the Vision helper](../../scripts/segbench/ocr_auto_boxes.swift)
and run the image/output TSV with automatic language detection under the
Mac heavy lock. The [extension scorer](../../scripts/segbench/corpus/ext_vision_sweep.py)
uses the saved observation order. The private cache retains the observations,
runner and timing receipt. Offline scoring reproduced the score bytes.
