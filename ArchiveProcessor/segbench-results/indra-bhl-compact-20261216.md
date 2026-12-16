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
0.07 s for Tiny with weights already on disk. No API calls or PDF text layers
were involved.

- `indra-ocr` 1.3.1, ONNX Runtime 1.32.0, CPU Execution Provider on Apple M3 Pro, four
  threads, one page at a time. The full model used its default math reader.
- OCR 1.2 weights `datalab-to/indra-ocr@v1.2.0`,
  `a04fa100e778192aa54d040a983983c6d3ee4ce5`, modified OpenRAIL-M.
- Tiny weights `datalab-to/indra-tiny@v1`,
  `3ad0f39b22b21028792139f257a80986b51ea51b`, Apache-2.0.

OCR 1.2 gained 5.95 percentage points in NES and 11.70 in word F1 over Tiny.
Tiny cut median OCR time by 31%. Its smaller weights and printed-Latin scope
make it a candidate for a low-footprint first reading on print. The full
reader merits evaluation for handwriting and multilingual use. The mixed
owner panel does not establish a handwritten-language or script-specific
adoption threshold. [Indra model releases and licenses](https://huggingface.co/datalab-to/indra-ocr).

## Pre-OCR orientation

The standalone `orient.onnx` comparison used the classifier on Indra's
preview, with no skew estimation, text recognition or orientation fallback.
An argmax allows every turn, including the vertical-text class. The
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
