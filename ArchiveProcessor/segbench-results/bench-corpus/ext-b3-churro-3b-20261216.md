# CHURRO-3B on seven frozen extension strata (Colab batch `b3-ch-20261216`)

December 16, 2026 · E3, E4, E6, E8, L13, N11, N7 · 238 frozen pages · Google Colab T4 (`vllm-ocr-ext`)

CHURRO-3B (`stanford-oval/churro-3B`, pinned revision `ca2150ea465d5a3d67818c50e234b9422619c75d`) read all
**238 pages** of seven frozen extension strata in **3,234.2 s** (53.9 min, plus 222.8 s model load) on one
Google Colab T4 in float16 (the T4 cannot run bfloat16; vLLM fell back automatically). There were no runtime
errors. **236 pages finished cleanly and 2 (0.8%) hit the 8,192-token generation cap**, both on L13.

These seven strata are mostly printed material, and the contrast with the handwritten strata of `b1b-ch` is
sharp: the cap rate falls from 19.8% to 0.8%. On print, CHURRO-3B sits close to the frontier cloud readers.
It is within a point of the best reader on 1904 French print (**E4**, 98.66% NES, the highest word F1 measured
there), within two points on 1963 degraded English government typescripts (**E3**, 93.83% NES, 97.14% word F1)
and leads every Mac-local reader on 1899 polytonic Greek (**E8**, 95.88% NES against PaddleOCR-VL 1.6 at 88.08%
and Apple Vision at 15.64%). It is the first reader scored on the 23-page Meiji vertical Japanese draw (**N7**,
91.84% NES, 96.26% word F1). Its weak stratum is 1887 Bengali verse (**N11**, 85.17% NES), where it trails
PaddleOCR-VL 1.6 on the Mac (91.10%) and the cloud readers (about 98%).

| Stratum | Material | Text / N | Capped (8k tok) | CHURRO-3B NES (95% CI) | CHURRO-3B Word F1 | Best prior local NES (WF1) | Best cloud NES (WF1) |
|---|---|---:|---:|---:|---:|---:|---:|
| **E3** | 1963 degraded English government typescripts | 40/40 | 0 | **93.83%** (89.79–96.94%) | **97.14%** | 89.94% (93.93%) Paddle | 95.66% (97.88%) Hydrogen |
| **E4** | 1904 French printed novel | 35/35 | 0 | **98.66%** (98.35–98.93%) | **95.64%** | 98.65% (94.84%) Paddle | 98.81% (94.90%) Hydrogen |
| **E6** | 1915 Arabic printed book | 30/30 | 0 | **93.76%** (92.89–94.47%) | **79.08%** | 95.60% (85.46%) OvisOCR3 (Colab) / 94.44% (79.46%) Vision | 95.79% (84.33%) Hydrogen |
| **E8** | 1899 Greek polytonic print | 35/35 | 0 | **95.88%** (95.20–96.45%) | **84.56%** | 88.08% (59.26%) Paddle | 97.42% (95.37%) Sol |
| **L13** | 1893 Spanish scientific periodical | 33/35 | 2 (5.7%) | **91.19%** (82.71–97.32%) | **89.38%** | 89.89% (92.14%) Vision | 97.48% (95.23%) Sol |
| **N11** | 1887 Bengali printed verse | 40/40 | 0 | **85.17%** (78.41–90.43%) | **73.22%** | 91.10% (77.12%) Paddle | 98.05% (96.97%) Hydrogen |
| **N7** | 1905 Meiji Japanese vertical book print | 23/23 | 0 | **91.84%** (90.71–92.91%) | **96.26%** | — | — |

"Paddle" is PaddleOCR-VL 1.6 (bf16, Mac, MLX); "Vision" is Apple Vision; "Sol" is GPT-6.2 Sol and "Hydrogen"
is Gemini 4 Hydrogen (Low), both read through subscriptions. [Aggregate scores](ext-b3-churro-3b-20261216.json).

## Failure-mode notes

- **Looping / 8,192-token cap rate (explicit disclosure):** 2 of 238 pages (**0.8%**) ended with
  `finish: "length"` at 8,192 completion tokens and scored 0 under the cap rule, both on L13 (non-cap L13 mean
  96.72%, against 91.19% overall). Every page of the other six strata finished.
- **Print versus hand:** On the six mostly handwritten strata of `b1b-ch-20261216`, 47/237 pages capped. Here,
  on print and typescript, 2/238 did. The cap problem is a property of dense manuscript pages, not of the model
  on every page.
- **Bengali (N11):** CHURRO-3B returns Bengali script on all 40 pages (unlike Apple Vision, 25.70% NES and 0%
  word F1), but its character errors leave it about six points behind PaddleOCR-VL 1.6.

## Measurement card

- **Truth and selection.** All 238 frozen pages across E3 (40), E4 (35), E6 (30), E8 (35), L13 (35), N11 (40)
  and N7 (23) match `manifest-ext-v1.jsonl` byte for byte. Every image SHA-256, reference SHA-256 and returned
  result SHA-256 was verified offline before scoring. Each stratum's truth is the published, human-verified
  edition pinned at its freeze; no agent wrote or amended any of it. [Rights and reconstruction](README.md).
- **Configuration.** `stanford-oval/churro-3B` at pinned commit `ca2150ea465d5a3d67818c50e234b9422619c75d`
  via vLLM `0.31.0` (`torch 2.13.0`, `transformers 5.17.0`) on Google Colab T4, float16 (`b3-ch-20261216`, job
  `20261216-221523779-W52.bench-lang-script-expand-55a658`). Greedy decoding, `max_tokens=8192`,
  `max_model_len=16384`, `max_num_seqs=8`, `gpu_memory_utilization=0.85`, the native CHURRO system prompt
  (`prompt_sha256` `13592f55...`) and the `churro` text reducer: the same settings as `b1b-ch-20261216` on L4,
  except for the GPU and the dtype it forces. Pilot gate passed 3/3. Real API spend and subscription OCR calls
  were `$0` / 0.
- **Comparison.** The prior figures in the table come from the other `ext-*.json` score files on the same frozen
  pages of each stratum. They were read at different times through different routes; each is scored with the
  same `extension-v1` scorer.
- **Uncertainty.** 95% confidence intervals resample pages within each stratum 10,000 times with seed 52. The
  wide L13 interval (82.71–97.32%) reflects its two zero-scoring capped pages. Gaps of a point or less (E4 against
  Paddle and Hydrogen) are ties.
- **Scope.** Whole-page transcription only (no line cropping or layout segmentation). A float16 T4 run may differ
  slightly from a bfloat16 run of the same model; this batch does not measure that difference.
- **Replay.** Run [the Colab offline scorer](../../scripts/segbench/colab/ext_colab_score.py) with `--gpu T4`
  against the fetched artifacts (`~/.local/state/archive-autonomous/artifacts/b3-ch-20261216`) and the staged
  batch manifest (`~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-lang-script-expand-b3-ch-20261216`). Two
  consecutive offline runs reproduced [the aggregate JSON](ext-b3-churro-3b-20261216.json) byte for byte.
