# GPT-6.2 Sol on historical Welsh print

Measured 2026-12-14 on 40 full pages of H. Humphreys's late-nineteenth-century
Caernarfon reprint of Robert Jones's *Drych yr Amseroedd*. Exact GPT-6.2 Sol
Low returned Welsh on **40/40** pages. Mean normalized edit similarity
(NES) was **99.73%** (95% page-resampling interval 99.68%–99.78%).
Mean word F1 was **98.92%** (98.73%–99.10%).

## Measurement card

- **Truth.** Welsh Wikisource contributors validated the page transcriptions
  and released them under CC BY-SA 4.0. All 40 matched the current
  validated revisions byte for byte after formatting cleanup. The source
  is a public-domain Google Books scan hosted by Wikimedia Commons.
  [Rights and reconstruction](README.md#n34--welsh-print-late-nineteenth-century).
- **Selection.** Forty evenly spaced leaves among 69 eligible pages,
  frozen before collection and rendered as full-page PNGs with a
  1,600-pixel longer edge. References retain historical Welsh spelling,
  diacritics and in-body headings. Running heads, folios, printer's
  signatures and digitization marks are outside the reference.
- **Comparison.** The included Codex subscription ran `gpt-6.2-sol` at
  low effort. The extension-v1 scorer weights each page equally. NES
  measures character-sequence similarity. Word F1 balances the fraction
  of reference words found with the fraction of returned words that
  matched. Mean NES with whitespace removed was **99.70%**. The standard
  parser accepted all 40 replies and counted zero `[illegible]` markers.
- **Variation.** The intervals resample the 40 pages with replacement
  10,000 times using seed 0. Each page has one reading. Two offline
  scoring passes produced byte-identical JSON.
- **Scope.** The result describes one Welsh prose edition in one typeface.
  The pinned CHURRO-DS audit found zero matches across 99,491 records
  and image-byte hashes, and zero decoded-pixel or perceptual matches
  among 2,340 development and test images. Sol's training exposure is
  unknown.
  [Freeze and overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#n34-welsh-print-freeze--2026-12-14).

The median request took 17.3 seconds. Collection took 206.4 seconds with
up to four requests in flight and recorded 36,848 output tokens. API spend
was $0, with zero Gemini or Claude calls, zero Colab calls or compute
units and zero Mac-heavy-lock acquisitions.
[Aggregate and per-page scores](ext-n34-gpt-6.2-sol.json).
