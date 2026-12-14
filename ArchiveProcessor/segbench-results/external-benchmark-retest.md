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

## Slice 3 · FineBooks BHL printed-book OCR · 2026-12-13

The WildHandBench paper describes its benchmark and metrics. The public sources checked for this retest yielded no downloadable page-and-reference release, so the run used FineBooks BHL. The 40 Antiqua scans come from four natural-history volumes published between 1708 and 1913. [WildHandBench paper](https://arxiv.org/abs/2608.22959) · [FineBooks BHL release](https://huggingface.co/datasets/finebooks/bhl-impact-gt/tree/b7bda5fac0471d6d2237360abc799c6d13559465)

### Whole-page transcription

Each score cell gives reading CER and diplomatic CER. Both measure edits per reference character. Lower is better.

| Sample | Pages | GPT-6.2 Sol Low | Gemini 4 Hydrogen Low |
|:--|--:|--:|--:|
| French, 1835 | 11 | 0.20% / 1.48% | 0.11% / 1.18% |
| French/German volume, 1881 | 11 | 0.40% / 1.03% | 0.66% / 1.30% |
| Latin, 1708 | 11 | 8.47% / 9.40% | 9.18% / 9.83% |
| Pages without a table label, pooled | 33 | 2.84% / 3.75% | 3.14% / 3.91% |
| Table-labeled pages, pooled | 7 | 56.36% / 56.85% | 57.82% / 58.31% |
| All slice pages, pooled | 40 | 12.63% / 13.35% | 13.14% / 13.75% |

The readers were tied on all-page reading CER. Sol's point estimate was 0.51 percentage points lower, with a paired 95% interval for Sol minus Hydrogen of −1.47 to +0.23 points. Both recovered about 93% of legible reference words overall. On Latin the recall fell to 73.66% for Sol and 73.44% for Hydrogen.

The table-labeled pages drove the high all-page CER. Both readers recovered 99.59% of the scored words on those pages, and more than 99.9% of their character edits there were insertions. Two table pages with only 51 reference characters between them accounted for roughly two-thirds of the edits in that group. The table annotations explain the mismatch between high word recall and high CER. They provide the table outlines, while the released text omits the cells.

### Published FineBooks baselines

| Reader | Test pages | Reading CER, all pages | Diplomatic CER, finished pages | Loop rate |
|:--|--:|--:|--:|--:|
| Chandra-OCR-2 | 2,165 | 2.13% | 9.30% | 0.09% |
| PaddleOCR-VL-1.8 | 2,165 | 2.36% | 12.05% | 0.00% |
| Kraken / PP-OCRv6 Medium | 2,165 | 3.38% | 4.05% | 0.00% |

FineBooks ranks the full set by reading CER and counts a looped reply as a missed page. Its diplomatic column uses only pages that finished. Kraken / PP-OCRv6 Medium had the lowest published diplomatic CER, and Chandra-OCR-2 had the lowest published reading CER. On the 33 pages without table tags, both retest reading figures fell between the published PaddleOCR and Kraken figures. The full 40-page figures were higher than all three published figures. These comparisons are contextual because the leaderboard covers a different page mix. [FineBooks leaderboard, board-2026-12-03](https://github.com/finebooks/bhl-ocr-eval/blob/board-2026-12-03/RESULTS.md) · [Leaderboard data and diplomatic CER](https://github.com/finebooks/bhl-ocr-eval/blob/board-2026-12-03/docs/leaderboard/index.html)

### Measurement card

- **Truth.** The IMPACT Centre of Competence and Biodiversity Heritage Library released the expert-corrected PAGE XML under CC BY 3.0. FineBooks aligns the XML with the BHL scans and exports the body-text reference in reading order. The run used the released labels as supplied. The four original item records report the scans as possibly out of copyright (`NOT_IN_COPYRIGHT`). Only aggregate results are published. [Ground truth and rights](https://huggingface.co/datasets/finebooks/bhl-impact-gt#sources--license) · [CC BY 3.0](https://creativecommons.org/licenses/by/3.0/) · [1835 French volume](https://archive.org/details/histoirenaturell10cuvi) · [1708 Latin volume](https://archive.org/details/pisciumquerelaee00sche) · [1881 French/German volume](https://archive.org/details/trudyrusskagoent161881russ) · [1913 German volume](https://archive.org/details/daschitinskelett00prel)
- **Selection.** Kept all seven pages with a PAGE XML table region, three from the 1881 journal and four from the 1913 Prell monograph. For each of the 1835 French, 1708 Latin and 1881 French/German volumes, selected the 11 lowest SHA-256 ranks among pages without a table label and with at least 200 body-text characters after trimming. The hash input was the run ID, volume barcode and BHL PageID separated by colons. Each reader received the same full-resolution image pixels, converted from the published WebP to PNG.
- **Comparison.** Each request asked for body text in the original language and reading order. It asked the reader to preserve spelling and letterforms, include captions and footnotes, and skip running heads and page numbers. The pinned FineBooks scorer pools character edits over the published body-text references. Reading CER folds case, long s and ligatures. Diplomatic CER preserves those distinctions. Both use the authors' treatment of the reference's illegible-character marker. Legible word recall counts words present anywhere in the reply, including their frequency. It can stay high even if the reader rearranges the text. [FineBooks scoring design](https://github.com/finebooks/bhl-ocr-eval/blob/board-2026-12-03/DESIGN.md)
- **Noise.** One reply per page and route. The paired 95% interval resamples pages within each of the four selection groups for 10,000 draws. It measures variation within this sample. Repeat-run variation and variation across other volumes remain unmeasured.
- **Scope.** The seven-page table subtotal applies to the published body-text transcription of those pages. The eight PAGE XML table regions contain geometry without cell labels or transcribed cell text, so OCR of visible table entries can count as extra output. The sample cannot estimate table-structure accuracy or WildHandBench's Prior-Driven Error. The public FineBooks baselines cover the full 2,165 pages, with a different mix of material. The 40 scans and both sets of scores are external to the frozen 895.
- **Overlap.** CHURRO-DS Appendix E lists PRImA IMPACT among its sources. FineBooks draws from the IMPACT–BHL collaboration. This source-level check establishes a possible connection. Exact page matches and training overlap for the hosted readers remain unknown. [CHURRO-DS source inventory](https://aclanthology.org/2025.emnlp-main.1763.pdf) · [FineBooks source notes](https://huggingface.co/datasets/finebooks/bhl-impact-gt#sources--license)

### Run record

Each route returned text on all 40 requests. The median request took 13.0 s for GPT-6.2 Sol Low in the Codex CLI and 15.0 s for Gemini 4 Hydrogen Low in the Antigravity CLI. There were zero empty replies or refusals. A check for verbatim blocks of 8–64 words repeated three consecutive times flagged zero replies. The CLI receipts report completion but provide no token-cap flag comparable to FineBooks' provider logs.

Gemini weekly usage peaked at 45.96% in the recorded pre-batch checks. The run used $0 in API charges, 0 Colab compute units, zero Colab GPU calls and zero Mac-heavy-lock acquisitions. The source snapshots, exact inputs, references, raw replies, run logs and offline replay are in `~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-external-retest-20261213-s3/`.
