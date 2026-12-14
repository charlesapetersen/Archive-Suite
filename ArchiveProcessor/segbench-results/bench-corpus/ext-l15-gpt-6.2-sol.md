# GPT-6.2 Sol on L15, Danish parish register

Measured 2026-12-14. GPT-6.2 Sol returned text on **40/40** openings and
scored **69.91% normalized edit similarity (NES)** and **65.89% word F1**.
The 95% page-bootstrap interval for mean NES was **64.52%–74.91%**.
Individual openings ranged from 26.70% to 88.50% NES.

## Measurement card

- **Reference.** The Danish National Archives' DiEm HTR project releases
  the original JPEGs and volunteer transcriptions under CC BY 4.0.
  Extracting PAGE and ALTO independently produced the same 3,391
  nonempty lines in the same order. The frozen text preserves the
  transcribers' abbreviations, unclear marks and line-break signs.
  [Rights and reconstruction](README.md#l15--danish-parish-register-16921720).
- **Selection.** Forty consecutive full openings of the Ål parish
  register from 1692–1720, selected before inference. Each scan
  is one evaluation unit. All 80 scan and reference SHA-256
  digests reproduced from the source receipts.
  [Manifest](manifest-ext-v1.jsonl).
- **Comparison.** Exact `gpt-6.2-sol` at low effort with the shared
  whole-page prompt through the signed-in Codex subscription.
  NES measures character sequence agreement and word F1 measures word
  recovery without order. Each opening has equal weight.
- **Timing and replay.** Collection took 292.2 seconds with up to four
  requests in flight. Median request time was 22.49 seconds. The run
  generated 43,806 output tokens. The interval uses 10,000 page
  resamples with seed 0. An offline replay verified all 40 receipts
  and reproduced the score JSON byte for byte. The run used $0 API
  spend, 0 Colab compute units, zero Colab calls, zero Mac-heavy-lock
  acquisitions and zero Gemini or Claude calls.
- **Scope.** The test covers one register and one reader. The source
  is published training data for DiEm HTR. Sol's training exposure
  is unknown. The interval describes variation in this draw.
  [Freeze and CHURRO-DS audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#l15-danish-parish-register-freeze--2026-12-14).

Set `BENCH_CORPUS_CACHE` to
`~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-lang-script-expand-20261214-l15/`.
Use `n7_sol.py run --stratum L15` to verify the cached replies and
`n7_sol.py report --stratum L15` to rebuild the metrics.
[Aggregate and per-page metrics](ext-l15-gpt-6.2-sol.json).
