# GPT-6.2 Sol on 1908 Chamorro print

Exact `gpt-6.2-sol` at low effort returned text on **40/40** pages.
Mean normalized edit similarity (NES) was **99.34%** with a 95%
page-resampling interval of **99.20%–99.47%**. Mean word F1 was
**99.22%**, with an interval of **99.04%–99.38%**.

## Measurement card

- **Truth.** The public-domain eBible.org transcription supplies
  139,001 characters. Each reference follows the two
  Chamorro body columns and omits headings, verse numbers, folios and
  decorative paragraph marks. The transcription predates the scored
  reader and can reflect minor editorial differences from the print.
  [Rights and reconstruction](README.md#l22--chamorro-and-english-scriptures-1908).
- **Selection.** Eight full pages each from Matthew, Mark, Luke, John
  and Acts in the 1908 American Bible Society edition. The selection
  required page boundaries that could be checked against two digitized
  copies. The translations originated in Guam, and the edition was
  printed in New York. Independent reconstruction reproduced all 80
  asset hashes.
  [Freeze and audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#l22-chamorro-print-freeze--2026-12-14).
- **Comparison.** One completed, model-acknowledged subscription read
  per page at low effort. The standard extension scorer averaged NES
  and word F1 across pages. Two offline scoring passes produced
  byte-identical JSON. The median response took
  16.7 seconds. The reader returned
  0 `[illegible]` markers. Paid API spend,
  Gemini and Claude calls, Colab compute units, and Mac-heavy-lock
  acquisitions were zero.
- **Variation.** Intervals use 10,000 resamples of the 40 pages
  (seed 0). NES ranged from 98.37% on
  leaf-104 to 99.95% on leaf-222.
  The intervals reflect page variation within the selected edition.
- **Scope.** These scores cover printed religious prose from a single
  edition. The pinned CHURRO-DS audit found zero confirmed overlaps.
  The model’s wider training exposure is unknown.
- **Memorization caveat.** The 1908 Chamorro Bible translation is
  available as searchable digital text. Familiar wording may contribute
  to the 99.34% NES, so treat this result as edition-specific.
  [Extension source audit](../../../execution-plans/items/W52.bench-source-memorization-audit.md#full-audit-table).

[Score data](ext-l22-gpt-6.2-sol.json)
