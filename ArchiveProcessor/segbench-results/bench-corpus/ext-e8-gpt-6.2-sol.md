# GPT-6.2 Sol on E8, polytonic Greek print

Measured 2026-12-13 under W52.bench-lang-script-expand.

GPT-6.2 Sol returned text on all 40 pages and scored **97.33% normalized edit
similarity (NES)** and **95.51% word F1**.

| Edition | Pages with text | Mean NES | Mean word F1 |
|---|---:|---:|---:|
| Panagiotis Axiotis, *Διηγήματα* (short stories, 1899) | 20 / 20 | 96.61% | 92.62% |
| Kostas Karyotakis, *Ελεγεία και Σάτιρες* (poetry, 1927) | 20 / 20 | 98.04% | 98.40% |
| All E8 | **40 / 40** | **97.33%** | **95.51%** |

## Measurement card

- **Truth.** The 40 references use pinned Greek Wikisource revisions validated
  by a second contributor. The freeze checked the folios and page boundaries
  against the scans, used local Tesseract alignment to guide visual review, and
  corrected five leaves. The references retain polytonic accents and breathings,
  historical spelling, printed folios, verse lines and page-break fragments.
  Credit Greek Wikisource contributors under CC BY-SA 4.0.
  [E8 freeze audit and source credits](../../../execution-plans/items/W52.bench-lang-script-expand.md#e8-polytonic-greek-print-freeze--2026-12-13).
- **Selection.** E8 contains 20 short-story pages and 20 poetry pages from two
  editions. The public-domain facsimiles come from the University of Crete's
  Anemi Digital Library via Wikimedia Commons. The runner verified every scan
  and reference against its SHA-256 checksum in the extension manifest.
  [Extension manifest](manifest-ext-v1.jsonl).
- **Comparison.** Each request sent one frozen full-page, 1,280-pixel-wide PNG
  with the shared panel prompt to exact `gpt-6.2-sol` at low effort through the
  signed-in Codex subscription. The `extension-v1` scorer gives each page equal
  weight and keeps polytonic marks in the comparison. NES measures how closely
  the normalized text matches in reading order. Word F1 measures normalized word
  overlap regardless of order. The existing character counters include spaces
  and line breaks in the reference total and exclude them from the OCR total.
  E8 has no frozen search targets. The same model and setting have existing
  results on the 895-page public benchmark and the 96 owner pages.
  [Earlier Sol results](../gpt-subscription-ocr-full.md).
- **Noise and timing.** The 95% interval for mean NES is **96.69% to 97.92%**
  from 10,000 page bootstrap samples with seed 0. It describes variation across
  these pages. Collection took 179.6 seconds with up to four requests in flight.
  The median request took 14.40 seconds. Requests totaled 9.9 minutes and 26,820
  output tokens reported by Codex. The slice used $0 API spend, 0 Colab compute
  units and no Mac-heavy lock.
- **Scope.** E8 has one reading per page from one model. Scores cover the two
  print editions, which differ in genre, date and typography. The freeze found
  no full-text or contiguous eight-word matches in the 434 Greek-primary
  CHURRO-DS transcriptions checked, and no matches against the 69 images
  compared. Overlap with undisclosed model training data is unknown.
  [CHURRO-DS audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#e8-polytonic-greek-print-freeze--2026-12-13).

Reproduce from the repository root in zsh with the signed-in Codex CLI and the
project's scoring environment.

```zsh
umask 077
python3 ArchiveProcessor/scripts/segbench/corpus/n7_sol.py run --stratum E8
"$HOME/Library/Caches/ArchiveSuiteRehearsal/torch-env/bin/python3" ArchiveProcessor/scripts/segbench/corpus/n7_sol.py report --stratum E8
python3 ArchiveOCRBench/build.py
```

The private resumable receipts are under
`~/Library/Caches/ArchiveSuiteRehearsal/bench-corpus/extension-v1/routes/gpt-6.2-sol-low-panel/E8/`.
A cache-only replay verified all 40 receipts against the model, effort, scan
hash and prompt hash. [Aggregate and per-page metrics](ext-e8-gpt-6.2-sol.json).
