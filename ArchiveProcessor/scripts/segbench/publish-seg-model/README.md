---
license: apache-2.0
base_model: Qwen/Qwen3.5-2B
library_name: mlx
pipeline_tag: image-text-to-text
tags:
  - mlx
  - document-segmentation
  - archives
---

# Archive Suite document segmenter · Qwen3.5 2B · 8-bit MLX

This model suggests where one document ends and the next begins in a sequence of archival photographs.
It reads up to seven pages in order, with optional OCR text, and returns JSON decisions and confidence
scores for the gaps between pages. Review the proposed breaks before relying on the groupings.

## Use in Archive Processor

In Settings, open Models and include **Document breaks** in the download. Allow 2.7 GB for the model,
plus the shared runtime on first installation. Choose local document grouping separately. Once installed,
the model runs on Apple silicon without an API key or an external server.

For independent use with mlx-vlm, load this repository as a local snapshot. Use the
[Archive Processor window prompts](https://github.com/charlesapetersen/Archive-Lab/blob/main/ArchiveProcessor/ProcessorCore/Sources/ProcessorCore/WindowPrompts.swift)
with ordered images (1,024 pixels on the long edge) followed by the prompt, temperature zero and thinking disabled.
The evaluated `shipped-c1` build uses the c1 prompt. The c3 prompt uses the same weights.

## How it was trained

The base model is [Qwen3.5 2B](https://huggingface.co/Qwen/Qwen3.5-2B), with a LoRA fine-tune (rank 16, one epoch) merged into it. The training set was 5,885
page windows from one owner's archival photographs. A window was used only where every gap had the same label from
two sources: a larger teacher model (Qwen3.5 27B) and the owner's own folder tags. The target was the teacher's reply.
In 29% of the windows the page text was left out. The model was then converted to 8 bits with mlx-vlm 0.7.4 (about
9.6 bits a weight). This repository includes no source photographs, transcripts or training examples.

## How well it segments

"Pages in the exact document" means the page ends up in a document with exactly the right pages. All figures are with
no checking by a person.

On a separate [held-out evaluation](https://github.com/charlesapetersen/Archive-Lab/blob/main/ArchiveProcessor/segbench-results/seg-general-eval-ship.md)
of three collections (216 pages), `shipped-c1` achieved **92.53% exact grouping** on scorable pages and
98.11% gap accuracy. It missed four document starts and added no false splits. The reference used
agreement between two independent cloud models. Human verification is still pending. The result
does not predict performance on other collections.

Earlier evaluations used different collections and precision levels.

| boxes | pages | this model | Gemini 3.8 Flash |
|---|---:|---:|---:|
| development boxes (Dean, Deaver, Herrnstein), this 8-bit build on an M3 Pro | 551 | 90.3% | 90.7% |
| locked test boxes (Stanton, RG 165), full precision, scored once | 363 | 78.8% | 88.8% |

On an 18 GB M3 Pro the held-out evaluation measured about 5.9 seconds per page after loading.
Confidence scores alone are poor guides to mistakes. Training material was mostly twentieth-century
American government and political papers. Check handwriting and unfamiliar formats particularly carefully.

## Build and license

The SHA-256 of `model.safetensors` is
`0a2c345b730d52631624b52af8282277cb762289bd7cfe251c7d3a5ac4e3a4ee`.

The fine-tuned and quantized model retains the base model’s [Apache 2.0 license](LICENSE).
