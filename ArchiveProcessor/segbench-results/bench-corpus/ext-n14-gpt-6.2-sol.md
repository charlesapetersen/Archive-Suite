# GPT-6.2 Sol on N14, Ge’ez manuscript handwriting

Measured 2026-12-14. GPT-6.2 Sol Low returned text on **40/40**
folio sides and Ethiopic letters on **40/40**. Mean normalized edit
similarity (NES) was **70.72%** (95% page-bootstrap interval
69.73%–71.67%). Mean word F1 was **67.75%**
(65.62%–69.76%). The model flagged illegible text on
5/40 sides.

## Measurement card

- **Source.** Forty full folio sides of *The Acts of Lālibalā*, British
  Library Or 718, copied in Gondar in 1837–1839. The Beta maṣāḥǝft
  scholarly reference supplies two columns of main text, including rubrics.
  [Rights and reconstruction](README.md#n14--geez-manuscript-handwriting-18371839).
- **Reading and scoring.** Exact `gpt-6.2-sol` at low effort on the included
  Codex subscription. The prompt asks for the main text in column order and
  retains spelling, punctuation and numerals. Strict NES uses the common
  extension-v1 scorer. Word F1 treats Ethiopic punctuation as word boundaries
  and joins OCR line wraps between Ethiopic letters. A separate
  letters-and-digits NES check scores **86.19%**.
  Each page has equal weight. The intervals use 10,000 page resamples with seed 0.
- **Timing and replay.** The 40 requests finished in 382.9 seconds with
  up to four in flight. Median request time was 29.22
  seconds and output totaled 57,454 tokens. Offline replay
  verified the frozen image, reference, model and prompt identities
  and reproduced the score JSON byte for byte. The run used $0 API spend,
  zero Colab calls or compute units, zero Mac-heavy-lock acquisitions, and
  zero Gemini or Claude calls.
- **Scope.** The sample measures one manuscript and the supplied
  scholarly edition. Its facsimiles and transcription are public, and
  Sol’s training exposure is unknown.
  [Freeze and overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#n14-ethiopic-manuscript-freeze--2026-12-14).

Set `BENCH_CORPUS_CACHE` to
`~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-lang-script-expand-20261214-n14/`.
Run `n7_sol.py report --stratum N14` to replay scoring without model calls.
[Aggregate and per-page scores](ext-n14-gpt-6.2-sol.json).
