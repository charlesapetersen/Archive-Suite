# External historical OCR retest

## Slice 1 · ICDAR 2026 Multilingual Medieval HTR · 2026-12-13

ICDAR’s revised test deposit contains both page scans and reference transcriptions. Thibault Clérice and Benjamin Kiessling released it under CC BY 4.0. This slice uses the deposit’s published page and line pairs. The line sheets are derived by masking to the published line polygons, resizing the crops, and numbering them in the dataset’s order. [Test deposit, DOI 10.5281/zenodo.19884972](https://doi.org/10.5281/zenodo.19884972) · [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) · [Competition dataset](https://cmmhwr26.inria.fr/dataset/)

Each score cell gives character error rate (CER) and word error rate (WER). Lower is better.

| Sample | Pages | Reference lines | GPT-6.2 Sol Low | Gemini 4 Hydrogen Low | Published Kraken / CATMuS 1.6 | Published on-time winner |
|:--|--:|--:|--:|--:|--:|:--|
| Latin (published Task 1 is multilingual) | 14 | 1,185 | 29.00% / 66.16% | 40.61% / 73.93% | 9.30% / 32.24% | PERO 7.71% / 26.43% |
| Occitan | 13 | 714 | 19.34% / 43.93% | 12.09% / 41.36% | 7.92% / 36.84% | École nationale des chartes 5.01% / 20.74% |
| Czech | 13 | 712 | 17.23% / 69.69% | 20.37% / 75.24% | 25.92% / 78.98% | PERO 10.27% / 52.44% |
| All slice pages | 40 | 2,611 | 22.80% / 60.58% | 26.83% / 64.67% | — | — |

Sol’s CER was **4.03 percentage points lower** on the matched sample. The 95% interval for Sol minus Hydrogen ran from −10.37 to +2.35 points, resampling pages within language.

Both Czech scores fell between the published Kraken/CATMuS baseline and PERO’s winning result. Both Occitan scores exceeded the published baseline error rate. The published figures cover the full tasks, so these comparisons are contextual. [Official leaderboard](https://cmmhwr26.inria.fr/results/)

Sol returned two transcriptions without line numbers. Both contained the expected number of lines. Scoring those lines by position in a sensitivity check lowered Sol’s aggregate CER from 22.80% to 18.98%.

## Measurement card

- **Truth.** The competition’s released ALTO XML supplies text and line polygons. The organizers describe paleographer transcriptions prepared to shared conventions. This retest relies on the release for ground truth and checked the archive against its published checksum. [Dataset and transcription conventions](https://cmmhwr26.inria.fr/dataset/)
- **Selection.** The 40 released page images include 14 Latin, 13 Occitan and 13 Czech, with some scans covering a spread. Within each language, image/XML pairs were ranked by SHA-256 of the run ID, a separator and the archive-relative stem, then taken in rank order. The input manifest, source pairs, numbered sheets, prompts, replies and scoring scripts are in the private cache at `~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-external-retest-20261213-s1/`.
- **Comparison.** A page’s supplied lines were grouped into one numbered sheet per request. Both arms received the same crops and core transcription prompt. Character error rate (CER) and word error rate (WER) divide edits by reference characters or words across the lines. Scoring uses decomposed Unicode (NFD), matching the published evaluator. The 121 blank reference lines were omitted. Missing or duplicate answer numbers were scored as deletions. Extra or malformed rows are counted separately. The published results cover complete tasks and Task 1 averages French, Latin and Spanish. [Competition scorer](https://cmmhwr26.inria.fr/eval.py) · [Published results](https://cmmhwr26.inria.fr/results/)
- **Noise.** One response per page per tested route. Repeat-run variation is unmeasured, and pages within a manuscript may share a hand.
- **Scope.** This measures recognition given line geometry. Whole-page detection and reading order were outside the test. The 40 pages are external to the frozen 895 and their scores never enter its totals. The CHURRO-DS source check found possible overlap through shared medieval collections. Appendix E lists CREMMA Medieval Latin, CATMuS-related TranscriboQuest material and the Padeřov Bible (Vienna Cod. 1175). The selected Czech filenames carry other shelfmarks. Page-level and hosted-model training overlap remain unknown. [CHURRO paper, Appendix E](https://aclanthology.org/2025.emnlp-main.1763.pdf)

## Run record

Both routes completed 40 subscription requests, one per page. GPT-6.2 Sol used the Codex CLI with low effort and included-usage checks. Gemini 4 Hydrogen Low used the Antigravity CLI with subscription quota checks. The run used $0 API spend, 0 Colab compute units, zero Colab GPU calls and zero Mac-heavy-lock acquisitions.

| Route | Line slots with text | Duplicate IDs | Extra or malformed rows | Median request |
|:--|--:|--:|--:|--:|
| `gpt-6.2-sol` | 2,321/2,611 | 0 | 290 | 31.8 s |
| `gemini-4-hydrogen-low` | 2,611/2,611 | 0 | 0 | 16.7 s |

## Slice 2 · KITAB-Bench Arabic OCR and layout · 2026-12-13

Both subscription readers received the same 40 Arabic page images from Ahmed Heakl and colleagues’ KITAB-Bench release. The OCR task covered all 10 HistoricalBooks pages and 10 Hindawi book pages. The layout task used 20 BCE-Arabic-v1 pages drawn equally from the release’s tables and charts categories. [ACL 2025 paper](https://aclanthology.org/2025.findings-acl.1135/) · [Released datasets](https://huggingface.co/collections/ahmedheakl/kitab-bench-677dd5d88d5db344d5595b78) · [MIT license for benchmark code](https://github.com/mbzuai-oryx/KITAB-Bench/blob/main/LICENSE)

### Whole-page transcription

Each cell shows character error rate (CER) and word error rate (WER). Lower is better.

| Sample | Retest pages | GPT-6.2 Sol Low | Gemini 4 Hydrogen Low | Published GPT-4o | Published Gemini 2.0 Flash |
|:--|--:|--:|--:|--:|--:|
| HistoricalBooks | 10 | 3.75% / 11.53% | 1.68% / 7.37% | 41% / 76% | 5% / 22% |
| Hindawi | 10 | 1.15% / 3.26% | 61.37% / 62.16% | 34% / 56% | 1% / 4% |
| Both sets, pooled | 20 | 1.80% / 5.53% | 46.34% / 47.09% | — | — |

Both readers improved on the published error rates for the 10 HistoricalBooks pages. On Hindawi, Hydrogen returned six copyright-related refusals. All replies were scored as returned. On the four Hindawi pages both routes transcribed, Sol scored 1.89% CER and Hydrogen scored 1.21%. The matched four-page result describes those successful requests. The all-page result includes the effects of refusal. The Hindawi baseline covers all 200 pages, and the paper rounds results to whole percentages. [Published OCR results, Table 9](https://aclanthology.org/2025.findings-acl.1135.pdf#page=16)

Across all 20 OCR pages, Sol’s pooled CER was 44.54 percentage points lower. The 95% page-bootstrap interval for Sol minus Hydrogen ran from −65.99 to −20.85 points, resampling within each OCR subset.

### Layout detection

Mean average precision (mAP) measures how well predicted region labels and boxes match the reference, ranking predictions by their reported confidence. The box-overlap threshold is 50% for mAP@50. The second metric averages thresholds from 50% to 95%, requiring tighter boxes at the upper end. Higher is better.

| Reader | BCE pages | mAP@50 | mAP@50–95 |
|:--|--:|--:|--:|
| GPT-6.2 Sol Low | 20 | 70.98% | 51.59% |
| Gemini 4 Hydrogen Low | 20 | 62.69% | 38.04% |
| Published RT-DETR (Docling) | — | 75.0% | 56.6% |
| Published Surya | — | 50.6% | 38.1% |
| Published YOLO-DocLayNet (MinerU) | — | 47.0% | 36.9% |

At 50% overlap, both scores fell between the published Surya and RT-DETR figures. The published comparison covers the wider BCE layout benchmark, so these comparisons are contextual. On the same 20 retest pages, both routes scored 80.20% AP at 50% overlap for the table class. Caption AP at the same overlap was 21.55% for Sol and 19.06% for Hydrogen. [Published layout results, Table 4](https://aclanthology.org/2025.findings-acl.1135.pdf#page=5)

### Measurement card

- **Truth and selection.** Used the authors’ released labels as supplied. Kept all HistoricalBooks pages. For Hindawi and each BCE category, took the 10 lowest SHA-256 ranks of the run ID, subset, and zero-based source row separated by colons. The BCE candidate pool was the first 100 released rows. OCR images came directly from the pinned parquet files. BCE images came from the dataset viewer for the pinned revision at published dimensions. Source revisions, image hashes, prompts, raw replies and offline replay scripts are in `~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-external-retest-20261213-s2/`.
- **OCR.** Sent the authors’ text extraction prompt with one full image per request. Their normalization removes diacritics and tatweel, folds selected letter variants and collapses whitespace. CER and WER sum edits within each set and divide by reference characters or words. The pooled row uses the same rule over the 20 OCR pages. This normalization cannot measure diacritic fidelity. [OCR evaluator](https://github.com/mbzuai-oryx/KITAB-Bench/tree/main/ocr-eval)
- **Layout.** Sent each full page and asked for labeled boxes with confidence scores. Applied the released BCE label mapping and box deduplication, then scored using COCO box mAP. The sample had 194 reference boxes across seven classes, including 10 tables. The metric evaluates table locations. Cell content, internal table structure and PDF-to-Markdown conversion were outside this run. [BCE evaluator](https://github.com/mbzuai-oryx/KITAB-Bench/blob/main/layout-eval/rt_detr_bcelayout.py)
- **Scope and uncertainty.** One response per model per page. Repeat-run variation and training overlap are unknown. The 40 external pages have their own results outside the frozen 895 totals.

### Run record

Each route completed 40 requests through its signed-in subscription. Sol used the Codex CLI at low effort with included-usage checks. Hydrogen used the Antigravity CLI at low effort with Gemini weekly usage checked before each batch. It was below 45% at every check. The run used $0 API spend, 0 Colab compute units, zero Colab GPU calls and zero Mac-heavy-lock acquisitions.

| Route | OCR transcriptions | Layout replies parsed | Valid layout predictions | Median request |
|:--|--:|--:|--:|--:|
| `gpt-6.2-sol` | 20/20 | 20/20 | 122 | 5.9 s |
| `gemini-4-hydrogen-low` | 14/20 | 20/20 | 122 | 9.8 s |
