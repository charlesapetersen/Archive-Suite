# Apple Vision on 1922 and 1927 Javanese book print

December 16, 2026 · N25 · 40 pages from two books printed in Aksara Jawa, *Dongeng Kucing Setiwelan* (1922) and *Pamawas Wosing Kawusanan* (1927)

Apple Vision returned text on 39 of 40 pages in **39.16 seconds** and averaged
**2.20% character similarity** and **0.00% exact-word F1**. It does not read
Aksara Jawa. With automatic language detection it rendered the pages in Thai
letters. About 5,800 of the 6,445 characters it returned are Thai, and none
are Javanese. It also returned about a quarter as many characters as the
references contain (26,196). No reader measured on N25 reads the script yet.
The two cloud readers marked most of the text illegible, and saved Mac-local
PaddleOCR-VL 1.6 returned text on only 7 pages.

| Reader | Pages with text | Character similarity | Exact-word F1 |
|---|---:|---:|---:|
| Apple Vision, automatic language | 39/40 | 2.20% | 0.00% |
| PaddleOCR-VL 1.6 on Mac (MLX), saved readings | 7/40 | 0.30% | 0.00% |
| Gemini 4 Hydrogen Low, saved readings | 40/40 | 4.85% | 0.72% |
| GPT-6.2 Sol Low, saved readings | 40/40 | 5.89% | 2.45% |

GPT-6.2 Sol scored higher than Apple Vision on 38 of 40 pages for character
similarity (one page tied, Vision higher on one). On average it led by
**3.70 percentage points** (95% paired interval 2.94 to 4.52 points). For
exact-word F1, Sol scored higher on 5 pages and the other 35 tied, a lead of
**2.45 points** (0.40 to 5.52 points). Every score here is near zero.
None of these readers is usable for Javanese print.
[Aggregate scores](ext-n25-apple-vision-20261216.json) ·
[PaddleOCR-VL measurement](ext-paddle-cached-mlx.md) ·
[Hydrogen measurement](ext-wave7-hydrogen-20261214.md) ·
[Sol measurement](ext-n25-gpt-6.2-sol.md).

## Measurement card

- **Truth and selection.** The active draw pairs 40 complete page scans,
  21 from the 1922 book and 19 from the 1927 book, with validated Wikisumber
  page text in Aksara Jawa. All 40 image hashes and 40 reference hashes
  matched the active manifest before inference. No tested route chose the
  pages. [Rights and reconstruction](README.md#n25--javanese-book-print-in-aksara-jawa).
- **Configuration.** Apple Vision used accurate mode, automatic language
  detection, language correction and the system default request revision on
  macOS 27.2.1 (26B131). It received each complete frozen scan. The scorer
  joins text in Vision observation order. The 39.16 seconds cover the batch
  subprocess, including image decoding and observation writes. API spend,
  new subscription OCR requests and Colab use were zero.
- **Uncertainty.** The Vision 95% interval was 1.74% to 2.67% for character
  similarity and 0.00% to 0.00% for exact-word F1. Intervals resample pages
  10,000 times with seed 52. Comparisons to Sol keep Vision and Sol readings
  paired by page.
- **Scope.** This measures automatic language detection only. Javanese is
  not among the languages Vision's accurate mode lists on this macOS release,
  so there is no Javanese setting to try. The result says nothing about
  Vision on Latin-script Javanese or Indonesian, such as the E16 newspapers.
- **Replay.** Validate the 40 N25 pairs with
  [the frozen-pair loader](../../scripts/segbench/corpus/n7_sol.py). Run
  [the Vision helper](../../scripts/segbench/ocr_auto_boxes.swift) with
  automatic language detection under the Mac heavy-work lock. Use
  [the extension scorer](../../scripts/segbench/corpus/ext_vision_sweep.py) on
  the saved observations (scoring needs `sacrebleu==2.5.1`, `rapidfuzz`,
  `regex` and `numpy`) and pair Sol scores by page ID. Offline replay of the
  observations reproduced the aggregate byte for byte.
