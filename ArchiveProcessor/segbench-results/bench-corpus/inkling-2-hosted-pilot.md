# Inkling 2 Small and Mini on six public OCR pages

November 28, 2026 · W46.model-sweep-hosted

Neither route advances to a full OCR run on this evidence. Both ran out of output tokens on the newspaper,
and both trailed several existing readers on the typescript. Mini was faster and cheaper than Small on these
requests. Its form reply omitted the required `TEXT:` label, so the standard parser rejected it. Small led
Mini in the strict mean, with most of the gap coming from that one form. The form was Small's only page above
every listed comparison score, by 0.07 points over Infinity-Parser2-Pro. It had higher form order error
than Infinity-Parser2-Pro (0.552 versus 0.379, both matching 29 of 40 blocks).

| Route | Answered | Capped | Other parse failures | Strict NES | Answered NES | Median request time | Billed |
|---|---:|---:|---:|---:|---:|---:|---:|
| Inkling 2 Small | 5/6 | 1 | 0 | 64.23% | 77.07% | 11.46 s | $0.02024127 |
| Inkling 2 Mini | 4/6 | 1 | 1 | 49.68% | 74.52% | 5.90 s | $0.00596415 |

OpenRouter billed **$0.02620542** for 12 requests. The Small smoke was the first request (9.69 s, $0.00251636)
and is included once in the table. Mini next passed the same first-page check (2.83 s, $0.00046200). There
were no retries, missing pages, transport errors or unresolved reservations. Paid responses, the request
hashes and billing records remain in `$AGENT_STATE/artifacts/model-sweep-20261128/` (`hosted-replies/` and
`spend-ledger.json`). The shared sweep has $6.97379458 left under its $7 ceiling as of this run. Both newspaper
requests used all 8,192 output tokens, including reasoning, and took 70.23 s (Small) and 17.30 s (Mini).

## Page-matched comparisons

Numbers are normalized edit similarity (NES) in percent, with caps and rejected replies scored zero.
The stored Gemini 3.8 Flash run shares one exact image. The Gemini 3.7 Flash Stanford gateway run shares
all six exact images. The other incumbents ran their established OCR routes on these same pages.

| Public page | Small | Mini | Gateway 3.7 Flash | Cached 3.8 Flash | Qwen3.6 27B | LightOnOCR-3 4B | Infinity-Parser2-Pro | CHURRO-3B |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| L1 English hand | 88.28 | 79.33 | 91.24 | — | 86.63 | 88.83 | 91.26 | 89.87 |
| L4 form | 71.51 | 0 (format) | 69.12 | — | 71.37 | 67.76 | 71.44 | 67.28 |
| L8 early German print | 83.64 | 81.40 | 85.66 | 84.53 | 83.40 | 80.16 | 82.77 | 89.35 |
| L3 typescript | 65.83 | 74.48 | 98.70 | — | 98.63 | 82.87 | 98.35 | 93.44 |
| L9 newspaper | 0 (cap) | 0 (cap) | 98.37 | — | 99.36 | 99.34 | 99.53 | 0 (failed) |
| N6 Devanagari print | 76.12 | 62.88 | 83.06 | — | 74.97 | 79.32 | 92.16 | 97.78 |

Order error below is measured over matched blocks, where lower is better. A dash means no score was
available. The early print page illustrates why coverage matters. Small and the cached Gemini 3.8 had zero
order error on two of three blocks, while Mini had zero error on all three.

| Public page | Small error (matched) | Mini error (matched) | Gateway 3.7 Flash | Infinity-Parser2-Pro | Qwen3.6 27B |
|---|---|---|---|---|---|
| L4 form | 0.552 (29/40) | — | 0.452 (31/40) | 0.379 (29/40) | 0.387 (31/40) |
| L3 typescript | 0.000 (22/24) | 0.000 (23/24) | 0.000 (24/24) | 0.000 (24/24) | 0.000 (24/24) |
| L9 newspaper | — | — | 0.000 (70/72) | 0.000 (72/72) | 0.000 (70/72) |

[Per-page machine-readable scores, matched block counts, tokens and charges](inkling-2-hosted-pilot.json).

## Measurement card

- **Truth.** Used source transcriptions already in the [frozen public set](manifest.jsonl), with all six truth
  hashes checked. The sources and screening are in the [public corpus record](README.md). Neither Inkling route
  drafted the reference transcriptions. No owner judging was part of this pilot.
- **Selection.** The [precommitted six JPEGs](../../scripts/segbench/colab/model-sweep-pilot/pilot-public.json)
  contributed one page each from L1, L4, L8, L3, L9 and N6. All six image hashes matched. Selection preceded
  paid calls and used no Inkling scores or ABBYY text.
- **Comparison.** Both routes got identical byte-for-byte JPEGs, the standard `ocr_panel.PROMPT`, temperature
  0, minimal reasoning and a shared 8,192-token cap that includes reasoning. Routing pinned DeepInfra FP4
  at `thinkingmachines/inkling-2-small-20261107` and `thinkingmachines/inkling-2-mini-20261120`, with no fallback.
  The [live retention catalogue](https://openrouter.ai/api/v1/endpoints/zdr) listed both without safety retention.
  Requests required zero data retention and denied collection. The catalogue listed $0.285/$0.95 per million
  input/output tokens for [Small](https://openrouter.ai/api/v1/models/thinkingmachines/inkling-2-small/endpoints)
  and $0.075/$0.30 for [Mini](https://openrouter.ai/api/v1/models/thinkingmachines/inkling-2-mini/endpoints).
  `ocr_truth.parse_draft` and `ocr_rescore.page_row` supply parser and scoring parity with the public records.
  The incumbents are page-matched route comparisons. Some used different prompts and runtimes.
- **Noise.** Small minus Mini was +14.55 NES points on the six paired pages (95% paired bootstrap interval
  −1.39 to +38.72 points). The single form explains 11.92 points of that gap. There was no independent rerun,
  so the rerun floor is unknown. The interval describes this pilot and does not account for selection across
  the wider corpus.
- **Scope.** The six-page screen covers public images only. It supports keeping these hosted routes out of
  the full comparison for now. It does not estimate accuracy on the 895 public or 96 owner pages, establish
  an FP4 effect, or characterize a self-hosted run. An owner-set experiment would require a separately eligible
  route. The approved pilot ended after these 12 requests.
