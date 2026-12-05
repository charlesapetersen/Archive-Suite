# GPT-6.2 Astra and GPT-6.1 Terra on owner-page dating and rotation

Both models answered the 179 dating and 61 rotation requests through the signed-in Codex app server at low effort. API spend was $0. The prompt fragments and JPEG bytes and their order match every request in the Gemini replay.

The paired results show a small dating gap from Gemini, with too few documents separating the routes to rank them confidently. The rotation choices match across all four models. Terra was faster than Astra on both tasks through Codex at the observed accuracy.

The settings route table records the two GPT variants as subscription measurements. The Processor's dating image step uses a remote gateway. Direct OpenAI key rotation uses the run's OCR model, and Local Agent rotation uses the local fallback.

## Dating

The dating route keeps Gemini 3.7 Flash's cached OCR-text judgments and substitutes only the image answer. The image-reader scores below also show what the model returned before the route used it.

| Model | Parsed image replies | Quoted own year matches tag | Route correct, year absent from text | Route correct, all tagged years | False explicit year on undated set |
|---|---:|---:|---:|---:|---:|
| Gemini 3.7 Flash | 179/179 | 52/119 | 58.2% (53/91) | 81.1% (184/227) | 15.6% (14/90) |
| Gemini 3.8 Flash | 179/179 | 51/119 | 57.1% (52/91) | 80.6% (183/227) | 15.6% (14/90) |
| GPT-6.2 Astra | 179/179 | 49/119 | 56.0% (51/91) | 80.2% (182/227) | 16.7% (15/90) |
| GPT-6.1 Terra | 179/179 | 48/119 | 56.0% (51/91) | 80.2% (182/227) | 15.6% (14/90) |

The original date-image panel overlaps on 118 documents.

| Model | Exact assigned year | Within one year | Quote carries tagged year |
|---|---:|---:|---:|
| Gemini 3.7 Flash | 52/118 | 58/118 | 56/118 |
| Gemini 3.8 Flash | 51/118 | 58/118 | 55/118 |
| GPT-6.2 Astra | 49/118 | 56/118 | 57/118 |
| GPT-6.1 Terra | 48/118 | 54/118 | 56/118 |

### Paired dating comparisons

Each cell shows cases only the first model got right, cases only the second got right, the two-sided exact sign-test p-value, and the paired 95% bootstrap interval in percentage points.

| First vs second | Quoted own year | Route, year absent from text | Route, all tagged years |
|---|---:|---:|---:|
| gpt-6.2-astra vs gemini-3.7-flash | 1 / 4 (p=0.375) [-5.88, 0.84] | 0 / 2 (p=0.5) [-5.49, 0.0] | 0 / 2 (p=0.5) [-2.2, 0.0] |
| gpt-6.2-astra vs gemini-3.8-flash | 1 / 3 (p=0.625) [-5.04, 1.68] | 0 / 1 (p=1.0) [-3.3, 0.0] | 0 / 1 (p=1.0) [-1.32, 0.0] |
| gpt-6.1-terra vs gemini-3.7-flash | 2 / 6 (p=0.2891) [-8.4, 0.84] | 0 / 2 (p=0.5) [-5.49, 0.0] | 0 / 2 (p=0.5) [-2.2, 0.0] |
| gpt-6.1-terra vs gemini-3.8-flash | 2 / 5 (p=0.4531) [-6.72, 1.68] | 0 / 1 (p=1.0) [-3.3, 0.0] | 0 / 1 (p=1.0) [-1.32, 0.0] |
| gpt-6.2-astra vs gpt-6.1-terra | 3 / 2 (p=1.0) [-2.52, 5.04] | 0 / 0 (p=1.0) [0.0, 0.0] | 0 / 0 (p=1.0) [0.0, 0.0] |

## Held-out rotation

The cascade uses the model on 45 disagreements or Vision abstentions. The 61 model requests also include the separate check on pages that two local routes read as stored turned. The full cascade scores all four turns of 119 pages.

