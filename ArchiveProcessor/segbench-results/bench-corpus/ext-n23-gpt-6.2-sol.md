# GPT-6.2 Sol on N23, 1923 Siamese diplomatic records

Measured 2026-12-14 under W52.bench-lang-script-expand.

GPT-6.2 Sol returned Thai text on **40/40** pages and scored **95.88%
normalized edit similarity (NES)** and **44.43% word F1**. The 95% page
bootstrap interval for mean NES was **95.30%–96.35%**.

The shared scorer groups Thai text into tokens at whitespace boundaries
for word F1, so moving a space can change multiple token matches. Removing
whitespace from both texts gave **98.51% NES** as a diagnostic.

## Measurement card

- **Truth.** The 1923 Bangkok edition records the 1850–1851 U.S. diplomatic
  mission to Siam. The reference uses proofread Thai Wikisource revisions
  with historical spellings, folios, lists and printed notes. It flattens
  type styling and omits web navigation and later library stamps.
  [Rights and reconstruction](README.md#n23--thai-diplomatic-print-1923).
- **Selection.** Forty consecutive full scans, DjVu pages 9–48, from
  the first substantive page. The manifest pins each scan, transcription
  revision and SHA-256 digest. [Manifest](manifest-ext-v1.jsonl).
- **Comparison.** Exact `gpt-6.2-sol` at low effort used the shared
  full-page panel prompt via the signed-in Codex subscription. The
  extension-v1 scorer gives each page equal weight. NES measures
  agreement in character sequence, including normalized spaces.
- **Noise and timing.** The interval uses 10,000 page resamples with
  seed 0. Collection took 203.0 seconds with up to four requests in
  flight. Median request time was 16.96 seconds. The 40 replies used
  30,471 output tokens. A cache-only replay verified all 40 receipts
  and reproduced the score file byte for byte. The run used $0 API
  spend, 0 Colab compute units, zero Colab calls, zero Mac-heavy-lock
  acquisitions and zero Gemini or Claude calls.
- **Scope.** This is one Thai print edition, measured with one reader
  and one prompt. Training exposure to the edition and Wikisource
  references is unknown.
  [Overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#n23-thai-diplomatic-print-freeze--2026-12-14).

To replay, [reconstruct the input pairs](README.md#n23--thai-diplomatic-print-1923)
in a scratch benchmark cache. Put each PNG and TXT under
`extension-v1/kept/N23/` with the name `siamese-american-envoy-1923__scan-NN`.
Copy the `extension-v1/routes/gpt-6.2-sol-low-panel/N23/` receipts from
`~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-lang-script-expand-20261214-n23/`
into the scratch cache. With `BENCH_CORPUS_CACHE` pointing to scratch,
`n7_sol.py run --stratum N23` verifies the receipts and
`n7_sol.py report --stratum N23` reproduces the aggregate.
[Aggregate and per-page metrics](ext-n23-gpt-6.2-sol.json).
