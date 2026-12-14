# GPT-6.2 Sol on Telugu print

Measured 2026-12-14 on 40 full pages of V. Sreenivasa Rao’s 1916
*Vruksha Sastramu*. Exact GPT-6.2 Sol Low returned Telugu text on **40/40**
pages, and all replies passed the standard parser. Mean normalized edit
similarity (NES) was **84.33%** (95% page-resampling interval 82.43%–85.83%).
Mean word F1 was **42.86%** (40.28%–45.43%).

## Measurement card

- **Truth.** The Commons scan carries CC BY-SA 3.0, and the Telugu Wikisource
  transcriptions carry CC BY-SA 4.0. All 40 cleaned references matched
  their current validated Wikisource revisions byte for byte. Each
  reference corresponds to one DjVu leaf. [Rights and reconstruction](README.md#n32--telugu-print-1916).
- **Selection.** Forty evenly spaced positions among 228 eligible leaves in
  scan order. The draw was frozen before collection. Inputs were full-page
  PNGs 1,600 pixels tall. Scoring covers the historical body text, including
  headings and inline terms. Running headers and folios are excluded.
- **Comparison.** The included Codex subscription ran exact `gpt-6.2-sol`
  at low effort. The extension-v1 scorer weights each page equally. The
  replies contained 19 `[illegible]` markers. Mean NES with whitespace
  removed was **88.32%**.
- **Variation.** The intervals resample the 40 pages with replacement 10,000
  times using seed 0. Each page was read once. Two offline scoring passes
  produced byte-identical JSON.
- **Scope.** These scores describe the sampled pages of one textbook edition.
  The pinned CHURRO-DS audit found zero matches across 99,491 source and
  text records and image-byte hashes, and zero pixel or perceptual matches
  among the 2,344 images checked that way. Sol’s training exposure is unknown.
  [Freeze and overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#n32-telugu-print-freeze--2026-12-14).

The median request took 15.2 seconds. Collection took 211.2 seconds
with up to four requests in flight and recorded 22,518 output tokens.
API spend was $0, with 0 Colab compute units, zero Colab calls, zero
Mac-heavy-lock acquisitions and zero Gemini or Claude calls. The scratch
downloads, renders and raw replies were removed after verification.
[Aggregate and per-page scores](ext-n32-gpt-6.2-sol.json).
