# Apple Vision on 1923–1929 Gujarati book print

December 16, 2026 · N22 · 40 pages from two Gujarati books by Mahadevbhai Desai, *Ek Dharmayuddha* (1923) and *Bardoli Satyagrahno Itihas* (1929)

Apple Vision returned text on all 40 pages in **42.65 seconds** and averaged
**26.43% character similarity** and **0.08% exact-word F1**. It does not read
Gujarati script: with automatic language detection it rendered every page in
Devanagari letter shapes (the 1929 book's running head comes out as
*पारडोदी सत्यायहनो धतिहास*), so almost no word matches the Gujarati
reference. The character score reflects shared punctuation,
digits and spacing, not reading. CHURRO-3B on Colab made the same substitution
(26.21%), and saved Mac-local PaddleOCR-VL 1.6 scored 23.33%. Both cloud
readers read the script correctly.

| Reader | Pages with text | Character similarity | Exact-word F1 |
|---|---:|---:|---:|
| Apple Vision, automatic language | 40/40 | 26.43% | 0.08% |
| PaddleOCR-VL 1.6 on Mac (MLX), saved readings | 35/40 | 23.33% | 0.08% |
| CHURRO-3B on Colab L4 | 39/40 | 26.21% | 0.08% |
| Gemini 4 Hydrogen Low, saved readings | 40/40 | 98.59% | 96.84% |
| GPT-6.2 Sol Low, saved readings | 40/40 | 98.06% | 95.10% |

GPT-6.2 Sol scored higher than Apple Vision on all 40 pages for both metrics,
leading by an average of **71.62 percentage points** of character similarity
(95% paired interval 70.64 to 72.64 points) and **95.03 points** of exact-word
F1 (94.21 to 95.78 points).
[Aggregate scores](ext-n22-apple-vision-20261216.json) ·
[PaddleOCR-VL measurement](ext-paddle-cached-mlx.md) ·
[CHURRO-3B measurement](ext-b1b-churro-3b-20261216.md) ·
[Sol measurement](ext-n22-gpt-6.2-sol.md).

## Measurement card

- **Truth and selection.** The active draw contains 40 full embedded JPEG
  pages from the two Desai editions (20 each), paired with validated Gujarati
  Wikisource body transcriptions. All 40 image hashes and 40 reference hashes
  matched the active manifest before inference. No tested route chose the
  pages. [Rights and reconstruction](README.md#n22--gujarati-book-print-19231929).
- **Configuration.** Apple Vision used accurate mode, automatic language
  detection, language correction and the system default request revision on
  macOS 27.2.1 (26B131). It received each complete frozen JPEG (827×1,169 px).
  The scorer joins text in Vision observation order. The 42.65 seconds cover
  the batch subprocess, including image decoding and observation writes. API
  spend, new subscription OCR requests and Colab use were zero.
- **Uncertainty.** The Vision 95% interval was 25.49% to 27.32% for character
  similarity and 0.00% to 0.19% for exact-word F1. Intervals resample pages
  10,000 times with seed 52. Comparisons to Sol keep Vision and Sol readings
  paired by page.
- **Scope.** This measures automatic language detection only. Gujarati is not
  among the 33 languages Vision's accurate mode lists on this macOS release
  (`supportedRecognitionLanguages()`; Hindi and Marathi are), so no explicit
  Gujarati setting exists to try. The result says nothing about Vision on
  Devanagari or other Indic scripts it does read.
- **Replay.** Validate the 40 N22 pairs with
  [the frozen-pair loader](../../scripts/segbench/corpus/n7_sol.py). Run
  [the Vision helper](../../scripts/segbench/ocr_auto_boxes.swift) with
  automatic language detection under the Mac heavy-work lock. Use
  [the extension scorer](../../scripts/segbench/corpus/ext_vision_sweep.py) on
  the saved observations (scoring needs `sacrebleu==2.5.1`, `rapidfuzz`,
  `regex` and `numpy`) and pair Sol scores by page ID. Offline replay of the
  observations reproduced the aggregate byte for byte.
