# PaddleOCR-VL 1.6 on five frozen extension strata (Colab batch `b7-paddle-20261217`)

December 17, 2026 · E3, E4, E6, E8, E11 · 180 frozen pages scored (of 483 staged) · Google Colab T4 High-RAM (`vllm-ocr-ext`)

Core generalist #3, **PaddleOCR-VL 1.6** (`PaddlePaddle/PaddleOCR-VL-1.6`, 0.9B), ran in float16 under vLLM on one
Colab T4 High-RAM over 14 staged strata (483 pages). The Colab connection dropped mid-run, and the runner gave up
after 30 minutes with no new results, holding **195 pages**: E3, E4, E6, E8 and E11 complete, E16 at 13 of 40, and
one pilot page each from N11 and N44. Only the five complete strata are scored and published.

All five strata already had a PaddleOCR-VL 1.6 score from the Mac (MLX, bfloat16). The Colab run agrees with it
within the confidence intervals on every one: E3 90.30% vs 89.9%, E4 98.64% vs 98.6%, E6 89.95% vs 90.0%, E8
85.45% vs 88.1%, and E11 4.10% vs 2.1%. So the T4 float16 vLLM route and the Mac MLX route give the same reader in
practice, and the Mac figures on the World/Eras map stand. On the 18th-century Western Yiddish print (**E11**) the
reader loops on 34 of 40 pages and writes 7.4× the truth's characters; on that stratum only CHURRO-3B (53.9%) and
the two cloud readers (88–91%) read the text at all.

**Re-queued:** the five strata PaddleOCR-VL 1.6 has never read (N7, L26, L35, L36, N44; 148 pages) as
`b7b-paddle-20261217` (job `20261217-040352460-W52.bench-lang-script-expand-3d284c`, T4 High-RAM). **Not
re-queued:** E16 (the 13 returned pages all looped: 22.15% NES unpublished check, and the Mac run scored 0.0%) and
L15 (0.0% on the Mac), where capped pages cost the most GPU time for no information; and L13 and N11, which already
have Mac scores (87.9% and 91.1%) that this run's parity result covers.

| Stratum | Material | N | PaddleOCR-VL 1.6 T4 NES (95% CI) | WF1 (95% CI) | Caps | Non-cap NES | Same reader, Mac MLX | Best other reader NES |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| **E3** | 1963 degraded government typescripts (English) | 40 | 90.30% (83.83–95.48%) | 94.13% (90.00–97.04%) | 0 | 90.30% | 89.9% | 95.7% Hydrogen |
| **E4** | 1904 French printed novel | 35 | 98.64% (98.09–99.13%) | 94.81% (92.55–96.82%) | 0 | 98.64% | 98.6% | 98.8% Hydrogen |
| **E6** | 1915 Arabic book print (Beirut) | 30 | 89.95% (88.78–90.88%) | 68.72% (66.96–70.40%) | 0 | 89.95% | 90.0% | 95.8% Hydrogen |
| **E8** | 1899 polytonic Greek printed stories (Athens) | 35 | 85.45% (79.70–89.48%) | 56.48% (51.49–61.11%) | 1 | 87.58% | 88.1% | 97.4% GPT-6.2 Sol |
| **E11** | 1737 Western Yiddish Vaybertaytsh print (Amsterdam) | 40 | 4.10% (2.84–5.58%) | 0.02% (0.00–0.03%) | 34 | 12.25% | 2.1% | 90.9% GPT-6.2 Sol |

"Hydrogen" is Gemini 4 Hydrogen (Low, Antigravity subscription); "GPT-6.2 Sol" ran through the Codex subscription.
Aggregate scores: [PaddleOCR-VL 1.6 (T4)](ext-b7-paddle-20261217.json).

## Failure-mode notes

- **Looping / 8,192-token cap rate (explicit disclosure):** 35 of 180 scored pages capped (19.4%): 34/40 on E11,
  1/35 on E8, none elsewhere. Capped pages count in the headline mean; non-cap means are reported beside it.
- **Over-reading on E11:** 369,418 characters against 50,133 in the truth (737%). The E16 check pages looped the
  same way (13/13 capped), so Vaybertaytsh print and 1960s Indonesian newspaper columns are both outside this
  reader's range.
- **Polytonic Greek (E8):** NES stays at 85% but word F1 falls to 56%, the same pattern as the Mac run; accents and
  breathings are dropped or substituted, so words fail exact match while characters mostly survive.
- **Training-set exposure:** the model card describes broad multilingual document training; exact edition or scan
  overlap with these strata is unknown and treated as unknown.

## Measurement card

- **Truth and selection.** The 180 scored pages match `manifest-ext-v1.jsonl` byte for byte; every image,
  reference and returned result SHA-256 was verified offline before scoring. Each stratum's truth is the
  independently published human edition pinned at its freeze (Wikisource editions for E4/E6/E8, the Library of
  Congress By the People transcription for E3, the `yidtaknl` edition for E11); no agent wrote or amended any of
  it. The 14 strata were the frozen strata with locally staged images that still lacked a Colab
  PaddleOCR-VL 1.6 score; which five got scored was decided by the lost connection, not by results.
- **Configuration.** Pack `b7-paddle-20261217` (job `20261217-013347800-W52.bench-lang-script-expand-a42ba9`),
  Google Colab T4 High-RAM, vLLM `0.31.0` (`torch 2.13.0`, `transformers 5.17.0`), float16. Greedy decoding,
  `max_tokens=8192`, `max_model_len=16384`, plain reducer, the same settings as `b5a-small-20261216`. Model
  revision `c5630abae1d940eafe0697512a0325494b02ab42`,
  `prompt_sha256: d715a33c90db45b3c55e06be0210b87cbc9d97c0b84dc5d30edc331f8e65e2ff`,
  `input_manifest_sha256: f22abac53fad83d5c757e8bad8120602156fc794e8a840e5f272547bfa616266` (the 180 scored
  pages). Model load 120.9 s; 1,307 s of inference on the scored pages (843 s of it on E11's looping pages). The
  pack's status file is non-terminal (`full`), so the timing block counts the scored pages only. Real API spend
  and subscription OCR calls were `$0` / 0.
- **Comparison.** Same frozen pages and the same `extension-v1` scorer (`ocr_panel_score.py`) as the other
  readers' `ext-*.json` files on these strata, including the Mac MLX run of the same model
  (`ext-paddle-cached-mlx.json`, `ext-clean-print-b2.json`). Different hardware, precision (float16 vs bfloat16)
  and runtime, so speed is not compared.
- **Uncertainty.** 95% confidence intervals resample pages within each stratum 10,000 times with seed 52. Every
  Mac MLX figure lies inside this run's interval except E11 (2.1% vs 2.84–5.58%), where both runs fail outright.
- **Scope.** Whole-page transcription only, T4 float16, no repetition penalty. E16, L13, L15, N7, N11, L26, L35,
  L36 and N44 are not scored by this run.
- **Replay.** Run [the Colab offline scorer](../../scripts/segbench/colab/ext_colab_score.py) with `--gpu T4`,
  `--candidate paddle-vl16`, `--artifact-dir` pointing at the fetched results
  (`~/Library/Application Support/Archive Suite/ArchiveSuite-Colab/results/b7-paddle-20261217`) and `--work-dir`
  holding the E3+E4+E6+E8+E11 subset of the staged batch manifest
  (`~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-lang-script-expand-b7-paddle-20261217-E3E4E6E8E11_NoBackup/`),
  using the shared bench Python (`segbench/torch-env.sh`). Two consecutive offline runs reproduced
  `ext-b7-paddle-20261217.json` byte for byte.
