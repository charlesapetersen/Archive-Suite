# GPT-6.2 Sol on E9, historical Hebrew print

Measured 2026-12-13 under W52.bench-lang-script-expand.

GPT-6.2 Sol returned text on all 40 pages and scored **97.35% normalized edit
similarity (NES)** and **95.60% word F1**. Mean NES was 97.11% across the 33
Hebrew-only pages and 98.45% across the seven Hebrew–German pages.

| Edition | Pages with text | Mean NES | Mean word F1 |
|---|---:|---:|---:|
| *Hut ha-Meshulash ba-Shearim* (1820) | 3 / 3 | 93.15% | 90.26% |
| *Vikuah al Hokhmat ha-Kabbalah* (1852) | 2 / 2 | 98.69% | 97.35% |
| *Bustenai* (1872) | 2 / 2 | 96.81% | 97.95% |
| *Sefer ha-Tapuah / Hatapuach* (1873, Hebrew–German) | 7 / 7 | 98.45% | 94.50% |
| *Sifre de-Agadeta al Megilat Ester* (1886) | 1 / 1 | 97.42% | 96.39% |
| *Dorot ha-Rishonim*, part I, vol. III (1906) | 5 / 5 | 97.07% | 93.18% |
| *Toldot Tannaim ve-Amora'im*, vol. I (1910) | 9 / 9 | 97.55% | 96.28% |
| *Toldot Tannaim ve-Amora'im*, vol. III (1910) | 1 / 1 | 98.44% | 97.12% |
| *Massa ba-Arav* (1926) | 10 / 10 | 97.51% | 97.53% |
| All E9 | **40 / 40** | **97.35%** | **95.60%** |

## Measurement card

- **Truth.** The references pair 40 validated Hebrew Wikisource transcriptions
  with seven validated German Wikisource transcriptions on bilingual leaves.
  They read the right column first and the upper Hebrew block before the lower
  German block. They preserve historical spelling, vowel points present in the
  references, and printed footnotes. The Wikisource contributors are credited
  under CC BY-SA 4.0. [E9 freeze audit and source credits](../../../execution-plans/items/W52.bench-lang-script-expand.md#e9-hebrew-print-freeze--2026-12-13).
- **Selection.** All 40 pages from nine printed volumes (1820–1926) were frozen
  before collection. The runner verified every scan and reference SHA-256
  against the manifest. [Extension manifest](manifest-ext-v1.jsonl).
- **Comparison.** Exact `gpt-6.2-sol` at low effort through the signed-in Codex
  subscription. Each request supplied one whole-page PNG at 1,280 pixels wide
  with the shared panel prompt. Scoring reused the same reply parser, cache
  fingerprint and `extension-v1` profile as N8. Normalized edit similarity
  (NES) measures how closely the characters match in reading order. Word F1
  measures exact normalized word overlap. Both metrics give each page equal
  weight. E9 has no frozen search targets. Replies contained 59,027
  non-whitespace characters. The manifest records 72,592 reference characters
  including whitespace. [N8 measurement card](ext-n8-gpt-6.2-sol.md).
- **Noise and timing.** The 95% interval for mean NES is **96.42% to 98.07%**
  from 10,000 page bootstrap samples with seed 0. It describes variation across
  these pages. All 40 replies parsed and contained text. Median request time
  was 16.23 seconds. Collection took 214.0 seconds with up to four requests in
  flight, 10.9 minutes summed across requests, and 35,006 output tokens
  reported by Codex. API spend was $0.
- **Scope.** One reader and one reading per page. E9 covers Hebrew-primary book
  print, including seven Hebrew–German pages from one edition. The freeze
  audit found no matches in its checked CHURRO-DS material. Overlap with
  undisclosed training data is unknown.

Reproduce from the repository root in zsh with the signed-in Codex CLI and the
project's scoring environment.

```zsh
python3 ops/autonomous/heavy-run.py run -- python3 ArchiveProcessor/scripts/segbench/corpus/n7_sol.py run --stratum E9
"$HOME/Library/Caches/ArchiveSuiteRehearsal/torch-env/bin/python3" ArchiveProcessor/scripts/segbench/corpus/n7_sol.py report --stratum E9
python3 ArchiveOCRBench/build.py
```

The private resumable receipts are under
`~/Library/Caches/ArchiveSuiteRehearsal/bench-corpus/extension-v1/routes/gpt-6.2-sol-low-panel/E9/`.
A cache-only replay verified all 40 receipts against the model, effort, scan
hash and prompt hash. [Aggregate and per-page metrics](ext-e9-gpt-6.2-sol.json).
