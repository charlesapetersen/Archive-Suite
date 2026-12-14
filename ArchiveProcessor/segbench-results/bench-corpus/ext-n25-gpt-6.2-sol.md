# GPT-6.2 Sol on N25, Javanese print from 1922 and 1927

Measured 2026-12-14 under W52.bench-lang-script-expand.

GPT-6.2 Sol scored **5.89% normalized edit similarity (NES)** and
**2.45% word F1** on 40 pages. It returned text on **40/40**, used
an illegibility marker on all 40 and wrote Javanese letters on **7/40**.
The 95% page-bootstrap interval for mean NES was **5.21%–6.62%**.
Mean NES was 5.64% on the 1922 edition and 6.17% on the 1927 edition.
Removing whitespace for a diagnostic gave 2.47% NES.

## Measurement card

- **Reference.** Validated Wikisumber page text in Aksara Jawa, with
  historical spellings and any transcribed folios preserved. The
  reference flattens formatting and omits illustration images.
  [Rights and reconstruction](README.md#n25--javanese-book-print-in-aksara-jawa).
- **Selection.** Twenty-one pages of *Dongeng Kucing Setiwelan* (1922)
  and nineteen of *Pamawas Wosing Kawusanan* (1927). Each complete
  page scan is paired with a pinned transcription and SHA-256 digests.
  [Manifest](manifest-ext-v1.jsonl).
- **Comparison.** Exact `gpt-6.2-sol` at low effort used the full-page
  panel prompt through the signed-in Codex subscription. The shared
  extension scorer gives each page equal weight. NES measures character
  sequence agreement. Word F1 counts matching whitespace-delimited
  tokens without regard to their position, so word spacing affects it.
- **Timing and replay.** The run took 222.3 seconds with up to four
  requests in flight. Median request time was 16.57 seconds. The
  replies used 22,245 output tokens. The interval uses 10,000 page
  resamples with seed 0. Cache-only replay verified all 40 receipts and
  reproduced the aggregate byte for byte. The run used $0 API spend,
  0 Colab compute units, zero Colab calls, zero Mac-heavy-lock
  acquisitions and zero Gemini or Claude calls.
- **Scope.** Two editions, one route and one prompt. Sol’s training
  exposure is unknown. The audit records the checked source IDs,
  references and candidate images from CHURRO-DS.
  [Freeze and overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#n25-javanese-print-freeze--2026-12-14).

For a cached replay, set `BENCH_CORPUS_CACHE` to
`~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-lang-script-expand-20261214-n25/`.
Run `n7_sol.py run --stratum N25` to verify the cached receipts and
`n7_sol.py report --stratum N25` to regenerate the aggregate.
[Aggregate and per-page metrics](ext-n25-gpt-6.2-sol.json).
