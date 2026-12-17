# Qari-OCR-v0.3-VL-2B on Arabic-script frozen extension strata (Colab batch `b6-spec-qari-20261216`)

December 17, 2026 · E6, N44 · 70 frozen pages scored (of 187 staged) · Google Colab T4 High-RAM (`vllm-ocr-ext`)

The Arabic-script specialist from [the script-specialist catalogue](script-specialist-catalog.md),
**Qari-OCR-v0.3-VL-2B** (`NAMAA-Space/Qari-OCR-v0.3-VL-2B-Instruct`, 2.2B `Qwen2VLForConditionalGeneration`,
Apache-2.0, the model card's own prompt) ran in float16 on one Colab T4 High-RAM over five staged Arabic-script
strata (E6, N44, N8, N15, N48; 187 pages). The job reached its 7,200 s runner limit after **99 pages**: E6
(30/30) and N44 (40/40) were read in full, N8 stopped at 29 of 37 pages, and N15 and N48 were never reached.
Only the two complete strata are scored and published; the 29 N8 pages were checked but are not published as a
stratum score.

Qari is the weakest reader measured on these pages, and it loops. On **E6** (1915 Beirut Arabic book print) it
scores **61.03% NES** (95% CI 52.92–67.68%) and **55.31% word F1**, about 30 points below every other reader on
the same 30 pages (Apple Vision 94.4%, CHURRO-3B 93.8%, OvisOCR3 95.6%, PaddleOCR-VL 1.6 90.0%). On **N44**
(the 1962 Benghazi edition of a printed Arabic poetry book; no other reader has scored it yet) it scores
**35.90% NES** (30.03–41.63%) and **37.30% word F1**. Eleven of the 70 pages ran to the 8,192-token cap, and the
model wrote 2.6× the truth's characters on E6 and 4.7× on N44, so repetition accounts for much of the loss. Even
the pages that did not hit the cap average only 68.98% (E6) and 43.04% (N44) NES. The unpublished N8 check
gave 35.5% mean NES with 11 of 29 pages capped, below all five other local readers on N8 (36–55%).

**Not re-queued.** Re-reading N8 and reaching N15 and N48 would take about 2.5 more T4 High-RAM hours. Qari trails
every comparison reader on all three strata where it could be compared, so the remaining 88 pages are not
re-queued. The Arabic-script specialist slot on these strata stays open for a better candidate.

| Stratum | Material | N | Qari T4 NES (95% CI) | WF1 (95% CI) | Caps | Non-cap NES | Best local open reader NES (WF1) | Best cloud NES (WF1) |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| **E6** | 1915 Arabic book print (Beirut) | 30 | 61.03% (52.92–67.68%) | 55.31% (48.23–61.37%) | 4 | 68.98% | 95.6% (85.5%) OvisOCR3 L4 | 95.8% (84.3%) Hydrogen |
| **N44** | 1962 Arabic printed poetry book (Benghazi) | 40 | 35.90% (30.03–41.63%) | 37.30% (31.31–43.15%) | 7 | 43.04% | — | — |

"Hydrogen" is Gemini 4 Hydrogen (Low, Antigravity subscription). Aggregate scores:
[Qari-OCR-v0.3-VL-2B (T4)](ext-b6-spec-qari-20261217.json).

## Failure-mode notes

- **Looping / 8,192-token cap rate (explicit disclosure):** 11 of 70 scored pages capped (15.7%): 4/30 on E6,
  7/40 on N44 (and 11/29 on the unpublished N8 pages). Capped pages count in the headline mean; the non-cap means
  are reported beside it.
- **Over-reading:** 93,097 characters against 35,211 in the truth on E6 (264%), and 110,390 against 23,291 on
  N44 (474%). Pages that do not reach the cap still over-read.
- **Untuned settings:** the run used greedy decoding with no repetition penalty, the same settings as every other
  `vllm-ocr-ext` reader. A repetition penalty might cut the loops, but tuning one specialist would break the
  like-for-like comparison and is not queued.
- **Training-set exposure:** the model card describes synthetic and printed Arabic training data; exact edition
  or scan overlap with E6 and N44 is unknown and treated as unknown.

## Measurement card

- **Truth and selection.** The 70 scored pages (E6 30, N44 40) match `manifest-ext-v1.jsonl` byte for byte; every
  image, reference and returned result SHA-256 was verified offline before scoring. Each stratum's truth is the
  human Wikisource edition pinned at its freeze; no agent wrote or amended any of it. The five strata were chosen
  as the frozen Arabic-script strata with locally staged images, never by model output; which strata got scored
  was decided by the runner's time limit, not by results.
- **Configuration.** Pack `b6-spec-qari-20261216` (job `20261216-224218615-W52.bench-lang-script-expand-8ebf1c`),
  Google Colab T4 High-RAM, vLLM `0.31.0` (`torch 2.13.0`, `transformers 5.17.0`), float16. Greedy decoding,
  `max_tokens=8192`, `max_model_len=16384`, plain reducer. Model revision
  `dabe11e3990176858b26eacfef3ee16fff1d5970`, model-card prompt
  (`prompt_sha256: 6911242bc0ae67eb68760d7fd3e91d86acb406d60a664787d4b8aec31337cc14`),
  `input_manifest_sha256: 4425ba977176aff307ee1b397f9b8117ea367007115e1add608397a2e5a1d2fc` (the 70 scored
  pages). Model load 228.5 s; 1,816 s of inference on the scored pages. The Colab connection dropped during the
  run and the runner kept saving snapshots until the limit; the pack's status file is non-terminal (`full`), so
  the timing block counts the scored pages only. Real API spend and subscription OCR calls were `$0` / 0.
- **Comparison.** Same frozen pages and the same `extension-v1` scorer (`ocr_panel_score.py`) as the other
  readers' `ext-*.json` files on E6. Different GPUs and runtimes, so speed is not compared.
- **Uncertainty.** 95% confidence intervals resample pages within each stratum 10,000 times with seed 52. The
  E6 gap to the other readers (about 30 points) lies far outside the interval.
- **Scope.** Whole-page transcription only, T4 float16, model-card prompt, no repetition penalty. N8, N15 and N48
  are not scored by this reader.
- **Replay.** Run [the Colab offline scorer](../../scripts/segbench/colab/ext_colab_score.py) with `--gpu T4`,
  `--candidate qari-ocr-v03-2b`, `--artifact-dir` pointing at the fetched results
  (`~/Library/Application Support/Archive Suite/ArchiveSuite-Colab/results/b6-spec-qari-20261216`) and
  `--work-dir` holding the E6+N44 subset of the staged batch manifest, using the shared bench Python
  (`segbench/torch-env.sh`). Two consecutive offline runs reproduced `ext-b6-spec-qari-20261217.json` byte for
  byte.
