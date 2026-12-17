# Gemini 4 Hydrogen (Low) on the 300 dated public documents (W46.date-hydrogen-public)

2026-12-17 · Antigravity Gemini subscription (`agy`, `gemini-4-hydrogen-low`, $0 real money) · aggregates in `date-hydrogen-public.json` and `date-tagging-public.json`

`date-model.md` (`W41.date-model`) noted that no Gemini public baseline had been run on the 300 frozen dated public documents from Library of Congress *By the People* (seed 41). Because **Gemini 4 Hydrogen (Low)** is the app's default cloud reader/metadata model, this run measures it on all 300 frozen public documents using the exact app prompt (`date_tagging.build_prompt`, `ocr_poor=False`) and parser (`date_tagging.app_parse` + `public_dates.reply_day`).

## Availability of `minimal`/`off` thinking on `$0` routes

- **Antigravity subscription (`agy`, 2026-12-17):** The Antigravity CLI (`agy`) exposes four thinking tiers for Gemini 4 Hydrogen (`low`, `medium`, `high`, `xhigh`) and `--effort` accepts only `low|medium|high|xhigh|max`. Both `--effort minimal` and `--model gemini-4-hydrogen-minimal` are rejected by `agy`, and the separate `gemini` CLI does not serve Gemini 4 Hydrogen.
- **Colab CPU `google.colab.ai` (`W46.date-hydrogen-colab-minimal-probe`, 2026-12-17):** Live probe on a fresh Colab CPU runtime via `google-colab-cli` (`colab new` + `colab exec`, Python 3.13.18, torn down cleanly, $0 real money / < 0.01 CU). `google.colab.ai` exports only `generate_text`, `list_models`, and `ModelProxyServiceError`. Its `generate_text(prompt: str, model_name: str = 'google/gemini-3.8-flash', stream: bool = False)` does **not** expose any thinking/reasoning parameter (`reasoning_effort`, `thinking_config`, `thinking_budget`, etc.) and forwards only `model`, `messages`, and `stream` to `_OpenAI(base_url=f'{_get_model_proxy_host()}/models/openapi', api_key=model_proxy_token)`. Calling `ai.list_models()` (or `ai.generate_text()`) from headless `colab exec` fails with `google.colab.userdata.TimeoutException: Requesting secret MODEL_PROXY_API_KEY timed out. Secrets can only be fetched when running from the Colab UI.` because `MODEL_PROXY_API_KEY` is not populated outside the Colab browser UI. Even in the Colab browser UI (recorded in `W46.model-sweep-owner-gemini` / `probe.json`, 2026-12-03), Colab's OpenAI-compatible model proxy **refused `reasoning_effort`** (`dropped_params: {"rotation": ["reasoning_effort"]}`) and offered only `google/gemini-3.1-pro-preview`, `google/gemini-3.5-flash-lite`, `google/gemini-3.6-flash`, and `google/gemini-3.8-flash` (with `google.colab.ai` still defaulting to `google/gemini-3.8-flash` on 2026-12-17).

Because neither `$0` route serves Gemini 4 Hydrogen with `minimal`/`off` thinking, the `minimal`/`off` arm was **not** run; **Low (`agy`) stands as measured** ($0 real money; no paid AI Studio run). The token breakdown below measures how much thinking `Low` actually spends on these 300 text-only dating prompts and estimates what a paid AI Studio `minimal`/`off` follow-up would cost.

## Results

| Model | Public year (300) | Year in text (257) | Year not in text (43) | Public month (240) | Public day (150) | Full public date (150) | Parse fail |
|---|---:|---:|---:|---:|---:|---:|---:|
| Gemini 4 Hydrogen (Low, `agy`) | 97.0% (291/300) | 98.1% (252/257) | 90.7% (39/43) | 88.8% (213/240) | 93.3% (140/150) | 90.7% (136/150) | 0 |
| trained 2B (GPU, no-think) | 95.0% (285/300) | 95.7% (246/257) | 90.7% (39/43) | 93.3% (224/240) | 92.7% (139/150) | 90.7% (136/150) | 0 |
| trained 2B (Mac 8-bit, no-think) | 94.7% (284/300) | 95.3% (245/257) | 90.7% (39/43) | 93.3% (224/240) | 93.3% (140/150) | 91.3% (137/150) | 0 |
| trained 4B (GPU, no-think) | 97.0% (291/300) | 98.1% (252/257) | 90.7% (39/43) | 93.3% (224/240) | 92.0% (138/150) | 90.0% (135/150) | 0 |
| untrained 2B (no-think) | 93.7% (281/300) | 95.3% (245/257) | 83.7% (36/43) | 83.3% (200/240) | 53.3% (80/150) | 49.3% (74/150) | 0 |
| untrained 4B (no-think) | 95.0% (285/300) | 96.5% (248/257) | 86.0% (37/43) | 12.9% (31/240) | 71.3% (107/150) | 8.7% (13/150) | 0 |

