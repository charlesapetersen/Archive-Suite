# GPT-6.2 Sol on Classical Nahuatl handwriting

**Historical result on the Florentine Codex.** The active L16 draw uses
Ocotelolco and Teotihuacan records. Reproduction uses the
[original manifest and runner](https://github.com/charlesapetersen/Archive-Lab/tree/2407692d5).

Measured 2026-12-14. GPT-6.2 Sol Low returned text on **40/40** folio
sides from Book XII of the Florentine Codex. Mean normalized edit
similarity (NES) was **75.25%** (95% interval 72.18%–77.99%). Mean word
F1 was **40.65%** (38.28%–42.85%). The model marked text illegible on
15 sides.

## Measurement card

- **Source.** Both sides of 20 evenly spaced folios from the 1577
  manuscript. The World Digital Library PDF embeds 525-pixel-wide page
  images. Each scan retains the whole bilingual page. The CC BY 4.0
  reference, edited by Valery A. Berthoud F., covers its Nahuatl text.
  [Rights and reconstruction](README.md#l16--classical-nahuatl-handwriting-1577).
- **Reading and scoring.** Exact `gpt-6.2-sol` at low effort on the
  included Codex subscription. The prompt specifies the handwritten
  Nahuatl column and asks for historical spelling and partial words at
  page breaks. The standard extension-v1 scorer weights each side
  equally. The intervals resample whole folios 10,000 times with seed 0
  to keep the two sides together. Ignoring whitespace raises NES to
  76.69%. The deposit's word spacing sometimes divides what a reader
  writes as one word, which affects word F1.
- **Timing and replay.** Median request time was 16.17 seconds. The
  40-page run took 207.7 seconds with up to four requests in flight and
  recorded 15,306 output tokens. Two offline scoring passes produced
  identical JSON. API spend was $0, with 0 CU, zero Colab calls, zero
  Mac-heavy-lock acquisitions and zero Gemini or Claude calls.
- **Scope.** This result measures the Nahuatl column on one manuscript
  witness at the specified scan resolution. The manuscript and references
  are public, and Sol's exposure to them is unknown.
  [Freeze and overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#l16-florentine-codex-freeze--2026-12-14).

Set `BENCH_CORPUS_CACHE` to
`~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-lang-script-expand-20261214-l16/`.
Run `n7_sol.py report --stratum L16` to reproduce the scores offline.
[Aggregate and per-page scores](ext-l16-gpt-6.2-sol.json).
