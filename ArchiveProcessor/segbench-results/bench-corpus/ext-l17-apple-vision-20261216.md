# Apple Vision on the isiXhosa newspaper Imvo Zabantsundu

December 16, 2026 · L17 · Newspaper print from Qonce, South Africa, 1884–1885

Apple Vision returned text on all 40 pages in 9.53 seconds, averaging
**6.87% character similarity** and **8.80% exact-word F1**. It returned
53,835 non-whitespace characters across a draw with 835,661 reference
characters.

| Reader | Pages with text | Character similarity | Word F1 |
|---|---:|---:|---:|
| Apple Vision, automatic language | 40/40 | 6.87% | 8.80% |
| GPT-6.2 Sol Low, saved readings | 40/40 | 58.37% | 57.74% |

Sol led on both measures on every page. Vision was 51.50 percentage
points lower in character similarity (95% paired interval 47.46–55.36
points lower) and 48.94 points lower in word F1 (46.03–51.64 points lower).
[Aggregate scores](ext-l17-apple-vision-20261216.json) ·
[Sol measurement](ext-l17-gpt-6.2-sol.md).

## Measurement card

- **Truth and selection.** The draw contains 30 second pages and ten
  third pages from 35 issues. Images come from the Cory Library facsimiles.
  References come from the independently edited IsiXhosa Intellectual
  Traditions Digital Archive edition. The reference contains all five
  columns, including notices, advertisements and incidental English, and
  omits running titles and folios. All 70 source PDF digests and all 80
  reconstructed image and reference digests matched the frozen manifest.
  [Rights and reconstruction](README.md#l17--isixhosa-newspaper-print-from-qonce-18841885).
- **Comparison.** Apple Vision ran in accurate mode with automatic
  language detection, language correction and the system default request
  revision on macOS 27.2.1 (26B131). It received full pages and the scorer
  joined text in Vision's observation order. The saved Sol readings use
  the same pages with an explicit column-reading prompt. The result
  compares these two configurations. Vision took 0.24 seconds per page,
  including recognition and saving observations. API spend, new
  subscription OCR requests and Colab use were zero.
- **Variation.** Vision's 95% intervals were 5.08%–8.69% for character
  similarity and 6.47%–11.15% for word F1. The intervals resample the 35
  newspaper issues 10,000 times with seed 52, keeping pages from the same
  issue together and preserving page pairs for the comparison. There was
  one reading per route and page. Offline rescoring reproduced the
  aggregate byte for byte.
- **Scope.** Word F1 measures exact word overlap independent of order.
  Character similarity also depends on sequence. Both scores describe
  these whole-page scans of one newspaper. The run cannot separate the
  effects of language recognition, scan degradation and column layout.
  Spot-check text coverage against the scans before relying on keyword search.

For replay, restore the inputs with the [published recipe](README.md#l17--isixhosa-newspaper-print-from-qonce-18841885)
and verify the frozen pairs with [the loader](../../scripts/segbench/corpus/n7_sol.py).
Run [the Vision helper](../../scripts/segbench/ocr_auto_boxes.swift) with
automatic language detection under the Mac heavy-work lock. Score the
saved observations with [the extension scorer](../../scripts/segbench/corpus/ext_vision_sweep.py),
pair pages by ID, and group intervals by the manifest's `issue_date`.
