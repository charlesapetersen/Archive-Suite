# W41.ocr-panel-cloud — the cloud panel on the truth set

The scores include the December 5 reference corrections. See the [rescore measurement card](ocr-96-rescore-truth-fixes.md).

Question 2 of the W41 bake-off: how the paid and subscription leaders read the 99 frozen truth pages, with the [local panel](ocr-panel-local.md)’s images, prompt and scoring unchanged. Owner approval, second walkthrough 2026-10-15: the full panel, with Claude and OpenAI on the subscriptions, a $9 paid cap on top of the $0.312 pilot ([pilot report](ocr-panel-cloud-pilot.md)).

**Item spend: $5.858600** of the $9.31 item cap: the pilot’s $0.312211, $5.150389 of OpenRouter calls in the full run, and $0.396 of Mistral OCR (99 pages at the published $4/1000). Outstanding reservations $0.000000. The owner’s own interactive Mistral check (one synthetic page, about $0.004) is outside this ledger.

## Findings

- Highest of this panel's routes on the 96 accuracy pages: **claude-sonnet5.5** (95.96 NES, subscription route). The panel is the routes run in October 2026; routes measured since are on the bench page, so this is not a ranking of every current route.
- Best paid route: **gemini3.8-flash**, 94.72 NES at $0.00322 a page. Cheapest paid route within 1.5 points of it: **qwen3-vl-235b**, 93.45 at $0.00122.
- Best open-weight route (the FarmShare-scale ceiling): **qwen3.5-397b**, 93.54 NES at $0.00202 a page, against the local panel’s best, qwen3.6-27b, at 93.86.
- The spread among the paid leaders is about two points on one corpus of 96 pages; the truth leans toward Gemini 3.8 Flash and Claude (its drafters), so read the order of close rows as provisional.

## Routes

- **OpenRouter** (paid): one pinned endpoint and precision per row, fallbacks off, the pilot’s settings (reasoning off or the lowest the endpoint accepts, temperature 0 where advertised, OpenAI image detail high). The pilot’s three pages are reused, not bought again.
- **Claude Sonnet 5.5 through `claude -p`** (Claude subscription, no money): Claude Code’s own harness and system prompt; the image is a file the model opens with the Read tool, which may resize it; no temperature or effort setting. One reading per page; a harness error with no answer is tried once more.
- **GPT-5.6 Sol and Luna through `codex exec`** were the plan (Codex offers both, at lowest effort low; it does not offer GPT-5.4 Mini, which stayed on OpenRouter). On the first full-run call Codex answered “Your workspace is out of credits”. As the owner ruled, **Luna fell back to OpenRouter** with the pilot’s route, and **Sol, which runs only by subscription, is dropped**.
- **Mistral OCR 4.1** through the app’s own `MistralClient`, `ImageEncoding` and `NetworkSession`, compiled into a headless driver: no panel prompt, the app’s 2048 px / JPEG 0.85 encoding, and its reply as the app receives it, which is Markdown (`#` headings, `|` tables); the scoring removes table bars but not other Markdown. It returns no kind label.

## Scoring and limits

