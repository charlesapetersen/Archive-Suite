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
an Apple M3 Pro. MLX allocation measures the runtime's allocator, excluding other system
memory. The shared Mac memory guard stopped the process after the sixth outcome
was flushed. The 30-page development screen queued again for the Mac lock.
API spend and Colab compute usage were both zero.

## Measurement card

- **Truth.** The public source transcriptions follow each collection’s existing
  transcription conventions. The six references came from the source collections, independently of PaddleOCR.
- **Selection.** The six exact JPEG hashes come from the November model sweep
  pilot. Verify each original, pilot JPEG and text reference against its independent
  frozen checksum before reading.
- **Comparison.** The six check execution and failure behavior. The existing
  twelve-page owner pilot used a different draw. Both complete sets are reserved
  for candidates that pass the 30-page gate.
- **Noise.** Six comparisons have no promotion verdict or rerun floor. The
  development screen will pair the same pages and report an uncertainty interval.
- **Scope.** The scores cover plain text. Cell structure, region order and rectification
  require dedicated tests. Training overlap with the public pages is unknown.

## December 3–16 release screen

| Candidate | Evidence and next comparison |
|---|---|
| [PaddleOCR-VL-1.8](https://github.com/PaddlePaddle/PaddleOCR/releases/tag/v3.8.0) | Dec 3 release. The compact 8-bit Mac recognizer is the candidate for this pass. The publisher's BF16 recognition checkpoint and the PP-DocLayoutV4 document pipeline are distinct routes. |
| [Ki-OCR](https://huggingface.co/AndyLiuys/Ki-OCR) | Separate from October’s TeleOCR. OmniDocBench added it Dec 4. It starts from OXR-1.0 and specializes in formulas. The documented BF16 path uses Docker and CUDA 13 and was tested on A100 80 GB. A useful first test would pair it with OXR-1.0 on formula-heavy pages. |
| [Uzhi-OCR-Luma-3.1](https://huggingface.co/Uzhi-AI/Uzhi-OCR-Luma-3.1) and [Prism-3.2](https://huggingface.co/Uzhi-AI/Uzhi-OCR-Prism-3.2) | Compact open-weight page parsers. Luma's card documents one-pass vLLM and optional verification crops. Screen that distinction on historical tables and forms before arranging broad comparisons. |
| [Datalab Lumen Parse Flash](https://www.datalab.to/blog/introducing-lumen-parse-flash) | Dec 3 hosted parser. Publisher list price at release was $1 per 1,000 pages. No requests were made. The related Lumen Extract announcements describe field extraction and have a different evaluation target. |
| [Indra Tiny](https://www.datalab.to/blog) | Dec 15 release. Already measured locally on the [96-page owner panel](../indra-bhl-compact-20261216.md). The same report already provides the 12-page evidence for several locally runnable models in the November inventory, including MiniCPM. |

The November sweep and October open/loop comparisons were checked alongside the
FarmShare measurements, the latest local pilots, publisher cards and release notes.
This scan establishes which candidates have a plausible route for a follow-up.