| Fallback | Exact on all 61 requested turns | Exact on 45 escalations | Pages right at all four turns | Pages wrong at any turn |
|---|---:|---:|---:|---:|
| Vision + PP-LCNet, else flag | — | — | 104/119 | 2/119 |
| Gemini 3.7 Flash | 50/61 | 38/45 | 116/119 | 3/119 |
| Gemini 3.8 Flash | 50/61 | 38/45 | 116/119 | 3/119 |
| GPT-6.2 Astra | 50/61 | 38/45 | 116/119 | 3/119 |
| GPT-6.1 Terra | 50/61 | 38/45 | 116/119 | 3/119 |

| Model | Wrong axis or flip on 61 requests | Abstentions | Stored-turned checks matching the owner |
|---|---:|---:|---:|
| Gemini 3.7 Flash | 11 | 0 | 4/5 |
| Gemini 3.8 Flash | 11 | 0 | 4/5 |
| GPT-6.2 Astra | 11 | 0 | 4/5 |
| GPT-6.1 Terra | 11 | 0 | 4/5 |

### Paired rotation comparisons

Each cell gives the first-only and second-only counts and the 95% interval for the difference in percentage points. The interval resamples whole pages.

| First vs second | Exact, all requested turns | Exact, escalations | Pages exact at all four turns | Pages wrong at any turn | Same answer on requested turns |
|---|---:|---:|---:|---:|---:|
| gpt-6.2-astra vs gemini-3.7-flash | 0 / 0 [0.0, 0.0] | 0 / 0 [0.0, 0.0] | 0 / 0 [0.0, 0.0] | 0 / 0 [0.0, 0.0] | 61/61 |
| gpt-6.2-astra vs gemini-3.8-flash | 0 / 0 [0.0, 0.0] | 0 / 0 [0.0, 0.0] | 0 / 0 [0.0, 0.0] | 0 / 0 [0.0, 0.0] | 61/61 |
| gpt-6.1-terra vs gemini-3.7-flash | 0 / 0 [0.0, 0.0] | 0 / 0 [0.0, 0.0] | 0 / 0 [0.0, 0.0] | 0 / 0 [0.0, 0.0] | 61/61 |
| gpt-6.1-terra vs gemini-3.8-flash | 0 / 0 [0.0, 0.0] | 0 / 0 [0.0, 0.0] | 0 / 0 [0.0, 0.0] | 0 / 0 [0.0, 0.0] | 61/61 |
| gpt-6.2-astra vs gpt-6.1-terra | 0 / 0 [0.0, 0.0] | 0 / 0 [0.0, 0.0] | 0 / 0 [0.0, 0.0] | 0 / 0 [0.0, 0.0] | 61/61 |

## Subscription latency

| Model | Median dating reply | Median rotation reply |
|---|---:|---:|
| GPT-6.2 Astra | 7.44 s | 6.1 s |
| GPT-6.1 Terra | 4.71 s | 3.07 s |

## Measurement card

- **Truth.** Dating matches the owner's Finder year tags. On the undated set, the scorer uses owner rulings where available and Gemini 3.7's image reading elsewhere. Rotation uses the applied turn and the owner's stored-turn corrections on 10 pages.
- **Selection.** The frozen W46 replay selected readable documents with no year candidate in their own text plus readable documents from the original 122-document image pass. Rotation uses the same held-out disagreements, Vision abstentions and stored-turned checks established before the GPT runs.
- **Comparison.** All 240 request hashes match the saved Gemini replay. The Codex transport preserves the prompt fragments, JPEG bytes and ordering as submitted to the app server. Codex adds its own instructions and does not expose the Gemini runs' temperature or output cap. Both GPT models used low effort.
- **Noise.** One completed turn per model and request. Dating uses the existing W46 scorer and exact sign tests. The prior dating rerun returned the same year on 85/90 documents. The paired comparisons are exploratory. Rotation bootstrap intervals resample whole pages because turns of a page are correlated. If two arms agree on every page, the resampled difference is zero throughout this sample.
- **Scope.** Owner pages and the ChatGPT subscription route. The selected model IDs and low effort were acknowledged by Codex. Paid OpenAI API behavior, public-set generalization and an end-to-end GPT dating pipeline require their own measurements.

Run `model_sweep_chatgpt.py score` with the lab Python and the private cache to reproduce this report. [Collector and score entry point](../scripts/segbench/model_sweep_chatgpt.py)
