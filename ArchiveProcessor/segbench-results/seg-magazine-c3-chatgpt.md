# ChatGPT and the Claude–ChatGPT mix refit on prompt c3

GPT-6.2 Sol ran at low reasoning effort through the signed-in Codex CLI. The refit used 187 windows from Dean, Deaver and Herrnstein to set the review levels. The levels were committed before collecting 123 windows from Stanton and RG165. The two test boxes were scored once at those levels. The mix adds Claude Sonnet 5.5's cached w1 answers and sends a gap to review whenever the voters disagree or the lowest confidence is at or below the level. The refit cost $0 in additional charges. [Frozen levels](seg-magazine-c3-chatgpt-frozen.json).

## Model choice

The signed-in Codex catalog listed image input and low effort for all three candidates. GPT-6.2 Sol was selected before collection on the strength of its image support, OpenAI's current guidance for multi-step work, and its prior archival-image OCR run. The choice used those existing results and the records below. The benchmark measures a single c3 subscription arm.

- **gpt-6.1-sol.** The current voter and historical c1 reference. Its saturated confidence makes it a weaker choice for selective review.
- **gpt-6.2-sol.** The current successor for multi-step work. Its low-effort OCR run on scanned archive pages answered 95/96 owner pages and 150/150 public pages. Reading text and seeing page layout together are prerequisites for the boundary task. The refit measures its confidence separately.
- **gpt-5.6-luna.** The faster legacy model. Through the Stanford gateway, c3 reached 95.2% gap accuracy on the magazine that informed rule 10. Its c1 run on the five-box panel needed about 86 test checks per 100 pages at the 98% target. That review load counts against it for this five-box refit.

