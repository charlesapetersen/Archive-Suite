# CHURRO-3B on six frozen extension strata (Colab batch `b1b-ch-20261216`)

December 16, 2026 · E11, L15, L34, N8, N22, N48 · 237 frozen pages · Google Colab L4 (`vllm-ocr-ext`)

CHURRO-3B (`stanford-oval/churro-3B`, pinned revision `ca2150ea465d5a3d67818c50e234b9422619c75d`) completed
all **237 pages** across six frozen extension strata in **3,710.3 s** (61.8 min, plus 229.6 s model load)
on a single Google Colab L4 with zero runtime errors (**190/237 pages finished cleanly; 47/237 hit the
8,192-token generation cap and scored 0**, a **19.8%** overall cap/looping rate).

Across these six historically diverse strata, CHURRO-3B outperforms previously measured Mac-local readers
(Apple Vision and PaddleOCR-VL 1.6 MLX) on **E11** (1737 Western Yiddish Vaybertaytsh print, **53.90% NES**
vs 2.12% / 1.12%), **L15** (1692–1720 Danish Gothic parish registers, **22.78% NES** / **14.29% WF1**
despite 62.5% cap rate), **L34** (1837–1840 Wiradjuri–English handwritten wordlist, **52.08% exact-word F1**
vs 36.14% / 15.39%), and **N8** exact-word F1 (**42.27%** vs 20.05% / 16.62%). However, it remains well
behind frontier cloud readers (GPT-6.2 Sol, Gemini 4 Hydrogen Low) on every stratum where both are measured,
suffers severe 8,192-token looping/cap failures on dense historical manuscripts (**L15**: 25/40 capped,
**62.5%**; **N8**: 13/37 capped, **35.1%**), and substitutes Devanagari for Gujarati script on **N22**
(0.08% exact-word F1).

| Stratum | Material | Text / N | Capped (8k tok) | CHURRO-3B NES (95% CI) | Non-cap NES | CHURRO-3B Word F1 | Best prior local NES (WF1) | Best cloud NES (WF1) |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| **E11** | 1737 Western Yiddish Vaybertaytsh print | 37/40 | 3 (7.5%) | **53.90%** (48.60–58.20%) | 58.27% | **12.37%** | 2.12% (0.01%) Paddle | 90.95% (69.02%) Sol |
| **L15** | 1692–1720 Danish parish registers (hand) | 15/40 | 25 (62.5%) | **22.78%** (13.55–32.23%) | 60.74% | **14.29%** | 14.70% (4.83%) Vision | 69.91% (65.89%) Sol |
| **L34** | 1837–1840 Wiradjuri–English wordlist (hand) | 39/40 | 1 (2.5%) | **30.31%** (27.93–32.40%) | 31.09% | **52.08%** | 32.81% (15.39%) Vision / 30.01% (36.14%) Paddle | — |
| **N8** | 1831 Qajar Persian Shikasta Nastaliq | 24/37 | 13 (35.1%) | **50.05%** (36.74–63.32%) | 77.16% | **42.27%** | 55.06% (16.62%) Vision / 35.91% (20.05%) Paddle | 87.28% (80.21%) Sol |
| **N22** | 1923–1929 Gujarati book print | 39/40 | 1 (2.5%) | **26.21%** (24.62–27.24%) | 26.88% | **0.08%** | 23.33% (0.08%) Paddle | 98.59% (96.84%) Hydrogen |
| **N48** | 20th c. Touba Wolofal manuscript | 36/40 | 4 (10.0%) | **20.97%** (18.01–23.88%) | 23.30% | **0.94%** | 29.50% (1.10%) Vision | 44.81% (4.01%) Sol |

[Aggregate scores](ext-b1b-churro-3b-20261216.json).

## Failure-mode notes

- **Looping / 8,192-token cap rate (explicit disclosure):** 47 of 237 pages (**19.8%**) terminated with
  `finish: "length"` at 8,192 completion tokens (`status: "cap"`), scoring 0 under the benchmark's cap rule.
  The problem is concentrated on dense handwritten pages: **L15** (25/40, 62.5%; non-cap mean 60.74% vs
  overall 22.78%) and **N8** (13/37, 35.1%; non-cap mean 77.16% vs overall 50.05%).
- **Script substitution on Gujarati (N22):** CHURRO-3B transcribes Gujarati print into Devanagari characters
  (matching the same failure mode observed on Mac-local PaddleOCR-VL 1.6), yielding 0.08% exact-word F1
  despite returning text on 39/40 pages.
- **Wordlist ordering vs lexical reading (L34):** On the two-column Wiradjuri–English handwritten wordlist,
  CHURRO-3B leads all measured local readers on exact-word F1 (**52.08%**, 95% CI 47.86%–55.52%), while
  reading-order differences keep character similarity at 30.31%.
- **Vaybertaytsh Hebrew-script recognition (E11):** Unlike Apple Vision (1.12%) and PaddleOCR-VL 1.6 (2.12%),
  CHURRO-3B outputs Hebrew-script text on 37/40 pages (53.90% NES), though frequent character-level
  substitutions keep exact-word F1 at 12.37%.

## Measurement card

- **Truth and selection.** All 237 frozen pages across E11 (40), L15 (40), L34 (40), N8 (37), N22 (40),
  and N48 (40) match `manifest-ext-v1.jsonl` byte for byte. Every image SHA-256, reference SHA-256, and
  returned result SHA-256 was verified offline before scoring. All six strata passed pre-freeze CHURRO-DS
  contamination checks (see `manifest-ext-v1.jsonl` and each stratum's freeze audit). [Rights and reconstruction](README.md).
- **Configuration.** `stanford-oval/churro-3B` at pinned commit `ca2150ea465d5a3d67818c50e234b9422619c75d`
  via vLLM `0.31.0` (`torch 2.13.0`, `transformers 5.17.0`) on Google Colab L4 (`b1b-ch-20261216`, job
  `20261216-141750063-W52.bench-lang-script-expand-51ace0`). Greedy decoding (`temperature=0.0`),
  `max_tokens=8192`, `max_model_len=16384`, `max_num_seqs=8`, `gpu_memory_utilization=0.85`, native CHURRO
  system prompt (`prompt_sha256` `13592f55...`) and `churro` text reducer. Pilot gate passed 3/3. Real API
  spend and subscription OCR calls were `$0` / 0.
- **Uncertainty.** 95% confidence intervals resample pages within each stratum 10,000 times with seed 52.
  Wide intervals on L15 (13.55%–32.23%) and N8 (36.74%–63.32%) reflect the bimodal split between completed
  pages and 0-scoring capped pages.
- **Scope.** Measures whole-page transcription only (no line cropping or layout segmentation). Because
  CHURRO-3B frequently loops to the 8,192-token cap on dense full-page manuscripts (L15, N8), line-cropped
  or shorter-context inference could differ materially.
- **Replay.** Run [the Colab offline scorer](../../scripts/segbench/colab/ext_colab_score.py) against the
  fetched artifact directory (`~/.local/state/archive-autonomous/artifacts/b1b-ch-20261216`) and the staged
  batch manifest (`~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-lang-script-expand-b1b-ch-20261216`).
  Two consecutive offline runs reproduced [the aggregate JSON](ext-b1b-churro-3b-20261216.json) byte for byte.
