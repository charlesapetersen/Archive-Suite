# PaddleOCR-VL-1.8 on frozen public archive pages

December 16, 2026 · W46.eval-new-models

The Mac ran the [pinned 8-bit MLX checkpoint](https://huggingface.co/mlx-community/PaddleOCR-VL-1.8-8bit/tree/4c7db27f2445ca044fd9fca33096ad1e1733e166).
It used the same whole-page `OCR:` prompt, 2,048-pixel long edge, greedy decoding,
4,096-token output cap and repeated-token stop as the prior 12-page owner pilot.
The full publisher pipeline adds page layout and rectification. This run used the
recognizer alone. [PaddleOCR-VL-1.8 technical report](https://arxiv.org/abs/2612.04209).

## Public executability smoke

The model returned text on five of six pages and looped on the newspaper page.
Page-mean normalized edit similarity (NES) was 66.48% with the failed page scored
zero. Median inference time was 6.12 s and peak MLX allocation was 1.86 GiB on
an Apple M3 Pro. Peak MLX allocation covers memory tracked by the MLX allocator. The shared Mac memory guard stopped the process after the sixth outcome
was flushed. The Mac ran the development screen under a fresh lock.
API spend and Colab compute usage were both zero.

## Paired 30-page development screen

PaddleOCR-VL-1.8 completed **26/30** pages. It scored **72.34% NES** at
**9.95 s per page** median, with a **1.90 GiB** peak MLX allocation. All four
failures were repetition loops on newspaper pages. The run scored failures as
zero. It completed all five pages in each of the other five strata.

| Route on the same 30 pages | NES | Paddle 1.8 difference (95% paired interval) |
|---|---:|---:|
| PaddleOCR-VL-1.8 8-bit, Mac MLX | 72.34% | — |
| LightOnOCR-3 0.8B, FarmShare | 80.16% | −7.83 points [−20.73, +3.32] |
| LightOnOCR-3 4B, FarmShare | 82.76% | −10.42 points [−23.02, +0.44] |
| PaddleOCR-VL 1.6, Sherlock | 58.96% | +13.38 points [+7.12, +21.24] |
| CHURRO-3B, Sherlock and FarmShare | 84.06% | −11.73 points [−23.04, −1.92] |

The observed score missed the one-point promotion margin against the compact
LightOnOCR-3 0.8B route. Its interval spans zero, so the comparison leaves the
true accuracy gap uncertain. Repetition on four of five newspaper pages and
the lack of a measured like-for-like speed or memory advantage also weigh
against promotion. Keep this as a development screen. The 96 scored owner pages
and the full 895 public pages were outside this run.

## Measurement card

- **Truth.** The public source transcriptions follow each collection’s existing
  transcription conventions. The references come from the source collections,
  independently of PaddleOCR.
- **Selection.** The six exact JPEG hashes come from the November model sweep
  pilot. The runner verified each original image, pilot JPEG and text reference
  against its frozen checksum before reading. The 30-page draw used five pages each from
  L1 handwriting, L3 typescript, L4 ledgers, L8 print, L9 newspapers and N6 print.
  It excluded the pilot IDs and reference rows marked over cap, then ranked by a
  fixed seeded hash with preference for distinct source collections, totaling 26.
  Reader outputs and ABBYY text played no part in the draw.
- **Comparison.** The six check execution and failure behavior. The existing
  twelve-page owner pilot used a different draw. The development comparisons
  join the same source pages and reference scores from the public benchmark.
  Image preprocessing, decoding and hardware may differ across saved routes.
  Both complete sets are reserved for candidates that pass the development gate.
- **Noise.** The smoke used six pages for executability. The 30-page intervals use
  10,000 paired page bootstrap draws. They are descriptive and do not model
  within-book dependence. There was no same-configuration rerun on this draw.
- **Scope.** The scores cover plain text. Cell structure, region order and rectification
  require dedicated tests. Training overlap with the public pages is unknown.
  [Settings, scores and image-digest receipt](paddleocr-vl18-screen-20261216.json).

## December 3–16 release screen

| Candidate | Evidence and next comparison |
|---|---|
| [PaddleOCR-VL-1.8](https://github.com/PaddlePaddle/PaddleOCR/releases/tag/v3.8.0) | Dec 3 release. The compact 8-bit Mac recognizer is the candidate for this pass. The publisher's BF16 recognition checkpoint and the PP-DocLayoutV4 document pipeline are distinct routes. |
| [Ki-OCR](https://huggingface.co/AndyLiuys/Ki-OCR) | Separate from October’s TeleOCR. OmniDocBench added it Dec 4. It starts from OXR-1.0 and specializes in formulas. The documented BF16 path uses Docker and CUDA 13 and was tested on A100 80 GB. A useful first test would pair it with OXR-1.0 on formula-heavy pages. |
| [Uzhi-OCR-Luma-3.1](https://huggingface.co/Uzhi-AI/Uzhi-OCR-Luma-3.1) and [Prism-3.2](https://huggingface.co/Uzhi-AI/Uzhi-OCR-Prism-3.2) | Compact open-weight page parsers. Luma's card documents one-pass vLLM and optional verification crops. Screen that distinction on historical tables and forms before arranging broad comparisons. |
| [Datalab Lumen Parse Flash](https://www.datalab.to/blog/introducing-lumen-parse-flash) | Dec 3 hosted parser. Its publisher listed $1 per 1,000 pages at release. The related Lumen Extract announcements describe field extraction and have a different evaluation target. |
| [Indra Tiny](https://www.datalab.to/blog) | Dec 15 release. Already measured locally on the [96-page owner panel](../indra-bhl-compact-20261216.md). The same report already provides the 12-page evidence for several locally runnable models in the November inventory, including MiniCPM. |

The November sweep and October open/loop comparisons were checked alongside the
FarmShare measurements, the latest local pilots, publisher cards and release notes.
This scan establishes which candidates have a plausible route for a follow-up.
