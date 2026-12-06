# GLM-5.3 Flash c3 on one matched repeat

`W46.p21-glm-rerun-floor` · 2026-12-06 · Stanton and RG165

**Both cost ties broke on the repeat.** GLM fell from 286/325 exact pages (88.0%) to 271/325
(83.4%). Under the owner's rule, a gap must be strictly below two points to tie. Applying
that rule to the repeat would pick Claude when Anthropic and OpenRouter keys are available,
and Gemini text when Gemini and OpenRouter keys are available. The original figures still
describe the shipped Settings table. [Profile tests](../../execution-plans/processing-review/13-stage-rules/13-profile-tests.md).

## Requests and spend

The original run's 323 calls cost $1.0608. Scaling that run to 123 windows gave a $0.40 estimate.
The original test subset cost $0.4301 across 126 calls, including retries, so $0.43 was the working
estimate. OpenRouter listed the pinned endpoint at $0.15 per million input tokens and $0.50 per
million output tokens. The repeat used a $1.80 ceiling under the $7 standing cap.

| Test windows | HTTP attempts | Logged replies | Unparsed replies | Failed windows | OpenRouter usage cost |
|---|---:|---:|---:|---:|---:|
| Original c3 | — | 126 | 3 | 0 of 123 | $0.4301 |
| Matched c3 repeat | 123 | 123 | 0 | 0 of 123 | $0.4277 |

Every repeat request returned HTTP 200 from the pinned Z.AI route and parsed on the first
attempt. The repeat had zero transport failures, API error responses, or retries. The original
test ledger records three unparsed replies, all recovered on retry. Two had no usage cost in
the reply, and the original runner did not record each HTTP transport attempt.

## Paired changes at the frozen level

| Box | Exact pages before checking, original → repeat | Change, points [paired 95% interval] | Flags to check | Exact pages after simulated checking | Unflagged errors |
|---|---:|---:|---:|---:|---:|
| Stanton | 210 → 195 / 243 | −6.17 [−15.52, +0.43] | 72 → 69 | 238 → 234 / 243 | 1 → 3 |
| RG165 | 76 → 76 / 82 | 0.00 [0.00, 0.00] | 13 → 19 | 82 → 82 / 82 | 0 → 0 |
| Pooled | 286 → 271 / 325 | −4.62 [−11.90, +0.32] | 85 → 88 | 320 → 316 / 325 | 1 → 3 |

Without checking, the repeat gained one exact page and lost 16, all in Stanton. Three newly
split documents account for the losses (10, four and two pages). Seven known boundary decisions
changed, all in Stanton. Across both boxes, 24 boundaries gained flags and 21 lost them.
This moved checking from 23.4 to 24.2 flags per 100 photographs. Simulated exactness after
checking fell from 98.5% to 97.2% (−1.23 points, paired 95% interval −4.00 to 0.00).

| Cached comparison | GLM first minus comparison, points [paired 95% interval] | GLM repeat minus comparison, points [paired 95% interval] | Pages exact only on repeat GLM / only on comparison | Tie on repeat? |
|---|---:|---:|---:|---|
| Claude Sonnet 5.5 (289/325) | −0.92 [−7.38, +4.57] | −5.54 [−14.45, +2.35] | 10 / 28 | No |
| Gemini text (285/325) | +0.31 [−5.26, +5.57] | −4.31 [−12.42, +2.36] | 7 / 21 | No |

Both intervals still cross zero. The owner rule uses the size of the observed gap. Both
comparisons reuse the same cached answers. [Machine-readable aggregates](seg-glm-c3-rerun.json).

## What produced the Stanton gain

At the same 0.900 checking level and on the same 243 scorable Stanton pages, the original c3
run grouped 210 pages exactly without checking, up from 190 on c1 (+8.23 points, paired 95% interval
0.00 to +18.22). The comparison gained 23 pages and lost 3. Within the five-page newsletter, c1
merged the articles and got zero pages exact. c3 split both `101|102` and `102|103` correctly and
got all five pages exact. Changing just those two decisions in the cached c1 result raised its
total to 195. Outside the newsletter, c3 went from 190 to 205 exact pages, accounting for 15 of the
20 net gained pages. On the c3 repeat all five newsletter pages stayed exact, and the rest of
Stanton went back to 190 exact pages. The two prompts differ in rule 10. The gains elsewhere
on the first run varied on repeat with c3 held fixed.

## Measurement card

- **Truth.** Owner-ruled Stanton and RG165 with truth photo labels and the same corrections as in
  the original refit. The two unresolved RG165 gaps leave 325 of 330 document pages in 142 scored
  documents. Checking counts include all 363 photographs and any flagged unknown gaps.
- **Selection.** All 123 frozen test windows at offset 0, 84 from Stanton and 39 from RG165.
  Window identity was checked against the original request log and the original content-keyed
  cache. The owner labels score the result. Apple Vision text supplies the model input.
- **Comparison.** `z-ai/glm-5.3-flash` on Z.AI fp8 through OpenRouter, fallbacks disabled, with
  temperature 0, minimal reasoning, the same 1600 px images, and c3. The original parser retries
  an unparsed reply once at 3,000 output tokens after the initial 1,500-token limit. The
  confidence rule and level remain `min` and 0.900. The cached Claude comparison uses 0.850.
  Gemini text uses 0.950 and the measured Gemini 3.7 Flash gateway replies that back the
  Gemini 3.8 Flash text Settings row. [Frozen GLM level](seg-magazine-c3-refit-frozen.json).
- **Noise.** Paired 95% intervals resample the same truth documents 10,000 times with seed 46.
  The owner calls gaps strictly below two points ties, independent of the interval. A single
  repeat measures one run-to-run difference and gives limited evidence about future variation.
- **Scope.** Exact grouping is page-weighted. Checking assumes perfect correction of flagged
  known gaps. The measurement covers two boxes and the pinned endpoint at the time of the run.

The private benchmark cache retains the paid replies, request ledger and replay scripts in
`~/Library/Caches/ArchiveSuiteRehearsal/W46.p21-glm-rerun-floor/`.
