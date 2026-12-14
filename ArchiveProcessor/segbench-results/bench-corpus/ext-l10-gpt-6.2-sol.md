# GPT-6.2 Sol on L10, historical Polish print

Measured 2026-12-13 under W52.bench-lang-script-expand.

GPT-6.2 Sol returned text on all 40 pages and scored **97.73% normalized
edit similarity (NES)** and **89.95% word F1**.

| Edition | Pages with text | Mean NES | Mean word F1 |
|---|---:|---:|---:|
| Franciszek Kostrzewski, *Pamiętnik* (illustrated memoir, 1891) | 20 / 20 | 97.73% | 88.66% |
| Klemens Junosza, *Z pamiętników roznosiciela* (fiction, 1908) | 20 / 20 | 97.74% | 91.24% |
| All L10 | **40 / 40** | **97.73%** | **89.95%** |

## Measurement card

- **Truth.** All 40 pinned Polish Wikisource transcriptions reached the
  two-proofreader quality level. The freeze checked page boundaries and folios
  against the scans, used Polish Tesseract to guide visual review, and restored
  the memoir's 19 running heads and folios. The references preserve diacritics,
  historical spellings and page-break fragments. Credit Polish Wikisource
  contributors under CC BY-SA 4.0.
  [L10 freeze audit and source credits](../../../execution-plans/items/W52.bench-lang-script-expand.md#l10-polish-print-freeze--2026-12-13).
- **Selection.** L10 contains 20 pages from each of two Warsaw editions. The
  public-domain facsimiles come from CBN Polona via Wikimedia Commons. The
  runner verified every scan and reference against its SHA-256 checksum in the
  extension manifest.
  [Extension manifest](manifest-ext-v1.jsonl).
- **Comparison.** Each request sent one frozen full-page, 1,280-pixel-wide PNG
  with the shared panel prompt to exact `gpt-6.2-sol` at low effort through the
  signed-in Codex subscription. The `extension-v1` scorer gives each page equal
  weight and preserves Polish diacritics. NES measures how closely the normalized
  text matches in reading order. Word F1 measures normalized word overlap
  regardless of order. L10 has no frozen search targets. The same model and
  setting have results on the 895-page public benchmark and 96 owner pages.
  [Earlier Sol results](../gpt-subscription-ocr-full.md).
- **Noise and timing.** The 95% interval for mean NES is **97.41% to 98.03%**
  from 10,000 page bootstrap samples with seed 0. It describes variation across
  these pages. Collection took 116.0 seconds with up to four requests in
  flight. The median request took 8.80 seconds. Requests totaled
  6.3 minutes and 12,164 output tokens reported by Codex. The slice
  used $0 API spend, 0 Colab compute units and no Mac-heavy lock.
- **Scope.** L10 has one reading per page from one model across two Polish print
  editions. The freeze found no full-text or contiguous eight-word matches in
  the 2,781 Polish-primary CHURRO-DS transcriptions checked, and no matches
  against the 60 dev/test images compared. Overlap with undisclosed model
  training data is unknown.
  [CHURRO-DS audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#l10-polish-print-freeze--2026-12-13).

Reproduce from the repository root in zsh with the signed-in Codex CLI and the
project's scoring environment.

```zsh
umask 077
python3 ArchiveProcessor/scripts/segbench/corpus/n7_sol.py run --stratum L10
"$HOME/Library/Caches/ArchiveSuiteRehearsal/torch-env/bin/python3" ArchiveProcessor/scripts/segbench/corpus/n7_sol.py report --stratum L10
python3 ArchiveOCRBench/build.py
```

The private resumable receipts are under
`~/Library/Caches/ArchiveSuiteRehearsal/bench-corpus/extension-v1/routes/gpt-6.2-sol-low-panel/L10/`.
A cache-only replay verified all 40 receipts against the model, effort, scan
hash and prompt hash. [Aggregate and per-page metrics](ext-l10-gpt-6.2-sol.json).
