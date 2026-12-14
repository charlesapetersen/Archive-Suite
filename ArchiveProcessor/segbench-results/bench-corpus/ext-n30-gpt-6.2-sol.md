# GPT-6.2 Sol on Odia print

Measured 2026-12-14 on 40 full pages of the 1927 *Kathalahari*.
Exact GPT-6.2 Sol Low returned Odia text on **40/40** pages.
The standard parser accepted **39/40** replies. Mean normalized edit similarity (NES) was
**88.31%** (95% page-resampling interval 83.34%–91.18%). Mean word F1
was **76.01%** (71.27%–79.17%).

## Measurement card

- **Truth.** Odia Wikisource contributors validated the references against
  the same PDF. All 40 current page revisions reproduced the text extracted
  from the pinned snapshot. The reference covers the main text, titles,
  verse and printed footnotes. The scan and references carry CC BY-SA 4.0.
  [Rights and reconstruction](README.md#n30--odia-print-1927).
- **Selection.** Forty evenly spaced positions among 78 eligible validated
  pages of the sixth edition, drawn in PDF page order before collection.
  Inputs were full 961 × 1,600 pixel pages.
- **Comparison.** The included Codex subscription used exact `gpt-6.2-sol`
  at low effort with an Odia body-text and footnote prompt. The extension-v1
  scorer weights pages equally. The replies used **3** `[illegible]` markers across **2/40** pages.
  With whitespace removed, mean NES was 86.42%.
- **Reply format.** PDF page 73 arrived as bare Odia text without the
  required `TEXT:` header, so it scores zero in the standard results.
  Scoring that bare reply as the transcription in a secondary check
  raises the 40-page means to **90.53% NES** and **77.86% word F1**.
- **Noise.** The intervals resample the 40 pages with replacement 10,000
  times using seed 0. Two offline passes produced byte-identical score
  JSON. The run read each page once, so repeat-run variation is unmeasured.
- **Scope.** The result covers one historical book edition. PDF page 131
  has two dark marks obscuring part of the text. The pinned CHURRO-DS audit
  found no overlap within its source, text and image checks. The scored
  model’s training exposure is unknown.
  [Freeze and overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#n30-odia-print-freeze--2026-12-14).

The median request took 35.48 seconds. Collection took
444.8 seconds with up to four requests in flight and recorded
49,998 output tokens. API spend was $0, with 0 Colab
compute units, zero Colab calls, zero Mac-heavy-lock acquisitions and
zero Gemini or Claude calls. The staged source pairs and raw replies
were deleted after verification.
[Aggregate and per-page scores](ext-n30-gpt-6.2-sol.json).
