# GPT-6.2 Sol on Malayalam print

Measured 2026-12-14 on 40 pages of the 1868 *Keralolpatti*. Exact
GPT-6.2 Sol Low returned Malayalam text on **40/40** pages. Mean
normalized edit similarity (NES) was **93.34%** (95% page-resampling
interval 92.56%–94.09%). Mean word F1 was **78.55%** (76.08%–80.96%).

## Measurement card

- **Truth.** Malayalam Wikisource volunteers validated the references
  against the same DjVu. The mirrored snapshot and current page revisions
  yielded identical extracted text for all 40 leaves. The reference
  includes body text, section headings and printed footnotes, with
  folios and footnote markers omitted. The scan is public domain and
  the transcriptions are CC BY-SA 4.0. [Rights and reconstruction](README.md#n29--malayalam-print-1868).
- **Selection.** Forty evenly spaced positions among 43 eligible
  validated pages in the second edition, selected by scan number before
  any model calls. Each input was a complete 1,131 × 1,600 pixel page.
- **Comparison.** The included Codex subscription used exact
  `gpt-6.2-sol` at low effort with a Malayalam body-text and footnote
  prompt. The standard extension-v1 scorer weights each page equally.
  The model supplied text on all pages and used no `[illegible]` markers.
  A secondary score with whitespace removed was 92.03% NES.
- **Noise.** The intervals resample the 40 pages with replacement
  10,000 times using seed 0. The run used one inference per page, so
  repeat-run variation was unmeasured. Two offline scoring passes
  produced byte-identical JSON.
- **Scope.** This result covers one historical printed edition with
  these transcription conventions. CHURRO-DS overlap was undetected
  within the audited scope, and Sol's training exposure is unknown.
  [Freeze and overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#n29-malayalam-print-freeze--2026-12-14).

The median request took 17.59 seconds. Collection took 351.2 seconds
with up to four requests in flight and recorded 26,898 output tokens.
API spend was $0, with 0 Colab compute units, zero Colab calls, zero
Mac-heavy-lock acquisitions and zero Gemini or Claude calls. The source
pairs and raw replies were staged in temporary storage and deleted after
verification. [Aggregate and per-page scores](ext-n29-gpt-6.2-sol.json).
