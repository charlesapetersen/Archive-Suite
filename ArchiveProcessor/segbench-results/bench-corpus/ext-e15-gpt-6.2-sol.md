# GPT-6.2 Sol on E15, declassified Pentagon Papers typescript

Measured 2026-12-14 under W52.bench-lang-script-expand.

GPT-6.2 Sol scored **95.54% normalized edit similarity (NES)** and
**97.82% word F1**, with text on **40/40** pages. The 95% page bootstrap
interval for mean NES was **90.96%–99.06%**.

The nine pages with tables or contents columns scored **81.70% NES**.
The other 31 scored **99.56% NES**. Both groups scored about **98% word
F1**. On the two pages with the lowest NES, the response grouped the
treaty excerpts by column while the reference moves across each row.
High word overlap can hide changes in which passages appear together.

## Measurement card

- **Truth.** Scans from the National Archives’ release of Part IV.A.1,
  *NATO and SEATO: A Comparison*. English Wikisource provides validated
  references. The text includes the original markings, added
  declassification stamps, folios, and notes. It follows the
  Wikisource spelling and punctuation and omits typographic leaders.
  [Rights and reconstruction](README.md#e15--declassified-pentagon-papers-typescript-1969).
- **Selection.** Forty consecutive full scans from PDF pages 4–43 of one
  1969 typescript. Each SHA-256 digest and transcription revision is
  pinned. The table group includes PDF pages 8, 9, 21–23, 34, 36, 42 and
  43. [Manifest](manifest-ext-v1.jsonl).
- **Comparison.** Exact `gpt-6.2-sol` at low effort read the same full-page
  panel prompt on every scan via the signed-in Codex subscription. NES
  measures character sequence agreement. Word F1 counts unordered word
  overlap. The shared extension-v1 scorer gives every page equal weight.
- **Noise and timing.** The interval uses 10,000 page resamples with
  seed 0. Collection took 218.0 seconds with up to four requests in
  flight. Median request time was 15.99 seconds. The 40 replies used
  24,343 output tokens. A cache-only replay verified all receipts and
  reproduced the score file byte for byte. The run used $0 API spend,
  0 Colab compute units, zero Colab GPU calls, zero Mac-heavy-lock
  acquisitions and zero Gemini or Claude calls.
- **Scope.** The results cover one typescript, its table layouts and the
  shared OCR prompt. Previous exposure to this widely available document
  in GPT-6.2 Sol’s training data is unknown.
  [Overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#e15-pentagon-papers-typescript-freeze--2026-12-14).

Set `BENCH_CORPUS_CACHE` to the external staging folder. Raw replies are
under `extension-v1/routes/gpt-6.2-sol-low-panel/E15/`.
`n7_sol.py run --stratum E15` verifies existing receipts and
`n7_sol.py report --stratum E15` reproduces the aggregate.
[Aggregate and per-page metrics](ext-e15-gpt-6.2-sol.json).
