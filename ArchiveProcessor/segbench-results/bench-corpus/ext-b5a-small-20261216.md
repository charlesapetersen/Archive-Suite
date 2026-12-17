# PaddleOCR-VL 1.6 and Xiaomi-OCR-0 on ten frozen extension strata (Colab batch `b5a-small-20261216`)

December 16–17, 2026 · E17, E18, L33, L34, N14, N15, N22, N25, N48, N8 · 390 frozen pages · Google Colab T4
High-RAM (`vllm-ocr-ext`)

One Colab T4 read all **390 pages** of ten frozen extension strata with two small open readers, back to back, in
float16 (the T4 cannot run bfloat16). **Xiaomi-OCR-0** (`SeerRay-Lab/Xiaomi-OCR-0`) took 1,488.2 s (plus 582.0 s
load) and finished every page: **no page hit the 8,192-token cap**. **PaddleOCR-VL 1.6**
(`PaddlePaddle/PaddleOCR-VL-1.6`) took 4,097.5 s (plus 129.2 s load) and **capped on 139 of 390 pages (35.6%)**,
almost all on scripts it does not read (Ethiopic, Hausa Ajami, Javanese) and on the two manuscript strata. Neither
reader had a runtime error.

Most of these ten strata are hard scripts or manuscripts, and both readers are weak on them. The useful results
are at the top of the table. On 1870 London Swahili print (**E17**), Xiaomi-OCR-0 reads 99.46% NES, a tie with
GPT-6.2 Sol (99.67%) and two points above every other open reader. On vertical Japanese print from 1914 Paris
dispatches (**E18**), it reads 91.15%, slightly above Sol (89.68%) and the Mac run of PaddleOCR-VL 1.6 (87.80%).
It is the first reader scored on the 1688 Trinidad Spanish manuscript (**L33**, 71.23% NES, no caps). On N14
(Ethiopic), N15 (Hausa Ajami), N25 (Javanese) and N48 (Wolof Ajami), both readers score under 17%, far behind
the cloud readers where those have a score; on N22 (Gujarati print), both return little Gujarati (WF1 under
0.1%) against about 98% for the cloud readers.

The PaddleOCR-VL 1.6 T4 figures match its earlier Mac (MLX, bf16) run on the same pages within about a point on
every stratum where both finished (E17 97.33% against 97.32%; E18 87.95% against 87.80%), and the cap pattern
on N14, N15 and N25 (37, 29 and 35 caps here; 37, 28 and 33 on the Mac) is the same. The caps are a property of
the model on unsupported scripts, not of the T4 or float16.

| Stratum | Material | N | Xiaomi-OCR-0 NES (95% CI) | WF1 | PaddleOCR-VL 1.6 T4 NES (95% CI) | WF1 | Paddle caps | Best prior local NES (WF1) | Best cloud NES (WF1) |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| **E17** | 1870 London Swahili print | 40 | **99.46%** (99.08–99.74%) | 98.49% | 97.33% (96.87–97.69%) | 94.71% | 0 | 97.32% (94.65%) Paddle | 99.67% (98.87%) Sol |
| **E18** | 1914 vertical Japanese print (Paris dispatches) | 40 | **91.15%** (88.82–92.91%) | 93.04% | 87.95% (87.02–88.87%) | 91.70% | 0 | 87.80% (91.57%) Paddle | 89.68% (92.70%) Sol |
| **L33** | 1688 Trinidad Spanish manuscript | 33 | **71.23%** (69.61–72.72%) | 41.60% | 48.15% (38.78–56.86%) | 29.03% | 9 | — | — |
| **L34** | 1837–1840 Wiradjuri–English wordlist (hand) | 40 | 29.87% (28.40–31.53%) | 44.86% | 29.68% (27.99–31.59%) | 36.00% | 0 | 32.81% (15.39%) Vision / 30.31% (52.08%) CHURRO | — |
| **N8** | 1831 Qajar Persian Shikasta Nastaliq | 37 | 51.42% (42.16–60.65%) | 21.28% | 40.32% (29.44–51.29%) | 21.12% | 18 | 55.06% (16.62%) Vision | 87.28% (80.21%) Sol |
| **N22** | 1923–1929 Gujarati book print | 40 | 28.28% (27.80–28.77%) | 0.08% | 23.66% (21.12–25.84%) | 0.08% | 5 | 26.43% (0.08%) Vision | 98.59% (96.84%) Hydrogen |
| **N48** | 20th c. Touba Wolofal manuscript | 40 | 15.62% (14.39–16.89%) | 0.06% | 16.34% (14.45–18.12%) | 0.20% | 6 | 29.50% (1.10%) Vision | 44.81% (4.01%) Sol |
| **N15** | Hausa Ajami poetry manuscript | 40 | 9.92% (8.57–11.31%) | 0.00% | 4.71% (2.83–6.74%) | 0.00% | 29 | 26.51% (0.21%) Vision | 21.40% (1.55%) Hydrogen |
| **N14** | 1837–1839 Gondar Ethiopic manuscript (Acts of Lālibalā) | 40 | 2.78% (1.56–4.22%) | 0.00% | 1.13% (0.90–1.37%) | 0.00% | 37 | 0.11% Paddle | 72.28% (71.78%) Hydrogen |
| **N25** | 1922 and 1927 Javanese print | 40 | 1.34% (0.68–2.10%) | 0.00% | 0.44% (0.31–0.58%) | 0.00% | 35 | 2.20% Vision | 5.89% (2.45%) Sol |