- **Year within ±1 year:** 97.7% (293/300).
- **Month omitted when catalogue has one:** 6.2% (15/240) vs. 3/240 (1.2%) for trained 2B/4B; wrong months are 12/240 (5.0%) vs. 13/240 (5.4%) for trained 2B/4B, so the lower month recall reflects abstaining (`null`) when the month is absent from the text rather than extra month errors. **Month given where catalogue has none:** 39/60 (disclosed, not judged: year-only catalogue titles omit dates printed inside documents).
- **Day omitted when catalogue has one:** 2.0% (3/150). **Day given where catalogue has none:** 83/150 (compare trained 2B 96/150, trained 4B 90/150).
- **Date Uncertain (`date_uncertain: true`):** flagged on 10/21 cataloguer-supplied dates and 16/279 non-supplied dates (26/300 total).
- **Parseability:** 300/300 parsed cleanly (300/300 on attempt 1, 0 retried).

## Latency, tokens, and thinking share (`Low`)

| Metric | Mean | Median | p95 | Total (300 docs) |
|---|---:|---:|---:|---:|
| Wall time (s/doc) | 7.32 | 7.42 | 8.81 | 2195.9 |
| `agy` turn duration (s/doc) | 4.60 | 4.80 | 5.89 | 1379.4 |
| Output tokens (incl. thinking) | 447.8 | 431.0 | 619.0 | 134,337 |
| Thinking tokens | 316.3 | 301.5 | 487.1 | 94,888 |
| Visible JSON output tokens | 131.5 | 132.0 | 143.1 | 39,449 |

- **Thinking share of output tokens (Low):** 70.6% (94,888 thinking / 134,337 output+thinking tokens).
- **Estimated direct AI Studio API cost** (Hydrogen list price $1.50/M input, $7.50/M output incl. thinking, using raw prompt ~350,055 input tokens excluding `agy`'s ~13.9k-token CLI preamble): **$1.533** for 300 docs at `Low` ($0.00511/doc) vs. **$0.821** with zero thinking — thinking represents ~**46.4%** of total direct-API dating cost on these 300 documents.

## Measurement card

- **Truth.** Catalogue title dates from the Library of Congress *By the People* comprehensive package (`2026395156_csv.zip`, fetched read-only via `corpus/fetch.sh`), parsed deterministically by `public_dates.py` (bracketed/`ca.`/`?` dates marked supplied; folder-level items, ranges, and undated titles excluded). Year-only or month-only catalogue titles are not full truth about every date printed inside a document, so months/days given where the catalogue has none are disclosed separately, not judged wrong. No scored model drafted the truth.
- **Selection.** The frozen 300-document test sample from `public_dates.py` (seed 41, round-robin across 9 held-out projects within each precision: 150 day, 90 month, 60 year; 257 year-in-text, 43 not-in-text; doc-ID SHA-256 `076e8676945b38da…`, prompt-ID SHA-256 `dba1f57488f1d82e…`). Identical split and counts to `date-model.md` / `date-tagging-public.json`.
- **Comparison.** Exact same frozen app prompts (`date_tagging.build_prompt`, `ocr_poor=False`, three 300-char neighbour snippets) and exact same app parser (`date_tagging.app_parse` + `public_dates.reply_day`) as the five Qwen3.5 rows in `date-tagging-public.json`. The `agy` subscription route prepends the CLI's system preamble and one wrapper line (`Do not call any tools. Reply with ONLY the requested JSON object.`); it does not exercise direct API `maxOutputTokens` or temperature `0`. The `minimal`/`off` thinking arm could not be run on `agy` because `agy` does not expose a thinking level below `Low`.
- **Noise.** Single pass on 300 documents; no repeat pass and no paired intervals against the Qwen3.5 rows (whose raw per-document answers are archived off-cache in Long Term Storage / FarmShare). Small differences of 1–3 documents (0.3–1.0 pp on 300, 0.7–2.0 pp on 150) are within single-run noise.
- **Scope.** Measures text-only dating on one public archival transcription collection (LoC *By the People*, predominantly 19th-century US correspondence/papers with human transcriptions rather than raw OCR). Does not measure owner-corpus dating, image-assisted dating, unified metadata extraction, or `minimal`/`off` thinking (which requires a direct API run if the owner wants to test turning thinking below `Low`).

Reproduce scoring from cached replies: `python3 ArchiveProcessor/scripts/segbench/date_hydrogen_public.py report`.
