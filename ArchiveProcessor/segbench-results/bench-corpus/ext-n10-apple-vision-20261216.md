# Apple Vision on nineteenth-century Urdu Nastaliq print

December 16, 2026 · N10 · 40 leaves from six publications in the 1860s and 1880s

In automatic language mode, Apple Vision averaged **46.40% character
similarity** and **5.71% exact-word F1**. It returned text containing
Arabic-script letters on all 40 leaves in 7.50 seconds.

| Reader | Pages with text | Character similarity | Word F1 |
|---|---:|---:|---:|
| Apple Vision, automatic language | 40/40 | 46.40% | 5.71% |
| GPT-6.2 Sol Low, saved readings | 40/40 | 90.05% | 74.11% |

Sol scored higher on both measures on every leaf. Vision trailed by
43.65 percentage points in character similarity (95% paired interval
39.68 to 47.76 points) and by 68.39 points in word F1 (64.34 to 71.37 points).
[Aggregate scores](ext-n10-apple-vision-20261216.json) ·
[Sol measurement](ext-n10-gpt-6.2-sol.md).

| Print source | Pages with text | Pages with Arabic-script letters | Character similarity | Word F1 |
|---|---:|---:|---:|---:|
| Magistrates’ powers and court procedure | 4/4 | 4/4 | 43.27% | 6.51% |
| Police and prison regulations | 5/5 | 5/5 | 44.66% | 4.83% |
| Field survey and land-revenue records | 4/4 | 4/4 | 34.69% | 5.26% |
| *Funun*, agricultural journal | 8/8 | 8/8 | 43.76% | 4.93% |
| *Tārīkh-i Lāhaur* | 7/7 | 7/7 | 57.75% | 8.53% |
| *Fann-i zirāʿat kī pahlī kitāb* | 12/12 | 12/12 | 47.22% | 4.84% |

## Measurement card

- **Truth and selection.** The 40 full-leaf JPEGs and published human
  transcriptions come from the six pinned DUTI publications. The references
  include the main text and in-body headings and omit running heads, folios
  and marginalia. All 40 scan and 40 normalized reference hashes matched the
  active manifest after reconstruction from the pinned source revision.
  [Source and reconstruction](README.md#n10--urdu-nastaliq-print).
- **Configuration.** Apple Vision used accurate mode, automatic language
  detection, language correction and the system default request revision on
  macOS 27.2.1 (26B131). Vision received each whole leaf. The scorer joins
  text in observation order. The retained Sol readings use an explicit
  Nastaliq main-text prompt. API spend, new subscription OCR requests and
  Colab use were zero.
- **Variation.** The Vision 95% interval was 41.28% to 51.41% for
  character similarity and 4.89% to 7.12% for word F1.
  Intervals resample the six publications 10,000 times with seed 52 and
  keep page pairs together. They reflect variation in these publications.
  One reading per reader and leaf was scored. Offline scoring reproduced
  the aggregate byte for byte.
- **Scope.** Text coverage counts any non-whitespace output. The script
  check counts pages with at least one Arabic-script letter. Word F1 measures
  exact word overlap independent of order. Character similarity also depends
  on sequence. The test describes whole-leaf OCR in automatic language mode
  on this draw.

For replay, rebuild the [source pairs](README.md#n10--urdu-nastaliq-print)
and verify them with [the frozen-pair loader](../../scripts/segbench/corpus/n7_sol.py).
Run [the Vision helper](../../scripts/segbench/ocr_auto_boxes.swift) with
automatic language detection under the Mac heavy-work lock. Score the saved
observations with [the extension scorer](../../scripts/segbench/corpus/ext_vision_sweep.py),
pair pages by ID, and group intervals by the manifest's `source_book`.
