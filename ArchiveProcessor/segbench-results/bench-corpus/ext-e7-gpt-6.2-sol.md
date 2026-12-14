# GPT-6.2 Sol on E7, pre-reform Russian print

Measured 2026-12-13 under W52.bench-lang-script-expand.

GPT-6.2 Sol returned text on all 40 pages and scored **97.34% normalized edit
similarity (NES)** and **92.37% word F1**. The 1893 book scored higher on ordered
text similarity. The 1908 pamphlet scored higher on word overlap.

| Edition | Pages with text | Mean NES | Mean word F1 |
|---|---:|---:|---:|
| Vsevolod Solovyov, *Sovremennaya zhritsa Izidy* (1893) | 32 / 32 | 97.51% | 92.22% |
| Georgy Sedov, *Pravo zhenshchin na more* (1908) | 8 / 8 | 96.68% | 92.95% |
| All E7 | **40 / 40** | **97.34%** | **92.37%** |

## Measurement card

- **Truth.** The reference uses pinned, validated Russian Wikisource revisions
  checked against the scans. It retains pre-reform Cyrillic letters and spellings,
  folios, headings, footnotes and page-break fragments. The source facsimiles are
  marked public domain. Russian Wikisource contributors supplied the references
  under CC BY-SA 4.0. [E7 freeze audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#e7-russian-print-freeze--2026-12-13).
- **Selection.** All 40 E7 pages were frozen before the run. The collector
  checked each scan and reference SHA-256 against the extension manifest.
  [Extension manifest](manifest-ext-v1.jsonl).
- **Comparison.** Exact `gpt-6.2-sol`, low effort, through the signed-in Codex
  subscription. Each request used a frozen whole-page PNG at 1,280 pixels wide
  with the same panel prompt, response parser and cache fingerprint as E6.
  The `extension-v1` profile preserves historical Cyrillic spelling. NES
  measures the edits needed to match the reference in reading order, scaled
  by text length. Word F1 measures exact normalized word overlap. Both scores
  give each page equal weight. E7 has no frozen search targets. The runner
  counted 60,803 non-whitespace characters in the replies and the manifest
  records 70,369 reference characters including whitespace.
  [E6 measurement card](ext-e6-gpt-6.2-sol.md).
- **Noise and timing.** The 95% interval for mean NES is **96.65% to 97.76%**
  from 10,000 page bootstrap samples with seed 0. All 40 replies parsed and
  contained text. Median request time was 13.46 seconds. Collection took 169.4
  seconds with up to four requests in flight, 9.1 minutes summed across requests,
  and 27,752 output tokens reported by Codex. API spend was $0.
- **Scope.** One reader and one reading per page across two editions, with
  32 of 40 pages drawn from one book. The interval describes variation across
  these pages. The sample covers pre-reform print. The freeze audit found no
  matches in the checked CHURRO-DS material. Overlap with undisclosed training
  data is unknown.

Reproduce from the repository root in zsh with the signed-in Codex CLI and the
project's scoring environment.

```zsh
python3 ops/autonomous/heavy-run.py run -- python3 ArchiveProcessor/scripts/segbench/corpus/n7_sol.py run --stratum E7
"$HOME/Library/Caches/ArchiveSuiteRehearsal/torch-env/bin/python3" ArchiveProcessor/scripts/segbench/corpus/n7_sol.py report --stratum E7
python3 ArchiveOCRBench/build.py
```

The private resumable receipts are under
`~/Library/Caches/ArchiveSuiteRehearsal/bench-corpus/extension-v1/routes/gpt-6.2-sol-low-panel/E7/`.
A cache-only run verified all 40 receipts against their model, effort, scan hash
and prompt hash. [Aggregate and per-page metrics](ext-e7-gpt-6.2-sol.json).
