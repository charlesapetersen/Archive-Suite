# GPT-6.2 Sol on the 1870 Bambarre field diary

Exact `gpt-6.2-sol` at low effort returned text on **40/40** handwritten
pages. Mean normalized edit similarity (NES) was **65.54%** with a 95%
page-resampling interval of **61.43%–69.70%**. Mean word F1 was
**71.43%** with an interval of **67.86%–74.84%**.

## Measurement card

- **Truth.** Livingstone Online’s scholarly transcription supplies
  33,671 reference characters. The reference retains the handwritten
  diary headings, original spellings, and abbreviations, with editorial
  supplies, later hands, cancelled text, and duplicate ink retracings
  removed. The project made the edition independently of the scored
  reader. [Rights and reconstruction](README.md#l19--bambarre-field-diary-1870).
- **Selection.** Forty of 42 numbered pages in one fragment written at
  Bambarre, 3–15 November 1870. The images show full manuscript pages
  in visible light. The handwritten text overlaps an older printed
  layer, which remains visible in the input. Selection and pairing used
  the published edition, manuscript headings and page openings.
  Independent downloads reproduced the 80 frozen asset hashes.
  [Freeze and audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#l19-bambarre-field-diary-freeze--2026-12-14).
- **Comparison.** One completed response per page, with Codex
  acknowledging exact GPT-6.2 Sol at low effort. The reader was asked
  to transcribe the handwriting above the print. The standard extension
  scorer averaged NES and word F1 across pages. Two offline scoring
  passes on the same verified replies produced byte-identical JSON.
  Median response time was 12.0 seconds. The replies contained 357
  `[illegible]` markers. Paid API spend, Gemini and Claude calls, Colab
  compute units, and Mac-heavy-lock acquisitions were zero.
- **Variation.** The intervals use 10,000 resamples of the 40 pages
  (seed 0). NES ranged from 34.10% on LVI to 91.38% on XXIII.
  The single read leaves run-to-run variation unmeasured.
- **Scope.** The measures describe one writer and one diary fragment.
  The pinned CHURRO-DS audit found zero confirmed overlaps. The model’s
  wider training exposure is unknown.

[Score data](ext-l19-gpt-6.2-sol.json)
