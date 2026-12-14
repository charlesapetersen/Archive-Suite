# GPT-6.2 Sol on L13, Buenos Aires scientific periodical

Measured 2026-12-14. GPT-6.2 Sol returned text on **40/40** pages and
scored **97.53% normalized edit similarity (NES)** and **94.95% word
F1**. The 95% page-bootstrap interval for mean NES was **96.76%–98.17%**.

| Pages | Count | NES | Word F1 |
|---|---:|---:|---:|
| Prose | 32 | 98.15% | 95.13% |
| Pages with tables | 8 | 95.03% | 94.19% |
| Full-page inventory subset | 4 | 91.68% | 95.90% |

## Measurement card

- **Reference.** Spanish Wikisource contributors validated all 40
  page-matched transcriptions. The pinned references preserve historical
  spelling, printed folios and footnotes. Table text follows the printed
  row order. The source and reference rights are documented in the
  reconstruction record. [Rights and reconstruction](README.md#l13--buenos-aires-scientific-periodical-1893).
- **Selection.** Ten complete pages from each of four 1893 issues of
  *Revista del Jardín Zoológico de Buenos Ayres*. The sample was set
  before the reader ran. The 80 asset hashes and the 40 pinned
  transcriptions reproduced from the source receipts. [Manifest](manifest-ext-v1.jsonl).
- **Comparison.** Exact `gpt-6.2-sol` at low effort with the shared
  whole-page prompt through the signed-in Codex subscription. The scorer
  weights each page equally. NES measures the agreement of the character
  sequence. Word F1 measures token recovery without order.
- **Timing and noise.** The run took 133.5 seconds with up to four
  requests in flight. Median request time was 11.04 seconds, with
  24,009 output tokens. The interval uses 10,000 page resamples with
  seed 0. An offline replay verified all 40 receipts and reproduced the
  score JSON byte for byte. The run used $0 API spend, 0 Colab compute
  units, zero Colab calls, zero Mac-heavy-lock acquisitions and zero
  Gemini or Claude calls.
- **Scope.** One 1893 scientific periodical, one reader and one prompt.
  The table results measure flat text recovery and sequence. Table cell
  structure was outside the scoring protocol. Sol's training exposure
  is unknown. [Freeze and CHURRO-DS audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#l13-buenos-aires-periodical-freeze--2026-12-14).

Set `BENCH_CORPUS_CACHE` to
`~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-lang-script-expand-20261214-l13/`.
Use `n7_sol.py run --stratum L13` to verify the cached replies and
`n7_sol.py report --stratum L13` to rebuild the metrics.
[Aggregate and per-page metrics](ext-l13-gpt-6.2-sol.json).
