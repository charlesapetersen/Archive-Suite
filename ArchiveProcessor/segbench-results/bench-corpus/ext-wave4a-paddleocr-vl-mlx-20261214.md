# PaddleOCR-VL 1.6 (Mac, MLX) on N9 and N10 historical pages

The original N10 sample is now a historical diagnostic. Its scores apply to the retired Lahore and Calcutta pages and are excluded from the active N10 comparisons. [Frozen N10 measurement](https://github.com/charlesapetersen/Archive-Lab/blob/bd4e0b5f81c8bfc4014d45764b4188cfcf8139a1/ArchiveProcessor/segbench-results/bench-corpus/ext-n10-gpt-6.2-sol.md).

December 14, 2026 PT · Local Mac MLX slice (`wave4a-l4`) · `W52.bench-lang-script-expand-20261214-wave4a-mlx`

**Verdict.** On this Mac at bf16 (2.61 GB MLX peak, `$0`, `0 CU`), `PaddleOCR-VL 1.6` finishes 48 of 80 frozen scans across `N9` (Historical Korean books, c. 1897–1923) and `N10` (Urdu Nastaliq print, c. 1900) and hits the 8,192-token output cap on the other 32 (28 of 32 are verbatim repetition loops). It reads clean modern-type Korean (`friend`, 10/10 finished, 85.22% NES / 86.78% word F1) and clearer Urdu lithograph pages (`bagh`, 18/20 finished, 61.21% strict NES), but collapses into repetition loops on all 20 pages of `N9`'s two denser mixed Hangul–Hanja / woodblock editions (`geography` and `kyemong`), dragging `N9` strict NES to **30.77%** (word F1 **34.85%**) and `N10` strict NES to **44.69%** (word F1 **24.48%**). Both strata remain far behind cloud frontier readers (`GPT-6.2 Sol`: 74.77% NES on `N9`, 89.55% on `N10`; `Gemini 4 Hydrogen (Low)`: 65.73% on `N9`, 90.81% on `N10`), so scholars working with historical mixed-script Korean or Urdu Nastaliq should use a cloud reader rather than this 0.9B local specialist.

| Stratum | Reader | With text | Capped (looping) | Empty | Error | Strict NES | 95% interval | Word F1 | Median s (ok) | Peak GB |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| N9 · Historical Korean books | PaddleOCR-VL 1.6 bf16 (Mac, MLX) | 17/40 | 23 (19) | 0 | 0 | 30.77% | 19.34%–42.77% | 34.85% | 7.80 | 2.61 |
| N10 · Urdu Nastaliq print | PaddleOCR-VL 1.6 bf16 (Mac, MLX) | 31/40 | 9 (9) | 0 | 0 | 44.69% | 35.93%–53.09% | 24.48% | 6.03 | 2.60 |

Normalized edit similarity (NES) measures character-level match after `extension-v1` text normalization; Word F1 measures counted word-token overlap. Both metrics average across all 40 frozen pages per stratum, scoring capped, empty, and errored replies as zero.

## Edition breakdown

| Stratum | Edition | Pages | Finished | Strict NES | Finished-only NES | Strict Word F1 |
|---|---|---:|---:|---:|---:|---:|
| N9 | `friend` | 10 | 10/10 | 85.22% | 85.22% | 86.78% |
| N9 | `reader` | 10 | 7/10 | 37.85% | 54.08% | 52.62% |
| N9 | `geography` | 10 | 0/10 | 0.00% | — | 0.00% |
| N9 | `kyemong` | 10 | 0/10 | 0.00% | — | 0.00% |
| N10 | `asbab` | 20 | 13/20 | 28.17% | 43.34% | 15.86% |
| N10 | `bagh` | 20 | 18/20 | 61.21% | 68.01% | 33.09% |

On finished pages only, `PaddleOCR-VL 1.6` averages 72.39% NES / 82.00% Word F1 on `N9` (17 pages) and 57.67% NES / 31.58% Word F1 on `N10` (31 pages). In `N10`, high character similarity alongside low Word F1 reflects Nastaliq word-boundary splits and diacritic/letter confusions.

## Runtime & resource accounting

- **Hardware & guard:** Apple Silicon Mac (18 GB unified memory), `mlx-vlm 0.7.4`, weights loaded read-only from the local offline Hugging Face cache (`PaddlePaddle/PaddleOCR-VL-1.6`, revision `c5630abae1d940eafe0697512a0325494b02ab42`, `HF_HUB_OFFLINE=1`). Inference ran under `ops/autonomous/heavy-run.py` (`mac-heavy-lock`) and `run-guarded.sh --need-gb 4 --swap-gb 4`. An initial attempt with `--swap-gb 2` exited after 7 pages when model-load swap growth reached 2,188 MB; resuming skipped those 7 cached pages and finished the remaining 73 cleanly (peak MLX memory 2.61 GB, peak process footprint 3.21 GB, swap growth 851 MB, exit 0). `mac-heavy-lock` was released immediately upon completion.
- **Wall time & cost:** 35.7 min on `N9` (dominated by 23 capped 8,192-token loops at ~85s each; finished pages took a median of 7.80s) and 17.6 min on `N10` (median 6.56s overall, 6.03s finished). Total API spend: **$0**; Colab compute units: **0 CU**.

## Measurement card

- **Truth.** Published open-license Wikisource transcriptions frozen in [`manifest-ext-v1.jsonl`](https://github.com/charlesapetersen/Archive-Lab/blob/bd4e0b5f81c8bfc4014d45764b4188cfcf8139a1/ArchiveProcessor/segbench-results/bench-corpus/manifest-ext-v1.jsonl) on 2026-12-13 (`N9`: 40 pages from four Korean books c. 1897–1923; `N10`: 40 pages from two Urdu Nastaliq editions c. 1900). All 80 image SHA-256 and 80 truth SHA-256 digests were verified against `manifest-ext-v1.jsonl` before inference and scoring. Neither `PaddleOCR-VL 1.6` nor any other tested route authored or edited the truth.
- **Selection.** The full frozen `wave4a-l4` 80-page pack (`N9` + `N10`, 40 pages each), selected as an unscored local-MLX pair from the staged 80-page packs without filtering by model output. `PaddleOCR-VL 1.6` was chosen from the already-cached local MLX models because it is a 0.9B personal-computer OCR specialist that fits within the Mac's available memory guard (`--need-gb 4`) without downloading new weights.
- **Comparison.** Exact `ocr_mac_local.py` `paddleocr-vl1.6-bf16` settings (`prompt="OCR:"`, `max_tokens=8192`, `temperature=0.0`, `enable_thinking=False`, plain text reduction, full-page scans), matching the prior `N7` Mac MLX run ([`ext-n7-paddleocr-vl.md`](ext-n7-paddleocr-vl.md)) and scored offline with `ocr_panel_score.score(..., "extension-v1")`. Aggregate JSON: [`ext-wave4a-paddleocr-vl-mlx-20261214.json`](ext-wave4a-paddleocr-vl-mlx-20261214.json).
- **Noise.** `n = 40` per stratum. 95% intervals use 10,000 page-level bootstrap resamples (seed 52): `N9` strict NES 19.34%–42.77% (Word F1 22.31%–47.74%); `N10` strict NES 35.93%–53.09% (Word F1 18.88%–30.01%). Greedy decoding (`temperature=0.0`) on one machine; no repeat-run noise check was performed.
- **Scope.** Covers one 0.9B local MLX specialist on four historical Korean editions and two Urdu Nastaliq editions at full-page scale with no repetition penalty or line cropping. Untested: line/column cropping (which may prevent vertical-layout looping), larger local MLX readers (`LightOnOCR-3-4B`, `Qwen3-VL-8B`), and the two baseline OCR sets (already measured separately in [`../ocr-mac-local-hw.md`](../ocr-mac-local-hw.md)). Training exposure to Wikisource scans is unknown.

Scans, full references, raw replies, and per-page cache files remain in the private `ArchiveSuiteRehearsal` cache (`bench-corpus/extension-v1/routes/paddleocr-vl1.6-bf16/`).