The local panel’s [normalization, NES, chrF2 and word rates](ocr-panel-local.md#scoring-and-limits), unchanged. 96 pages in the accuracy table; the three Michael Young letters are agreement with the drafters, not accuracy. **The truth was drafted by Claude Opus 5.5 and Gemini 3.8 Flash, then adjudicated**, so it can lean toward those models’ families, Gemini 3.8 Flash itself most of all. Failed readings score empty. One corpus, about 100 pages: differences of a point or two are not a ranking.

## Original pages (96, excluding the agreement-only letters)

| route | completed / attempted / 96 | NES % | chrF2 % | words missed % | words added % | kind right % | cost / page |
|---|---:|---:|---:|---:|---:|---:|---:|
| claude-sonnet5.5 · `claude -p`, subscription | 96/96/96 | 95.96 | 97.70 | 0.71 | 1.01 | 96 | subscription |
| gemini3.8-flash · OpenRouter google-ai-studio | 94/96/96 | 94.72 | 95.74 | 2.96 | 1.09 | 93 | $0.00322 |
| gemini3.1-pro · OpenRouter google-ai-studio | 94/96/96 | 94.49 | 95.63 | 2.99 | 0.93 | 95 | $0.02192 |
| gemini3.5-flash · OpenRouter google-ai-studio | 94/96/96 | 94.02 | 94.96 | 4.01 | 2.92 | 95 | $0.00623 |
| gpt5.4-mini · OpenRouter openai | 95/96/96 | 93.98 | 94.34 | 3.48 | 1.85 | 85 | $0.00555 |
| qwen3.5-397b · OpenRouter deepinfra/fp8 | 96/96/96 | 93.54 | 95.65 | 2.06 | 2.64 | 89 | $0.00202 |
| qwen3-vl-235b · OpenRouter deepinfra/fp8 | 96/96/96 | 93.45 | 95.85 | 2.40 | 2.43 | 98 | $0.00122 |
| mistral-large4 · OpenRouter mistral | 96/96/96 | 92.68 | 95.65 | 3.14 | 3.55 | 91 | $0.00269 |
| gemini3.5-flash-lite · OpenRouter google-ai-studio | 94/96/96 | 92.61 | 94.66 | 4.33 | 2.04 | 82 | $0.00157 |
| mistral-ocr-4-1 · Mistral OCR API, app client | 96/96/96 | 92.41 | 94.34 | 4.03 | 4.06 | — | $0.00400 |
| gpt5.6-luna · OpenRouter openai | 95/96/96 | 91.66 | 92.96 | 4.75 | 2.69 | 73 | $0.00141 |
| qwen3.8-flash · OpenRouter alibaba | 93/96/96 | 91.43 | 92.54 | 6.71 | 2.40 | 92 | $0.00060 |
| mistral-medium3.5 · OpenRouter mistral | 96/96/96 | 91.15 | 93.04 | 5.51 | 5.04 | 94 | $0.00729 |

The local panel on the same 96 pages, for comparison (its own report has the detail):

| local-panel route | completed / 96 | NES % | chrF2 % | words missed % | words added % |
|---|---:|---:|---:|---:|---:|
| qwen3.6-27b | 95/96 | 93.86 | 95.51 | 3.31 | 2.68 |
| qwen3.6-35b-a3b | 96/96 | 92.54 | 95.46 | 2.03 | 3.78 |
| qwen3-vl-8b | 94/96 | 91.34 | 93.19 | 3.59 | 2.57 |
| qwen3.5-35b-a3b | 94/96 | 91.16 | 93.39 | 3.87 | 3.26 |
| gemini3.1-flash-lite | 93/96 | 91.10 | 93.44 | 4.67 | 2.51 |
| gemma4-31b | 93/96 | 91.03 | 91.97 | 7.63 | 4.53 |
| qwen3-vl-30b-a3b | 94/96 | 89.43 | 92.53 | 5.75 | 3.38 |
| mistral-small-24b | 94/96 | 89.02 | 90.82 | 6.11 | 3.96 |
| qwen3.5-9b | 92/96 | 88.95 | 91.16 | 9.38 | 3.22 |
| apple-vision | 96/96 | 83.22 | 83.71 | 9.78 | 6.25 |
| gemma4-26b-a4b | 86/96 | 82.31 | 84.29 | 19.62 | 3.72 |
| qwen3.5-27b | 82/96 | 81.32 | 82.48 | 15.35 | 1.69 |

## Completed readings only, and the agreement-only letters

| route | completed / 96 | NES % (completed) | agreement letters NES % (completed / 3) |
|---|---:|---:|---:|
| claude-sonnet5.5 | 96/96 | 95.96 | 77.80 (3/3) |
| gemini3.8-flash | 94/96 | 96.73 | 83.03 (3/3) |
| gemini3.1-pro | 94/96 | 96.50 | 83.04 (3/3) |
| gemini3.5-flash | 94/96 | 96.03 | 78.70 (3/3) |
| gpt5.4-mini | 95/96 | 94.97 | 54.90 (3/3) |
| qwen3.5-397b | 96/96 | 93.54 | 73.61 (3/3) |
| qwen3-vl-235b | 96/96 | 93.45 | 75.60 (3/3) |
| mistral-large4 | 96/96 | 92.68 | 65.28 (3/3) |
| gemini3.5-flash-lite | 94/96 | 94.58 | 78.18 (3/3) |
| mistral-ocr-4-1 | 96/96 | 92.41 | 72.39 (3/3) |
| gpt5.6-luna | 95/96 | 92.62 | 31.85 (2/3) |
| qwen3.8-flash | 93/96 | 94.38 | 75.93 (3/3) |
| mistral-medium3.5 | 96/96 | 91.15 | 46.51 (3/3) |

## Measured paid calls (full run, pilot pages reused)

| route | calls bought in the full run | failures | full-run cost | mean input / output / reasoning tokens |
|---|---:|---:|---:|---:|
| gemini3.1-pro | 96 | 2 | $2.1147 | 1404/1602/1145 |
| gemini3.5-flash | 96 | 2 | $0.5923 | 1404/452/0 |
| gemini3.8-flash | 96 | 2 | $0.3076 | 1404/574/117 |
| gemini3.5-flash-lite | 96 | 2 | $0.1491 | 1404/453/0 |
| gpt5.4-mini | 96 | 1 | $0.5291 | 3072/713/265 |
| mistral-medium3.5 | 96 | 0 | $0.6967 | 2624/443/0 |
| mistral-large4 | 96 | 0 | $0.2577 | 2612/435/0 |
| qwen3.5-397b | 96 | 0 | $0.1918 | 1337/466/0 |
| qwen3-vl-235b | 96 | 0 | $0.1168 | 4099/451/0 |
| gpt5.6-luna | 96 | 2 | $0.1347 | 3072/530/0 |
| qwen3.8-flash | 99 | 3 | $0.0598 | 2691/458/0 |

claude-sonnet5.5 through `claude -p`: 99 pages, 0 harness retries, mean 47907 input tokens (Claude Code’s system prompt and tools included, mostly cached) and 816 output tokens a page, mean 10 s a page at three at once. Subscription usage, not money.

Mistral OCR: 99/99 pages returned text.

Per-attribute scores (collection, period, kind, table/form, camera, tertiles, every tag; overlapping, small groups descriptive only): [ocr-panel-cloud-groups.csv](ocr-panel-cloud-groups.csv).

## Reproduction

`ocr_cloud_full.py prepare`, `ocr_cloud_mistral.py --full <driver>`, `ocr_cloud_full.py paid`, `ocr_cloud_full.py sub <route>`, `ocr_cloud_full.py report`. Private cache `~/Library/Caches/ArchiveSuiteRehearsal/ocr-panel-cloud/` (images, ledger, replies, page scores). The pilot’s spending controls hold: write-ahead reservations, pinned providers, no paid retries, the OCR reserve held apart, an uncertain outcome blocks continuation.

## Measurement card

- **Truth.** The owner's 96 pages (99 less the three agreement-only letters), truth drafted by Claude Opus 5.5 and Gemini 3.8 Flash and adjudicated by the owner where they differed (`ocr-truth.md`), corrected on 2026-10-29 (W46.truth-edits). Words the two drafters wrote alike were not adjudicated; since then the owner has checked samples of them blind: 59 places on 20 pages where Qwen3.6-27B differs (answered 2026-10-21, `ocr-truth-bias-score.md`: 4 truth errors, the bias not material) and every place where Qwen3.6-27B or LightOnOCR-3 4B differs on the 16 hand pages, with 19 typed controls (answered 2026-10-31, `ocr-hands-rescore.md`: 12 corrections, 10 places unresolved). Agreed words that no third-family reader disputes stay unchecked, so a drafter-family route can still gain where the truth shares its mistake. The figures here are rescored on that truth as it now stands.
- **Selection.** All 96 accuracy pages for every route, none chosen by a tested route or by ABBYY text; the routes are the panel planned in W41 (the subscription and paid hosted routes of October 2026), not a sample of current models. Every page where Apple Vision (26.6) read fewer than 20 words was replaced at the draw (19 of them, 4 tagged Handwritten; `ocr-truth.md`), so the 96 hold no page Vision reads as empty, and every comparison with Vision on them is on pages Vision could read. By the owner's answers, 15 of the 19 replaced pages were few-word pages, and 19 of 200 drawn owner pages (about 10%) hold only a few words (`ocr-vision-unfiltered.md`).
- **Comparison.** Every route reads the same JPEG images (2,400 px cap) with the panel prompt, except Mistral OCR, which takes the app's own 2,048 px encoding and no prompt, and Claude Sonnet 5.5 through `claude -p`, whose harness may resize the image and retried an empty answer once (the OpenRouter routes had no retry). One scorer; a failed reading scores empty, so a route's failures lower its mean.
- **Noise.** n = 96 pages, one reading per route. The rerun floor on the 96 is `ocr-rerun-noise.md`'s: a gap under 0.49 NES points, or a paired interval across 0, is a tie. The rows above carry no paired intervals, so gaps of a point or two are not an order; per-attribute groups are descriptive.
- **Scope.** The owner's 96, not the public 895, and only this panel's routes. Prices are the full run's measured OpenRouter charges of October 2026. The truth leans toward its drafters' families.
