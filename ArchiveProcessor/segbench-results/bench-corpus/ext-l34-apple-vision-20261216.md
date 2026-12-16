# Apple Vision on the Wiradjuri vocabulary manuscript

December 16, 2026 · L34 · Wellington Valley, 1837–1840

Both local readers returned text on all 40 leaves. Apple Vision scored
2.80 percentage points higher in character similarity, while PaddleOCR
had higher word overlap on every leaf. Both would require substantial
manual transcription before the vocabulary could be used as data.

| Local reader | With text | Strict NES (95% interval) | Strict word F1 (95% interval) |
|---|---:|---:|---:|
| Apple Vision, automatic language | 40/40 | 32.81% (30.92%–34.67%) | 15.39% (13.81%–17.04%) |
| PaddleOCR-VL 1.6 bf16, MLX | 40/40 | 30.01% (28.30%–31.91%) | 36.14% (32.67%–39.50%) |

The paired Vision minus PaddleOCR difference was +2.80 points in NES
(95% interval +0.40 to +5.10) and −20.75 points in word F1 (−23.30 to −18.13).
Vision had higher NES on 28 leaves and PaddleOCR on 12. The Apple Vision OCR
pass took 77.7 seconds (1.94 seconds per leaf) on macOS 27.2.1 (26B131), with
no failed or empty replies, $0 in API fees and 0 Colab units.
[Aggregate scores](ext-l34-apple-vision-20261216.json).

## Measurement card

- **Truth and selection.** All 40 frozen L34 leaves from James Günther’s B 505
  vocabulary manuscript. The State Library of New South Wales and its volunteers
  published the human transcription. The run verifies the image and reference
  SHA-256 digests of every leaf against the extension manifest. The reference
  follows the published table row by row, including both Wiradjuri entries and
  English glosses. [Source and admission audit](README.md#l34--handwritten-wiradjuri-vocabulary-from-wellington-valley-18371840).
- **Comparison.** Run the repository’s [Vision helper](../../scripts/segbench/ocr_auto_boxes.swift)
  on the full scans at their original scale, in accurate mode with automatic
  language detection and language correction. Use the observation order returned
  by Vision. Score with the same `extension-v1` profile as the
  [cached PaddleOCR run](ext-paddle-cached-mlx.md) and pair by source and page ID.
  NES measures normalized character edit similarity. Word F1 measures word
  overlap and is insensitive to word order.
- **Noise and scope.** The 95% intervals resample the 40 leaves or matched
  leaf pairs 10,000 times with seed 52. They describe variation within this
  draw. Each reader supplied one reading per leaf, so run-to-run variation
  on this manuscript remains unmeasured. Both scores include the English
  glosses, and neither measures Wiradjuri alone. Reading the table out of order
  can lower NES even when some individual cells are recognizable.

Reproduce with `load_verified_pages(["L34"])` in the
[Vision extension harness](../../scripts/segbench/corpus/ext_vision_sweep.py).
Compile the Swift helper with `swiftc -O`, give it a TSV of image paths and
output paths, and pass `auto` as the language argument under the Mac heavy lock.
Use the harness’s `reading_horizontal` and the standard scorer for the saved
replies. Count non-whitespace characters from the verified reference files
for this draw, whose manifest omits the count. The scans, references and raw
replies are in the local benchmark cache.
