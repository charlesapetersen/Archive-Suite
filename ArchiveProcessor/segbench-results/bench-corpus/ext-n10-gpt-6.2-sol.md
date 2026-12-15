# GPT-6.2 Sol on N10, nineteenth-century Urdu Nastaliq print

Measured 2026-12-14 under W52.bench-source-memorization-audit.
GPT-6.2 Sol returned Urdu-script text on **40/40 pages** and scored
**90.05% normalized edit similarity (NES)** and **74.11% word F1**.

| Print source | Pages with text | Mean NES | Mean word F1 |
| --- | ---: | ---: | ---: |
| Magistrates' powers and court procedure | 4/4 | 87.50% | 73.55% |
| Police and prison regulations | 5/5 | 84.01% | 68.21% |
| Field survey and land-revenue records | 4/4 | 89.46% | 74.85% |
| *Funun*, agricultural journal | 8/8 | 88.04% | 67.73% |
| *Tārīkh-i Lāhaur* | 7/7 | 93.77% | 81.60% |
| *Fann-i zirāʿat kī pahlī kitāb* | 12/12 | 92.79% | 76.38% |
| **All N10** | **40/40** | **90.05%** | **74.11%** |

## Measurement card

- **Truth.** Tariq Najmi and Abdul Hafeez typed the page references for the
  Center for Language Engineering's Diachronic Urdu Text and Image Corpus.
  The originals and their matching references come from the same pinned
  revision. The reference preserves the typed text and in-body headings.
  It omits running titles, folios and outer marginal notes. Review checked
  page content and scan boundaries. Historical spelling and occasional
  reference character or spacing differences affect the results.
  [Source selection and rights](../../../execution-plans/items/W52.bench-lang-script-expand.md#n10-urdu-nastaliq-replacement--2026-12-14).
- **Selection.** Forty complete original JPEGs from six publications in the
  1860s and 1880s. The draw and its references were fixed before
  collection. A second download and reconstruction reproduced all 80
  asset hashes. The N10-only manifest SHA-256 is
  `20f430a4bd6295dd59c073838f7962f55a5d68fed47310d146ee14352548ce44`.
  [Active manifest](manifest-ext-v1.jsonl).
- **Comparison.** One request per page using the signed-in Codex subscription,
  exact `gpt-6.2-sol` and low effort. The instructions give a shared
  transcription convention and omit work names. The prompt SHA-256 is
  `977e485c5cd6b575cb3f63bb197c368be633da8d9939bce996516e96a6bf13ca`.
  The extension-v1 scorer weights pages equally. NES measures agreement in
  reading order, and word F1 measures counted word overlap. The draw has no
  frozen search targets. The 895 public pages and the 96 owner pages have a
  prior result for this model and effort using the shared panel prompt.
  [Aggregate and page scores](ext-n10-gpt-6.2-sol.json) ·
  [Prior panels](../gpt-subscription-ocr-full.md).
- **Noise and timing.** The 95% interval for mean NES was **88.73%–91.31%**,
  using 10,000 page bootstrap samples and seed 0. This describes variation
  across the selected leaves. A repeat-run interval is unavailable.
  Collection took 192.3 seconds with up to four requests in flight.
  The median request took 14.41 seconds, summed request
  time was 10.7 minutes, and Codex reported
  26,757 output tokens. API spend, Gemini and Claude
  calls, Colab compute units and Mac-heavy-lock acquisitions were zero.
- **Scope.** The result covers the sampled Nastaliq print. The pinned
  CHURRO-DS check found zero matches across 99,491 source and text records
  and 93,600 development/test image comparisons. The text comparison uses
  exact 64-character windows after normalizing letter variants and removing
  spacing, punctuation and vowel marks. Training images were outside the
  image check, and DUTI itself is a public paired dataset. The earlier N10
  editions and reader results are historical.
  [Pinned overlap receipt](n10-duti-churro-audit.json) ·
  [Retired N10 result](https://github.com/charlesapetersen/Archive-Lab/blob/bd4e0b5f81c8bfc4014d45764b4188cfcf8139a1/ArchiveProcessor/segbench-results/bench-corpus/ext-n10-gpt-6.2-sol.md).

Reconstruct the [source pairs](README.md#n10--urdu-nastaliq-print) in scratch
storage and place the private receipts in the scratch directory's
`receipts/` subdirectory. The report command checks the model, effort,
prompt and input hashes and reproduces the score offline.

```zsh
"$HOME/Library/Caches/ArchiveSuiteRehearsal/torch-env/bin/python3" \
  ArchiveProcessor/scripts/segbench/corpus/n7_sol.py report --stratum N10 --stage-root "$n10_stage"
python3 ArchiveOCRBench/build.py
```

Private model receipts are under
`~/Library/Caches/ArchiveSuiteRehearsal/bench-corpus/extension-v1/routes/gpt-6.2-sol-low-panel/N10-duti-20261214/`.