"Paddle" is PaddleOCR-VL 1.6 (bf16, Mac, MLX); "Vision" is Apple Vision; "CHURRO" is CHURRO-3B (Colab L4); "Sol"
is GPT-6.2 Sol and "Hydrogen" is Gemini 4 Hydrogen (Low), both read through subscriptions. Aggregate scores:
[Xiaomi-OCR-0](ext-b5a-xiaomi-ocr-0-20261216.json), [PaddleOCR-VL 1.6 (T4)](ext-b5a-paddleocr-vl16-20261216.json).

## Failure-mode notes

- **Looping / 8,192-token cap rate (explicit disclosure):** Xiaomi-OCR-0 capped on 0 of 390 pages. PaddleOCR-VL
  1.6 capped on 139 of 390 (35.6%): N14 37/40, N25 35/40, N15 29/40, N8 18/37, L33 9/33, N48 6/40, N22 5/40, and
  none on E17, E18 or L34. A capped page scores 0. Its non-cap means are higher (L33 63.15%, N8 69.92%), but the
  pages that loop are the hard ones, so the non-cap figure flatters it.
- **Unsupported scripts:** On N14, N15, N25, N48 and N22 neither reader produces usable text in the page's own
  script (word F1 at or near 0). Xiaomi-OCR-0 finishes those pages without looping, so its low score is wrong
  text, not runaway output.
- **Xiaomi-OCR-0 is a challenger.** Under the owner's 2026-12-17 cap rule it stays on its diagnostic screen and
  is not run over further strata unless it is promoted into the three-reader core in place of one of the core
  readers. On this evidence it beats core reader PaddleOCR-VL 1.6 on 8 of the 10 strata, ties it on L34 and N48,
  and never loops. That is a case to consider at the next roster review, not a promotion.

## Measurement card

- **Truth and selection.** All 390 frozen pages across E17 (40), E18 (40), L33 (33), L34 (40), N14 (40), N15
  (40), N22 (40), N25 (40), N48 (40) and N8 (37) match `manifest-ext-v1.jsonl` byte for byte. Every image
  SHA-256, reference SHA-256 and returned result SHA-256 was verified offline before scoring. Each stratum's truth
  is the published human edition pinned at its freeze; no agent wrote or amended any of it. The strata were chosen
  as the frozen strata not yet scored by these readers, never by a reader's result. [Rights and
  reconstruction](README.md).
- **Configuration.** One pack, `b5a-small-20261216` (job `20261216-223414292-W52.bench-lang-script-expand-73002f`),
  Google Colab T4 High-RAM, vLLM `0.31.0` (`torch 2.13.0`, `transformers 5.17.0`), float16. Greedy decoding,
  `max_tokens=8192`, `max_model_len=16384`, `max_num_seqs=8`, `gpu_memory_utilization=0.85`, chat mode, plain
  reducer. Xiaomi-OCR-0 at revision `ff990be318c4c68f7e621dd690231200f47e48c4` (prompt `fd7abd1c…`, Triton
  GDN prefill); PaddleOCR-VL 1.6 at revision `c5630abae1d940eafe0697512a0325494b02ab42` (prompt `d715a33c…`).
  Pilot gate passed 3/3 for each. Real API spend and subscription OCR calls were `$0` / 0.
- **Comparison.** The prior figures in the table come from the other `ext-*.json` score files on the same frozen
  pages of each stratum, read at different times through different routes and scored with the same
  `extension-v1` scorer. The two readers in this pack share inputs, GPU and decoding settings.
- **Uncertainty.** 95% confidence intervals resample pages within each stratum 10,000 times with seed 52. Gaps
  inside overlapping intervals (L34, N48 between the two readers; E17 Xiaomi against Sol) are ties. The wide L33
  and N8 intervals for PaddleOCR-VL 1.6 reflect its zero-scoring capped pages.
- **Scope.** Whole-page transcription only (no line cropping or layout segmentation). This batch does not
  measure float16 against bfloat16 for Xiaomi-OCR-0; for PaddleOCR-VL 1.6 the Mac bf16 run gives the comparison
  above.
- **Replay.** Run [the Colab offline scorer](../../scripts/segbench/colab/ext_colab_score.py) with `--gpu T4`
  and `--candidate xiaomi-ocr-0` or `--candidate paddle-vl16` against the fetched artifacts
  (`~/.local/state/archive-autonomous/artifacts/b5a-small-20261216`) and the staged batch manifest
  (`~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-lang-script-expand-b5a-small-20261216`), using the shared
  bench Python (`segbench/torch-env.sh`, which has `regex`). Two consecutive offline runs reproduced both
  aggregate JSON files byte for byte.
