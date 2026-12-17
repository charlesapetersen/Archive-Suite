# Indic-OCR-0.9B on Bengali and Gujarati frozen extension strata (Colab batch `b6-spec-indic-20261216`)

December 17, 2026 · N11, N22 · 80 frozen pages · Google Colab T4 Standard (`vllm-ocr-ext`)

One Colab T4 Standard read all **80 pages** of the two locally ready Indic extension strata (**N11** Bengali
printed didactic verse, 40 pages; **N22** Gujarati 1923–1929 book print, 40 pages) with the compact Indic script
specialist **Indic-OCR-0.9B** (`altslate/indic-ocr-0.9b`, 0.958B `PaddleOCRVLForConditionalGeneration`,
Apache-2.0) in float16. Total inference wall time was 248.15 s (159.82 s on N11, 88.33 s on N22, plus 175.4 s
model load), with **0 runtime errors** and **3 of 80 pages (3.8%) hitting the 8,192-token cap** (all three on
N11; 0/40 on N22).

On **Gujarati (N22)**, Indic-OCR-0.9B is a step-change for laptop-sized local OCR: every prior local reader
(PaddleOCR-VL 1.6 on Mac MLX and Colab T4, Apple Vision, CHURRO-3B, and Xiaomi-OCR-0) scored 23–28% NES with
**0.08% word F1** because none produced usable Gujarati script. Indic-OCR-0.9B reaches **89.99% NES** (95% CI
89.17–90.82%, median 90.32%) and **77.10% word F1** with **0/40 caps**, narrowing the gap to the frontier cloud
readers (Gemini 4 Hydrogen Low 98.59% NES / 96.84% WF1; GPT-6.2 Sol 98.06% / 95.10%).

On **Bengali (N11)**, Indic-OCR-0.9B scores **89.28% NES** (95% CI 84.38–93.11%, median 93.60%) and **79.20%
word F1**, with 3/40 capped pages pulling down the overall NES mean (non-cap NES 93.19%, non-cap WF1 81.36%).
Its word F1 is two points higher than PaddleOCR-VL 1.6 bf16 on Mac MLX (91.10% NES, 77.12% WF1, 0 caps) and
six points higher than CHURRO-3B on Colab T4 (85.17% NES, 73.22% WF1, 0 caps), while trailing the cloud readers
(Gemini 4 Hydrogen Low 98.05% NES / 96.97% WF1; GPT-6.2 Sol 97.75% / 96.02%).

| Stratum | Material | N | Indic-OCR-0.9B T4 NES (95% CI) | WF1 (95% CI) | Caps | Non-cap NES | Best prior local NES (WF1) | Best cloud NES (WF1) |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| **N11** | Bengali printed didactic verse | 40 | 89.28% (84.38–93.11%) | **79.20%** (76.03–82.02%) | 3 | 93.19% | 91.10% (77.12%) Paddle MLX | 98.05% (96.97%) Hydrogen |
| **N22** | 1923–1929 Gujarati book print | 40 | **89.99%** (89.17–90.82%) | **77.10%** (75.20–78.92%) | 0 | 89.99% | 28.28% (0.08%) Xiaomi / 26.43% (0.08%) Vision | 98.59% (96.84%) Hydrogen |

"Paddle MLX" is PaddleOCR-VL 1.6 (bf16, Mac, MLX); "Xiaomi" is Xiaomi-OCR-0 (Colab T4); "Vision" is Apple
Vision; "Hydrogen" is Gemini 4 Hydrogen (Low, Antigravity subscription). Aggregate scores:
[Indic-OCR-0.9B (T4)](ext-b6-spec-indic-20261217.json).

## Failure-mode notes

- **Looping / 8,192-token cap rate (explicit disclosure):** 3 of 80 pages capped (3.8%), all in N11 (3/40,
  7.5%); 0/40 in N22. Each capped page scores 0 in the headline mean; the N11 non-cap mean (93.19% NES,
  81.36% WF1) is reported alongside the headline mean so capping is visible rather than hidden.
- **Training-set exposure:** `altslate/indic-ocr-0.9b` documents modern and printed Indic data including Indic
  Mozhi; exact edition/scan overlap with N11 and N22 is unknown and should be treated as unknown per
  [script-specialist-catalog.md](script-specialist-catalog.md).
- **Remaining Indic strata:** N20 (Tamil), N29 (Malayalam), N30 (Odia), N31 (Kannada), and N32 (Telugu) are
  frozen in `manifest-ext-v1.jsonl` and queued for Indic specialist coverage as their page images are staged.

## Measurement card

- **Truth and selection.** All 80 frozen pages across N11 (40) and N22 (40) match `manifest-ext-v1.jsonl` byte
  for byte. Every image SHA-256, reference SHA-256, and returned result SHA-256 was verified offline before
  scoring. Each stratum's truth is the published human edition pinned at its freeze; no agent wrote or amended
  any of it. The strata were selected from the active Indic strata with locally staged images, never by model
  output. [Rights and reconstruction](README.md).
- **Configuration.** Pack `b6-spec-indic-20261216` (job
  `20261217-013054521-W52.bench-lang-script-expand-aec144`), Google Colab T4 Standard, vLLM `0.31.0`
  (`torch 2.13.0`, `transformers 5.17.0`), float16. Greedy decoding, `max_tokens=8192`, `max_model_len=16384`,
  `max_num_seqs=8`, `gpu_memory_utilization=0.85`, chat mode, plain reducer. Model
  `altslate/indic-ocr-0.9b` pinned to revision `a163620cbcf9e97a8cbc07f84e4b8ee50c82b401`, prompt `"OCR:"`
  (`prompt_sha256: d715a33c90db45b3c55e06be0210b87cbc9d97c0b84dc5d30edc331f8e65e2ff`),
  `input_manifest_sha256: 89e98afe05e2e3cbd4739df6ade632f90edb2720dc6ca591bb538343c79645c7`. Pilot gate passed
  3/3. Real API spend and subscription OCR calls were `$0` / 0.
- **Comparison.** Prior figures come from the other `ext-*.json` score files on the exact same frozen pages of
  N11 and N22, scored with the same `extension-v1` scorer (`ocr_panel_score.py`).
- **Uncertainty.** 95% confidence intervals resample pages within each stratum 10,000 times with seed 52.
- **Scope.** Whole-page transcription only (no line cropping or layout segmentation), T4 Standard float16.
  Mac MLX parity is not measured here.
- **Replay.** Run [the Colab offline scorer](../../scripts/segbench/colab/ext_colab_score.py) with `--gpu T4`
  and `--candidate indic-ocr-09b` against the fetched artifacts
  (`~/.local/state/archive-autonomous/artifacts/b6-spec-indic-20261216`) and the staged batch manifest
  (`~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-lang-script-expand-b6-spec-indic-20261216`), using the
  shared bench Python (`segbench/torch-env.sh`). Two consecutive offline runs reproduced
  `ext-b6-spec-indic-20261217.json` byte for byte.
