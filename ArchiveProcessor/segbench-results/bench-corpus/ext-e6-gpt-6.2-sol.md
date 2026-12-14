# GPT-6.2 Sol on E6, early twentieth-century Arabic print

Measured 2026-12-13 under W52.bench-lang-script-expand.

GPT-6.2 Sol returned text on all 40 pages and scored **95.13% normalized edit
similarity (NES)** and **81.10% word F1**. Mean NES differed by 0.90 percentage
points between the editions. Exact word overlap varied more, with
77.21% word F1 on the 1915 monetary study and 85.00% on the 1926 translation.

| Edition | Pages with text | Mean NES | Mean word F1 |
|---|---:|---:|---:|
| Muṣṭafā Badawī Shītī, *Iṣlāḥ niẓām al-naqd fī Miṣr* (1915) | 20 / 20 | 94.68% | 77.21% |
| Gustave Le Bon, translated by ʿĀdil Zuʿaytir, *al-Ārāʾ wa-al-muʿtaqadāt* (1926) | 20 / 20 | 95.58% | 85.00% |
| All E6 | 40 / 40 | **95.13%** | **81.10%** |

The scorer counted 45,632 non-whitespace characters in the replies. The manifest
records 56,119 reference characters including whitespace. These counts use the
N7 reporting conventions. NES applies the same normalization to both texts
before comparing them.

## Measurement card

- **Truth.** The Arabic Wikisource transcriptions are pinned to validated
  revisions and include scan-checked corrections. The reference reads Arabic
  in logical right-to-left order and retains headings,
  folios, notes, figures and punctuation. The source facsimiles are marked public
  domain. Arabic Wikisource contributors supplied the references under CC BY-SA 4.0.
  [E6 freeze audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#e6-arabic-print-freeze--2026-12-13).
- **Selection.** All 40 frozen E6 pages, 20 per edition, selected before this
  model run. The runner checked the scan and reference SHA-256 for every page
  against the extension manifest. The manifest and the original 895-page
  corpus were held fixed. [Extension manifest](manifest-ext-v1.jsonl).
- **Comparison.** Exact `gpt-6.2-sol`, low effort, through the signed-in Codex
  subscription. Each request used the 1,280-pixel-wide frozen whole-page PNG,
  the unchanged OCR panel prompt and the same request prefix, parser and
  fingerprint as the N7 run. The `extension-v1`
  profile calculates NES from edits to the ordered normalized text and word F1
  from exact token overlap. Each metric is averaged across all 40 pages. E6
  has no frozen search targets. [N7 measurement card](ext-n7-gpt-6.2-sol.md).
- **Noise and timing.** With 10,000 page bootstrap samples (seed 0), the 95%
  interval for mean NES is **94.77% to 95.47%**. All 40 replies parsed and
  returned text. Median request time was 11.41 seconds. Collection took 141.8
  seconds with up to four requests in flight, 7.7 minutes summed across requests,
  and 21,649 output tokens reported by Codex. API spend was $0.
- **Scope.** One model and one reading per page. The interval describes
  variation across the selected pages. These two editions cover printed books,
  with no newspapers or handwriting in this sample. The freeze audit found no
  matches in its checked CHURRO-DS material. Overlap with undisclosed model
  training data is unknown.

Reproduce from the repository root in zsh with the signed-in Codex CLI and the
project's scoring environment.

```zsh
python3 ops/autonomous/heavy-run.py run -- python3 ArchiveProcessor/scripts/segbench/corpus/n7_sol.py run --stratum E6
"$HOME/Library/Caches/ArchiveSuiteRehearsal/torch-env/bin/python3" ArchiveProcessor/scripts/segbench/corpus/n7_sol.py report --stratum E6
python3 ArchiveOCRBench/build.py
```

The private resumable receipts are under
`~/Library/Caches/ArchiveSuiteRehearsal/bench-corpus/extension-v1/routes/gpt-6.2-sol-low-panel/E6/`.
A repeat run verified all 40 cached replies by model, effort, prompt hash and
scan hash without another OCR request.
[Aggregate and per-page metrics](ext-e6-gpt-6.2-sol.json).
