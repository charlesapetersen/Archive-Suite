# PaddleOCR-VL 1.6 on five strata it had never read (Colab batch `b7b-paddle-20261217`)

December 17, 2026 · N7, L26, L35, L36, N44 · 148 frozen pages · Google Colab T4 High-RAM (`vllm-ocr-ext`)

Core generalist #3, **PaddleOCR-VL 1.6** (`PaddlePaddle/PaddleOCR-VL-1.6`, 0.9B), ran in float16 under vLLM on one
Colab T4 High-RAM over the five frozen strata it had no score on. The job finished cleanly (148/148 pages, one
capped) in under five minutes of inference after a 129 s model load. Before this run, four of the five strata
(L26, L35, L36, N44) had only one reader, Gemini 4 Hydrogen; N7 also had CHURRO-3B.

PaddleOCR-VL 1.6 is the strongest laptop-scale reader on the 1905 Japanese vertical print (**N7**, 95.4%, level
with Hydrogen and ahead of CHURRO-3B's 91.8%) and close to the cloud reader on the 1938 Turkish yearbook (**L36**,
98.0% vs 99.3%). It trails Hydrogen by 8–19 points on the Dakota (L26), Mapudungun–Spanish (L35) and 1962 Arabic
poetry (N44) prints. On N44 it reads better than the Arabic-script specialist Qari-OCR (66.9% vs 35.9%).

| Stratum | Material | N | PaddleOCR-VL 1.6 T4 NES (95% CI) | WF1 (95% CI) | Caps | Non-cap NES | Other readers NES |
|---|---|---:|---:|---:|---:|---:|---|
| **N7** | 1905 Japanese vertical book print (Meiji) | 23 | 95.36% (94.43–96.20%) | 97.49% (97.06–97.88%) | 0 | 95.36% | Hydrogen 95.2%, CHURRO-3B 91.8% |
| **L26** | 1893 Dakota printed book | 21 | 91.70% (90.33–92.69%) | 80.91% (79.36–82.50%) | 0 | 91.70% | Hydrogen 99.2% |
| **L35** | 1914 Mapudungun–Spanish printed ethnography (Chile) | 40 | 83.58% (78.30–88.45%) | 82.01% (79.55–84.10%) | 0 | 83.58% | Hydrogen 99.4% |
| **L36** | 1938 Turkish printed party yearbook | 24 | 98.02% (97.60–98.39%) | 91.85% (90.68–92.93%) | 0 | 98.02% | Hydrogen 99.3% |
| **N44** | 1962 Arabic printed poetry (Benghazi) | 40 | 66.92% (59.86–73.70%) | 66.87% (61.74–71.19%) | 1 | 68.51% | Hydrogen 85.6%, Qari-OCR 35.9% |

"Hydrogen" is Gemini 4 Hydrogen (Low, Antigravity subscription). Aggregate scores:
[PaddleOCR-VL 1.6 (T4)](ext-b7b-paddle-20261217.json).

## Failure-mode notes

- **Looping / 8,192-token cap rate (explicit disclosure):** 1 of 148 pages capped (0.7%, on N44). Capped pages
  count in the headline mean; non-cap means are reported beside it.
- **L35:** the interval (78–88%) is wide because a few pages fall well below the rest; which language on the
  bilingual pages loses the characters was not checked.
- **N44:** the output is 136% of the truth's characters, so the loss is substitution, order and some extra
  text, not omission.
- **Training-set exposure:** the model card describes broad multilingual document training; exact edition or scan
  overlap with these strata is unknown and treated as unknown.

## Measurement card

- **Truth and selection.** The 148 pages match `manifest-ext-v1.jsonl` byte for byte; every image, reference and
  returned result SHA-256 was verified offline before scoring. Each stratum's truth is the independently published
  human edition pinned at its freeze (Japanese, Multilingual, Spanish, Turkish and Arabic Wikisource revisions); no
  agent wrote or amended any of it. The strata were chosen as every locally ready frozen stratum without a
  PaddleOCR-VL 1.6 score after `b7-paddle-20261217`, minus E16 and L15 (looping or 0% on the Mac run), not by any
  reader's result.
- **Configuration.** Pack `b7b-paddle-20261217` (job `20261217-040352460-W52.bench-lang-script-expand-3d284c`),
  Google Colab T4 High-RAM, vLLM `0.31.0` (`torch 2.13.0`, `transformers 5.17.0`), float16. Greedy decoding,
  `max_tokens=8192`, `max_model_len=16384`, plain reducer, the same settings as `b7-paddle-20261217`. Model revision
  `c5630abae1d940eafe0697512a0325494b02ab42`; `manifest_sha256 feb144eb…`.
- **Comparison.** Same frozen pages and the same `extension-v1` scorer (`ocr_panel_score.py`) as the other readers'
  `ext-*.json` files on these strata. Different hardware and runtime from the cloud reader, so speed is not compared.
- **Uncertainty.** 95% confidence intervals resample pages within each stratum 10,000 times with seed 52. N7 and
  L36 sit inside or touching Hydrogen's level; L26, L35 and N44 gaps are well outside the intervals.
- **Cost.** About 0.25 T4 High-RAM hours (1.35 CU of the account's Colab units). Real API spend and subscription
  OCR calls were `$0` / 0.
- **Scope.** Whole-page transcription only, T4 float16, no repetition penalty. Says nothing about these strata's
  handwriting or layout, or about the model on a Mac.
- **Replay.** Run [the Colab offline scorer](../../scripts/segbench/colab/ext_colab_score.py) with `--gpu T4`,
  `--candidate paddle-vl16` on the fetched pack (`~/.local/state/archive-autonomous/artifacts/b7b-paddle-20261217`)
  and its staged manifest (`~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-lang-script-expand-b7b-paddle-20261217/`),
  using the shared bench Python (`segbench/torch-env.sh`). Two consecutive offline runs reproduced
  `ext-b7b-paddle-20261217.json` byte for byte.
