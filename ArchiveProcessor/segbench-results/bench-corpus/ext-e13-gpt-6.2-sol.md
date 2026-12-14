# GPT-6.2 Sol on E13, Japanese kuzushiji earthquake reports

Measured 2026-12-14 under W52.bench-lang-script-expand.

GPT-6.2 Sol scored **53.06% normalized edit similarity (NES)** and
**75.25% word F1**. It returned Japanese text on **40/40** openings and marked
at least one passage illegible on 30. The 95% page bootstrap interval for
mean NES was **48.26% to 57.66%**. On scan 15, the reference interleaves
neighboring damage-table columns by row. Sol finished the fifth district's
entry before starting the sixth. Differences in recognition and reading
order both affected the sequence score.

## Measurement card

- **Truth.** The Earthquake Research Institute Library, The University of
  Tokyo, supplies the facsimile of L000455. Minna de Honkoku supplies a
  completed transcription for each sampled opening. The references retain
  the transcribed spelling, punctuation and repetition marks, flatten
  split-column notes, and omit ruby readings. The underlying transcription
  can contain individual errors and orthographic variation.
  [Rights and reconstruction](README.md#e13--japanese-kuzushiji-earthquake-reports-1855-or-later).
- **Selection.** Forty consecutive full manuscript openings, IIIF canvases
  3–42, were frozen before scoring. Every scan and reference matched its
  manifest SHA-256. One benchmark page is one scan of a two-page opening.
  [Frozen manifest](manifest-ext-v1.jsonl).
- **Comparison.** The signed-in Codex subscription sent each 3,000-pixel-wide
  scan to exact `gpt-6.2-sol` at low effort using the shared whole-page OCR
  prompt. The shared extension-v1 scorer weights each opening equally.
  Normalized edit similarity (NES) measures agreement in character sequence.
  Word F1 measures unordered overlap, treating CJK characters as individual
  tokens.
- **Noise and timing.** The interval uses 10,000 page resamples with seed 0
  and describes variation within the manuscript. Collection took 298.9
  seconds with up to four requests in flight. The median request took
  23.22 seconds, and the 40 requests returned 27,624 output tokens.
  The run used $0 API spend, 0 Colab compute units, zero Colab GPU calls,
  zero Mac-heavy-lock acquisitions and zero Gemini or Claude calls.
- **Scope.** The results cover one manuscript and one run. The flat text
  scores combine text recognition and reading order. Row and column
  associations for numeric values remain unmeasured.
  GPT-6.2 Sol's training exposure to the public manuscript is unknown.
  [Corpus overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#e13-japanese-kuzushiji-earthquake-reports-freeze--2026-12-14).

The receipts are in the external staging folder under
`extension-v1/routes/gpt-6.2-sol-low-panel/E13/`. Set
`BENCH_CORPUS_CACHE` to that staging folder. The verified cache supports
`n7_sol.py run --stratum E13` and `n7_sol.py report --stratum E13` without
additional OCR calls.
[Aggregate and per-page metrics](ext-e13-gpt-6.2-sol.json).
