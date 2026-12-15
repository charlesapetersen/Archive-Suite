# GPT-6.2 Sol on a 1924 Vietnamese Quốc ngữ administrative survey

Measured 2026-12-14 on 40 pages of Henri Cucherousset's *Xứ Bắc-kỳ ngày
nay*, translated by Trần Văn Quang (Éditions de l'Éveil économique, Hanoi,
1924). Exact `gpt-6.2-sol` at low effort returned text on **40/40**
pages. Mean normalized edit similarity (NES) was **99.54%**
(99.45%–99.62% 95% page-bootstrap interval). Mean word F1 was
**98.86%** (98.66%–99.05%).

## Measurement card

- **Truth.** Forty validated Vietnamese Wikisource page revisions supply
  64,116 reference characters. The reference retains the
  original spelling, diacritics, chapter headings and page-edge fragments.
  It omits folios, illustration captions and digitization marks. Any
  remaining transcription errors contribute to the measured disagreement.
  [Facsimile and reference credits](README.md#n12--vietnamese-quốc-ngữ-administrative-survey-1924).
- **Selection.** Forty full scans at 1,800 pixels on the longer edge
  from printed folios 15–76. They cover public health, education,
  infrastructure, commerce and village administration. The sample omits
  covers, maps, contents and weak or caption-dominated leaves. Each leaf
  has a new ID. Two reconstructions matched all 80 frozen asset hashes.
  [Selection and provenance](../../../execution-plans/items/W52.bench-lang-script-expand.md#n12-vietnamese-administrative-survey-replacement--2026-12-14).
- **Comparison.** One included-subscription reading per page with exact
  `gpt-6.2-sol` at low effort. The `extension-v1` scorer weights pages
  equally. NES measures character sequence agreement. Word F1 measures
  overlap of word counts. Two offline replays produced identical JSON.
  [Aggregate and page scores](ext-n12-gpt-6.2-sol.json).
- **Noise.** The intervals use 10,000 page resamples with replacement
  and seed 0. They describe variation within this draw.
- **Scope.** The result covers one Hanoi survey in historical Vietnamese
  Latin print. VietAge-OCR yielded zero matches across 6,672 source and
  text records and 266,880 decoded image comparisons. CHURRO-DS yielded
  zero matches across 99,491 source and text records and 93,600 decoded
  development and test comparisons. The CHURRO-DS training comparison
  covered identifiers and text. The public facsimile and transcription
  leave Sol's training exposure unknown.
  [Pinned overlap audit](n12-tonkin-overlap-audit.json) ·
  [Historical novel measurement](https://github.com/charlesapetersen/Archive-Lab/blob/2407692d5/ArchiveProcessor/segbench-results/bench-corpus/ext-n12-gpt-6.2-sol.md).

The median read took 10.86 seconds. The 40 reads totalled
7.6 request-minutes and 23,494 output
tokens, with up to four simultaneous requests. Paid API spend, Gemini
and Claude calls, Colab calls and compute units, and Mac-heavy-lock
acquisitions were zero.

For offline scoring, reconstruct the pages as described in the corpus
README and copy the local receipts into `receipts/` alongside the rendered
`pages/`. Run the existing report command with `--stratum N12 --stage-root`
pointing to that directory. The cache location is
`~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-source-memorization-audit-20261214-n12/receipts/`.
