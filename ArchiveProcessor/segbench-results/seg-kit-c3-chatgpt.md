# GPT-6.2 c3 segmentation teacher check

Sol and Astra ran at low reasoning effort through the signed-in Codex CLI on 2026-12-05. Each model completed 179 windows from the original W47 pack. The subscription run incurred $0 in additional charges.

| Model | Box | Gaps correct | Gap accuracy | False splits | False merges | Pages exact | Failed windows |
|---|---|---:|---:|---:|---:|---:|---:|
| GPT-6.2 Sol | Sasha | 172/175 | 98.3% | 0 | 3 | 82.2% | 0 |
| GPT-6.2 Astra | Sasha | 170/175 | 97.1% | 2 | 3 | 81.0% | 0 |
| GPT-6.2 Sol | Illustrated Review | 141/146 | 96.6% | 4 | 1 | 94.6% | 0 |
| GPT-6.2 Astra | Illustrated Review | 140/146 | 95.9% | 4 | 2 | 92.5% | 0 |
| GPT-6.2 Sol | SC0122 | 187/188 | 99.5% | 0 | 1 | 97.2% | 1 |
| GPT-6.2 Astra | SC0122 | 186/188 | 98.9% | 1 | 1 | 96.1% | 0 |

The subscription screen uses **89.7% on Sasha** and **93% on the Illustrated Review**. Sasha uses the shipped 2B's score. The magazine target is close to Gemini 3.7 Flash's 93.8% on its article-rule g2 prompt. The original W47 screen used the shipped 2B's 72.6% on the magazine. [Original c3 teacher check](seg-kit-c3-teacher.md) · [Gemini g2](seg-magazine-rule.md).

| Model | Pooled gap accuracy | Sasha target | Magazine target | Original W47 screen |
|---|---:|---|---|---|
| GPT-6.2 Sol | 98.2% | met | met | met |
| GPT-6.2 Astra | 97.4% | met | met | met |

The Qwen3.6 27B c3 teacher scored Sasha 86.9%, Illustrated Review 89.7%, SC0122 98.4% on the same inputs.

GPT-6.2 Sol and GPT-6.2 Astra cleared both targets. The result supports testing a targeted relabel in W47.wh-seg-kit-c3-teacher-v2.

## Paired differences

95% intervals for Astra minus Sol in percentage points, resampling the same documents for both models.

| Box | Gap accuracy | Pages exact |
|---|---:|---:|
| Sasha | -2.8 to +0.0 | -3.5 to +0.0 |
| Illustrated Review | -2.7 to +1.4 | -5.5 to +1.3 |
| SC0122 | -1.6 to +0.0 | -3.5 to +0.0 |

## Collection

- **GPT-6.2 Sol.** 178 valid windows, 183 returned replies including 5 invalid. Median time per valid reply was 8.9 seconds.
  Codex reported 5,692,385 input tokens (2,974,208 cached) and 67,982 output tokens on 183 replies. Input totals include the CLI's own context.
- **GPT-6.2 Astra.** 179 valid windows, 179 returned replies including 0 invalid. Median time per valid reply was 10.4 seconds.
  Codex reported 5,559,205 input tokens (2,956,416 cached) and 65,981 output tokens on 179 replies. Input totals include the CLI's own context.

Offline replay uses `python3 ArchiveProcessor/scripts/segbench/seg_kit_c3_chatgpt.py score` with the local W47 pack and response cache.

## Measurement card

- **Truth.** The three locked boxes use the owner's photo labels and exclude unsure gaps. Exactness is measured on resolved document pages. SC0122 includes teacher-drafted truth and serves as an agreement diagnostic.
- **Selection.** Every window of the locked W47 pack, 527 photos across Sasha (61 windows), the Illustrated Review (50), and SC0122 (68), in seven-page windows at stride three.
- **Comparison.** Both GPT models received the original W47 c3 prompt with cached Apple Vision text and the same 1024-pixel JPEG bytes in page order. The W47 scorer combines overlapping gap votes and applies the original neutral vote after two invalid replies. The published Qwen3.6 c3 comparator used vLLM at temperature zero with thinking off. Codex uses low reasoning effort and provider-managed generation settings. Gemini's earlier g2 run uses the same article rule with a different request.
- **Noise.** 4,000 paired document draws per box (seed 46). The intervals describe document-sample uncertainty on these boxes. One scored run per model and no measured GPT rerun floor.
- **Scope.** The screen measures a possible teacher on three boxes. The Illustrated Review informed the rule, and SC0122's truth is partly teacher-drafted. A targeted relabel's training benefit and its subscription usage still need measurement against the Qwen3.6-distilled student.
