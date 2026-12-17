# Apple Vision on vertical Japanese dispatches printed in 1914

December 16, 2026 · E18 · 40 leaves of *Pari yori* (*From Paris*, Tokyo, 1914), Yosano Hiroshi's 1912 newspaper dispatches from Paris, set in vertical columns

Apple Vision did not read the body text of these pages. With automatic
language detection it returned **228 characters** across 40 pages, against
**15,777** in the references, and averaged **0.56% character similarity**
and **1.56% exact-word F1**. Choosing Japanese explicitly made no
difference (190 characters, **0.54%** and **1.57%**). About a quarter of
what it returned was running heads (巴里より) and folio numbers, which the
references leave out. The rest was scattered single characters and short
fragments from the vertical columns. Two other readers measured on the
same pages read them well: saved Mac-local PaddleOCR-VL 1.6 scored 87.80%
and GPT-6.2 Sol 89.68%.

| Reader | Pages with text | Character similarity | Exact-word F1 |
|---|---:|---:|---:|
| Apple Vision, automatic language | 22/40 | 0.56% | 1.56% |
| Apple Vision, Japanese (ja-JP) | 20/40 | 0.54% | 1.57% |
| PaddleOCR-VL 1.6 on Mac (MLX), saved readings | 40/40 | 87.80% | 91.57% |
| GPT-6.2 Sol Low, saved readings | 40/40 | 89.68% | 92.70% |

GPT-6.2 Sol scored higher than Apple Vision on all 40 pages under both
Vision settings. With automatic language its average lead was **89.12
percentage points** in character similarity (95% paired interval 87.16 to
90.85) and **91.14 points** in exact-word F1 (89.50 to 92.44). A historian
with vertical Japanese print should use one of the readers that read it,
not Apple Vision.
[Aggregate scores](ext-e18-apple-vision-20261216.json) ·
[PaddleOCR-VL measurement](ext-paddle-cached-mlx.md) ·
[Sol measurement](ext-breadth-gpt-6.2-sol-20261214.md).

## Measurement card

- **Truth and selection.** The active draw pairs 40 printed leaves (pages
  114–153 of the first edition, NDL PID 951380) with the Aozora Bunko
  transcription of that edition, entered by Hideo Takeda and proofread by
  Masatoshi Matsunaga, without ruby, running heads, folios or captions.
  All 40 image hashes and 40 reference hashes matched the active manifest
  before inference. No tested route chose the pages.
  [Rights and reconstruction](README.md#e18--paris-japanese-dispatches-1912).
- **Configuration.** Apple Vision used accurate mode, language correction
  and the system default request revision on macOS 27.2.1 (26B131), once
  with automatic language detection and once with `ja-JP`. It received each
  complete frozen scan. The scorer joins text in Vision observation order.
  Each 40-page batch took about 6 seconds (5.74 s automatic, 6.48 s
  Japanese), including image decoding and observation writes; the speed
  reflects how little text Vision found. API spend, new subscription OCR
  requests and Colab use were zero.
- **Uncertainty.** The 95% intervals for Vision were 0.27% to 0.94%
  (automatic) and 0.26% to 0.88% (Japanese) for character similarity.
  Intervals resample pages 10,000 times with seed 52. Comparisons to Sol
  keep Vision and Sol readings paired by page.
- **Scope.** This tests whole-page recognition of vertical Japanese print
  only. It says nothing about Vision on horizontal Japanese, which these
  pages do not contain, or on crops of single columns.
- **Replay.** Validate the 40 E18 pairs with
  [the frozen-pair loader](../../scripts/segbench/corpus/n7_sol.py). Run
  [the Vision helper](../../scripts/segbench/ocr_auto_boxes.swift) with
  `auto` and with `ja-JP` under the Mac heavy-work lock. Use
  [the extension scorer](../../scripts/segbench/corpus/ext_vision_sweep.py) on
  the saved observations (scoring needs `sacrebleu==2.5.1`, `rapidfuzz`,
  `regex` and `numpy`) and pair Sol scores by page ID. Offline replay of the
  observations reproduced the aggregate byte for byte.
