# GPT-6.2 Sol on Wolof Ajami poetry

Measured 2026-12-14 on forty full manuscript scans from *Yeneen mbindum
Serigne Mor Kayre*. Exact GPT-6.2 Sol at low effort returned Arabic-script
text on **40/40** pages. Mean normalized edit similarity (NES) was
**42.77%** (95% page-bootstrap interval 41.18%–44.42%).
Mean word F1 was **4.74%** (3.79%–5.81%).

## Measurement card

- **Reference.** A specialist transcribed the manuscript in Wolof
  Ajami and a second reader reviewed it. The manual ALTO references
  retain the written letters, vowel marks, numerals and Arabic phrases.
  All 610 nonempty lines were checked against the source images for
  alignment. [Rights and reconstruction](README.md#n45--wolof-ajami-poetry).
- **Selection.** Forty evenly spaced full scans drawn from 63 eligible
  single-column pages. The British Library dates the texts to 1903–1907
  and records the Kayre family’s home in Touba as the location of the
  original. [Source record](https://searcharchives.bl.uk/catalog/040-002501009).
- **Comparison.** One signed-in ChatGPT subscription response per page
  with exact `gpt-6.2-sol` at low effort. The extension-v1 scorer
  gives each page equal weight. NES measures character sequence
  agreement and word F1 measures word recovery. The primary score
  includes combining marks. The model supplied 32 illegibility markers
  across 17 pages.
- **Noise.** The intervals use 10,000 page resamples with replacement
  and seed 0. They describe variation across pages from this manuscript.
  Two scoring passes reproduced the score JSON byte for byte.
- **Scope.** This is one reader on one manuscript. The pinned CHURRO-DS
  audit found zero confirmed overlaps across 99,491 metadata and image-byte
  records and 2,340 decoded development and test images. The source is
  public and the reader’s training exposure is unknown.
  [Freeze and overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#n45-wolof-ajami-poetry-freeze--2026-12-14).

The median request took 27.6 seconds. Collection took
316.6 seconds with up to four requests in flight. The forty requests
used 18.1 request-minutes and 33,617 output tokens. The
run used $0 API spend, zero Gemini or Claude calls, zero Colab calls or
compute units, and zero Mac-heavy-lock acquisitions.
[Aggregate and per-page scores](ext-n45-gpt-6.2-sol.json).
