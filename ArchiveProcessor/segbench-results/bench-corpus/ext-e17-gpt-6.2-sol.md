# GPT-6.2 Sol on 1870 London Swahili print

Exact `gpt-6.2-sol` at low effort returned text on **40/40** pages.
Mean normalized edit similarity (NES) was **99.67%** with a 95%
page-resampling interval of **99.55%–99.78%**. Mean word F1 was
**98.87%**, with an interval of **98.41%–99.24%**.

## Measurement card

- **Ground-truth tier (2026-12-17 Hybrid rule).** **Tier 2** (`external-human-unreviewed`): all 40 E17 Swahili Wikisource revisions are single-proofreader Proofread (level 3), not Validated (level 4).
- **Truth.** Forty pinned, proofread Wikisource page revisions supply
  52,406 reference characters. They cover the Swahili body, headings,
  inset verse and riddles, including visible fragments of split words.
  Running heads, folios and digitization marks are omitted. The
  references carry CC BY-SA 4.0. The 1870 edition is public domain.
  [Rights and reconstruction](README.md#e17--london-swahili-print-1870).
- **Selection.** Forty Swahili leaves distributed through the Bell &
  Daldy edition of *Swahili Tales*, with a London imprint and tales
  supplied by Zanzibari storytellers. The printed folios and a text
  alignment check confirmed the page pairings. All 80 image and
  reference hashes matched on reconstruction. This is the benchmark’s
  sole draw from the 1870 edition.
  [Title-page imprint](https://en.wikisource.org/wiki/Page:Swahili_tales.djvu/7).
- **Comparison.** One completed subscription read per leaf at low
  effort. The extension scorer averaged NES and word F1 by page. Two
  offline passes produced byte-identical score data. Median response
  time was 8.1 seconds. There were zero `[illegible]` markers. Paid API
  spend, Gemini and Claude calls, Colab compute units, and Mac-heavy-lock
  acquisitions were zero.
- **Variation.** Intervals use 10,000 page resamples (seed 0). Page NES
  ranged from 98.33% on printed page 210 to 100% on six pages.
- **Scope.** The score describes one legible, nineteenth-century
  Latin-script Swahili edition. The pinned CHURRO-DS audit found zero
  confirmed matches. The model's training exposure to this edition is
  unknown.
  [Freeze and audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#e17-london-swahili-print-freeze--2026-12-14).

[Score data](ext-e17-gpt-6.2-sol.json)
