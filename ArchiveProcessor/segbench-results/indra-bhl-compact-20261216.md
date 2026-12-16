# Indra and compact BHL OCR on ArchiveOCRBench

## Mac CPU · frozen 96-page owner OCR panel

| OCR route | Pages with text | NES | Word F1 | Median per page | Total OCR time |
|---|---:|---:|---:|---:|---:|
| Indra OCR 1.2 | 96/96 | 84.76% | 84.45% | 0.239 s | 26.13 s |
| Indra Tiny | 96/96 | 78.82% | 72.75% | 0.165 s | 20.09 s |

Both models took the same hash-verified images from the frozen truth99
manifest. The 96 exclude the three agreement-only letters. The local scorer
used the December 5 corrected references and reports page-mean normalized
edit similarity (NES) and order-independent word F1. Lower speed figures are
better. Time covers the OCR call on decoded input, including the engine's
built-in orientation and layout stages. Model load took 0.47 s for OCR 1.2 and
0.07 s for Tiny with weights already on disk. Both routes read JPEG pixels and incurred $0 in API fees.

- `indra-ocr` 1.3.1, ONNX Runtime 1.32.0, CPU Execution Provider on Apple M3 Pro, four
  threads, one page at a time. The full model used its default math reader.
- OCR 1.2 weights `datalab-to/indra-ocr@v1.2.0`,
  `a04fa100e778192aa54d040a983983c6d3ee4ce5`, modified OpenRAIL-M.
- Tiny weights `datalab-to/indra-tiny@v1`,
  `3ad0f39b22b21028792139f257a80986b51ea51b`, Apache-2.0.

