# Three open document readers on Colab

November 28, 2026 · W46.model-sweep

OvisOCR3 completed the six-page public panel at 83.80% strict normalized edit similarity (NES). Its
newspaper read scored 99.33% and stayed below the 8,192-token cap that stopped both Inkling routes.
Several established readers also exceeded 99% on that page. OvisOCR3 had the lowest form score among
the completing incumbents in the matched table and more form ordering errors than Infinity-Parser2-Pro
(0.636 versus 0.379, matching 22 versus 29 of 40 blocks). Soma stopped at the form's output cap.
MiniCPM's architecture was unsupported by the installed vLLM runtime, which stopped it before inference.

| Model | Attempted | Answered | Capped | Strict NES | Answered NES | Load time |
|---|---:|---:|---:|---:|---:|---:|
| OvisOCR3 | 6/6 | 6/6 | 0 | 83.80% | 83.80% | 330.7 s |
| Soma-1X Lite (layout) | 3/6 | 2/6 | 1 | 29.40% | 88.20% | 216.7 s |
| MiniCPM-OCR 1.0 | 0/6 | — | — | — | — | — |

The owner ran the pack on one NVIDIA L4 with 23,034 MiB of memory. The reported peak was 18.8 GB
for the pack as a whole. The notebook recorded about 13 minutes for the pack cell, plus 3 minutes
to install vLLM and 36 seconds for the mount and verification cell. OvisOCR3's first three pages
took 8.2 seconds and the remaining three took 55.5 seconds on the collector's wall timer. These are
batch timings with setup and I/O effects. The pilot did not measure a same-GPU speed or memory
advantage against LightOnOCR-3 or Infinity-Parser2-Pro. This checkpoint made no paid calls.

## Page-matched scores

NES in percent. Strict means include caps and unattempted pages as zero for routes that started.
Incumbent values come from the [matched pilot comparison](inkling-2-hosted-pilot.md).

| Public page | OvisOCR3 | Soma-1X Lite | LightOnOCR-3 4B | Infinity-Parser2-Pro |
|---|---:|---:|---:|---:|
| L1 English hand | 78.10 | 89.81 | 88.83 | 91.26 |
| L4 form | 54.81 | 0 (cap) | 67.76 | 71.44 |
| L8 early German print | 81.29 | 86.58 | 80.16 | 82.77 |
| L3 typescript | 98.00 | — | 82.87 | 98.35 |
| L9 newspaper | 99.33 | — | 99.34 | 99.53 |
| N6 Devanagari print | 91.26 | — | 79.32 | 92.16 |

OvisOCR3 had zero order error on the 23 of 24 matched typescript blocks and 71 of 72 matched
newspaper blocks. No order score was available for its Devanagari page. The source data includes
[each reply's status, token count and order coverage](colab-model-sweep-pilot.json).

Keep all three Colab routes at pilot scope. OvisOCR3 had some strengths and averaged 5.45 points
below Infinity-Parser2-Pro on the same six pages. Its 0.75-point lead over the compact LightOnOCR-3
4B had a wide paired interval. A full 895/96 run would take additional owner-operated GPU time without
a demonstrated quality or same-GPU efficiency gain. Soma would need a layout route that clears the
form smoke. MiniCPM would need a compatible runtime before a new smoke, and moving the same vLLM
version to Sherlock would not address its architecture check. Both [Inkling hosted routes](inkling-2-hosted-pilot.md)
also stopped at pilot scope. The shared sweep ledger contains 12 billed calls totaling $0.02620542,
with $6.97379458 available under the item's $7 ceiling.

## Measurement card

- **Truth.** Used the existing source transcriptions from the [frozen public manifest](manifest.jsonl).
  The scorer verified all six truth hashes. No pilot model drafted them and no new owner judgment was used.
- **Selection.** The [precommitted pilot pack](../../scripts/segbench/colab/model-sweep-pilot/pilot-public.json)
  fixed one photograph per stratum before any replies. Imported JPEG hashes matched that pack.
- **Comparison.** The two running candidates used the same JPEGs, temperature zero and 8,192 output tokens.
  Their model-specific prompts requested plain text (OvisOCR3) or layout blocks reduced to text (Soma). The run
  used vLLM 0.31.0, Transformers 5.17.0 and Torch 2.13.0+cu130. Imported revisions, prompt hashes and four
  runner/parser hashes matched the staged contracts. The native expanded report scored strict NES, and the
  existing rescorer computed text-block order from the usable replies. Incumbents are page-matched comparisons
  of complete routes, with their own prompts and runtimes.
- **Noise.** On the six paired pages, OvisOCR3 minus Infinity-Parser2-Pro was −5.45 points (95% paired
  bootstrap interval −10.91 to −0.60). OvisOCR3 minus LightOnOCR-3 4B was +0.75 points (−7.53 to +9.02).
  There was no independent rerun to measure a rerun floor. One page per document type gives little information
  about variation within a type.
- **Scope.** Compatibility, throughput and accuracy describe these inputs and this Colab runtime.
  The pilot provides no measured 895-page or 96-page accuracy, and MiniCPM has no OCR measurement here.
