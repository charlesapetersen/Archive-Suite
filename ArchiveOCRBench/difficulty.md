# Page difficulty, failures and cascades (W41.bench-difficulty)

Built by `ArchiveOCRBench/build.py` from `segbench-results/ocr-pages.csv` and `ocr-pages-agree.csv` (`scripts/segbench/ocr_pages_export.py` writes them from the panels' private caches); edit `difficulty.py`, not this file. No new calls were made: every figure is the panel's measured reading of its 96 accuracy pages, by 30 routes.

The owner's framing (2026-10-15): what matters most is that the text that comes back is accurate. A page that fails goes on to another model; it is not inaccurate text. So accuracy on answered pages and failures are ranked apart, with page difficulty in the picture so that a route that fails only hard pages is not flattered, and cascades are simulated to see whether cheap readers can take the easy pages.

## 1. Two rankings: accuracy on the pages answered, and failures

**NES at average difficulty** fits NES = route ability + page easiness to every answered reading, so a route that skipped hard pages is not credited for it: it is the route's expected NES on a page of average difficulty. **Page mix** is how much easier than average the pages it answered were, in NES points (a positive figure is what answered-only accuracy flatters). The bench's strict NES, which scores a failure 0, is beside them. A poor reading is an answered page under 90 NES.

| route | $ / 1,000 | answered | NES on answered | NES at average difficulty | page mix | poor readings | failed | failed pages that are hard | strict NES (bench) |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Gemini 3.8 Flash | $3.22 | 94 | 96.73 | 96.70 | +0.14 | 6 | 2 | 1 | 94.72 |
| Gemini 3.1 Pro | $21.92 | 94 | 96.50 | 96.47 | +0.14 | 10 | 2 | 1 | 94.49 |
| Gemini 3.5 Flash | $6.23 | 94 | 96.03 | 96.00 | +0.14 | 7 | 2 | 1 | 94.02 |
| Claude Sonnet 5.5 | $17.79 | 96 | 95.96 | 96.07 | +0.00 | 9 | 0 | – | 95.96 |
| Qwen3.5 27B | $1.80 | 82 | 95.20 | 94.52 | +0.80 | 11 | 14 | 6 | 81.32 |
| GPT-5.4 Mini | $5.55 | 95 | 94.97 | 95.16 | -0.07 | 17 | 1 | 0 | 93.98 |
| Qwen3.6 27B | $1.94 | 95 | 94.85 | 94.88 | +0.08 | 13 | 1 | 1 | 93.86 |
| Qwen3.6 27B fp8 (FarmShare) | $1.95 | 96 | 94.83 | 94.94 | +0.00 | 14 | 0 | – | 94.83 |
| Gemini 3.5 Flash Lite | $1.57 | 94 | 94.58 | 94.55 | +0.14 | 12 | 2 | 1 | 92.61 |
| Qwen3.8 Flash | $0.60 | 93 | 94.38 | 94.67 | -0.17 | 13 | 3 | 0 | 91.43 |
| Gemini 3.1 Flash Lite | $1.17 | 93 | 94.04 | 94.00 | +0.15 | 13 | 3 | 2 | 91.10 |
| Gemma 4 31B | $0.38 | 93 | 93.96 | 93.34 | +0.73 | 20 | 3 | 3 | 91.03 |
| Qwen3.5 397B | $2.02 | 96 | 93.54 | 93.65 | +0.00 | 17 | 0 | – | 93.54 |
| Qwen3.5-9B 4-bit (Mac) | free | 95 | 93.46 | 93.62 | -0.05 | 19 | 1 | 0 | 92.48 |
| Qwen3-VL 235B | $1.22 | 96 | 93.45 | 93.57 | +0.00 | 16 | 0 | – | 93.45 |
| Qwen3-VL 8B | $1.49 | 94 | 93.28 | 93.11 | +0.29 | 20 | 2 | 2 | 91.34 |
| Qwen3.5 35B-A3B | $0.83 | 94 | 93.09 | 93.13 | +0.08 | 19 | 2 | 1 | 91.16 |
| Qwen3-VL 8B 4-bit (Mac) | free | 92 | 93.07 | 92.90 | +0.28 | 21 | 4 | 3 | 89.19 |
| Qwen3.5 9B | $0.25 | 92 | 92.82 | 93.12 | -0.19 | 21 | 4 | 1 | 88.95 |
| Mistral Large 4 | $2.69 | 96 | 92.68 | 92.79 | +0.00 | 19 | 0 | – | 92.68 |
| GPT-5.6 Luna | $1.41 | 95 | 92.62 | 92.81 | -0.07 | 19 | 1 | 0 | 91.66 |
| Qwen3.6 35B-A3B | $0.60 | 96 | 92.54 | 92.65 | +0.00 | 18 | 0 | – | 92.54 |
| Mistral OCR 4.1 | $4.00 | 96 | 92.41 | 92.52 | +0.00 | 18 | 0 | – | 92.41 |
| Gemma 4 26B-A4B | $0.41 | 86 | 91.88 | 90.85 | +1.15 | 22 | 10 | 5 | 82.31 |
| Qwen3-VL 30B-A3B | $0.98 | 94 | 91.34 | 91.41 | +0.04 | 25 | 2 | 2 | 89.43 |
| Mistral Medium 3.5 | $7.29 | 96 | 91.15 | 91.26 | +0.00 | 29 | 0 | – | 91.15 |
| Mistral Small 24B | $0.32 | 94 | 90.91 | 90.69 | +0.34 | 24 | 2 | 2 | 89.02 |
| LightOnOCR-3-4B 8-bit (Mac) | free | 96 | 89.79 | 89.90 | +0.00 | 26 | 0 | – | 89.79 |
| OCRia-1 Q8_0 (Mac, llama.cpp; OCRia-1 licence) | free | 96 | 86.85 | 86.96 | +0.00 | 29 | 0 | – | 86.85 |
| Apple Vision | free | 96 | 83.22 | 83.33 | +0.00 | 37 | 0 | – | 83.22 |

Answered-only accuracy flatters most the routes that fail often: Gemma 4 26B-A4B (+1.15, 10 failed), Qwen3.5 27B (+0.80, 14 failed), Gemma 4 31B (+0.73, 3 failed). For the routes that answer everything the adjustment is a constant shift. Failures are a separate count; a cascade turns them into money, not into lost text (part 4).

## 2. Page difficulty

A page's difficulty is one minus the mean NES of the other routes' answered readings of it (leave one out: the route being judged never sets its own pages' difficulty). Thirds of the pages by that measure:

| tier | mean NES of all routes | typewritten | printed | handwritten | mixed |
|---|---:|---:|---:|---:|---:|
| easy | 99.45 | 23 | 9 | 0 | 0 |
| middle | 97.46 | 18 | 10 | 4 | 0 |
| hard | 81.67 | 9 | 9 | 12 | 2 |

Handwritten pages: 0 easy, 4 middle, 12 hard; but 9 of the 32 hard pages are typewritten and 9 printed. The ten hardest pages average 65.60 NES across routes (printed, typewritten, mixed, printed, printed, handwritten, printed, handwritten, typewritten, typewritten). A page's difficulty and the number of routes that fail it are only loosely related (correlation 0.26): most failures are a call that errored, a reply that ran to the token limit or broke the reply format, or a refusal, not a reading that came out badly.

### Accuracy on answered pages by difficulty and by kind

Each route's own thirds, from its leave-one-out difficulty; failed pages in brackets.

| route | easy | middle | hard | typewritten | printed | handwritten |
|---|---:|---:|---:|---:|---:|---:|
| Gemini 3.8 Flash | 99.91 | 99.36 (1) | 90.82 (1) | 98.85 | 94.74 (2) | 95.81 |
| Gemini 3.1 Pro | 99.80 | 99.29 (1) | 90.30 (1) | 98.85 | 94.51 (2) | 94.15 |
| Gemini 3.5 Flash | 99.87 | 98.50 (1) | 89.58 (1) | 97.41 | 96.85 (2) | 92.84 |
| Claude Sonnet 5.5 | 99.89 | 99.09 | 88.90 | 98.69 | 94.27 | 92.62 |
| Qwen3.5 27B | 99.80 (3) | 98.83 (5) | 86.30 (6) | 98.11 (6) | 93.42 (4) | 92.44 (4) |
| GPT-5.4 Mini | 99.75 (1) | 98.69 | 86.62 | 97.56 (1) | 94.78 | 89.23 |
| Qwen3.6 27B | 99.78 | 98.28 | 86.20 (1) | 97.60 (1) | 92.83 | 92.79 |
| Qwen3.6 27B fp8 (FarmShare) | 99.77 | 98.62 | 86.09 | 97.31 | 92.96 | 93.38 |
| Gemini 3.5 Flash Lite | 99.58 | 98.14 (1) | 85.86 (1) | 97.67 | 92.57 (2) | 91.98 |
| Qwen3.8 Flash | 99.67 (1) | 98.42 (2) | 85.46 | 97.43 (2) | 92.66 (1) | 91.35 |
| Gemini 3.1 Flash Lite | 99.66 | 98.70 (1) | 83.22 (2) | 96.48 | 91.40 (2) | 92.49 (1) |
| Gemma 4 31B | 98.72 | 95.69 | 86.81 (3) | 96.79 (1) | 91.13 (2) | 91.04 |
| Qwen3.5 397B | 99.75 | 98.02 | 82.83 | 96.29 | 91.75 | 91.00 |
| Qwen3.5-9B 4-bit (Mac) | 99.56 | 98.34 (1) | 82.61 | 95.34 (1) | 94.38 | 88.22 |
| Qwen3-VL 235B | 99.78 | 98.33 | 82.26 | 96.10 | 91.34 | 91.70 |
| Qwen3-VL 8B | 99.77 | 96.87 | 82.54 (2) | 95.67 | 92.56 (1) | 90.79 (1) |
| Qwen3.5 35B-A3B | 99.79 | 98.23 (1) | 81.06 (1) | 96.21 (2) | 91.87 | 88.54 |
| Qwen3-VL 8B 4-bit (Mac) | 99.55 | 97.36 (1) | 81.33 (3) | 95.53 (2) | 93.08 (1) | 89.40 |
| Qwen3.5 9B | 99.34 | 96.18 (3) | 82.93 (1) | 95.47 (3) | 90.94 (1) | 91.11 |
| Mistral Large 4 | 99.67 | 97.18 | 81.18 | 95.58 | 90.45 | 92.35 |
| GPT-5.6 Luna | 99.58 (1) | 98.07 | 80.43 | 97.03 (1) | 90.90 | 85.25 |
| Qwen3.6 35B-A3B | 99.79 | 97.73 | 80.10 | 95.81 | 90.41 | 88.93 |
| Mistral OCR 4.1 | 99.44 | 97.80 | 79.98 | 95.80 | 89.43 | 89.25 |
| Gemma 4 26B-A4B | 98.48 (1) | 96.64 (4) | 79.37 (5) | 95.51 (3) | 88.92 (6) | 86.86 |
| Qwen3-VL 30B-A3B | 99.61 | 97.48 | 75.97 (2) | 95.68 | 89.70 (1) | 83.04 (1) |
| Mistral Medium 3.5 | 98.72 | 96.30 | 78.42 | 94.78 | 89.39 | 85.21 |
| Mistral Small 24B | 99.28 | 96.96 | 75.54 (2) | 95.56 (1) | 87.89 | 85.40 (1) |
| LightOnOCR-3-4B 8-bit (Mac) | 98.15 | 95.21 | 76.02 | 90.95 | 89.76 | 90.10 |
| OCRia-1 Q8_0 (Mac, llama.cpp; OCRia-1 licence) | 97.06 | 93.68 | 69.80 | 88.44 | 84.94 | 87.06 |
| Apple Vision | 96.40 | 91.61 | 61.64 | 92.31 | 80.75 | 60.66 |

On its easy third every route but Apple Vision (96.40) reads 97.06 or better; on the hard third the routes run from 61.64 to 90.82, which is where the ranking comes from.

## 3. Do failures fall on hard pages?

For each route that failed any page: where its failed pages sit in its own difficulty order (0 = the easiest page, 100 = the hardest; 50 is what failures at random would give) and how many are in the hard third.

| route | failed | mean difficulty percentile | in the hard third | by kind |
|---|---:|---:|---:|---|
| Qwen3.5 27B | 14 | 59 | 6 | handwritten 4, printed 4, typewritten 6 |
| Gemma 4 26B-A4B | 10 | 70 | 5 | mixed 1, printed 6, typewritten 3 |
| Qwen3-VL 8B 4-bit (Mac) | 4 | 74 | 3 | mixed 1, printed 1, typewritten 2 |
| Qwen3.5 9B | 4 | 51 | 1 | printed 1, typewritten 3 |
| Qwen3.8 Flash | 3 | 38 | 0 | printed 1, typewritten 2 |
| Gemini 3.1 Flash Lite | 3 | 71 | 2 | handwritten 1, printed 2 |
| Gemma 4 31B | 3 | 91 | 3 | printed 2, typewritten 1 |
| Gemini 3.8 Flash | 2 | 71 | 1 | printed 2 |
| Gemini 3.1 Pro | 2 | 72 | 1 | printed 2 |
| Gemini 3.5 Flash | 2 | 72 | 1 | printed 2 |
| Gemini 3.5 Flash Lite | 2 | 72 | 1 | printed 2 |
| Qwen3-VL 8B | 2 | 92 | 2 | handwritten 1, printed 1 |
| Qwen3.5 35B-A3B | 2 | 66 | 1 | typewritten 2 |
| Qwen3-VL 30B-A3B | 2 | 74 | 2 | handwritten 1, printed 1 |
| Mistral Small 24B | 2 | 94 | 2 | handwritten 1, typewritten 1 |
| GPT-5.4 Mini | 1 | 19 | 0 | typewritten 1 |
| Qwen3.6 27B | 1 | 86 | 1 | typewritten 1 |
| Qwen3.5-9B 4-bit (Mac) | 1 | 52 | 0 | typewritten 1 |
| GPT-5.6 Luna | 1 | 19 | 0 | typewritten 1 |

Failures lean toward harder pages but are not confined to them: for 16 of the 19 routes that failed, the failed pages sit above the median difficulty, while GPT-5.4 Mini and GPT-5.6 Luna failed only easier pages. Most routes failed one to four pages, so these percentiles are anecdotes, not rates.

## 4. Cascades

Simulated from the measured readings: each page goes to the first stage, and on to the next when the trigger fires; the text kept is the last stage's. A cascade's cost is each stage's measured cost for the pages it read (a route's bench price shared out by its per-page cost, so escalated long pages cost what long pages cost), at standard prices. First stages and the second reader in a disagreement check are the cheap routes ($1.00 per 1,000 pages or less, or free); later stages are any route a user of the app can run (FarmShare is left out). Triggers: the stage failed; it failed or labelled the page handwritten or mixed; it failed or its text and a second cheap reader's differ (NES between the two under 0.80, 0.85, 0.90, 0.95). 19,953 candidates in all.

The Mac routes are free in money but not in time: about 40 s a page on the 18 GB M3 Pro (`ocr-mac-local.md`), and a cascade with two Mac readers spends that twice.

### The best candidate at each budget, and what choosing it from half the pages is worth

Choosing the best of thousands of candidates on 96 pages flatters the choice. So each family is also chosen 200 times on a random half of the pages and scored on the other half: the last column is what that way of choosing delivers on pages it did not see.

| budget, $ / 1,000 | family | best on all pages | NES | $ | escalated | chosen on half → other half |
|---:|---|---|---:|---:|---:|---:|
| 0 | one route | Qwen3.5-9B 4-bit (Mac) | 92.48 | free | – | 92.51 → 92.46 |
| 0 | escalate on failure | Qwen3.5-9B 4-bit (Mac) → LightOnOCR-3-4B 8-bit (Mac) | 93.51 | free | 1 | 93.64 → 92.32 |
| 0 | on failure or a handwritten/mixed label | Qwen3.5-9B 4-bit (Mac) → LightOnOCR-3-4B 8-bit (Mac) (and its handwritten or mixed pages) | 93.49 | free | 20 | 93.69 → 92.50 |
| 0 | on failure, Vision's handwriting pages sent straight on | Qwen3.5-9B 4-bit (Mac) → LightOnOCR-3-4B 8-bit (Mac) (Vision's handwriting pages straight to LightOnOCR-3-4B 8-bit (Mac)) | 93.60 | free | 16 | 93.74 → 93.05 |
| 0 | on failure or two cheap readers disagreeing | LightOnOCR-3-4B 8-bit (Mac), checked against Qwen3-VL 8B 4-bit (Mac) at 0.90 → Qwen3.5-9B 4-bit (Mac) | 93.75 | free | 28 | 94.00 → 92.47 |
| 0.5 | one route | Qwen3.5-9B 4-bit (Mac) | 92.48 | free | – | 92.78 → 91.41 |
| 0.5 | escalate on failure | Gemma 4 31B → Qwen3.8 Flash | 93.88 | $0.40 | 3 | 94.33 → 92.08 |
| 0.5 | on failure or a handwritten/mixed label | Qwen3.5-9B 4-bit (Mac) → Qwen3.6 27B (and its handwritten or mixed pages) | 94.21 | $0.34 | 20 | 94.55 → 92.80 |
| 0.5 | on failure, Vision's handwriting pages sent straight on | Qwen3.5-9B 4-bit (Mac) → Qwen3.6 27B (Vision's handwriting pages straight to Qwen3.6 27B) | 94.07 | $0.26 | 16 | 94.57 → 92.81 |
| 0.5 | on failure or two cheap readers disagreeing | LightOnOCR-3-4B 8-bit (Mac), checked against Qwen3.5 9B at 0.90 → Qwen3.8 Flash | 94.48 | $0.43 | 31 | 95.28 → 92.11 |
| 1 | one route | Qwen3.6 35B-A3B | 92.54 | $0.60 | – | 93.43 → 90.57 |
| 1 | escalate on failure | Qwen3.8 Flash → Gemini 3.1 Flash Lite | 94.55 | $0.64 | 3 | 94.78 → 93.17 |
| 1 | on failure or a handwritten/mixed label | Qwen3.5-9B 4-bit (Mac) → Gemini 3.8 Flash (and its handwritten or mixed pages) | 94.79 | $0.76 | 20 | 95.28 → 93.40 |
| 1 | on failure, Vision's handwriting pages sent straight on | Qwen3.8 Flash → Qwen3.6 27B (Vision's handwriting pages straight to Qwen3.6 27B) | 94.82 | $0.83 | 18 | 95.24 → 93.57 |
| 1 | on failure or two cheap readers disagreeing | Qwen3.6 35B-A3B, checked against Qwen3.5-9B 4-bit (Mac) at 0.85 → Gemini 3.8 Flash | 95.32 | $0.89 | 13 | 95.99 → 93.29 |
| 2 | one route | Qwen3.6 27B | 93.86 | $1.94 | – | 94.46 → 91.85 |
| 2 | escalate on failure | Qwen3.6 27B → Gemini 3.8 Flash | 94.87 | $1.97 | 1 | 95.25 → 93.11 |
| 2 | on failure or a handwritten/mixed label | Qwen3.8 Flash → Gemini 3.8 Flash (and its handwritten or mixed pages) | 95.55 | $1.44 | 23 | 95.81 → 94.35 |
| 2 | on failure, Vision's handwriting pages sent straight on | Qwen3.8 Flash → Gemini 3.8 Flash (Vision's handwriting pages straight to Gemini 3.8 Flash) | 95.30 | $1.25 | 18 | 95.54 → 94.17 |
| 2 | on failure or two cheap readers disagreeing | Qwen3.5-9B 4-bit (Mac), checked against Qwen3.8 Flash at 0.90 → Gemini 3.8 Flash | 95.75 | $1.19 | 21 | 96.53 → 94.27 |
| 5 | one route | Gemini 3.8 Flash | 94.72 | $3.22 | – | 95.17 → 92.96 |
| 5 | escalate on failure | Gemini 3.8 Flash → GPT-5.4 Mini | 96.65 | $3.33 | 2 | 96.64 → 95.80 |
| 5 | on failure or a handwritten/mixed label | Qwen3.8 Flash → Gemini 3.8 Flash (and its handwritten or mixed pages) | 95.55 | $1.44 | 23 | 95.84 → 94.34 |
| 5 | on failure, Vision's handwriting pages sent straight on | Qwen3.8 Flash → Gemini 3.8 Flash (Vision's handwriting pages straight to Gemini 3.8 Flash) | 95.30 | $1.25 | 18 | 95.56 → 94.04 |
| 5 | on failure or two cheap readers disagreeing | Qwen3.5-9B 4-bit (Mac), checked against Qwen3.8 Flash at 0.90 → Gemini 3.8 Flash | 95.75 | $1.19 | 21 | 96.65 → 94.13 |
| 25 | one route | Claude Sonnet 5.5 | 95.96 | $17.79 | – | 96.17 → 94.77 |
| 25 | escalate on failure | Gemini 3.8 Flash → GPT-5.4 Mini | 96.65 | $3.33 | 2 | 96.89 → 95.30 |
| 25 | on failure or a handwritten/mixed label | Qwen3.8 Flash → Gemini 3.8 Flash (and its handwritten or mixed pages) | 95.55 | $1.44 | 23 | 95.88 → 94.25 |
| 25 | on failure, Vision's handwriting pages sent straight on | Qwen3.8 Flash → Gemini 3.8 Flash (Vision's handwriting pages straight to Gemini 3.8 Flash) | 95.30 | $1.25 | 18 | 95.56 → 94.04 |
| 25 | on failure or two cheap readers disagreeing | Gemma 4 31B, checked against LightOnOCR-3-4B 8-bit (Mac) at 0.95 → Claude Sonnet 5.5 | 96.21 | $9.28 | 48 | 96.75 → 94.37 |

