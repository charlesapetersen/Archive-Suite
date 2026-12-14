# GPT-6.2 Sol on N22, Gujarati book print

Measured 2026-12-14. GPT-6.2 Sol Low returned Gujarati body text on all
40 pages. Mean normalized edit similarity (NES) was **98.06%** (95%
page-bootstrap interval 97.81%–98.29%) and mean word F1 was **95.10%**
(94.32%–95.81%).

| Edition | Pages | NES | Word F1 |
|---|---:|---:|---:|
| *Ek Dharmayuddha* (1923) | 20 | 97.70% | 93.80% |
| *Bardoli Satyagrahno Itihas* (1929) | 20 | 98.42% | 96.40% |

## Measurement card

- **Source.** The draw contains full embedded JPEGs from two Gujarati
  books by Mahadevbhai Desai. The validated Gujarati Wikisource body
  transcriptions preserve historical spelling and punctuation. Running
  heads, folios and scan watermarks fall outside the transcription task.
  [Rights and reconstruction](README.md#n22--gujarati-book-print-19231929).
- **Reading and scoring.** The signed-in Codex subscription ran exact
  `gpt-6.2-sol` at low effort with a Gujarati body-text prompt. NES measures
  character sequence agreement and word F1 measures word overlap. Both use
  the extension-v1 scoring convention and give each page equal weight.
  Intervals use 10,000 page resamples with seed 0.
- **Timing and replay.** The resume verified and reused 11 existing
  receipts and collected the remaining 29 in 129.8 seconds with up to four
  requests in flight. Across all 40 receipts, median request time was 11.53
  seconds and output totaled 23,137 tokens. Offline replay verified all 40
  model, prompt and image identities and reproduced the score JSON byte
  for byte. The run used $0 API spend, 0 Colab compute units, zero Colab
  calls, zero Mac-heavy-lock acquisitions and zero Gemini or Claude calls.
- **Scope.** The draw covers selected body-text pages from two editions
  by one author. The scans and references are publicly accessible, and
  Sol's training exposure is unknown.
  [Freeze and overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#n22-gujarati-book-print-freeze--2026-12-14).

Set `BENCH_CORPUS_CACHE` to
`~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-lang-script-expand-20261214-n22/`.
Use `n7_sol.py report --stratum N22` to replay scoring from the private
receipts without model calls. [Aggregate and per-page scores](ext-n22-gpt-6.2-sol.json).
