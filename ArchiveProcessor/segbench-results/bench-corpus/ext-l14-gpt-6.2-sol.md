# GPT-6.2 Sol on Hawaiian print from Honolulu

On 2026-12-14, exact GPT-6.2 Sol at low effort returned Hawaiian text
on **40/40** pages of the 1916–1917 first series of the *Fornander
Collection of Hawaiian Antiquities and Folk-Lore*. Mean normalized
edit similarity (NES) was **99.65%** (95% page-bootstrap interval
99.42%–99.85%). Mean word F1 was **99.94%** (99.89%–99.97%). The
reader marked zero words illegible.

## Measurement card

- **Truth.** The Online Distributed Proofreaders checked the
  transcription published by Project Gutenberg against scans of the
  original edition. The reference covers 106,588 characters of
  Hawaiian body text and section headings. Five digitally joined
  words were split at their printed page boundaries after visual
  checks. Running titles, folios, printer signatures and digitization
  marks are outside the score. [Proofread edition](https://www.gutenberg.org/ebooks/72686) ·
  [Rights and reconstruction](README.md#l14--hawaiian-print-from-honolulu).
- **Selection.** Forty evenly spaced full scans from 148 eligible prose
  pages with at least 1,200 Hawaiian reference characters. Eligibility
  was established from the published edition before model collection.
  A second download and render reproduced all 80 image and reference
  hashes.
- **Comparison.** One response per 1,800 px full-page PNG on the
  ChatGPT subscription, using exact `gpt-6.2-sol` at low effort.
  The extension-v1 scorer weights pages equally. NES measures
  character sequence agreement. Word F1 measures word recovery.
- **Noise.** The intervals use 10,000 page resamples with replacement
  and seed 0. They describe variation across pages of this edition.
  Two offline scoring runs produced byte-identical JSON.
- **Scope.** These results describe one historical print edition and
  one reader. The pinned CHURRO-DS audit found zero source, text or
  exact image-byte matches across 99,491 records and zero perceptual
  or exact-pixel candidates among 2,340 development and test images.
  The book and proofread text are public, and the reader's training
  exposure is unknown.
  [Freeze and overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#l14-hawaiian-print-freeze--2026-12-14).

Collection took 180.0 seconds with up to four requests in flight. The
40 requests had a median time of 14.9 seconds and used 10.0 total
request-minutes and 37,322 output tokens. The run used $0 in paid API
calls, zero Gemini or Claude calls, zero Colab compute units, and zero
Mac-heavy-lock acquisitions.
[Aggregate and per-page scores](ext-l14-gpt-6.2-sol.json).
