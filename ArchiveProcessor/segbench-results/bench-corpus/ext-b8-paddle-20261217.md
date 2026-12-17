# PaddleOCR-VL 1.6 on three newly ready strata (Colab batch `b8-paddle-20261217`)

December 17, 2026 · L24, N42, N49 · 102 frozen pages · Google Colab T4 Standard (`vllm-ocr-ext`)

Core generalist #3, **PaddleOCR-VL 1.6** (`PaddlePaddle/PaddleOCR-VL-1.6`, 0.9B), ran in float16 under vLLM on one
Colab T4 Standard over the three strata that became locally ready on December 17. The Colab connection dropped
during the run; the runner waited, the remote pack reached `COMPLETED`, and all 102 pages were recovered (97 ok,
5 capped, 0 errors; 341 s of inference after a 155 s model load). Before this run each stratum had only one
reader, Gemini 4 Hydrogen.

On the 1885 French Guianese Creole novel (**L24**) the 0.9B reader comes within five points of the cloud reader
(93.6% vs 98.4%). On the 1931 Tunis Arabic lecture print (**N49**) it trails by 17 points (82.4% vs 99.4%). On the
1929 handwritten Cherokee syllabary letters (**N42**) it fails (12.9%), as Hydrogen largely does (41.2%).

| Stratum | Material | N | PaddleOCR-VL 1.6 T4 NES (95% CI) | WF1 (95% CI) | Caps | Non-cap NES | Other readers NES |
|---|---|---:|---:|---:|---:|---:|---|
| **L24** | 1885 French Guianese Creole printed novel (*Atipa*) | 40 | 93.65% (88.62–96.36%) | 89.70% (84.57–92.60%) | 1 | 96.00% | Hydrogen 98.4% |
| **N42** | 1929 handwritten Cherokee syllabary letters (Tahlequah) | 40 | 12.91% (11.06–14.71%) | 2.87% (1.99–3.84%) | 4 | 14.26% | Hydrogen 41.2% |
| **N49** | 1931 Arabic printed linguistic lecture (Tunis) | 22 | 82.45% (74.07–89.35%) | 74.14% (71.89–76.31%) | 0 | 82.45% | Hydrogen 99.4% |

"Hydrogen" is Gemini 4 Hydrogen (Low, Antigravity subscription). Aggregate scores:
[PaddleOCR-VL 1.6 (T4)](ext-b8-paddle-20261217.json).

## Failure-mode notes

- **Looping / 8,192-token cap rate (explicit disclosure):** 5 of 102 pages capped (4.9%): 4 on N42, 1 on L24.
  Capped pages count in the headline mean; non-cap means are reported beside it.
- **N42:** the output is 352% of the truth's characters, so the model is generating text the page does not hold
  (repetition and invented syllabary or Latin), not merely misreading. A 0.9B generalist is not a usable reader
  for this hand; a Cherokee-capable specialist does not exist in the catalogue yet.
- **N49:** the output is 98% of the truth's characters, so the loss is substitution and order rather than
  missing text; which blocks are out of order was not checked.
- **Training-set exposure:** the model card describes broad multilingual document training; exact edition or scan
  overlap with these strata is unknown and treated as unknown. The pinned CHURRO-DS audits for L24, N42 and N49
  are in this folder.

## Measurement card

- **Truth and selection.** The 102 pages match `manifest-ext-v1.jsonl` byte for byte; every image, reference and
  returned result SHA-256 was verified offline before scoring. Each stratum's truth is the independently published
  human transcription pinned at its freeze (see each stratum's README section); no agent wrote or amended any of
  it. The strata were chosen as every frozen stratum that `ext_colab_batch.py scan` newly reported ready and that
  had no PaddleOCR-VL 1.6 score, not by any reader's result.
- **Configuration.** Pack `b8-paddle-20261217` (job `20261217-050314303-W52.bench-lang-script-expand-31f379`),
  Google Colab T4 Standard, vLLM `0.31.0` (`torch 2.13.0`, `transformers 5.17.0`), float16. Greedy decoding,
  `max_tokens=8192`, `max_model_len=16384`, plain reducer, the same settings as `b7b-paddle-20261217`. Model revision
  `c5630abae1d940eafe0697512a0325494b02ab42`; pack `manifest_sha256 1b47e2db…`, scored input manifest
  `f0674cdc…`.
- **Comparison.** Same frozen pages and the same `extension-v1` scorer (`ocr_panel_score.py`) as the Hydrogen
  `ext-*-hydrogen-20261217.json` files on these strata. Different hardware and runtime from the cloud reader, so
  speed is not compared.
- **Uncertainty.** 95% confidence intervals resample pages within each stratum 10,000 times with seed 52. All three
  gaps to Hydrogen lie outside PaddleOCR's interval; L24's is the smallest (Hydrogen's 98.4% is two points above
  its upper bound).
- **Cost.** About 0.35 T4 Standard hours including setup and the lost-connection wait (about 0.45 CU of the
  account's Colab units). Real API spend and subscription OCR calls were `$0` / 0.
- **Scope.** Whole-page transcription only, T4 float16, no repetition penalty. Says nothing about the model on a
  Mac, or about other Cherokee or Creole material.
- **Replay.** Run [the Colab offline scorer](../../scripts/segbench/colab/ext_colab_score.py) with `--gpu T4`,
  `--candidate paddle-vl16` on the fetched pack (`~/.local/state/archive-autonomous/artifacts/b8-paddle-20261217`)
  and its staged manifest (`~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-lang-script-expand-b8-paddle-20261217/`),
  using the shared bench Python (`segbench/torch-env.sh`). Two consecutive offline runs reproduced
  `ext-b8-paddle-20261217.json` byte for byte.
