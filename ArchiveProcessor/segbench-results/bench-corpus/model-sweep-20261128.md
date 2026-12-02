# W46.model-sweep — November document-reader survey

Screened 2026-11-28 against the [October vision sweep](../../../execution-plans/general-model-sweep-20261019.md),
the [November family results](family-coverage-20261126.md), and [ArchiveOCRBench](../../../ArchiveOCRBench/README.md).
DeepSeek-OCR-2 and MinerU2.5-Pro belong to the existing family rerun. The original Inkling, Ling3 Flash VL and
Nemotron 3.5 Super VL belong to the October batch. The new Inkling 2 variants are different checkpoints.
The inventory records advertised routes. Measured comparisons below come from existing benchmark runs and
the two completed pilots.

## Open image readers

Weight sizes are approximate downloads. GPU recommendations reserve room for image processing, generation and
runtime allocations. The cards establish the available formats and advertised routes. An actual image reply is the
runtime compatibility test. Colab uses the existing owner-run Ultra workflow. Sherlock is the owner-run fallback.

| Model and evidence | Weights / licence | Screen against this bench |
|---|---|---|
| [OvisOCR3](https://huggingface.co/ATH-MaaS/OvisOCR3/tree/5b252386ba615bd464a5a26597560eaba87dae5c), [October report](https://arxiv.org/abs/2610.33066) | 1.71 GB, Apache-2.0, native Qwen3.5 / vLLM, Colab L4 | First pack. Plain OCR tests form and newspaper order and whether v3 clears v2's capped or empty October pilot. Keep structured parsing separate. |
| [MiniCPM-OCR 1.0](https://huggingface.co/openbmb/MiniCPM-OCR-1.0/tree/883ca368d17335b9ce5aa6fef4d000ef0684fcaa), [October update](https://openbmb.cn/docs/en/changelog) | 2.60 GB, Apache-2.0, card's vLLM route, Colab L4 | First pack, recognizer-only full-page prompt. A separate SDK-layout route adds PP-DocLayoutV3 and region calls. Forms and typography are the likely gains. |
| [Unlimited-OCR-2](https://huggingface.co/baidu/Unlimited-OCR-2/tree/cb16b920ec2249c4b280f3aa67942e00b5099122), Oct 27 | 6.69 GB, MIT, native Transformers or SGLang; L4 candidate with A100 fallback | Test newspaper continuation and reading order. The vendor's Baidu Cloud service was announced Nov 16. Its price and handling weren't established, so keep comparison local. |
| [Surya OCR 2.5](https://huggingface.co/datalab-to/surya-ocr-2.5/tree/00c843e9cae45611dca0a6dc2c9bbbf2dadaaed3), [Oct 29](https://www.datalab.to/blog/surya-2-5) | 1.38 GB, modified OpenRAIL-M, vendor runtime, L4 | Candidate for explicit box/order evidence on forms. Record licence conditions before any distribution. |
| [OXR-1.0](https://huggingface.co/SoMarkAI/OXR-1.0/tree/c708407f9d2b4df658f2543d9132b62bb7221df4) | 3.07 GB, modified Apache terms, custom runtime, L4 | Alternate specialist for speed, dense layout and structured order if a first-pack route fails. |
| [Soma-1X-lite](https://huggingface.co/AminiTech/Soma-1X-lite/tree/8f320903089dcc088eb8c87f08f5ea164339992b), [Nov 25](https://www.amini.ai/blog-post/amini-releases-soma-an-open-ai-model-to-take-nations-from-analogue-to-ai-ready) | 4.43 GB, Apache-2.0, Qwen3.5 vLLM, L4 | First pack. Native ordered HTML tests historical handwriting and form layout. Most of its African-language coverage is outside the frozen sets. |
| [OCRia-1](https://huggingface.co/llamaindex/OCRia-1/tree/489f5fa8f63858545368b9aff44256bbea6e46bc), [October announcement](https://www.llamaindex.ai/blog/introducing-ocria-1) | 10.35 GB BF16, custom RAIL, A100 safer for long replies | English table/chart specialist. Benchmark use is permitted. Check training overlap with Library of Congress and Internet Archive before full scoring. Measured 2026-12-02 on the Mac (publisher's Q8_0 GGUF, llama.cpp; W46.eval-new-models): 87.35 NES on the owner's 96, below LightOnOCR-3 4B and its Qwen3.5-4B base, not promoted ([ocr-ocria1.md](../ocr-ocria1.md)). |
| [OCRia-nano-1](https://huggingface.co/llamaindex/OCRia-nano-1/tree/e11dd1bc9fd346baaa8aa619f735341673ff6578), [Nov 23](https://www.llamaindex.ai/blog/introducing-ocria-nano-1) | 8.1M, modified OpenRAIL-M, CPU ONNX | CPU parser with text, table and layout stages. Check its speed and recognition before a GPU comparison. |
| [Patram 1.5 7B](https://huggingface.co/bharatgenai/Patram1.5-7B), Nov 26 | ~16 GB, Apache-2.0, gated weights, A100 with image headroom | Direct N6 challenge to CHURRO-3B. Defer to owner-access workflow and prefer an ungated pilot first. |
| [Typhoon OCR2 2B](https://huggingface.co/typhoon-ai/typhoon-ocr2-2b/tree/ed9f6e3e85c4737e6b6c67f932522afda6b927aa) | 4.43 GB, Apache-2.0, L4 | Thai/English design. Defer because the frozen benchmark has no Thai stratum. |
| [Youtu Parsing Omni](https://huggingface.co/tencent/Youtu-Parsing-Omni/tree/77d243bfd75c3e79b9e322f0668654ca22b8b187), Oct 9 | 10.7 GB, custom territorial terms, A100 safer | Already inventoried. No measured row found. Record licence constraints before planning distribution. |
| [Inkling 2 Mini](https://huggingface.co/thinkingmachines/Inkling-2-Mini), Nov 20 | ~20 GB mixed NVFP4/MXFP8, Apache-2.0, 32 GB+ recommended | Compare pinned hosted and self-hosted image replies. A100/H100 only after checking the quantization backend; card also supports vision GGUF. |
| [Inkling 2 Small](https://huggingface.co/thinkingmachines/Inkling-2-Small?local-app=docker-model-runner), November | Apache-2.0 NVFP4, [~394 GB weights](https://docs.nvidia.com/nim/large-language-models/get-started/advanced/get-started-inkling-2-small), card calls for ≥500 GB aggregate VRAM | Hosted first. Its hosted model and local checkpoint have different runtimes. Single Colab GPU cannot fit it. Sherlock access was deferred on Nov 28 and no qualifying allocation is established. |
| [Mistral Large 4](https://docs.mistral.ai/models/mistral-large-4), Oct 6 preview | 1.05T total and native images, open weights under vendor terms | Dense layouts/handwriting hypothesis. Dedicated Mistral API candidate. Even a nominal 4-bit model starts at ~525 GB before serving overhead, beyond a single Colab GPU. |

## Hosted image inputs

These are listings, as of Nov 28. Prices are USD per million input/output tokens on the listed standard route.
Provider, precision, revision and pricing must be recorded at inference, with a pinned endpoint and fallback disabled.
Use only frozen public JPEGs on alternative hosts. Before sending a page, verify provider-level image support and
data handling, request `data_collection: deny` and `zdr: true` on eligible OpenRouter endpoints, and stop if provider
or price changes. The free Inkling endpoint's published logging policy makes it unsuitable for that pilot.
[OpenRouter provider routing](https://openrouter.ai/docs/guides/routing/provider-selection) ·
[OpenRouter zero data retention](https://openrouter.ai/docs/guides/features/zdr)

| Model | Public evidence and price | Disposition |
|---|---|---|
| Inkling 2 Small | [OpenRouter endpoints](https://openrouter.ai/api/v1/models/thinkingmachines/inkling-2-small/endpoints), `thinkingmachines/inkling-2-small-20261107`, DeepInfra FP4 $0.285/$0.95, present in the live retention catalogue | Five usable replies from six public pages. [Pilot results](inkling-2-hosted-pilot.md). |
| Inkling 2 Mini | [OpenRouter endpoints](https://openrouter.ai/api/v1/models/thinkingmachines/inkling-2-mini/endpoints), `thinkingmachines/inkling-2-mini-20261120`, DeepInfra FP4 $0.075/$0.30, present in the live retention catalogue | Four usable replies from six public pages. [Pilot results](inkling-2-hosted-pilot.md). |
| Gemini 4 Hydrogen | [OpenRouter endpoints](https://openrouter.ai/api/v1/models/google/gemini-4-hydrogen/endpoints), Google AI Studio, `google/gemini-4-hydrogen-20261112`, $1.50/$7.50 | The owner-set run tied 3.8 Flash and cost $11.39 per 1,000. Its full public counterpart is already on the deferred list (~$10.20); keep it out of this pilot. |
| Gemini 4 Neon | [OpenRouter endpoints](https://openrouter.ai/api/v1/models/google/gemini-4-neon/endpoints), `google/gemini-4-neon-20261118`, Google Vertex Global $3/$15 | Excluded from the six-page hosted pilot by the owner in the November 28 walkthrough. |
| Gemini 4 Argon | [OpenRouter endpoints](https://openrouter.ai/api/v1/models/google/gemini-4-argon/endpoints), catalogued Oct 13, $2/$10 introductory | Review current rate before any public sample. |
| Gemini 4 Carbon | [OpenRouter listing](https://openrouter.ai/google/gemini-4-carbon), $2/$10 introductory, [Google pricing](https://ai.google.dev/gemini-api/docs/pricing) | Recheck after the November promotion. Keep behind the cheaper Hydrogen screen. |
| Gemini 3.8 Flash | [OpenRouter endpoints](https://openrouter.ai/api/v1/models/google/gemini-3.8-flash/endpoints), Google AI Studio, `google/gemini-3.8-flash-20260902`, $0.75/$3.75 promo | Existing comparator; Stanford announces it now. |
| Gemini 3.1 Flash-Lite | [OpenRouter endpoints](https://openrouter.ai/api/v1/models/google/gemini-3.1-flash-lite/endpoints), $0.25/$1.50 | Ran A04's whole-stream text cell through OpenRouter on 2026-12-01: boundary F1 0.860 against the paper's 0.863. [Report](../seg-tabme-a04.md). |
| GPT-6 Astra | [OpenRouter endpoints](https://openrouter.ai/api/v1/models/openai/gpt-6-astra/endpoints), `openai/gpt-6-astra-20260903`, OpenAI flex $5/$25 | Image-input upper bound for hard order errors if cheaper routes leave a specific gap; check against previous paid panel first. |
| Claude Fable 5.2 | [OpenRouter endpoints](https://openrouter.ai/api/v1/models/anthropic/claude-fable-5.2/endpoints), November | Review price before use; prioritize lower-priced arms. |
| Mistral Large 4 | [First-party model and API card](https://docs.mistral.ai/models/mistral-large-4) | Already in the October owner panel as mistral-large-4-0. Use that row for this revision instead of repeating inference. |

On Nov 28, OpenRouter's live endpoint metadata returned HTTP 200 and listed image input for the three shortlisted
models, with DeepInfra FP4 for both Inkling variants and Google Vertex Global for Neon. All three pinned routes were
present in the [retention catalogue](https://openrouter.ai/api/v1/endpoints/zdr). Darkbloom's cheaper Mini endpoint
and AI Studio's Neon endpoint were absent from that catalogue at the time of the check. The first Inkling smoke
can reserve $0.306627 at the pinned rates even if it is billed for the entire published context plus the output cap.

Stanford's [release notes](https://uit.stanford.edu/service/aiplayground/release-notes) list Gemini 3.8 Flash and
3.1 Flash-Lite API access on Oct 30. Its [November notice](https://uit.stanford.edu/news/stanford-ai-tools-november-2026-platform-updates)
reconfirms both and the earlier notes list Gemini 3.7 Flash and 3.1 Flash Image. The project's November 5
authenticated list did not see the two additions. A Nov 28 metadata-only request with the project key returned
HTTP 422. After the reset on December 1, the same project's authenticated catalogue returned HTTP 200
and 32 entries, including five Gemini models through 3.7 Flash. It listed neither 3.8 Flash nor 3.1
Flash-Lite for this account. The public A04 comparison then ran through OpenRouter ([report](../seg-tabme-a04.md)). Dating and rotation send owner pages, so they wait for the owner's call on that route (`W46.model-sweep-owner-gemini`). The catalogue check
made no inference calls. No Gemini 4 model was confirmed by the Stanford notices. Stanford's
[FAQ](https://uit.stanford.edu/service/ai-api-gateway/faqs) describes access per key and Gemini safety retention.
The institutional rate card needs Stanford sign-in. Public provider rates are estimates for relay planning.
See the measured [Hydrogen owner-set benchmark](../../../ArchiveOCRBench/README.md) and its
[deferred public comparison](../../../execution-plans/paid-runs-deferred.md).

The [completed Inkling hosted pilot](inkling-2-hosted-pilot.md) billed $0.02620542. Both routes hit the
output limit on the newspaper. The six-page comparison did not identify either as a candidate for a full run.

## Common public pilot and incumbent scores

The smoke uses the same L1, L4 and L8 JPEGs as earlier cluster packs. The pilot adds the first fixed
manifest entries from L3, L9 and N6 to cover typescript, newspapers and Devanagari. The six exact
image hashes are frozen in the [Colab pilot pack](../../scripts/segbench/colab/model-sweep-pilot/pilot-public.json).
This is a six-page engineering screen. Use the matched per-page scores and the 895-wide per-stratum
scores when deciding to advance. L9's first page has little headroom, so inspect another dense newspaper
if the models tie before selecting a release candidate.

Scores below are normalized edit similarity (100 is identical after benchmark text normalization).
Each cell is the existing score on the exact pilot page. Sources are
[public per-page scores](../ocr-scorers-pages.csv) and [November family results](family-coverage-20261126.md).

| Public page | Qwen3.6 27B | LightOnOCR-3 4B | Infinity-Parser2-Pro | CHURRO-3B |
|---|---:|---:|---:|---:|
| L1 English hand | 86.63 | 88.83 | 91.26 | 89.87 |
| L4 form | 71.37 | 67.76 | 71.44 | 67.28 |
| L8 early German print | 83.40 | 80.16 | 82.77 | 89.35 |
| L3 typescript | 98.63 | 82.87 | 98.35 | 93.44 |
| L9 newspaper | 99.36 | 99.34 | 99.53 | 0.00 |
| N6 Devanagari print | 74.97 | 79.32 | 92.16 | 97.78 |

Inspect reading order separately where the existing scorer has block truth. L4 matched-block order edit
distance was 0.379 for Infinity and 0.387 for Qwen3.6 on this page (lower is better). CHURRO's newspaper was
a strict failure. The primary OCR rows retain empty, failed and capped pages as zero.

The leaders on the six complete strata in the same CSV are Infinity-Parser2-Pro on L1 (92.14),
relay Gemini 3.7 Flash on L4 (83.22) and L9 (96.81), CHURRO-3B on L8 (92.61) and N6 (91.97),
and Qwen3.6 27B on L3 (96.03). These averages include strict failures and use only routes
with a record for every page in the stratum. A route can lead the stratum and have a lower
score on the single fixed pilot page.

The [Colab pilot](colab-model-sweep-pilot.md) and [Inkling hosted pilot](inkling-2-hosted-pilot.md)
returned on this panel. Neither pilot selected a route for a full run. OvisOCR3 finished all six pages
but trailed Infinity-Parser2-Pro on the mean, Soma capped on the form, and the installed vLLM runtime
could not load MiniCPM. Both Inkling routes capped on the newspaper.

## Measurement card

- **Truth.** The six public JPEGs use the frozen benchmark transcriptions. N6 uses Naval Kishore Press
  transcriptions, and L4's order comparison uses the benchmark's block truth. [Public corpus](README.md)
- **Selection.** The pilot pack fixes the same six image hashes for each route, one page per named stratum.
  Its mixed sample tests image replies, output limits and obvious order failures.
  [Pilot manifest](../../scripts/segbench/colab/model-sweep-pilot/pilot-public.json)
- **Comparison.** The incumbent cells and L4 order figures are exact-page lookups from the public score
  export. Full-stratum leaders average strict NES over routes with a record on every page in that stratum.
  Both comparisons count failed or capped readings as zero. The hosted prices are catalogue rates. The
  Inkling pilot receipt supplies the billed amount. [Per-page scores](../ocr-scorers-pages.csv),
  [Colab pilot](colab-model-sweep-pilot.md), [hosted pilot](inkling-2-hosted-pilot.md)
- **Noise.** The pilots compare one reading per route and page. With one page per stratum, a single cap or
  layout error can move the six-page mean substantially.
- **Scope.** This engineering screen can reveal route compatibility problems and concrete failure cases.
  Stratum rankings come from the full-stratum results. The N6 benchmark samples one collection.
  [Family coverage results](family-coverage-20261126.md)