[Model selection record](seg-magazine-c3-chatgpt-model.json), [OpenAI model guide](https://developers.openai.com/api/docs/guides/model-selection), [Sol OCR results](gpt-subscription-ocr.md), [Luna magazine results](seg-magazine-c1.md), [Luna five-box results](cheap-models.md).

## Confidence and checking workload

Share of confidence values at or above 0.99 for gaps between document pages. The review rule uses the confidence after combining overlapping windows.

| Boxes and confidence values | GPT-6.1 Sol c1 | GPT-6.2 Sol c3 |
|---|---:|---:|
| Development, each window's answers | 94.8% (937/988) | 96.9% (957/988) |
| Development, one combined answer per gap | 93.7% (463/494) | 96.4% (476/494) |
| Test, each window's answers | 86.7% (546/630) | 90.5% (570/630) |
| Test, one combined answer per gap | 82.5% (260/315) | 88.6% (279/315) |

The historical audit reported 90.3% at or above 0.99 and 79.1 checks per 100 pages. On the matching test boxes the c3 share changed by +6.0 percentage points. GPT-6.2 Sol still concentrated its confidence at the top of the scale on the test boxes. At the frozen level of <= 0.990, c3 needed 67.8 checks per 100 pages against 79.1 for c1, reaching 96.9% after ideal checking against 100.0%. Both comparisons change the model and prompt rule 10.

Exactly 0.99 occurred on 232 combined test gaps in c1 and 210 in c3. Those gaps contribute to the high-confidence share and still go to review. Gaps above 0.99 are accepted without a check.

## ChatGPT only

Frozen level **<= 0.990**, previously <= 0.990. In development, 2 of 3 held-out boxes reached the 98% target. Dean <= 0.990, Deaver <= 0.985, Herrnstein <= 0.990.

| | pages exact, no checking | checks per 100 pages | pages exact after checking | unflagged errors | per 500 pages |
|---|---:|---:|---:|---:|---:|
| c3 with each development box held out | 90.7% | 45.2 | 98.8% | 2 | 1.8 |
| c1 development reference | 91.3% | 79.1 | 100.0% | 0 | 0.0 |

Stanton and RG165 at the frozen levels.

| | pages exact, no checking | checks per 100 pages | pages exact after checking | unflagged errors | per 500 pages |
|---|---:|---:|---:|---:|---:|
| c3 pooled | 88.6% | 67.8 | 96.9% | 2 | 2.8 |
| Stanton | 87.2% | 76.0 | 95.9% | 2 | 4.0 |
| RG165 | 92.7% | 49.6 | 100.0% | 0 | 0.0 |
| c1 pooled | 90.2% | 79.1 | 100.0% | 0 | 0.0 |

## Claude and ChatGPT together

Frozen level **<= 0.850**, previously <= 0.850. In development, 2 of 3 held-out boxes reached the 98% target. Dean <= 0.850, Deaver <= 0.825, Herrnstein <= 0.850.

| | pages exact, no checking | checks per 100 pages | pages exact after checking | unflagged errors | per 500 pages |
|---|---:|---:|---:|---:|---:|
| c3 with each development box held out | 90.7% | 5.1 | 98.5% | 3 | 2.7 |
| c1 development reference | 91.1% | 5.8 | 99.0% | 2 | 1.8 |

Stanton and RG165 at the frozen levels.

| | pages exact, no checking | checks per 100 pages | pages exact after checking | unflagged errors | per 500 pages |
|---|---:|---:|---:|---:|---:|
| c3 pooled | 92.3% | 10.5 | 98.5% | 1 | 1.4 |
| Stanton | 89.7% | 13.2 | 97.9% | 1 | 2.0 |
| RG165 | 100.0% | 4.4 | 100.0% | 0 | 0.0 |
| c1 pooled | 90.2% | 10.2 | 98.5% | 1 | 1.4 |


### Truth support and unknown-gap bounds

Ranked exactness uses the same **325 of 330 document pages** for every row: only whole documents touching none of the 2 unknown gaps. Those gaps are neither right nor wrong. Checking work and money still count all photographed pages and every flagged unknown gap. After-checking figures assume perfect correction of known gaps; they are not observed human accuracy.

The bounds below use **all document pages**. The upper is conditional on each route being right at every unknown gap, so it is an optimistic, route-specific figure and does not rank routes. These are truth-ambiguity bounds, not sampling intervals or offset ranges.

| route | no checking: lower–conditional upper | ideal checking: lower–conditional upper |
|---|---:|---:|
| ChatGPT only | 87.3%–88.8% | 95.5%–97.0% |
| Claude and ChatGPT together | 90.9%–92.4% | 97.0%–98.5% |


## Subscription usage

317 metered window replies included 7 that were retried after a parse failure. All 310 windows have valid replies. Median successful request time was 9.4 seconds. Over 914 photos, Codex reported 12,683,080 input tokens including cached input, and 116,520 output tokens. The three text-only harness probes had a median of 19,119 input tokens. The API figures are list and batch estimates based on the subscription token counts with that harness estimate deducted. Claude's existing token estimate is reused for the mix. [Cost comparison](options.md), [OpenAI pricing](https://developers.openai.com/api/docs/pricing).

## Measurement card

- **Truth.** Owner-ruled boxes and truth photo labels. The two unresolved RG165 gaps exclude five document pages from exactness. The voters did not draft the labels.
- **Selection.** The five boxes, 310 windows and development/test split from options.py. The model was chosen before c3 collection and the levels were fixed using development boxes only.
- **Comparison.** Same seven-page windows at stride three, with thumbnails and cached Vision text for ChatGPT. The historical comparison changes both GPT model and prompt rule 10. The mix reuses the same Claude w1 answers and the same minimum-confidence rule.
- **Noise.** One run per window. Paired document-resampling intervals are in seg-pair-ties.md. They describe uncertainty from the document sample. The project has no measured ChatGPT rerun floor.
- **Scope.** The test boxes chiefly contain ordinary archival documents. These figures estimate their review workload under the article-within-issue prompt. The Illustrated Review supplies separate evidence for the prompt on a magazine, using other models.
