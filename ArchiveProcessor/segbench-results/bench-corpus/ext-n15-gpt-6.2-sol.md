# GPT-6.2 Sol on N15, Hausa Ajami poetry

Measured 2026-12-14. GPT-6.2 Sol scored **9.42% normalized edit
similarity (NES)** and **0.28% word F1** on *Infiraji 4*. The 95%
page-bootstrap interval for mean NES was **8.70%–10.32%**.
Individual pages ranged from 5.75%–19.15% NES. It returned text
on 40/40 pages and Arabic-script letters on 35/40.

## Measurement card

- **Reference.** The CC BY 4.0 Ajami HTR collection pairs original PNGs
  with manual ALTO transcriptions. The extraction preserves Hausa Ajami
  characters, vowel marks, numerals and Arabic passages.
  [Rights and reconstruction](README.md#n15--hausa-ajami-poetry).
- **Selection.** Forty full-page photographs of 20th-century Hausa
  Ajami poetry from a single volume, fixed before inference. All 80
  image and reference SHA-256 digests reproduced from source members.
  [Manifest](manifest-ext-v1.jsonl).
- **Comparison.** Exact `gpt-6.2-sol` at low effort used the shared
  whole-page prompt through the signed-in Codex subscription. NES measures
  character sequence agreement, and word F1 measures word recovery without
  order. Each page has equal weight. Removing Unicode combining marks from
  both texts raised mean NES to 11.40%. The primary score retains marks.
- **Timing and replay.** Collection took 189.6 seconds with up to four
  requests in flight. Median request time was 14.96 seconds.
  The run generated 22,914 output tokens. The interval
  uses 10,000 page resamples with seed 0. Offline replay checked all 40
  receipts and reproduced the score JSON byte for byte. The run used $0 API
  spend, 0 Colab compute units, zero Colab calls, zero Mac-heavy-lock
  acquisitions and zero Gemini or Claude calls.
- **Scope.** One work and one reader. The source is a published HTR
  dataset. Sol's training exposure is unknown. The low word recovery
  limits keyword search on this sample.
  [Freeze and overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#n15-hausa-ajami-poetry-freeze--2026-12-14).

Set `BENCH_CORPUS_CACHE` to
`~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-lang-script-expand-20261214-n15/`.
Use `n7_sol.py run --stratum N15` to verify the cached replies and
`n7_sol.py report --stratum N15` to rebuild the metrics.
[Aggregate and per-page metrics](ext-n15-gpt-6.2-sol.json).
