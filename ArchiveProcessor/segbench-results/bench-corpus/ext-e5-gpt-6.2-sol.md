# GPT-6.2 Sol on E5, German Antiqua print

Measured 2026-12-13 under W52.bench-lang-script-expand.

GPT-6.2 Sol returned text on all 40 pages and scored **99.41% normalized edit
similarity (NES)** and **97.42% word F1**.

| Edition | Pages with text | Mean NES | Mean word F1 |
|---|---:|---:|---:|
| Justus von Liebig, *Chemische Briefe*, sixth edition (1878) | 20 / 20 | 99.45% | 97.72% |
| Alfred Wegener, *Die Entstehung der Kontinente und Ozeane*, fourth edition (1929) | 20 / 20 | 99.38% | 97.11% |
| All E5 | **40 / 40** | **99.41%** | **97.42%** |

## Measurement card

- **Truth.** The references come from pinned German Wikisource revisions with
  two-proofreader validation. The freeze checked the folios, page boundaries and
  flagged body-text differences against the scans. References retain historical
  spelling, printed headings, folios, citations and page-break fragments. They
  join words split across lines within a page and omit printer signatures and
  ornamental rules. Credit German Wikisource contributors under CC BY-SA 4.0.
  [E5 freeze audit and source credits](../../../execution-plans/items/W52.bench-lang-script-expand.md#e5-german-antiqua-freeze--2026-12-13).
- **Selection.** The frozen E5 draw contains 20 pages from each of two scientific
  books in German Antiqua, a roman serif typeface. The runner verified the
  SHA-256 of each scan and reference against the extension manifest.
  [Extension manifest](manifest-ext-v1.jsonl).
- **Comparison.** Exact `gpt-6.2-sol` at low effort through the signed-in Codex
  subscription. Each request used one frozen full-page JPEG and the shared panel
  prompt. Liebig pages were 960 pixels wide and Wegener pages were 500 pixels
  wide. The `extension-v1` scorer gives each page equal weight. Normalized edit
  similarity (NES) measures how closely the text matches in reading order.
  Word F1 measures normalized word overlap regardless of order. E5 has no
  frozen search targets. The same model and setting have existing results on
  the 895-page public benchmark and the 96 owner pages.
  [Earlier Sol results](../gpt-subscription-ocr-full.md).
- **Noise and timing.** The 95% interval for mean NES is **99.26% to 99.54%**
  from 10,000 page bootstrap samples with seed 0. It describes variation across
  these pages. Collection took 142.9 seconds with up to four requests in flight.
  The median request took 11.77 seconds. Requests totaled 8.3 minutes and 29,366
  output tokens reported by Codex. The slice used $0 API spend, 0 Colab compute
  units and no Mac-heavy lock.
- **Scope.** E5 has one reading per page from one model. Edition, content,
  layout and image resolution vary together, so the edition scores do not
  isolate the effect of resolution. Both editions are printed books. The
  freeze found no page matches in the CHURRO-DS material it checked. Overlap
  with undisclosed training data is unknown.

Reproduce from the repository root in zsh with the signed-in Codex CLI and the
project's scoring environment.

```zsh
umask 077
python3 ArchiveProcessor/scripts/segbench/corpus/n7_sol.py run --stratum E5
"$HOME/Library/Caches/ArchiveSuiteRehearsal/torch-env/bin/python3" ArchiveProcessor/scripts/segbench/corpus/n7_sol.py report --stratum E5
python3 ArchiveOCRBench/build.py
```

The private resumable receipts are under
`~/Library/Caches/ArchiveSuiteRehearsal/bench-corpus/extension-v1/routes/gpt-6.2-sol-low-panel/E5/`.
A cache-only replay verified all 40 receipts against the model, effort, scan
hash and prompt hash. [Aggregate and per-page metrics](ext-e5-gpt-6.2-sol.json).