What holds up on pages the choice did not see:

- **Escalating on failure is the robust gain.** At every budget up to $5 per 1,000 pages, a cascade that sends failures on, chosen on half the pages, beat one route chosen the same way by -0.1 to 2.8 NES points on the other half. Much of that is simply the failed pages coming back: a failure scores 0, and a cascade turns it into a second reading.
- **The disagreement check** finds answered-but-wrong pages (part 5) and tops most budgets on all pages, but it is the most flattered family. On unseen pages it is +0.03 at $0.5, +0.12 at $1, +1.16 at $2, -1.67 at $5 against escalation on failure alone.
- **A hard-kind label** (the reader's own handwritten or mixed label) is +0.72 at $0.5, +0.23 at $1, +1.24 at $2, -1.46 at $5 against failure alone on unseen pages: no reliable gain. The labels are weak (part 5).
- **At the top, one strong reader still wins**: at $25 the single-route choice gives 94.77 on unseen pages, the best cascade family 95.30.

### The frontier on all pages

| cascade | NES | $ / 1,000 | escalated | failed |
|---|---:|---:|---:|---:|
| LightOnOCR-3-4B 8-bit (Mac), checked against Qwen3-VL 8B 4-bit (Mac) at 0.90 → Qwen3.5-9B 4-bit (Mac) | 93.75 | free | 28 | 0 |
| Qwen3.5-9B 4-bit (Mac) → Qwen3.5 9B (Vision's handwriting pages straight to Qwen3.5 9B) | 93.78 | $0.03 | 16 | 0 |
| Qwen3.5-9B 4-bit (Mac) → Qwen3.5 9B (and its handwritten or mixed pages) | 93.84 | $0.04 | 20 | 0 |
| Qwen3.5-9B 4-bit (Mac) → Gemma 4 31B (and its handwritten or mixed pages) | 94.19 | $0.04 | 20 | 0 |
| LightOnOCR-3-4B 8-bit (Mac), checked against Qwen3-VL 8B 4-bit (Mac) at 0.90 → Qwen3.8 Flash | 94.41 | $0.16 | 28 | 0 |
| LightOnOCR-3-4B 8-bit (Mac), checked against Qwen3.5 9B at 0.90 → Qwen3.8 Flash | 94.48 | $0.43 | 31 | 0 |
| Qwen3.8 Flash → Qwen3.5 9B (Vision's handwriting pages straight to Qwen3.5 9B) | 94.54 | $0.55 | 18 | 0 |
| Qwen3.5-9B 4-bit (Mac), checked against LightOnOCR-3-4B 8-bit (Mac) at 0.90 → Gemini 3.8 Flash | 94.65 | $0.57 | 26 | 1 |
| Qwen3.8 Flash, checked against Apple Vision at 0.80 → Qwen3.5 9B | 94.66 | $0.66 | 30 | 0 |
| Qwen3.6 35B-A3B, checked against Qwen3-VL 8B 4-bit (Mac) at 0.80 → Qwen3.8 Flash | 94.98 | $0.67 | 11 | 0 |
| Qwen3.5-9B 4-bit (Mac), checked against Apple Vision at 0.80 → Gemini 3.8 Flash | 95.19 | $0.82 | 30 | 1 |
| Qwen3.6 35B-A3B, checked against Qwen3.5-9B 4-bit (Mac) at 0.80 → Gemini 3.8 Flash | 95.27 | $0.85 | 11 | 0 |
| Qwen3.6 35B-A3B, checked against Qwen3.5-9B 4-bit (Mac) at 0.85 → Gemini 3.8 Flash | 95.32 | $0.89 | 13 | 0 |
| Qwen3.8 Flash, checked against Qwen3.5-9B 4-bit (Mac) at 0.85 → Gemini 3.8 Flash | 95.63 | $1.08 | 18 | 0 |
| Qwen3.5-9B 4-bit (Mac), checked against Qwen3.8 Flash at 0.90 → Gemini 3.8 Flash | 95.75 | $1.19 | 21 | 0 |
| Gemini 3.8 Flash → Qwen3.5-9B 4-bit (Mac) | 96.61 | $3.22 | 2 | 0 |
| Gemini 3.8 Flash → Qwen3.5 35B-A3B | 96.65 | $3.24 | 2 | 0 |
| Gemini 3.8 Flash → GPT-5.4 Mini | 96.65 | $3.33 | 2 | 0 |

## 5. What flags an answered page that is wrong

A cascade sees a failure; it does not see a poor reading. For each cheap first reader, how well its signals pick out its answered pages under 90 NES: AUC (0.5 is chance, 1 is perfect) and how many of the poor readings fall in the fifth of its pages the signal ranks most suspect. **Length** compares its word count with Apple Vision's on the same page (free, on the device). **Disagreement** is one minus the NES between its text and a second cheap reader's; the partner shown is the best of the cheap readers, itself chosen on these pages. **Kind** is its own label, and **Vision** is whether Vision OCR's page sorter calls the page handwriting (part 6), the same for every reader. No route reports a confidence: the panel's prompt asks for none and the APIs used return no token probabilities, so that signal was not available.

| reader | answered | poor readings | kind label: AUC, caught | Vision: handwriting: AUC, caught | length: AUC, caught | disagreement: partner, AUC, caught |
|---|---:|---:|---|---|---|---|
| Qwen3.8 Flash | 93 | 13 | 0.69, 7 | 0.58, 4 | 0.84, 10 | Apple Vision, 0.93, 11 |
| Qwen3.6 35B-A3B | 96 | 18 | 0.65, 8 | 0.51, 3 | 0.84, 12 | LightOnOCR-3-4B 8-bit (Mac), 0.91, 13 |
| Qwen3.5 35B-A3B | 94 | 19 | 0.64, 8 | 0.60, 6 | 0.85, 13 | LightOnOCR-3-4B 8-bit (Mac), 0.91, 13 |
| Gemma 4 31B | 93 | 20 | 0.59, 6 | 0.56, 6 | 0.84, 11 | Qwen3.6 35B-A3B, 0.95, 14 |
| Qwen3-VL 30B-A3B | 94 | 25 | 0.68, 12 | 0.64, 9 | 0.85, 15 | Apple Vision, 0.95, 16 |
| Qwen3.5 9B | 92 | 21 | 0.64, 9 | 0.55, 6 | 0.82, 13 | Apple Vision, 0.93, 13 |
| Mistral Small 24B | 94 | 24 | 0.67, 11 | 0.60, 9 | 0.88, 16 | Qwen3.6 35B-A3B, 0.94, 17 |
| Gemma 4 26B-A4B | 86 | 22 | 0.72, 11 | 0.63, 8 | 0.85, 13 | Qwen3.6 35B-A3B, 0.97, 17 |
| Apple Vision | 96 | 37 | – | 0.70, 15 | – | Qwen3.6 35B-A3B, 0.97, 18 |
| Qwen3-VL 8B 4-bit (Mac) | 92 | 21 | 0.65, 9 | 0.62, 8 | 0.82, 14 | Qwen3.6 35B-A3B, 0.96, 17 |
| LightOnOCR-3-4B 8-bit (Mac) | 96 | 26 | – | 0.55, 7 | 0.79, 14 | Qwen3.6 35B-A3B, 0.95, 16 |
| Qwen3.5-9B 4-bit (Mac) | 95 | 19 | 0.70, 10 | 0.60, 6 | 0.79, 12 | Qwen3.6 35B-A3B, 0.92, 15 |
| OCRia-1 Q8_0 (Mac, llama.cpp; OCRia-1 licence) | 96 | 29 | – | 0.59, 8 | 0.91, 17 | – |

Disagreement between two cheap readers is the strong signal (AUC 0.91 to 0.97), and length against Apple Vision's reading is a free second (0.79 to 0.91). The model's own kind label is weak (0.59 to 0.72): the models often label a page differently from the truth (the panel's `kind_correct`), and poor readings are spread over printed and typewritten pages as well as handwritten ones.

## Failures on the real corpus

FarmShare's bulk pilot (Qwen3.6 27B, 2,000 random corpus pages, no truth): 13 failed (13 unparsed (length)). By the kind the model gave the page:

| kind (model's label) | pages | failed | failure rate |
|---|---:|---:|---:|
| typewritten | 1,202 | 5 | 0.4% |
| printed | 487 | 5 | 1.0% |
| mixed | 167 | 2 | 1.2% |
| handwritten | 144 | 1 | 0.7% |

No kind fails more than 1.2% of its pages, so on the real corpus escalation on failure is cheap: the dearer route would see about one page in 154.

## 6. Vision OCR's page kind, a label no model gives

The Vision OCR lab's page sorter (`Recogniser.pageKind` in its `Sources/Recogniser.swift`) calls a page newspaper, photograph, handwriting or other from Apple Vision's reading of it: the number and width of its lines, the colour and lighting of the paper, and the shape of the ink along each line. It runs on the Mac, with no model and no paid call, so it can route a page before anything reads it, and it does not depend on the route being judged. Run with `scripts/segbench/vision_kind/run.sh` on the panel's originals and the bulk pilot's pages, as the app judges a page (the differences are in that tool's header); a newspaper or handwritten page outranks a photograph, so a photographed letter in a hand is handwriting.

On the 96 accuracy pages, against the truth's kind:

| Vision's kind | pages | handwritten | mixed | printed | typewritten | easy | middle | hard | mean NES of all routes | route failures |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| photograph | 57 | 2 | 1 | 15 | 39 | 23 | 18 | 16 | 93.54 | 46 |
| handwriting | 15 | 14 | 1 | 0 | 0 | 0 | 4 | 11 | 90.24 | 8 |
| other | 24 | 0 | 0 | 13 | 11 | 9 | 10 | 5 | 92.87 | 7 |

It calls 15 pages handwriting, 14 of them handwritten in the truth (1 mixed), and finds 14 of the truth's 16 handwritten pages. The models' own labels, for comparison: the 25 routes that label a page say handwritten on 7 to 16 of those 16 pages, and are right 90% to 100% of the times they say it. Typed and printed pages are photograph (54) or other (24, a page whose light reads as a scan's): the sorter separates handwriting and newspapers from the rest and says nothing about typewritten against printed. The pages it calls handwriting are hard ones, 11 of 15 in the hard third, so it predicts difficulty before anything reads the page.

**As a flag for a poor reading** (part 5), Vision's handwriting call has AUC 0.51 to 0.70 across the cheap readers, against 0.59 to 0.72 for the readers' own labels. Poor readings are spread over typed and printed pages too, so no kind label can find most of them.

**As a routing rule** (part 4's cascades, with a fifth family): the pages Vision calls handwriting go straight to the second route, unread and unpaid by the first, and the first route's failures follow them. Chosen on half the pages and scored on the other half, against escalation on failure alone: +0.73 at $0.5, +0.40 at $1, +1.06 at $2, -1.76 at $5 NES. The best such cascade on all pages at $1 per 1,000: Qwen3.8 Flash → Qwen3.6 27B (Vision's handwriting pages straight to Qwen3.6 27B), 94.82 NES for $0.83.

### On the real corpus

FarmShare's bulk pilot pages (2,000 random corpus pages; the model's kind label is Qwen3.6 27B's own, and a failure is a reply that ran to the token cap). There is no truth here, so this says how the two labels relate and where failures fall, not which label is right.

| Vision's kind | pages | model said handwritten | model said mixed | model said printed | model said typewritten | failed | failure rate |
|---|---:|---:|---:|---:|---:|---:|---:|
| newspaper | 12 | 1 | 0 | 9 | 2 | 0 | 0.0% |
| photograph | 1,532 | 31 | 141 | 366 | 994 | 12 | 0.8% |
| handwriting | 151 | 111 | 9 | 8 | 23 | 1 | 0.7% |
| other | 305 | 1 | 17 | 104 | 183 | 0 | 0.0% |

Vision calls 151 pages handwriting and the model says handwritten on 144; they agree on 111. 1,674 of the 2,000 pages read as photographs by their light and colour (a handwritten or newspaper page is counted under its own kind above). Failures are too few (one page in about 150) to say whether any kind fails more often. Vision's pass took about 30 minutes for the 2,000 pages and the panel's 99 together, five processes at once on the 18 GB M3 Pro.

## A proposed routing rule (a proposal, filed as W41.app-ocr-cascade; not built)

1. Read every page with a cheap reader first.
2. Send a failed page to a stronger route. This is the measured, robust gain (part 4), and on the real corpus it costs little because few pages fail.
3. Optionally, read the page with a second cheap reader (or compare the word count with Apple Vision's, which is free) and send pages where they disagree to the stronger route. It catches most poor readings, at the second reader's cost plus the pages escalated; on these pages its gain over step 2 alone was not consistent (part 4), so it wants a larger test before it is the default.
4. Where accuracy matters more than price, one strong reader alone is still the best single choice.

Vision OCR's page sorter (part 6) is not part of the rule: sending its handwriting pages straight to the stronger route did not gain at every paid budget on unseen pages, so on these 96 pages it is a free label and a predictor of difficulty rather than a routing step.

## Limits

96 pages from one corpus; truth drafted by Claude Opus 5.5 and Gemini 3.8 Flash before it was adjudicated, so it may lean toward those families. Difficulty is measured by the same routes that are ranked, with the judged route left out. Most routes failed a handful of pages or none, so failure rates and where failures fall are anecdotes. The cascade frontier is chosen on the same pages it is scored on; the split-half column is the honest figure. Prices are standard, not batch.
