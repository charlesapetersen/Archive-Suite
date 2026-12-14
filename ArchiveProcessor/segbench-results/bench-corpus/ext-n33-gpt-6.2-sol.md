# GPT-6.2 Sol on Gurmukhi print

Measured 2026-12-14 on 40 full pages of the 1896 Lahore edition of
*Sabha Shingar*. Exact GPT-6.2 Sol Low returned Gurmukhi on **40/40**
pages, and the standard parser accepted all 40 replies. Mean normalized
edit similarity (NES) was **97.64%** (95% page-resampling interval
97.42%–97.85%). Mean word F1 was **93.25%** (92.67%–93.81%).

## Measurement card

- **Truth.** Punjabi Wikisource hosts the Municipal Library, Patiala scan of
  the public-domain edition. Its contributors' transcriptions carry CC BY-SA
  4.0. All 40 cleaned page references matched their current validated
  Wikisource revisions byte for byte. [Rights and reconstruction](README.md#n33--gurmukhi-print-1896).
- **Selection.** Forty evenly spaced positions among 367 eligible narrative
  leaves, frozen before collection. Inputs were full-page PNGs with a
  1,600-pixel longer edge. The body references preserve historical spelling
  and leave out running folios and library marks. Some source pages have
  tight or clipped margins.
- **Comparison.** The included Codex subscription ran exact `gpt-6.2-sol`
  at low effort. The extension-v1 scorer weights each page equally.
  NES compares the character sequence with the reference. Word F1 balances
  how many reference words were found with how many returned words matched.
  Mean NES with whitespace removed was **97.14%**. The replies contained
  zero `[illegible]` markers.
- **Variation.** The intervals resample the 40 pages with replacement 10,000
  times using seed 0. Each page was read once. Two offline scoring passes
  produced byte-identical JSON.
- **Scope.** The scores describe one edition of Hindustani printed in
  Gurmukhi. The pinned CHURRO-DS audit found no matches in 99,491 source
  and text records or image-byte hashes, and no decoded-pixel or
  perceptual matches among 2,340 development and test images. Sol's
  training exposure is unknown. [Freeze and overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#n33-gurmukhi-print-freeze--2026-12-14).

The median request took 14.3 seconds. The 40 requests took
238.2 seconds with up to four in flight and recorded 23,911
output tokens. API spend was $0, with zero Gemini or Claude calls, zero
Colab calls or compute units and zero Mac-heavy-lock acquisitions. The scratch
downloads, renders and raw replies were removed after verification.
[Aggregate and per-page scores](ext-n33-gpt-6.2-sol.json).
