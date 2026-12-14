# GPT-6.2 Sol on N8, Qajar Persian

Measured 2026-12-13 under W52.bench-lang-script-expand.

GPT-6.2 Sol returned text on all 40 pages and scored **87.32% normalized edit
similarity (NES)** and **79.82% word F1**. Mean NES for the three print sources
ranged from 86.72% to 91.28%. The handwritten firman scored 18.63%.

| Source | Pages with text | Mean NES | Mean word F1 |
|---|---:|---:|---:|
| *Vaqaye'-e Ettefaqiyeh*, lithographed newspaper (1851) | 18 / 18 | 86.72% | 74.20% |
| *Sharaf*, illustrated lithographed periodical (1883) | 3 / 3 | 90.03% | 77.74% |
| *Yek Kalameh*, letterpress pamphlet (1907) | 18 / 18 | 91.28% | 88.41% |
| Fath 'Ali Shah Qajar firman, Shikasta Nastaliq manuscript (1831) | 1 / 1 | 18.63% | 32.48% |
| All N8 | **40 / 40** | **87.32%** | **79.82%** |

## Measurement card

- **Truth.** The 40 references are pinned, validated Persian Wikisource
  revisions checked against the scans and credited to the contributors under
  CC BY-SA 4.0. The reference reads the newspaper's right column before its
  left and preserves historical spelling, quotations, headings and captions.
  The three print facsimiles are public domain. The firman photograph is
  credited to PHGCOM under CC BY-SA 3.0.
  [N8 freeze audit and source credits](../../../execution-plans/items/W52.bench-lang-script-expand.md#n8-qajar-persian-freeze--2026-12-13).
- **Selection.** All 40 N8 pages were frozen before collection. The runner
  verified each scan and reference SHA-256 against the extension manifest.
  Inputs were 39 whole-page PNGs at 1,280 pixels wide and the original firman
  JPEG. [Extension manifest](manifest-ext-v1.jsonl).
- **Comparison.** Exact `gpt-6.2-sol` at low effort through the signed-in Codex
  subscription, with the same panel prompt, reply parser, cache fingerprint
  and `extension-v1` scorer used on E7. Each request supplied one page image.
  Normalized edit similarity (NES) measures the character edits needed to match
  the reference in reading order, scaled by text length. Word F1 measures exact
  normalized word overlap. Both scores give each page equal weight. N8 has no
  frozen search targets. The runner counted 53,102 non-whitespace reply
  characters, and the manifest records 67,400 reference characters including
  whitespace. [E7 measurement card](ext-e7-gpt-6.2-sol.md).
- **Noise and timing.** The 95% interval for mean NES is **82.75% to 90.44%**
  from 10,000 page bootstrap samples with seed 0. All 40 replies parsed and
  contained text. Median request time was 15.30 seconds. Collection took 215.5
  seconds with up to four requests in flight, 11.6 minutes summed across requests,
  and 27,571 output tokens reported by Codex. API spend was $0.
- **Scope.** One reader and one reading per page. The mix is 39 print pages
  and one Shikasta Nastaliq manuscript leaf, so the latter is a single example
  of chancery handwriting. The freeze audit found no matches in the checked
  CHURRO-DS material. Overlap with undisclosed training data is unknown.

Reproduce from the repository root in zsh with the signed-in Codex CLI and the
project's scoring environment.

```zsh
python3 ops/autonomous/heavy-run.py run -- python3 ArchiveProcessor/scripts/segbench/corpus/n7_sol.py run --stratum N8
"$HOME/Library/Caches/ArchiveSuiteRehearsal/torch-env/bin/python3" ArchiveProcessor/scripts/segbench/corpus/n7_sol.py report --stratum N8
python3 ArchiveOCRBench/build.py
```

The private resumable receipts are under
`~/Library/Caches/ArchiveSuiteRehearsal/bench-corpus/extension-v1/routes/gpt-6.2-sol-low-panel/N8/`.
A cache-only run verified all 40 receipts by model, effort, scan hash and prompt hash.
[Aggregate and per-page metrics](ext-n8-gpt-6.2-sol.json).
