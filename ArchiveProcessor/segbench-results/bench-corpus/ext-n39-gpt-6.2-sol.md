# GPT-6.2 Sol on 1908 Tagalog civic history

Measured 2026-12-14 on 40 pages of Sofronio G. Calderón’s
*Pagkatuklas sa ating lupain* (El Renacimiento, Manila, 1908).
Exact `gpt-6.2-sol` at low effort returned text on **40/40** pages.
Mean normalized edit similarity (NES) was **97.73%** (97.44%–98.03%
95% page-bootstrap interval). Mean word F1 was **87.59%** (85.92%–89.29%).

## Measurement card

- **Ground-truth tier (2026-12-17 Hybrid rule).** **Tier 2** (`external-human-unreviewed`): N39 mixes 35 Proofread (level 3) and 5 Validated (level 4) Tagalog Wikisource revisions.
- **Truth.** Tagalog Wikisource provides 35 proofread and five validated
  references paired to the American Philosophical Society Library scan.
  Scoring includes the body, section headings and inset quotations.
  It omits folios, footnotes, their callouts and printer signatures.
  All 40 full pages were visually checked. The PDF’s older OCR layer
  corroborated the page pairings at 94.26%–99.37% normalized character
  agreement. The proofread public text serves as the reference, with
  remaining transcription and scan imperfections contributing to the score.
  [Rights and reconstruction](README.md#n39--tagalog-civic-history).
- **Selection.** Forty full pages from printed folios 3–62. The frozen
  draw covers Calderón’s original historical prose on geography, voyages
  and early encounters. It omits the chapters on the first Mass and
  conversion and leaves with weak pairing evidence. The 40 novel pages
  previously under N39 have been retired.
  [Replacement record](../../../execution-plans/items/W52.bench-source-memorization-audit.md#n39-tagalog-civic-history-replacement--2026-12-14).
- **Comparison.** One signed-in ChatGPT subscription reading per page
  with exact `gpt-6.2-sol` at low effort. The extension-v1 scorer weights
  pages equally. NES measures character sequence agreement. Word F1
  measures the overlap of word counts.
  [Aggregate and page scores](ext-n39-gpt-6.2-sol.json).
- **Noise.** The intervals use 10,000 page resamples with replacement
  and seed 0. They describe page variation within this edition.
  Two offline scoring passes produced byte-identical JSON.
- **Scope.** This score covers one Manila imprint of historical Tagalog
  letterpress. The CHURRO-DS check covered 99,491 metadata records,
  40,098 distinct normalized text windows of 64 characters, 7,959,280
  rendered-PNG and native-image byte comparisons, and 93,600 decoded
  development and test comparisons. Zero overlaps were confirmed.
  Public facsimiles and references leave Sol’s training exposure unknown.
  [Pinned audit](n39-calderon-churro-audit.json) ·
  [CHURRO-DS release](https://huggingface.co/datasets/stanford-oval/churro-dataset/tree/cbeaba69179d5de122fbbc9e97b2a7d97942f688).

The median request took 9.5 seconds. The 40 reads totalled
6.5 request-minutes and 18,785 output
tokens, with up to four calls in flight. API spend was $0. Gemini and
Claude calls, Colab calls and compute units, and Mac-heavy-lock
acquisitions were zero.
