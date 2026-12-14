# GPT-6.2 Sol on E4, French and Italian print

Measured 2026-12-13 under W52.bench-lang-script-expand.

GPT-6.2 Sol returned text on all 40 pages and scored **98.38% normalized edit
similarity (NES)** and **92.92% word F1**.

| Edition | Pages with text | Mean NES | Mean word F1 |
|---|---:|---:|---:|
| Emmanuel-Joseph Sieyès, *Dire sur la question du Veto royal* (French, 1789) | 10 / 10 | 95.88% | 82.35% |
| Pippo Vigoni, *Abissinia, giornale di un viaggio* (Italian, 1881) | 20 / 20 | 99.18% | 96.22% |
| Jean-Adolphe Alhaiza, *Cybèle, voyage extraordinaire dans l'avenir* (French, 1904) | 10 / 10 | 99.28% | 96.90% |
| All E4 | **40 / 40** | **98.38%** | **92.92%** |

## Measurement card

- **Truth.** All 40 references come from pinned French or Italian Wikisource
  revisions checked by a second contributor. The freeze verified folios and page
  boundaries against the scans, used local Tesseract alignment to flag
  discrepancies for visual review, and corrected four Wikisource readings. The
  references retain historical spelling, long s, ligatures, printed notes and
  page-break fragments. Credit Wikisource contributors under CC BY-SA 4.0.
  [E4 freeze audit and source credits](../../../execution-plans/items/W52.bench-lang-script-expand.md#e4-french-and-italian-print-freeze--2026-12-13).
- **Selection.** E4 contains 20 French and 20 Italian pages from three editions.
  The frozen draw covers a political pamphlet printed with long s, a travel
  journal and a novel. The runner verified every scan and reference against its
  SHA-256 checksum in the extension manifest.
  [Extension manifest](manifest-ext-v1.jsonl).
- **Comparison.** Each request sent one frozen full-page, 1,280-pixel-wide PNG
  with the shared panel prompt to exact `gpt-6.2-sol` at low effort through the
  signed-in Codex subscription. The `extension-v1` scorer gives each page equal
  weight and preserves long s and ligatures. NES measures how closely the text
  matches in reading order. Word F1 measures normalized word overlap regardless
  of order. E4 has no frozen search targets. The same model and setting have
  existing results on the 895-page public benchmark and the 96 owner pages.
  [Earlier Sol results](../gpt-subscription-ocr-full.md).
- **Noise and timing.** The 95% interval for mean NES is **97.89% to 98.83%**
  from 10,000 page bootstrap samples with seed 0. It describes variation across
  these pages. Collection took 124.1 seconds with up to four requests in flight.
  The median request took 10.58 seconds. Requests totaled 6.9 minutes and 18,990
  output tokens reported by Codex. The slice used $0 API spend, 0 Colab compute
  units and no Mac-heavy lock.
- **Scope.** E4 has one reading per page from one model. The editions differ in
  type, language, period and genre, so their scores cannot isolate any single
  factor. The freeze found no whole-text or image matches within the CHURRO-DS
  material it checked. Overlap with undisclosed model training data is unknown.

Reproduce from the repository root in zsh with the signed-in Codex CLI and the
project's scoring environment.

```zsh
umask 077
python3 ArchiveProcessor/scripts/segbench/corpus/n7_sol.py run --stratum E4
"$HOME/Library/Caches/ArchiveSuiteRehearsal/torch-env/bin/python3" ArchiveProcessor/scripts/segbench/corpus/n7_sol.py report --stratum E4
python3 ArchiveOCRBench/build.py
```

The private resumable receipts are under
`~/Library/Caches/ArchiveSuiteRehearsal/bench-corpus/extension-v1/routes/gpt-6.2-sol-low-panel/E4/`.
A cache-only replay verified all 40 receipts against the model, effort, scan
hash and prompt hash. [Aggregate and per-page metrics](ext-e4-gpt-6.2-sol.json).