OCR 1.2 gained 5.95 percentage points in NES and 11.70 in word F1 over Tiny.
Tiny cut median OCR time by 31%. Its smaller weights and printed-Latin scope
make it a candidate for a low-footprint first reading on print. The full
reader merits evaluation for handwriting and multilingual use. Script-specific and handwriting deployment thresholds need separate
reference sets. [Indra model releases and licenses](https://huggingface.co/datalab-to/indra-ocr).

## Pre-OCR orientation

The standalone `orient.onnx` comparison used the classifier on Indra's
preview, with no skew estimation, text recognition or orientation fallback.
Argmax uses the most probable class, including the vertical-text class. The
high-confidence columns count all predictions over Indra's default 0.95
threshold. Predictions at or below that threshold abstain in this comparison.

| Input | Route | Argmax correct | High-confidence correct | High-confidence wrong | Abstained | Unnecessary turn on upright input |
|---|---|---:|---:|---:|---:|---:|
| Held-out archive, 119 pages × four turns | Indra OCR 1.2 | 436/476 | 335 | 10 | 131 | 2 |
| Held-out archive, 119 pages × four turns | Indra Tiny | 428/476 | 314 | 6 | 156 | 1 |
| LBJ folder photos, six × four turns | Indra OCR 1.2 | 20/24 | 6 | 0 | 18 | 0 |
| LBJ folder photos, six × four turns | Indra Tiny | 19/24 | 5 | 0 | 19 | 0 |

The 119 inputs and stored-angle conventions come from
[the held-out rotation panel](rotation-routes.md). Most are scored as stored.
For owner-corrected examples, the stored correction is applied before scoring
the four synthetic turns. Six Round 6 folder photos were copied into
scratch. Labels were read visually to set the known upright turn. Folder-tab
text sets upright on mixed folder-and-document photos. Tests apply quarter
turns to those copies in memory. Four turns of one page share the same
underlying evidence. Median ONNX inference across the input groups was
11–14 ms a turn, excluding preview construction.

The 19 low-text pages that the OCR draw replaced accounted for five of full
Indra's ten confident errors and four of Tiny's six. Those pages were just
16% of the held-out set. The two variants have a coverage/error trade-off.
For the deployment plan, test Indra as a second signal on disputed rotations
while leaving the existing review path available. A lone high-confidence
prediction can rotate an already upright archive page. On the LBJ folder
photos, the high abstention rate limits how often Indra can resolve a dispute.

## Companion evidence

The [external benchmark survey](external-benchmark-survey.md#december-16-2026--compact-bhl-ocr-routes)
gives the separate 2,165-page BHL comparison and its failure-inclusive,
diplomatic and sparse-page metrics. The runs here use different images and
references. Their NES and word F1 describe the ArchiveOCRBench slice alone.

## Matched pilot draw

The compact routes read twelve images from the same frozen panel. With
December 5 `pages.tsv`, draw three per group in sequence (tagged handwriting,
clippings, tables, then remaining adjudicated panel pages), selecting by the
ascending SHA-256 of `W52.indra:` followed by the page ID. Exclude pages
selected by an earlier group. This intentionally difficult pilot is small and
the groups can overlap in their document characteristics.

Indra OCR 1.2 and Tiny also ran this draw as controls. LiteParse 2.22.0 ran
its `ocria-nano` 1.0.1 backend on CPU with text output and explicit fatal OCR
errors, retaining headers and footers for the owner-panel reference. The
weights were installed from `llamaindex/OCRia-nano-1` at
`fcc83535ef41d3d67684cec5878c29a3d880e976`.
[OCRia Nano model and license](https://huggingface.co/llamaindex/OCRia-nano-1).

Kraken used BLLA plus PP-OCRv6 medium with the
[BHL reference driver](https://github.com/finebooks/bhl-ocr-eval/blob/4dccad5da5e3ccae92d0b6cb717d26f0e3bc8dcb/drivers/kraken-ppocrv6-port.py),
Kraken `3e6893a0d5eb06273494bfcdb9d3cac6159e0611`, CPU FP32 and batch
size 32 within a page. The mirrored checkpoint matched the canonical release
SHA-256 `15313b51ace64cbfa81f8f6ef25ad64f04e5a6fb7f7823e67b107527bc081ac9`.
[Zenodo weights](https://zenodo.org/records/21788410) ·
[Byte-identical mirror](https://huggingface.co/small-models-for-glam/kraken-ppocrv6-medium).

Colab returned HTTP 503 while allocating the L4. The named runtime never
appeared in the account, and the runner reached neither pack upload nor
inference. Four specialist routes switched to Mac MLX.

| Route on the same twelve pages | With text | Loops | Other failures | NES | Word F1 | Median per page |
|---|---:|---:|---:|---:|---:|---:|---:|
| Indra OCR 1.2 · CPU | 12/12 | 0 | 0 | 69.49% | 67.81% | 0.25 s |
| Indra Tiny · CPU | 12/12 | 0 | 0 | 59.35% | 58.54% | 0.19 s |
| LiteParse + OCRia-nano-1 · CPU | 12/12 | 0 | 0 | 57.13% | 67.25% | 0.55 s |
| Kraken BLLA + PP-OCRv6 medium · CPU | 12/12 | 0 | 0 | 69.64% | 72.43% | 140.30 s |
| PaddleOCR-VL-1.8 8-bit · MLX | 12/12 | 0 | 0 | 85.77% | 89.32% | 4.40 s |
| Granite Docling V2 2B 8-bit · MLX | 12/12 | 0 | 0 | 82.89% | 87.34% | 13.84 s |
| OvisOCR2 4-bit · MLX | 10/12 | 2 | 0 | 72.36% | 75.43% | 6.29 s |
| MiniCPM-OCR 1.0 BF16 · MLX | 12/12 | 0 | 0 | 84.92% | 88.43% | 9.00 s |

MLX-VLM 0.8.5 ran one page at a time with a 2,048-pixel maximum long
edge, greedy decoding and a 4,096-token output cap. The MLX runner
reduces Markdown and HTML to text and converts Granite DocLang through
Docling Core 2.110.0 before reduction. CPU routes use the frozen JPEG
at its original dimensions. The same corrected reference and scorer
include every attempted page. An early repeated-token loop, cap, blank
or producer error is scored as empty. The median includes those attempts.

Paddle used its whole-page OCR prompt and MiniCPM its whole-page Markdown
prompt. BHL’s rows for these two models include their vendor layout stages.
Coverage and timing here measure the local whole-page checkpoints. Granite
ran as a whole-page structured parser. Ovis used a Markdown transcription
prompt.

| MLX checkpoint | Snapshot | Peak MLX allocation |
|---|---|---:|
| [mlx-community/PaddleOCR-VL-1.8-8bit](https://huggingface.co/mlx-community/PaddleOCR-VL-1.8-8bit) | `4c7db27f2445ca044fd9fca33096ad1e1733e166` | 1.91 GiB |
| [ibm-granite/granite-docling-v2-2b-mlx](https://huggingface.co/ibm-granite/granite-docling-v2-2b-mlx) | `893a0b601f59a2d0415f683236c02b69f99fd8c5` | 4.29 GiB |
| [mlx-community/OvisOCR2-4bit](https://huggingface.co/mlx-community/OvisOCR2-4bit) | `054cd8227b518710c83d4faa53d030a8fa695a6c` | 1.93 GiB |
| [nativ-community/MiniCPM-OCR-1.0-bf16](https://huggingface.co/nativ-community/MiniCPM-OCR-1.0-bf16) | `e25a68a1434d6696b2ed98b4c6ef6746e1c7b405` | 3.71 GiB |

## Evidence for the Processor integration plan

PaddleOCR-VL-1.8 led this pilot at 85.77% NES. The twelve pages
are a screening draw for candidate selection. Use a larger matched panel
before changing a production default.

- **Fast first pass.** Tiny used 0.17 s median across the 96 pages and
  has the smallest weight footprint. OCR 1.2 raised NES by 5.95 points
  and word F1 by 11.70 points on the same pages. Compare a Tiny-first
  printed-Latin policy with escalation for pages classified as handwriting,
  non-Latin text or difficult material. Measure the ONNX runtime and app
  bundle overhead separately from the advertised Tiny weight size.
- **Layout and tables.** Compare the full Paddle layout pipeline and Granite
  DocLang on independently labelled regions and tables. Whole-page
  transcription similarity measures text, so use cell and reading-order
  scores for the integration decision. Include the MiniCPM SDK layout
  route when comparing full document parsing.
- **Difficult print and handwriting.** Kraken gained 4.62 points of word F1
  over Indra OCR 1.2 on the pilot but spent a median 140.30 s per page.
  Test it on selected crops or on a deliberate high-fidelity reread. BHL’s
  diplomatic result makes it a candidate for historical print. The low-cost
  LiteParse result belongs alongside Tiny when testing indexing and quick
  text extraction.
- **Repetition.** Ovis achieved 86.83% NES on 10 answered
  pages and 72.36% once the two loops counted as empty. Both stops occurred
  within the handwriting draw. Track both denominators and keep the
  repetition stop when evaluating Retry.
- **Orientation.** Test Indra as a second signal for disputes and score
  unnecessary turns on already upright pages. The LBJ subset gives a
  concrete test for cases where folder text and document text disagree.

Aggregate measurements are in
[the JSON receipt](indra-bhl-compact-20261216.json). The
[Indra runner](../scripts/segbench/indra_bench.py) and
[MLX runner](../scripts/segbench/ocr_bhl_mlx.py) use the existing suite
scorer. The MLX pack manifest contains one adjudicated panel ID and the
frozen SHA-256 per image. API fees and Colab compute units for this item
were both zero.
