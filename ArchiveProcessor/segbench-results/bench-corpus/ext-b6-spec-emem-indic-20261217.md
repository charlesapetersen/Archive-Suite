# emem-indic-ocr-v1 on Bengali and Gujarati frozen extension strata (Colab batch `b6-spec-emem-indic-20261217`)

December 17, 2026 · N11, N22 · 80 frozen pages · Google Colab T4 Standard (`vllm-ocr-ext`)

One Colab T4 Standard read all **80 pages** of the two locally ready Indic extension strata (**N11** Bengali
printed didactic verse, 40 pages; **N22** Gujarati 1923–1929 book print, 40 pages) with the second compact Indic
specialist in [the script-specialist catalogue](script-specialist-catalog.md), **emem-indic-ocr-v1**
(`ememdev/emem-indic-ocr-v1`, 0.958B `PaddleOCRVLForConditionalGeneration`, Apache-2.0, a fine-tune of
`altslate/indic-ocr-0.9b` loaded from the repository's `merged/` checkpoint) in float16. Total inference wall
time was 205.9 s (120.83 s on N11, 92.76 s on N22, plus 157.1 s model load), with **0 runtime errors** and
**1 of 80 pages hitting the 8,192-token cap** (on N11).

The fine-tune does not improve on its parent, Indic-OCR-0.9B, which read the same 80 pages earlier the same day
([its card](ext-b6-spec-indic-20261217.md)). On **Gujarati (N22)** the two are level: 89.84% NES (95% CI
87.85–91.03%) against the parent's 89.99%, and 79.26% word F1 against 77.10%. The word-F1 intervals overlap
(77.23–81.08% against 75.20–78.92%), so this is a tie. On **Bengali (N11)** the fine-tune is weaker: 81.14% NES
(95% CI 73.35–87.95%, median 94.08%) and 77.98% word F1, against the parent's 89.28% and 79.20%. It caps fewer
pages (1 against 3), but its non-cap NES is ten points lower (83.17% against 93.19%), so the gap is in the reading
itself, not in looping. Indic-OCR-0.9B stays the recommended laptop-sized Indic specialist for these two scripts.

| Stratum | Material | N | emem-indic T4 NES (95% CI) | WF1 (95% CI) | Caps | Non-cap NES | Indic-OCR-0.9B T4 NES (WF1) | Best cloud NES (WF1) |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| **N11** | Bengali printed didactic verse | 40 | 81.14% (73.35–87.95%) | 77.98% (73.55–81.89%) | 1 | 83.17% | **89.28%** (**79.20%**) | 98.05% (96.97%) Hydrogen |
| **N22** | 1923–1929 Gujarati book print | 40 | 89.84% (87.85–91.03%) | 79.26% (77.23–81.08%) | 0 | 89.84% | 89.99% (77.10%) | 98.59% (96.84%) Hydrogen |

"Hydrogen" is Gemini 4 Hydrogen (Low, Antigravity subscription). Aggregate scores:
[emem-indic-ocr-v1 (T4)](ext-b6-spec-emem-indic-20261217.json).

## Failure-mode notes

- **Looping / 8,192-token cap rate (explicit disclosure):** 1 of 80 pages capped (1.3%), on N11 (1/40, 2.5%);
  0/40 on N22. The capped page scores 0 in the headline mean; the N11 non-cap mean (83.17% NES, 78.21% WF1) is
  reported beside it.
- **Over-reading on N11:** the fine-tune emitted 38,233 characters against 31,238 in the truth (122%), against
  44,856 / 43,754 (103%) on N22. Extra text on the Bengali verse pages is the likely source of the lower non-cap NES.
- **Training-set exposure:** the model card documents printed Indic training data; exact edition or scan overlap
  with N11 and N22 is unknown and is treated as unknown, as for its parent.
- **Specialist cap:** N11 and N22 now carry two Indic specialists each, the per-stratum maximum under the owner's
  2026-12-17 laptop-scale cap. Further Indic specialist runs go to the other frozen Indic strata (N20 Tamil,
  N29 Malayalam, N30 Odia, N31 Kannada, N32 Telugu) once their images are staged, with Indic-OCR-0.9B first.

## Measurement card

- **Truth and selection.** All 80 frozen pages across N11 (40) and N22 (40) match `manifest-ext-v1.jsonl` byte
  for byte; every image, reference and returned result SHA-256 was verified offline before scoring. Each
  stratum's truth is the published human edition pinned at its freeze; no agent wrote or amended any of it. The
  strata were chosen as the active Indic strata with locally staged images, never by model output.
  [Rights and reconstruction](README.md).
- **Configuration.** Pack `b6-spec-emem-indic-20261217` (job
  `20261217-014858241-W52.bench-lang-script-expand-2ab9cd`), Google Colab T4 Standard, vLLM `0.31.0`
  (`torch 2.13.0`, `transformers 5.17.0`), float16. Greedy decoding, `max_tokens=8192`, `max_model_len=16384`,
  plain reducer. Model `ememdev/emem-indic-ocr-v1` pinned to revision
  `9d5592ce6e4abfd0537504f4caa942824fe08e3f` (`merged/` snapshot subdirectory), prompt `"OCR:"`
  (`prompt_sha256: d715a33c90db45b3c55e06be0210b87cbc9d97c0b84dc5d30edc331f8e65e2ff`),
  `input_manifest_sha256: 89e98afe05e2e3cbd4739df6ade632f90edb2720dc6ca591bb538343c79645c7`. The Colab
  connection dropped during the run; the runner recovered the completed remote pack in full (80/80 verified
  images, 0 failed candidates). Real API spend and subscription OCR calls were `$0` / 0.
- **Comparison.** Same 80 pages, same prompt, same GPU type, same decoding settings and the same `extension-v1`
  scorer (`ocr_panel_score.py`) as the Indic-OCR-0.9B run, so the two rows are directly comparable. Cloud figures
  come from the other `ext-*.json` files on the same frozen pages.
- **Uncertainty.** 95% confidence intervals resample pages within each stratum 10,000 times with seed 52. The
  comparison with the parent uses these unpaired stratum intervals; overlapping intervals are read as a tie.
- **Scope.** Whole-page transcription only (no line cropping or layout segmentation), T4 Standard float16, two
  Indic scripts. Mac MLX parity and the other Indic scripts are not measured here.
- **Replay.** Run [the Colab offline scorer](../../scripts/segbench/colab/ext_colab_score.py) with `--gpu T4`
  and `--candidate emem-indic-ocr-v1` against the fetched artifacts
  (`~/.local/state/archive-autonomous/artifacts/b6-spec-emem-indic-20261217`) and the staged batch manifest,
  using the shared bench Python (`segbench/torch-env.sh`). Two consecutive offline runs reproduced
  `ext-b6-spec-emem-indic-20261217.json` byte for byte.
