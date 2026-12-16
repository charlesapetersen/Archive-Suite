# Apple Vision on Wolof Ajami from Touba

December 16, 2026 · N48 · Touba, Senegal · Twentieth century

Apple Vision returned text containing Arabic-script letters on all 40 pages.
Its mean character similarity was 29.50%, compared with 15.03% for the
cached PaddleOCR run. Both readers had very low word overlap, including on
the printed speeches. Text on every page can still yield few usable matches
for keyword search.

| Local reader | Pages with text | Strict NES (95% interval) | Strict word F1 (95% interval) |
|---|---:|---:|---:|
| Apple Vision, automatic language | 40/40 | 29.50% (26.81%–32.07%) | 1.10% (0.76%–1.52%) |
| PaddleOCR-VL 1.6 bf16, MLX | 33/40 | 15.03% (12.57%–17.26%) | 0.21% (0.08%–0.37%) |

The paired Vision minus PaddleOCR difference was **+14.47 percentage points**
in character similarity (95% interval +11.50 to +17.67) and **+0.89 points**
in word F1 (+0.61 to +1.20). Vision had higher character similarity on 36 of
40 pages. Its OCR pass took 7.59 seconds (0.19 seconds per page) on this Mac.
Seven PaddleOCR replies hit the output cap and scored zero, all on handwritten
pages. [Aggregate scores](ext-n48-apple-vision-20261216.json) ·
[Cached PaddleOCR run](ext-paddle-cached-mlx.md).

| Medium | Vision text | Vision NES | Vision word F1 | PaddleOCR text | PaddleOCR NES | PaddleOCR word F1 |
|---|---:|---:|---:|---:|---:|---:|
| Handwritten histories in verse | 28/28 | 26.97% | 0.99% | 21/28 | 12.24% | 0.20% |
| Printed speeches | 12/12 | 35.39% | 1.36% | 12/12 | 21.52% | 0.24% |

## Measurement card

- **Truth and selection.** All 40 frozen pages from five works. The reference
  uses the human-reviewed ALTO text published by Yousuf and colleagues in
  Ajami HTR v2. The scorer verifies every image and reference SHA-256 against
  the extension manifest before use. [Source and reconstruction](README.md#n48--wolof-ajami-from-touba).
- **Vision setup.** macOS 27.2.1 (26B131), system default Vision request
  revision, accurate recognition, automatic language detection and language
  correction. The runner sends each full frozen JPEG at its stored resolution
  and joins text in Vision observation order. API fees were $0 and Colab
  usage was zero. [Vision helper](../../scripts/segbench/ocr_auto_boxes.swift).
- **Scoring.** Strict NES is normalized character edit similarity. Strict word
  F1 measures word overlap independently of order. Both metrics include all
  40 attempts, with empty or capped outputs scoring zero. The paired comparison
  matches the cached PaddleOCR results by source and page. The script check
  counts Arabic letters in a compatibility-normalized copy of the Vision
  output. The scorer uses the standard extension profile on the original text.
- **Scope.** The intervals resample pages or paired pages 10,000 times with
  seed 52. They describe page variation within these five works. The two
  media come from different works, and each reader supplied one reading per
  page. The comparison leaves reading-order errors in the scores.

For replay, use `frozen_pages("N48", root)` with the offloaded
`W52.bench-lang-script-expand-20261214-n48/pages` directory as `root`.
Compile the Vision helper with `swiftc -O` and run the image/output TSV with
`auto` under the Mac heavy lock. Use `reading_horizontal` to replay the
saved observations and `extension-v1` for scoring. The run receipt and raw
observations are retained in the private benchmark cache.
[Frozen-page loader](../../scripts/segbench/corpus/n7_sol.py) ·
[Scoring harness](../../scripts/segbench/corpus/ext_vision_sweep.py).
