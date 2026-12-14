# GPT-6.2 Sol on N10, historical Urdu Nastaliq print

Measured 2026-12-13 under W52.bench-lang-script-expand.

GPT-6.2 Sol scored **89.55% normalized edit similarity (NES)** and **84.82% word
F1** on the 40 frozen pages. Every parsed reply contained Arabic-script letters.

| Edition | Pages | NES | Word F1 |
| --- | ---: | ---: | ---: |
| *Asbab-e-Baghawat-e-Hind*, Lahore reprint | 20 | 88.15% | 90.94% |
| *Bagh-o-Bahar*, Calcutta, 1904 | 20 | 90.96% | 78.70% |
| **N10 overall** | **40** | **89.55%** | **84.82%** |

## Measurement card

- **Truth.** The references come from pinned Urdu Wikisource revisions with a
  completed proofreading pass. The frozen text includes the checked printed
  folio, the running head where present, and the published body and marginal
  summaries in reading order. The freeze checked folios and layouts for all
  pages and visually matched the openings and endings on 12 pages with low
  alignment against local OCR. The references may still contain reading,
  spacing or punctuation errors. The facsimiles are public domain and the
  transcriptions are CC BY-SA 4.0.
  [N10 freeze and source credits](../../../execution-plans/items/W52.bench-lang-script-expand.md#n10-urdu-nastaliq-print-freeze--2026-12-13).
- **Selection.** The frozen draw has 20 proofread Urdu leaves from the Lahore
  reprint of *Asbab-e-Baghawat-e-Hind* and 20 leaves sampled at fixed intervals
  from the 1904 Calcutta edition of *Bagh-o-Bahar*. The draw predates the model
  calls. The runner checked the scan and reference SHA-256 hashes for every
  page. [Extension manifest](manifest-ext-v1.jsonl).
- **Comparison.** Each request sent one frozen PNG and the shared panel prompt
  to exact `gpt-6.2-sol` at low effort through the signed-in Codex subscription.
  The shared `extension-v1` scorer gives each page equal weight. Normalized
  edit similarity (NES) measures how closely the normalized text matches the
  reference in sequence. Word F1 measures word overlap regardless of order.
  N10 has one scored reader and no frozen search targets. The same model and
  setting have results on the 895-page public benchmark and the 96 owner
  pages. [Earlier Sol results](../gpt-subscription-ocr-full.md).
- **Noise and timing.** The 95% interval for mean NES was **88.14% to 90.90%**
  from 10,000 page bootstrap samples with seed 0. It reflects variation
  across the sampled pages. Variation across repeat runs and across other
  editions remains unmeasured. Collection took 161.0 seconds with up to
  four requests in flight. The median request took 13.07 seconds. Requests
  totaled 8.9 minutes and 23,261 output tokens reported by Codex. The slice
  used $0 API spend, 0 Colab compute units and no Mac-heavy lock.
- **Scope.** These two editions cover printed Urdu prose and verse around
  1900. N10 leaves newspaper and handwritten Nastaliq for future draws. The
  CHURRO-DS audit found no matching source, text or image within the checked
  subsets. Both works circulate in other editions, and Sol's training
  exposure is unknown.
  [N10 overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#n10-urdu-nastaliq-print-freeze--2026-12-13).

Reproduce from the repository root in zsh with the signed-in Codex CLI and the
project's scoring environment.

```zsh
umask 077
python3 ArchiveProcessor/scripts/segbench/corpus/n7_sol.py run --stratum N10
"$HOME/Library/Caches/ArchiveSuiteRehearsal/torch-env/bin/python3" ArchiveProcessor/scripts/segbench/corpus/n7_sol.py report --stratum N10
python3 ArchiveOCRBench/build.py
```

The private resumable receipts are under
`~/Library/Caches/ArchiveSuiteRehearsal/bench-corpus/extension-v1/routes/gpt-6.2-sol-low-panel/N10/`.
A cache-only replay verified all 40 receipts against the model, effort, scan
hash and prompt hash. A second scoring pass reproduced the aggregate file byte
for byte.
[Aggregate and per-page metrics](ext-n10-gpt-6.2-sol.json).
