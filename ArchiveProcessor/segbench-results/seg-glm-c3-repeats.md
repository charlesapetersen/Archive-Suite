# GLM-5.3 Flash c3 over 4 matched runs

`W46.p22-glm-settings-figure` · 2026-12-10 · Stanton and RG165

**The mean moves GLM's segmentation pick in 2 of the four solver profiles; the owner chose the mean (2026-12-10).** GLM's pages exact with no checking were 88.0, 83.4, 88.6, 80.9% on the same 123 frozen windows (mean 85.23%, spread 7.70 points, standard deviation 3.70). The settings table carries the mean, 85.2% (owner, 2026-12-10 walkthrough, W46.p22-glm-settings-figure-owner-ok), in place of the first run's 88.0%. Under the owner's rule a gap ties only when it is strictly under 2.0 points.

## Runs

| Run | Stanton exact / 243 | RG165 exact / 82 | Pages exact, no checking | Checks per 100 photos | After simulated checking | Unflagged errors | Logged replies | Unparsed attempts | Failed windows | OpenRouter cost |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| first | 210 | 76 | 88.00% | 23.4 | 98.46% | 1 | 126 | 3 | 0 of 123 | $0.4301 |
| repeat 1 | 195 | 76 | 83.38% | 24.2 | 97.23% | 3 | 123 | 0 | 0 of 123 | $0.4277 |
| repeat 2 | 206 | 82 | 88.62% | 22.9 | 95.69% | 3 | 123 | 0 | 0 of 123 | $0.4275 |
| repeat 3 | 187 | 76 | 80.92% | 24.5 | 97.23% | 3 | 123 | 0 | 0 of 123 | $0.1264 |

Per box, pages exact moved by up to 9.47 points on Stanton and 7.32 on RG165 across the runs. After simulated checking the mean is 97.15%.

## The mean against the routes the profiles weigh

The mean is taken page by page (each page counts the share of runs that grouped it exactly), so the paired interval resamples the same 142 truth documents as the pair table.

| GLM minus | Route's figure | First run, points | Tie on the first run? | Mean of the runs, points [paired 95% interval] | Tie on the mean? |
|---|---:|---:|---|---:|---|
| ChatGPT GPT-6.2 Sol | 88.6% | -0.62 | yes | -3.38 [-8.02, +0.68] | no |
| Claude Sonnet 5.5 | 88.9% | -0.92 | yes | -3.69 [-9.64, +1.86] | no |
| Gemini text | 87.7% | +0.31 | yes | -2.46 [-7.96, +2.72] | no |
| the Mac 2B | 82.8% | +5.23 | no | +2.46 [-4.23, +9.21] | no |

| Solver profile | Weighed against | Comparisons that change on the mean |
|---|---|---|
| C, an OpenRouter key on a 16 GB Mac | the Mac 2B | none |
| C-8, an OpenRouter key on an 8 GB Mac (the 2B out) | nothing ranked (GLM only) | none |
| D1-openrouter, Gemini and OpenRouter keys on a 16 GB Mac | Gemini text, the Mac 2B | Gemini text |
| D4-keys, Anthropic, OpenAI and OpenRouter keys | Claude Sonnet 5.5, ChatGPT GPT-6.2 Sol, the Mac 2B | Claude Sonnet 5.5, ChatGPT GPT-6.2 Sol |

<!-- hand-written below -->
## What changed, and what waits for the owner

**The scratch re-solve moves two picks the owner accepted on 2026-11-24 (`W49.proc-pipeline-prune-ok` 4).** The
solver was run on a scratch copy of the app's table with GLM's figure set to the 85.2% mean and its six pairs
re-formed from the per-page mean (`test-settings-solver.sh`, 210 checks pass, 3 fail; the scratch table was then
discarded):

| Solver profile | Pick on the first run (shipped) | Pick on the mean of the four runs |
|---|---|---|
| C, an OpenRouter key on a 16 GB Mac | GLM-5.3 Flash (over the 2B by 5.23) | GLM-5.3 Flash (over the 2B by 2.46, past the 2-point floor) |
| C-8, an OpenRouter key on an 8 GB Mac | GLM-5.3 Flash | GLM-5.3 Flash |
| D1-openrouter, Gemini and OpenRouter keys | GLM-5.3 Flash (ties Gemini text, +0.31, cheaper) | **Gemini 3.8 Flash text** (GLM 2.46 behind) |
| D4-keys, Anthropic, OpenAI and OpenRouter keys | GLM-5.3 Flash (ties Claude and ChatGPT, cheapest) | **ChatGPT GPT-6.2 Sol** (GLM 3.38 behind; Claude and ChatGPT tie) |

