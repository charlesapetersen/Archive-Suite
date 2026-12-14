# GPT-6.2 Sol on E11, Western Yiddish community print

Measured 2026-12-14. GPT-6.2 Sol Low returned Hebrew-script text on
**40/40** pages. Mean normalized edit similarity (NES) was **90.95%**
(95% page-bootstrap interval 90.52%–91.39%). Mean word F1 was **69.02%**
(67.64%–70.32%). The model marked unreadable text on seven pages.

## Measurement card

- **Source.** Forty single-page scans of the Amsterdam Ashkenazi
  community's 1737 regulations printed in Vaybertaytsh, a semi-cursive
  Hebrew typeface used for Yiddish. The reference is the corrected
  page-level YidTakNL text export by Ronny Reshef and Mirjam Gutschow.
  [Rights and reconstruction](README.md#e11--western-yiddish-vaybertaytsh-print-1737).
- **Reading and scoring.** Exact `gpt-6.2-sol` with low reasoning effort
  through the included Codex subscription. The prompt asks for historical
  spelling, visible letter marks, running titles, folio labels, large
  section markers and catchwords. The common extension-v1 scorer gives
  each page equal weight. The intervals use 10,000 page resamples with
  seed 0. Removing combining marks raises NES to 94.71%. Sol used
  combining marks on 8/40 pages.
- **Timing and replay.** Median request time was 20.17 seconds. The
  40-page run took 249.4 seconds with up to four requests in flight and
  returned 28,796 output tokens. Two offline score replays produced
  identical JSON. API spend was $0. The run used 0 CU, zero Colab calls,
  zero Mac-heavy-lock acquisitions and zero Gemini or Claude calls.
- **Scope.** The sample covers one Amsterdam imprint. The public
  reference pairs were used to train a Transkribus model. Sol's exposure
  is unknown. [Freeze and overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#e11-western-yiddish-print-freeze--2026-12-14).

Set `BENCH_CORPUS_CACHE` to
`~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-lang-script-expand-20261214-e11/`.
Run `n7_sol.py report --stratum E11` to reproduce the scores offline.
[Aggregate and per-page scores](ext-e11-gpt-6.2-sol.json).
