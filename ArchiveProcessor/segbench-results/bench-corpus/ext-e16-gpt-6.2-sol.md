# GPT-6.2 Sol on E16, Indonesian newspapers

Measured 2026-12-14. GPT-6.2 Sol returned text on **40/40** scans of
1960–1965 Indonesian newspapers. Mean **word F1 was 86.38%** (95%
page-bootstrap interval 83.32%–89.16%). Mean normalized edit similarity
(NES) was **35.60%** (95% interval 33.44%–37.78%). The published article
order can differ from printed order, so word F1 is the primary measure
of article text recovery.

| Newspaper | Pages | Word F1 | NES |
|---|---:|---:|---:|
| *Bintang Timur* | 9 | 84.10% | 34.71% |
| *Duta Masjarakat* | 13 | 84.55% | 36.27% |
| *Indonesia Merdeka* | 18 | 88.84% | 35.55% |

## Measurement card

- **Source.** HistoriKorpus v2 marks the Khastara scans with Public Domain
  Mark 1.0 and licenses 536 selected manual article transcriptions under
  CC BY 4.0. The frozen inputs are full scans with a 3,600-pixel long edge.
  References cover article titles and bodies and retain historical spelling.
  They omit advertisements, image captions and other page furniture.
  [Rights and reconstruction](README.md#e16--indonesian-newspapers-19601965).
- **Reading and scoring.** Exact `gpt-6.2-sol` at low effort read each
  scan once through the signed-in Codex subscription. The prompt asks for
  printed article order and follows the reference's article scope.
  The reference joins articles in source ID order. NES measures character
  sequence agreement and includes article order differences. Word F1 measures
  overlap of words without using their order. Each page has equal weight.
  The intervals use 10,000 page resamples with seed 0.
- **Timing and replay.** Collection took 1250.1 seconds with up to
  four requests in flight. Median request time was 99.74 seconds
  and the run generated 231,464 output tokens. The model used
  the explicit `[illegible]` marker on 34/40 pages.
  Offline replay verified the page, prompt, and model receipts and reproduced
  the score JSON byte for byte. The run used $0 API spend, 0 Colab compute
  units, zero Colab calls, zero Mac-heavy-lock acquisitions, and zero
  Gemini or Claude calls.
- **Scope.** This is one reader on three titles. The source may omit
  parts of a page, and its article order prevents interpreting NES as
  a direct test of reading order. The overlap audit found no matches in
  the checked benchmark pairs or CHURRO-DS evidence. Sol's prior exposure
  to these newspapers is unknown.
  [Freeze and audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#e16-indonesian-newspaper-freeze--2026-12-14).

Set `BENCH_CORPUS_CACHE` to
`~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-lang-script-expand-20261214-e16/`.
Use `n7_sol.py run --stratum E16` to verify the complete cached run and
`n7_sol.py report --stratum E16` to recompute the measurements.
[Aggregate and per-page scores](ext-e16-gpt-6.2-sol.json).
