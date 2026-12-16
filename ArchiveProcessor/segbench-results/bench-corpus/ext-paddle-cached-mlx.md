# Cached PaddleOCR-VL 1.6 on 24 historical draws

December 16, 2026 · **667/910 pages returned text**, with **243 capped replies**.
Including every attempt, the page-weighted mean is **53.35% character similarity (NES)**
and **48.61% word F1**. Draw means range from 0.00% (E16) to
98.80% (E5). Every E16 page reached the output cap.
The original receipts record 6.6 hours summed across generation attempts
and a 2.61 GB peak MLX allocation. Offline scoring added $0 and ran no inference.

| Draw | With text | Capped | Strict NES (95% interval) | Strict word F1 | Median attempt |
|---|---:|---:|---:|---:|---:|
| E2 | 38/39 | 1 | 90.69% (84.47%–95.03%) | 89.44% | 7.82 s |
| E3 | 40/40 | 0 | 89.94% (83.53%–95.18%) | 93.93% | 4.25 s |
| E4 | 35/35 | 0 | 98.65% (98.10%–99.14%) | 94.84% | 5.69 s |
| E5 | 27/27 | 0 | 98.80% (98.51%–99.10%) | 97.98% | 7.93 s |
| E6 | 30/30 | 0 | 90.04% (88.95%–90.92%) | 68.92% | 6.93 s |
| E11 | 7/40 | 33 | 2.12% (0.50%–3.84%) | 0.01% | 77.40 s |
| E12 | 32/32 | 0 | 78.15% (74.00%–81.75%) | 94.24% | 4.37 s |
| E13 | 39/40 | 1 | 32.94% (30.30%–35.34%) | 40.15% | 5.50 s |
| E15 | 40/40 | 0 | 96.87% (94.47%–98.77%) | 98.22% | 6.71 s |
| E16 | 0/40 | 40 | 0.00% (0.00%–0.00%) | 0.00% | 77.54 s |
| E17 | 40/40 | 0 | 97.32% (96.87%–97.67%) | 94.65% | 6.05 s |
| E18 | 40/40 | 0 | 87.80% (86.88%–88.70%) | 91.57% | 5.51 s |
| L10 | 40/40 | 0 | 96.36% (95.73%–96.97%) | 89.91% | 4.08 s |
| L13 | 32/35 | 3 | 87.94% (77.97%–96.30%) | 85.91% | 6.42 s |
| L14 | 35/35 | 0 | 97.93% (97.55%–98.27%) | 97.87% | 9.74 s |
| L15 | 0/40 | 40 | 0.00% (0.00%–0.00%) | 0.00% | 78.02 s |
| L16 | 35/40 | 5 | 56.15% (48.58%–62.57%) | 30.53% | 4.17 s |
| L34 | 40/40 | 0 | 30.01% (28.30%–31.91%) | 36.14% | 4.89 s |
| N14 | 3/40 | 37 | 0.11% (0.00%–0.31%) | 0.00% | 74.62 s |
| N15 | 12/40 | 28 | 4.07% (2.05%–6.24%) | 0.00% | 74.64 s |
| N22 | 35/40 | 5 | 23.33% (20.33%–25.90%) | 0.08% | 8.86 s |
| N23 | 27/37 | 10 | 51.13% (40.34%–60.82%) | 6.73% | 8.23 s |
| N25 | 7/40 | 33 | 0.30% (0.08%–0.58%) | 0.00% | 74.66 s |
| N48 | 33/40 | 7 | 15.03% (12.57%–17.26%) | 0.21% | 4.61 s |

## Measurement card

- **Truth.** Publisher transcriptions in the active [frozen manifest](manifest-ext-v1.jsonl),
  including the first and second clean-print rebuilds. The replay verifies the image and
  truth SHA-256 for every page against the reviewed draw and publishes no source or reply text.
- **Selection.** Every page in the 24 assigned draws. Superseded pages stay outside this score.
  The cached job key binds the stratum, source and page. The original collector checked the input
  image digest before inference. Its saved receipt carries the job key and model settings.
- **Comparison.** Whole scan at original scale, native `OCR:` prompt, temperature 0,
  8,192-token limit, MLX-VLM 0.7.4 and bf16 revision
  `c5630abae1d940eafe0697512a0325494b02ab42`. The standard `extension-v1`
  scorer measures character edit similarity and counted word-token overlap. A capped
  reply scores zero on both measures. Time includes capped attempts and excludes model loading.
- **Noise.** The table gives 95% intervals from 10,000 within-draw page bootstrap resamples
  (seed 52). The [score data](ext-paddle-cached-mlx.json) also give word F1 intervals.
  One existing inference run supplied each page. The intervals describe variation across pages.
- **Scope.** The results benchmark the frozen extension pages with the cached settings.
  The [895- and 96-page baselines](../ocr-mac-local-hw.md) were measured separately.
  No disclosure establishes whether the model trained on any of these particular pages.

The [offline replay script](../../scripts/segbench/corpus/ext_paddle_cached.py)
uses the existing benchmark cache and offload volume. Two replays produced
byte-identical score data.
