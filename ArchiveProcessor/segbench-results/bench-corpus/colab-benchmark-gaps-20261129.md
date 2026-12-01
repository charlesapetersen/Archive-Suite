# Colab reading benchmark follow-ups, November 29, 2026

Keep Apple Vision as Processor’s default and OvisOCR3 as a per-page option for
photographed print and typescript. LightOnOCR-3 remains the measured Mac
handwriting choice. The returned OCRia-nano and Soma comparisons support these
choices and identify where more reference data would be needed for a forms
decision.

| Page type and decision | Matched evidence | Recommendation |
|---|---|---|
| Photographed typescript, replace Apple Vision with a lightweight offline reader | OCRia-nano-1 answered all 50 and scored 91.17 versus Vision’s 92.18. The paired difference was −1.01 NES points (95% interval −5.19 to +3.47). Across all 96 owner photographs, it scored 74.01 versus 83.07, −9.06 points (−14.29 to −4.40). | Keep Vision as the default. The typescript tie has no matched Mac latency or memory result. |
| Handwriting, replace LightOnOCR-3 on the Mac | OCRia-nano scored 44.95 versus Mac LightOnOCR-3 at 89.91 on 16 owner pages. Soma scored 83.15 versus 87.19 on four matched owner pages, −4.04 points (−8.82 to +0.75). | Keep LightOnOCR-3. |
| Photographed forms and tables, offer a dedicated local transcription reader | On the same four owner forms, Soma scored 92.75 versus Apple Vision at 40.85, Mac LightOnOCR-3 at 44.96, and Colab OvisOCR3 at 75.33. The stronger Qwen3.6 27B comparison scored 96.22, with Soma −3.47 points (−7.24 to +0.30). On three public L4 forms Soma capped once and scored 56.26 strict versus Qwen3.6 27B at 80.58. | Retain Soma as a forms pilot result. Four selected pages and a public cap give insufficient evidence for a Mac reader. A decision about exporting cells requires cell accuracy and independent forms, the work already tracked in W46.ocr-cells-l4-more. |
| Public typescripts and charter scans, recommend OCRia-nano as a general CPU reader | On the full L3 and L7 strata (160/895), OCRia-nano scored 58.11 versus LightOnOCR-3 at 66.87, −8.76 points (−11.59 to −5.93). On the 80 L7 charters it beat Vision 24.39 to 14.31 and missed 96.80 words per 100 by the word-omission measure. | Keep published reader recommendations. The charter result is too low for a suggested transcription route. |
| Broad use of Soma for photographs or public pages | Soma answered 18/18 owner pages at 76.45 versus Vision 61.65, +14.80 points (−0.20 to +29.20). On 24 public pilot pages, it answered 21, capped three, and scored 65.12 strict versus LightOnOCR-3 at 70.76, −5.64 points (−14.78 to +2.39). | The broad comparisons are inconclusive. Keep the measured route recommendations based on the larger panels. |

## Remaining comparisons

The original attempt figures remain above. On the [95 scorable photos](../ocr-scorable-photos.md), OCRia scored 74.10% versus Vision at 83.61%, a paired difference of −9.51 points (95% interval −14.52 to −4.67). Both answered all 95.

- **Scanned newspapers.** The [OvisOCR3 report](ovisocr3-full-20261129.md)
  already compares OvisOCR3, PaddleOCR-VL 1.6 and Apple Vision on Processor’s
  15-page L9 route. The DeepSeek-OCR-2 export covers 14 pages read with app
  regions and one app whole-page fallback. W46.ocr-family-coverage-rerun owns
  scoring that route and the completed MinerU2.5-Pro and DeepSeek panel runs.
  The owner declined the hosted Inkling crop arm.
- **Photographed newspapers.** Keep the scan recommendation scoped to L9.
  W46.newspaper-photo-truth and W46.layout-photo-newspapers cover the
  photographs, where a new layout route could change the app recommendation.
- **Compact metadata.** W46.local-field-inputs used the returned compact-model
  results and the subsequent 18 GB Mac replay to ship a guarded, parser-first
  box and carton route and a longer correspondence text window. See the
  [field report](../local-field-inputs.md).
- **Standing survey.** The [November survey](model-sweep-20261128.md) already
  records Unlimited-OCR-2 (dense reading order), Surya 2.5 (forms) and
  gated Patram 1.5 (Devanagari). The six-page MiniCPM attempt provided a
  runtime compatibility result. The scanned-newspaper decision has completed
  evidence awaiting scoring, the forms decision needs independent cell truth,
  and CHURRO-3B already leads the measured Devanagari stratum. The remaining
  Gemini checks for dating, A04 segmentation and rotation belong to
  W46.model-sweep after the relay budget gate. New candidates remain with
  W46.eval-new-models.

The latest private training receipt showed the higher-priority general
segmenter run in progress. The two returned reading comparisons were already
enough to make their current decisions. This audit launched no new run and
used zero additional compute units or paid calls.

## Measurement card

**Truth.** Existing fixed public OCR references and the 96 owner photographs
with scoring references drawn from the 99-image staging manifest. The four
forms are a subset of the 18-photo pilot and of the 96. OCRia’s extension
reuses the same four as its initial pilot, so it adds no independent form
examples. This comparison uses whole-page transcription references.

**Comparison.** Strict normalized edit similarity (NES) scores failed or capped
replies zero. Differences use the same page IDs within each comparison.
The archive status, score identities, reply counts and image hashes match the
frozen records for 42 Soma and 256 OCRia entries. Recomputed the displayed
strict averages from the saved page scores. Soma used
`AminiTech/Soma-1X-lite` at `8f320903089dcc088eb8c87f08f5ea164339992b`
with native layout output and vLLM 0.31.0. Its receipt records 192.39 s load,
96.07 s for the 18 photos and 283.73 s for the 24 public pages. OCRia used
`llamaindex/OCRia-nano-1` package 1.0.0 on CPU. Its recorded wall totals were
52.03 s for 96 photos and 75.70 s for 160 public pages. Timings are from
their run environments. Matched Mac resource measurements are unavailable.

**Noise and scope.** The table uses the cached paired 95% intervals and treats
intervals crossing zero as ties. Candidate-specific repeated-run noise is
unmeasured. The four-form result is sensitive to the selected pages. The
public samples differ, and neither estimates a score for all 895 pages.
The owner photo references provide no block-order or cell-level verdict here.

**Receipts.** The private results are under the project artifacts directory in
`colab-ocr-comparison-20261128`. The SHA-256 for `soma-layout-pilot.zip` matches
the corrected collection receipt
(`b791622f5b62d883760bebcb4e1e9077b635431eb8afabbdf741c48f253fa13c`).
The verified local `ocria/ocria-nano-extension-pilot.zip` has SHA-256
`b10739bebd0361d54cf7694b87e374a8653516a644c956a55eab097189c52c97`.
Raw replies, page identities and image-level records stay in the private
benchmark artifacts. ArchiveOCRBench uses [aggregate scores](colab-benchmark-gaps-20261129.json).
