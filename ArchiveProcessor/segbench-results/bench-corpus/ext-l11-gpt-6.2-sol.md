# GPT-6.2 Sol on Swahili print from Zanzibar

On 2026-12-14, exact GPT-6.2 Sol at low effort returned Swahili text
on **40/40** pages from the 1870 first edition of *Swahili Tales, as
Told by Natives of Zanzibar*. Mean normalized edit similarity (NES)
was **99.59%** (95% page-bootstrap interval 99.44%–99.72%). Mean
word F1 was **98.22%** (97.50%–98.82%). The replies used zero
illegibility markers.

## Measurement card

- **Truth.** The Swahili body text comes from 39 proofread Wikisource
  pages and one validated page, pinned by revision. These public
  references contain 53,576 characters and include section headings,
  verse and riddles. They omit running heads and folios. The owner
  performed zero reference reviews. The Wikisource references predate
  this run. [Rights and reconstruction](README.md#l11--swahili-print-from-zanzibar-1870).
- **Selection.** Forty evenly spaced choices from 207 eligible Swahili
  leaves, based on the scan, language and availability of page
  references. The scan and two independent source pulls reproduced
  the 40 image and 40 reference hashes. [Freeze and overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#l11-zanzibar-swahili-print-freeze--2026-12-14).
- **Comparison.** One response per full-page PNG with an 1,800-pixel
  long side, using exact `gpt-6.2-sol` at low effort on the signed-in
  ChatGPT subscription. The extension-v1 scorer weights pages
  equally. NES measures character sequence agreement. Word F1
  measures word recovery. The run covers this extension stratum.
- **Noise.** The intervals use 10,000 page resamples with replacement
  and seed 0. They describe page variation within this one edition.
  Two offline scoring passes produced identical JSON.
- **Scope.** The result covers one 1870 edition and one reader.
  The pinned CHURRO-DS audit found zero source, text or exact image-byte
  matches among 99,491 records and zero exact-pixel or perceptual
  candidates among 2,340 decoded development and test images. The
  edition and references are public, and GPT-6.2 Sol’s training
  exposure is unknown.

Forty requests ran with up to four in flight, taking 121.2 seconds.
Median request time was 9.85 seconds, for 6.7 total request-minutes
and 18,664 output tokens. API spend was $0, with zero Gemini or Claude
calls, Colab calls or compute units, and Mac-heavy-lock acquisitions.
[Aggregate and per-page scores](ext-l11-gpt-6.2-sol.json).
