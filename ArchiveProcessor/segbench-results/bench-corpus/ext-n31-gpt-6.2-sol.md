# GPT-6.2 Sol on Kannada print

Measured 2026-12-14 on 40 full pages of the 1920 second edition of V. B. Alur’s
*Karnataka Gatavaibhava*. Exact GPT-6.2 Sol Low returned Kannada text on **40/40**
pages and all replies passed the standard parser. Mean normalized edit
similarity (NES) was **96.89%** (95% page-resampling interval 96.28%–97.33%).
Mean word F1 was **86.17%** (84.69%–87.54%).

## Measurement card

- **Truth.** All 40 live Kannada Wikisource revisions were marked validated
  and matched the cleaned pinned reference text byte for byte. The public-domain
  scan and CC BY-SA 4.0 page transcriptions use matching one-based DjVu leaf numbers.
  [Rights and reconstruction](README.md#n31--kannada-print-1920).
- **Selection.** Forty evenly spaced positions among 126 eligible leaves in
  scan order. The draw was frozen before collection. Inputs were full
  1,098 × 1,600 pixel pages. The main text includes headings, verse, printed
  notes and quotations in the printed language. The scoring text omits running
  headers, folios and decorative rules.
- **Comparison.** The included Codex subscription ran exact `gpt-6.2-sol`
  at low effort. The extension-v1 scorer weights pages equally. There were
  zero `[illegible]` markers. Mean NES with whitespace removed was **97.48%**.
- **Variation.** The intervals resample the 40 pages with replacement 10,000
  times using seed 0. Two offline scoring passes produced byte-identical JSON.
  Each page was read once, so the intervals describe page-to-page variation.
- **Scope.** The result covers one historical book edition. The pinned CHURRO-DS
  audit checked 99,491 records and 2,342 images, yielding zero overlaps.
  Sol’s training exposure is unknown.
  [Freeze and overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#n31-kannada-print-freeze--2026-12-14).

The median request took 15.8 seconds. Collection took 239.2 seconds
with up to four requests in flight and recorded 26,027 output tokens.
API spend was $0, with 0 Colab compute units, zero Colab calls, zero
Mac-heavy-lock acquisitions and zero Gemini or Claude calls. The staging
directory and raw replies were removed after verification.
[Aggregate and per-page scores](ext-n31-gpt-6.2-sol.json).
