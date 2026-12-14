# GPT-6.2 Sol on E12, Nanjing Provisional Government Gazette

Measured 2026-12-14 under W52.bench-lang-script-expand.

GPT-6.2 Sol scored **82.89% normalized edit similarity (NES)** and
**96.64% word F1**. It returned Han characters on **40/40** pages. The
95% page-bootstrap interval for mean NES was **79.90%–85.54%**.
The 32 prose pages averaged **85.25% NES**, and the eight full-page
tables averaged **73.47% NES**. Both groups had about **97% token
overlap**. A whitespace-free diagnostic scored **83.61% NES**.

## Measurement card

- **Reference.** Pinned Chinese Wikisource transcriptions with 10 validated
  and 30 proofread pages. References keep Wikisource's punctuation and
  table sequence. Readable running titles and folios were added from
  the scans. The sample includes reproduced handwriting and typeset
  vertical text. [Rights and reconstruction](README.md#e12--nanjing-provisional-government-gazette-1912).
- **Selection.** Ten complete scans each from issues 1, 2, 11 and 16
  of the public-domain Nanjing gazette, January–February 1912. Eight
  pages have full-page tables. All 40 images and references have frozen
  SHA-256 digests. [Manifest](manifest-ext-v1.jsonl).
- **Comparison.** Exact `gpt-6.2-sol` at low effort, using the shared
  full-page panel prompt through the signed-in Codex subscription.
  The shared extension scorer gives each page equal weight. NES measures
  character sequence agreement. Word F1 counts Han characters as
  individual tokens and ignores position.
- **Timing and replay.** The run took 169.8 seconds with up to four
  requests in flight. Median request time was 12.24 seconds and the
  replies used 21,651 output tokens. The confidence interval uses
  10,000 page resamples with seed 0. A cache-only replay verified all
  40 receipts and reproduced the aggregate byte for byte. The run used
  $0 API spend, 0 Colab compute units, zero Colab calls, zero
  Mac-heavy-lock acquisitions and zero Gemini or Claude calls.
- **Scope.** Four issues from one publisher, one OCR route and one prompt.
  The full-page tables come from one issue. They test text sequence and
  token recovery. Table cell structure was outside the scoring protocol.
  The overlap audit covers all CHURRO-DS metadata and references and
  126 relevant scan images. Sol's own training exposure is unknown.
  [Freeze and overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#e12-republican-chinese-gazette-freeze--2026-12-14).

Set `BENCH_CORPUS_CACHE` to
`~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-lang-script-expand-20261214-e12/`.
Run `n7_sol.py run --stratum E12` to verify the cached receipts and
`n7_sol.py report --stratum E12` to recreate the scores.
[Aggregate and per-page metrics](ext-e12-gpt-6.2-sol.json).
