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
