# PaddleOCR-VL 1.6 (Mac, MLX) on N11 and N12 historical pages

The N12 rows below are historical measurements on the two retired novel
editions. The active Vietnamese survey has its own [measurement
card](ext-n12-gpt-6.2-sol.md). The [frozen novel
manifest](https://github.com/charlesapetersen/Archive-Lab/blob/2407692d5/ArchiveProcessor/segbench-results/bench-corpus/manifest-ext-v1.jsonl)
preserves the original input IDs and digests.

December 14, 2026 PT · Local Mac MLX slice (`wave4b-l4`) · `W52.bench-lang-script-expand-20261214-wave4b-mlx`

**Verdict.** On this Mac at bf16 (2.61 GB MLX peak, `$0`, `0 CU`), `PaddleOCR-VL 1.6` finishes all **80 of 80** frozen scans across `N11` (Historical Bengali print, 1887–1894) and `N12` (Vietnamese Quốc ngữ historical print, 1925–1930) with zero capped replies, zero repetition loops, zero empties, and zero errors. It reaches **91.10% strict NES** (word F1 **77.12%**) on `N11` in 4.2 min total (median 5.42s/page) and **95.79% strict NES** (word F1 **83.91%**) on `N12` in 5.0 min total (median 7.50s/page). In sharp contrast to `wave4a-l4` (where dense mixed Hangul–Hanja and Urdu Nastaliq triggered 32/80 output-cap loops), clean horizontal South and Southeast Asian print is well within this 0.9B local specialist's range: it trails cloud frontier readers by ~6.7–7.0 points NES on `N11` (`GPT-6.2 Sol` 97.75%, `Gemini 4 Hydrogen (Low)` 98.05%) and ~2.8–3.2 points NES on `N12` (`GPT-6.2 Sol` 98.55%, `Gemini 4 Hydrogen (Low)` 99.00%), while showing a larger Word F1 gap (11–20 points) driven by Bengali conjunct/diacritic slips and Vietnamese diacritic/spacing errors. It is a fast, viable offline-draft option for clean historical Bengali and Vietnamese print, though cloud frontier readers remain clearly ahead for publication-grade word accuracy.

| Stratum | Reader | With text | Capped (looping) | Empty | Error | Strict NES | 95% interval | Word F1 | Median s (ok) | Peak GB |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| N11 · Historical Bengali print | PaddleOCR-VL 1.6 bf16 (Mac, MLX) | 40/40 | 0 (0) | 0 | 0 | 91.10% | 90.16%–91.97% | 77.12% | 5.42 | 2.60 |
| N12 · Vietnamese Quốc ngữ print | PaddleOCR-VL 1.6 bf16 (Mac, MLX) | 40/40 | 0 (0) | 0 | 0 | 95.79% | 95.49%–96.08% | 83.91% | 7.50 | 2.61 |

Normalized edit similarity (NES) measures character-level match after `extension-v1` text normalization; Word F1 measures counted word-token overlap. Both metrics average across all 40 frozen pages per stratum, scoring capped, empty, and errored replies as zero.

## Edition breakdown

| Stratum | Edition | Pages | Finished | Strict NES | Finished-only NES | Strict Word F1 |
|---|---|---:|---:|---:|---:|---:|
| N11 | `hitadip` | 20 | 20/20 | 89.87% | 89.87% | 75.00% |
| N11 | `katha` | 20 | 20/20 | 92.34% | 92.34% | 79.24% |
| N12 | `cay` | 20 | 20/20 | 95.58% | 95.58% | 83.43% |
| N12 | `gia5` | 20 | 20/20 | 96.00% | 96.00% | 84.39% |

Every page in all four editions finished cleanly (`finish="stop"`). Both `N11` editions (`hitadip` 1887 verse and `katha` 1894 short stories) stay near 90%–92% character similarity, and both `N12` novels (`cay` and `gia5`, 1925–1930) cluster tightly around 95.6%–96.0% NES with Word F1 around 83.4%–84.4%.

## Runtime & resource accounting

- **Hardware & guard:** Apple Silicon Mac (18 GB unified memory), `mlx-vlm 0.7.4`, weights loaded read-only from the local offline Hugging Face cache (`PaddlePaddle/PaddleOCR-VL-1.6`, revision `c5630abae1d940eafe0697512a0325494b02ab42`, `HF_HUB_OFFLINE=1`). Inference ran under `ops/autonomous/heavy-run.py` (`mac-heavy-lock`) and `run-guarded.sh --need-gb 4 --swap-gb 4`. The first pass exited cleanly on guard (`exit 137`) after 33 pages when system swap growth reached 4,174 MB (peak MLX memory 2.60 GB, process footprint 3.24 GB); after a brief memory-pressure settle, resuming skipped the 33 cached pages and finished the remaining 47 cleanly (`exit 0`, peak MLX memory 2.61 GB, peak process footprint 3.31 GB, swap delta −1,761 MB). `mac-heavy-lock` was released immediately upon completion.
- **Wall time & cost:** 4.2 min on `N11` (median 5.42s/page) and 5.0 min on `N12` (median 7.50s/page), for 9.2 min of model inference across 80 pages. Total API spend: **$0**; Colab compute units: **0 CU**.

## Measurement card

- **Truth.** Published open-license Wikisource transcriptions frozen in the [historical manifest](https://github.com/charlesapetersen/Archive-Lab/blob/2407692d5/ArchiveProcessor/segbench-results/bench-corpus/manifest-ext-v1.jsonl) on 2026-12-13 (`N11`: 40 pages from two Bengali editions, 1887 and 1894; `N12`: 40 pages from two Vietnamese Quốc ngữ novels, 1925 and 1930). All 80 image SHA-256 and 80 truth SHA-256 digests were verified against `manifest-ext-v1.jsonl` before inference and scoring. Neither `PaddleOCR-VL 1.6` nor any other tested route authored or edited the truth.
- **Selection.** The full frozen `wave4b-l4` 80-page pack (`N11` + `N12`, 40 pages each), selected as an unscored local-MLX pair from the staged 80-page packs without filtering by model output. `PaddleOCR-VL 1.6` was chosen from the already-cached local MLX models because it is a 0.9B personal-computer OCR specialist that fits within the Mac's available memory guard (`--need-gb 4`) without downloading new weights.
- **Comparison.** Exact `ocr_mac_local.py` `paddleocr-vl1.6-bf16` settings (`prompt="OCR:"`, `max_tokens=8192`, `temperature=0.0`, `enable_thinking=False`, plain text reduction, full-page scans), matching the prior `N7` and `wave4a-l4` Mac MLX runs ([`ext-n7-paddleocr-vl.md`](ext-n7-paddleocr-vl.md), [`ext-wave4a-paddleocr-vl-mlx-20261214.md`](ext-wave4a-paddleocr-vl-mlx-20261214.md)) and scored offline in two deterministic passes with `ocr_panel_score.score(..., "extension-v1")` (bit-for-bit identical JSON). Aggregate JSON: [`ext-wave4b-paddleocr-vl-mlx-20261214.json`](ext-wave4b-paddleocr-vl-mlx-20261214.json).
- **Noise.** `n = 40` per stratum. 95% intervals use 10,000 page-level bootstrap resamples (seed 52): `N11` strict NES 90.16%–91.97% (Word F1 75.00%–79.06%); `N12` strict NES 95.49%–96.08% (Word F1 82.86%–84.97%). Greedy decoding (`temperature=0.0`) on one machine; no repeat-run inference noise check was performed.
- **Scope.** Covers one 0.9B local MLX specialist on two historical Bengali printed editions and two historical Vietnamese Quốc ngữ printed novels at full-page scale. Untested here: handwritten Bengali or Vietnamese, damaged/low-contrast newspaper scans, larger local MLX readers (`LightOnOCR-3-4B`, `Qwen3-VL-8B`), and the two baseline OCR sets (measured separately in [`../ocr-mac-local-hw.md`](../ocr-mac-local-hw.md)). Training exposure to Wikisource scans is unknown.

Scans, full references, raw replies, and per-page cache files remain in the private `ArchiveSuiteRehearsal` cache (`bench-corpus/extension-v1/routes/paddleocr-vl1.6-bf16/`).
