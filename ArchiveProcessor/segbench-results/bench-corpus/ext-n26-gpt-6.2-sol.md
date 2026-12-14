# GPT-6.2 Sol on Sahidic Coptic print

Measured 2026-12-14 on 40 pages of Georgy Sobhy’s 1919 Cairo edition of
*The Martyrdom of Saint Helias*. Exact GPT-6.2 Sol Low returned Coptic
letters on **40/40** pages. Mean normalized edit similarity
(NES) was **83.07%** (95% page-resampling interval 81.87%–84.13%).
Mean word F1 was **36.20%** (34.08%–38.28%).

## Measurement card

- **Truth.** The reference uses Coptic Scriptorium’s CC BY 4.0
  transcription of the 1919 edition. Lydia Bremer-McCollum and Caroline
  T. Schroeder are the release’s named annotators. The source is the
  University of Toronto’s public-domain scan. All 40 printed folios
  were checked visually and the letters on those pages matched the
  editorial project’s working transcription. The two references share
  an editorial source. [Rights and reconstruction](README.md#n26--sahidic-coptic-print-cairo-1919).
- **Selection.** Forty pages spaced evenly across 58 complete and
  letter-aligned pages, frozen before collection. Uncropped PNGs use a
  1,600-pixel longer edge. Read the left body column first, preserving
  abbreviations, punctuation and supralinear marks and omitting the
  printed apparatus. Seven pages with differences between the working
  and released references were excluded before the draw.
- **Comparison.** Exact `gpt-6.2-sol` at low effort through included
  ChatGPT subscription usage. The standard extension-v1 scorer weights
  pages equally. NES measures the similarity of character sequences.
  Word F1 balances how many reference words were found with how many
  returned words matched.
  Mean NES with whitespace removed was **84.27%**. The parser
  accepted text on 40/40 pages and counted 15 `[illegible]` markers
  on 11 pages.
- **Noise.** Intervals resample the 40 pages 10,000 times with replacement
  using seed 0. Each page has one reading. Two offline scoring passes
  produced byte-identical JSON.
- **Scope.** This result describes one Cairo edition with two columns
  of Coptic print and the transcription’s spelling, word grouping and
  treatment of marks. The pinned CHURRO-DS audit found no confirmed
  matches across 99,491 records and their image hashes, and no
  duplicates among the 2,340 decoded development and test images.
  Sol’s training exposure is unknown.
  [Freeze and overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#n26-sahidic-coptic-print-freeze--2026-12-14).

The median request took 62.4 seconds. Collection took 741.1 seconds
with up to four requests in flight and recorded 114,486 output tokens.
API spend was $0, with zero Gemini or
Claude calls, zero Colab calls or compute units and zero Mac-heavy-lock
acquisitions.
[Aggregate and per-page scores](ext-n26-gpt-6.2-sol.json).