The third failing check is the pair assertion "ChatGPT against GLM ties", which reads −3.38 on the mean. By the same
rule, the Anthropic and OpenRouter key case the stage record names (no test case) would pick Claude Sonnet 5.5.
Under the item's rule a changed pick is the owner's decision, so **the settings table, the four profile assertions and
the stage record's figures still carry the first run's 88.0%**, and the question is in the Daemon Report
(`W46.p22-glm-settings-figure-owner-ok`).

**The figure rule this item would apply** (stated in `13-stage-rules/07-segmentation.md`): a cloud route with
matched repeats on the same frozen windows carries the mean of its matched runs as its settings figure, the mean
taken page by page so its pairs are formed on the same documents as every other pair; the spread of those runs
(highest less lowest pooled pages exact) is the cloud rerun floor.

**What shipped now.** The cloud rerun floor: [seg-pair-ties.md](seg-pair-ties.md)'s reported-only *with the floor*
column now carries the 7.7-point spread for every cloud route (GLM is the only cloud route with repeats scored), in
place of 0. No pick reads that column, and with it every one of the 55 pairs ties. The bench page lists all four runs.

## Notes on the runs

- **Run count.** The item text says two more repeats "so three runs exist". The first run and pass 21's repeat were
  already scored, so two more make four; all four count in the mean and spread.
- **The first run is near the top.** 88.0% is the second highest of the four. Stanton carries most of the movement
  (187 to 210 of 243 exact); RG165, steady at 76 of 82 on three runs, reached 82 of 82 on repeat 2.
- **Simulated checking does not settle it.** After checking, the runs scored 98.46, 97.23, 95.69 and 97.23%: the
  confidence flags move with the answers.
- **Cost.** Repeat 3 cost $0.1264 for the same 2,667,925 prompt tokens repeat 2 billed $0.4275: OpenRouter
  billed 116 of its 123 windows at about a quarter of the usual price per prompt token, which matches the
  provider's cached-input rate on the identical prompts repeat 2 had sent minutes earlier. All 123 replies differ in text from repeat 2's, so
  the answers were generated fresh. This item spent $0.5539 (estimate $0.86) of the $7 ceiling; each run had a
  $1.80 cap.

## Measurement card

- **Truth.** Owner-ruled Stanton and RG165 with truth photo labels and W46.seg-truth-owner-fixes' corrections, as in
  the pair table; the two unresolved RG165 gaps leave 325 of 330 document pages in 142 scored documents.
- **Selection.** All 123 frozen c3 test windows at offset 0 (84 Stanton, 39 RG165), checked against the original
  request log before each repeat was sent. Nothing was chosen by any route's answers.
- **Comparison.** `z-ai/glm-5.3-flash` on Z.AI fp8 through OpenRouter, fallbacks disabled, temperature 0, minimal
  reasoning, 1600 px images, Apple Vision text, prompt c3, the original 1,500-token limit and retry; scored at the
  frozen `min` rule and 0.900 level. The other routes are the pair table's cached answers at their own frozen levels.
- **Noise.** Four runs of one route; the spread and standard deviation describe those runs, not a confidence bound
  on a fifth. Paired 95% intervals resample the 142 truth documents 10,000 times with seed 46. The owner's rule ties
  a gap strictly under 2.0 points, independent of the interval.
- **Scope.** Exact grouping is page-weighted, on two boxes, on the pinned endpoint as it answered on 2026-12-06 and
  2026-12-10. The other cloud routes' own run-to-run movement is unmeasured; they carry GLM's spread only in the
  reported-only floor column.

The private benchmark cache keeps the paid replies, request ledgers and collectors in
`~/Library/Caches/ArchiveSuiteRehearsal/W46.p22-glm-settings-figure/` (and pass 21's in
`W46.p21-glm-rerun-floor/`). Scorer: `scripts/segbench/seg_glm_c3_repeats.py` ($0, offline).
