# W46.seg-truth-audit — the segmentation tie as paired comparisons at fixed windows

> **The tie rule in force changed on 2026-11-24** (owner, `W49.proc-pipeline-prune-ok` 4): a pair ties when its gap is under the practical floor of 2.0 points of pages exact; the interval is shown and makes no tie. The settings table applies it (`settings_routes.py` `SEG_TIE_FLOOR`, 19 of 55 pairs tie). The interval column records the former rule.

The table uses GLM's original c3 run. The [matched GLM repeat](seg-glm-c3-rerun.md) reports the observed rerun change and retests the two cost ties.

Offline from cached answers; $0, no model call or upload. Each route's pages in an exact document, no checking, on the two test boxes' 325 common-support document pages (142 truth documents, Stanton and RG165, window offset 0), at its own frozen rule and level. Every pair is compared page by page on the same windows; the 95% interval resamples the truth's documents (10,000 rounds, seed 46). The former interval rule counted a pair tied when its interval held 0 (owner review of the pipeline doc, 2026-11-17).

**The rerun floor (W46.p16-seg-tie-floor, reported only: the owner kept the interval-only rule, 2026-11-18).** The interval does not cover a rerun. Byte-identical vLLM reruns of the self-hosted students moved a box's pages exact by 1.4 to 3.2 points (SEG-10; the 2B on Stanton 75.3, 76.1 and 78.6%, seg-window-modality.md; seg-kit-gate.md §Reading). The column *with the floor* calls a pair different only when its interval clears 0 and its near end also clears the larger recorded floor of its two routes (seg-qwen3.5-2b-8bit 3.2, seg-qwen3.5-2b-bf16-cluster 3.2, seg-qwen3.5-4b-cluster 3.2, qwen3.5-27b-teacher 3.2 points; cloud routes used 0 in that analysis).

| route | exact pages | pages exact | rerun floor |
|---|---:|---:|---:|
| mix-claude-chatgpt | 300 | 92.3% | none recorded |
| claude-sonnet5.5 | 289 | 88.9% | none recorded |
| gemini3.7-flash-gateway | 289 | 88.9% | none recorded |
| chatgpt-gpt6.2-sol | 288 | 88.6% | none recorded |
| glm5.3-flash | 286 | 88.0% | none recorded |
| gemini3.8-flash-text | 285 | 87.7% | none recorded |
| gemini3.8-flash | 284 | 87.4% | none recorded |
| seg-qwen3.5-2b-8bit (prompt c3, 8-bit on this Mac) | 269 | 82.8% | 3.2 |
| seg-qwen3.5-4b-cluster | 269 | 82.8% | 3.2 |
| qwen3.5-27b-teacher | 264 | 81.2% | 3.2 |
| seg-qwen3.5-2b-bf16-cluster | 258 | 79.4% | 3.2 |

The two 2B rows are different answers since W47.wh-seg-magazine-c3-refit: the Mac row is the shipped 8-bit build sending c3 on this Mac (seg-magazine-c3-refit.md), the cluster row the full-precision FarmShare run on c1. Two changes at once (prompt and precision), so their difference is not rerun noise.

The ChatGPT and mix rows use `gpt-6.2-sol` on c3. [ChatGPT refit](seg-magazine-c3-chatgpt.md).

## Every pair, a minus b, in points of pages exact

The last two columns are for reference only: gap accuracy's paired form, McNemar's exact sign test, applied to the documents exactly right in one route and not the other (unweighted by pages). It does not decide.

| a | b | a − b | 95% paired interval | interval rule | with the rerun floor | documents only a / only b right | sign test p |
|---|---|---:|---|---|---|---:|---:|
| mix-claude-chatgpt | claude-sonnet5.5 | +3.38 | [+0.60, +7.19] | differs | differs | 5 / 0 | 0.062 |
| mix-claude-chatgpt | gemini3.7-flash-gateway | +3.38 | [-1.09, +8.33] | tie | tie | 7 / 2 | 0.180 |
| mix-claude-chatgpt | chatgpt-gpt6.2-sol | +3.69 | [+0.00, +9.32] | tie | tie | 2 / 0 | 0.500 |
| mix-claude-chatgpt | glm5.3-flash | +4.31 | [+0.00, +10.06] | tie | tie | 3 / 0 | 0.250 |
| mix-claude-chatgpt | gemini3.8-flash-text | +4.62 | [-0.30, +10.53] | tie | tie | 6 / 2 | 0.289 |
| mix-claude-chatgpt | gemini3.8-flash | +4.92 | [+0.64, +10.47] | differs | differs | 5 / 1 | 0.219 |
| mix-claude-chatgpt | seg-qwen3.5-2b-8bit | +9.54 | [+3.03, +16.84] | differs | tie | 14 / 4 | 0.031 |
| mix-claude-chatgpt | seg-qwen3.5-4b-cluster | +9.54 | [+2.69, +17.55] | differs | tie | 11 / 3 | 0.057 |
| mix-claude-chatgpt | qwen3.5-27b-teacher | +11.08 | [+3.69, +19.44] | differs | differs | 12 / 3 | 0.035 |
| mix-claude-chatgpt | seg-qwen3.5-2b-bf16-cluster | +12.92 | [+6.21, +20.66] | differs | differs | 15 / 2 | 0.002 |
| claude-sonnet5.5 | gemini3.7-flash-gateway | +0.00 | [-4.78, +4.76] | tie | tie | 3 / 3 | 1.000 |
| claude-sonnet5.5 | chatgpt-gpt6.2-sol | +0.31 | [-5.36, +6.82] | tie | tie | 2 / 5 | 0.453 |
| claude-sonnet5.5 | glm5.3-flash | +0.92 | [-4.57, +7.38] | tie | tie | 2 / 4 | 0.688 |
| claude-sonnet5.5 | gemini3.8-flash-text | +1.23 | [-4.79, +7.86] | tie | tie | 5 / 6 | 1.000 |
| claude-sonnet5.5 | gemini3.8-flash | +1.54 | [-3.96, +7.67] | tie | tie | 4 / 5 | 1.000 |
| claude-sonnet5.5 | seg-qwen3.5-2b-8bit | +6.15 | [-0.31, +13.13] | tie | tie | 12 / 7 | 0.359 |
| claude-sonnet5.5 | seg-qwen3.5-4b-cluster | +6.15 | [-0.64, +13.92] | tie | tie | 7 / 4 | 0.549 |
| claude-sonnet5.5 | qwen3.5-27b-teacher | +7.69 | [+0.92, +15.59] | differs | tie | 7 / 3 | 0.344 |
| claude-sonnet5.5 | seg-qwen3.5-2b-bf16-cluster | +9.54 | [+2.83, +17.08] | differs | tie | 13 / 5 | 0.096 |
| gemini3.7-flash-gateway | chatgpt-gpt6.2-sol | +0.31 | [-6.45, +7.44] | tie | tie | 4 / 7 | 0.549 |
| gemini3.7-flash-gateway | glm5.3-flash | +0.92 | [-5.61, +8.06] | tie | tie | 4 / 6 | 0.754 |
| gemini3.7-flash-gateway | gemini3.8-flash-text | +1.23 | [-4.65, +7.62] | tie | tie | 5 / 6 | 1.000 |
| gemini3.7-flash-gateway | gemini3.8-flash | +1.54 | [-3.55, +7.38] | tie | tie | 3 / 4 | 1.000 |
| gemini3.7-flash-gateway | seg-qwen3.5-2b-8bit | +6.15 | [-0.90, +13.64] | tie | tie | 12 / 7 | 0.359 |
| gemini3.7-flash-gateway | seg-qwen3.5-4b-cluster | +6.15 | [-1.22, +14.20] | tie | tie | 7 / 4 | 0.549 |
| gemini3.7-flash-gateway | qwen3.5-27b-teacher | +7.69 | [+0.33, +15.91] | differs | tie | 7 / 3 | 0.344 |
| gemini3.7-flash-gateway | seg-qwen3.5-2b-bf16-cluster | +9.54 | [+2.30, +17.43] | differs | tie | 13 / 5 | 0.096 |
| chatgpt-gpt6.2-sol | glm5.3-flash | +0.62 | [+0.00, +2.00] | tie | tie | 1 / 0 | 1.000 |
| chatgpt-gpt6.2-sol | gemini3.8-flash-text | +0.92 | [-4.76, +6.35] | tie | tie | 5 / 3 | 0.727 |
| chatgpt-gpt6.2-sol | gemini3.8-flash | +1.23 | [-4.02, +6.21] | tie | tie | 4 / 2 | 0.688 |
| chatgpt-gpt6.2-sol | seg-qwen3.5-2b-8bit | +5.85 | [-1.24, +12.98] | tie | tie | 13 / 5 | 0.096 |
| chatgpt-gpt6.2-sol | seg-qwen3.5-4b-cluster | +5.85 | [-1.71, +13.77] | tie | tie | 10 / 4 | 0.180 |
| chatgpt-gpt6.2-sol | qwen3.5-27b-teacher | +7.38 | [+1.43, +14.42] | differs | tie | 10 / 3 | 0.092 |
| chatgpt-gpt6.2-sol | seg-qwen3.5-2b-bf16-cluster | +9.23 | [+4.12, +15.21] | differs | differs | 13 / 2 | 0.007 |
| glm5.3-flash | gemini3.8-flash-text | +0.31 | [-5.26, +5.57] | tie | tie | 4 / 3 | 1.000 |
| glm5.3-flash | gemini3.8-flash | +0.62 | [-4.50, +5.40] | tie | tie | 3 / 2 | 1.000 |
| glm5.3-flash | seg-qwen3.5-2b-8bit | +5.23 | [-1.75, +12.17] | tie | tie | 12 / 5 | 0.143 |
| glm5.3-flash | seg-qwen3.5-4b-cluster | +5.23 | [-2.14, +12.97] | tie | tie | 9 / 4 | 0.267 |
| glm5.3-flash | qwen3.5-27b-teacher | +6.77 | [+0.94, +13.76] | differs | tie | 9 / 3 | 0.146 |
| glm5.3-flash | seg-qwen3.5-2b-bf16-cluster | +8.62 | [+3.63, +14.47] | differs | differs | 12 / 2 | 0.013 |
| gemini3.8-flash-text | gemini3.8-flash | +0.31 | [-3.48, +4.09] | tie | tie | 3 / 3 | 1.000 |
| gemini3.8-flash-text | seg-qwen3.5-2b-8bit | +4.92 | [-0.61, +10.87] | tie | tie | 11 / 5 | 0.210 |
| gemini3.8-flash-text | seg-qwen3.5-4b-cluster | +4.92 | [-3.54, +13.76] | tie | tie | 10 / 6 | 0.455 |
| gemini3.8-flash-text | qwen3.5-27b-teacher | +6.46 | [+0.00, +14.00] | tie | tie | 9 / 4 | 0.267 |
| gemini3.8-flash-text | seg-qwen3.5-2b-bf16-cluster | +8.31 | [+2.55, +14.97] | differs | tie | 12 / 3 | 0.035 |
| gemini3.8-flash | seg-qwen3.5-2b-8bit | +4.62 | [-0.85, +10.39] | tie | tie | 10 / 4 | 0.180 |
| gemini3.8-flash | seg-qwen3.5-4b-cluster | +4.62 | [-3.44, +12.96] | tie | tie | 8 / 4 | 0.388 |
| gemini3.8-flash | qwen3.5-27b-teacher | +6.15 | [-0.33, +13.64] | tie | tie | 8 / 3 | 0.227 |
| gemini3.8-flash | seg-qwen3.5-2b-bf16-cluster | +8.00 | [+2.40, +14.61] | differs | tie | 11 / 2 | 0.022 |
| seg-qwen3.5-2b-8bit | seg-qwen3.5-4b-cluster | +0.00 | [-8.24, +8.71] | tie | tie | 7 / 9 | 0.804 |
| seg-qwen3.5-2b-8bit | qwen3.5-27b-teacher | +1.54 | [-5.41, +9.32] | tie | tie | 7 / 8 | 1.000 |
| seg-qwen3.5-2b-8bit | seg-qwen3.5-2b-bf16-cluster | +3.38 | [+0.00, +8.07] | tie | tie | 3 / 0 | 0.250 |
| seg-qwen3.5-4b-cluster | qwen3.5-27b-teacher | +1.54 | [-3.51, +7.32] | tie | tie | 3 / 2 | 1.000 |
| seg-qwen3.5-4b-cluster | seg-qwen3.5-2b-bf16-cluster | +3.38 | [-4.08, +10.60] | tie | tie | 9 / 4 | 0.267 |
| qwen3.5-27b-teacher | seg-qwen3.5-2b-bf16-cluster | +1.85 | [-4.71, +7.69] | tie | tie | 8 / 4 | 0.388 |

39 of 55 pairs tie under the interval alone; 49 with the floor. The sign test both ways: it separates 0 of the 39 tied pairs, and leaves 9 of the 16 differing pairs unseparated (p 0.057, 0.062, 0.092, 0.096, 0.096, 0.146, 0.219, 0.344, 0.344), so the two methods agree on the ties only. It counts documents, so a long document weighs no more than a one-page letter, while pages exact, the figure the settings show, weighs each document by its pages.

With the floor, 10 of the 16 differing pairs become ties: each has the 2B, the 4B or the teacher on a side and a near end inside 3.2 points. 6 still differ: mix-claude-chatgpt over claude-sonnet5.5 (+3.38 [+0.60, +7.19]); mix-claude-chatgpt over gemini3.8-flash (+4.92 [+0.64, +10.47]); mix-claude-chatgpt over qwen3.5-27b-teacher (+11.08 [+3.69, +19.44]); mix-claude-chatgpt over seg-qwen3.5-2b-bf16-cluster (+12.92 [+6.21, +20.66]); chatgpt-gpt6.2-sol over seg-qwen3.5-2b-bf16-cluster (+9.23 [+4.12, +15.21]); glm5.3-flash over seg-qwen3.5-2b-bf16-cluster (+8.62 [+3.63, +14.47]).

On the boundary (an end of the interval exactly 0, counted as holding it): mix-claude-chatgpt against chatgpt-gpt6.2-sol; mix-claude-chatgpt against glm5.3-flash; chatgpt-gpt6.2-sol against glm5.3-flash; gemini3.8-flash-text against qwen3.5-27b-teacher; seg-qwen3.5-2b-8bit against seg-qwen3.5-2b-bf16-cluster. A one-document change in either route or the truth can move such a pair either way.

## The differing pairs and the gaps no one re-judged (SEG-11)

Truth was re-judged only where models disagreed with it: the 92 gaps the app's Gemini route flagged (13 Nov), Stanton's magazine rulings, the 50 agreed gaps of the audit and the five gaps that decided the differing pairs (W46.seg-differing-gaps-sheet, 19 Nov). For each pair the interval separates, the documents exactly right in one route only, and how many of them are decided at a gap the owner never looked at again (a gap in or bounding the document where the two routes' calls differ). *Neutralised* sets the winner's flags on those documents to the loser's, as if the truth were wrong at every such gap against the winner: the pair's edge if none of them counted.

| a | b | discordant documents | decided at an un-re-judged gap (for the winner) | neutralised a − b | interval / with the floor |
|---|---|---:|---:|---|---|
| mix-claude-chatgpt | claude-sonnet5.5 | 5 | 0 (0) | +3.38 [+0.60, +7.19] | differs / differs |
| mix-claude-chatgpt | gemini3.8-flash | 6 | 0 (0) | +4.92 [+0.64, +10.47] | differs / differs |
| mix-claude-chatgpt | seg-qwen3.5-2b-8bit | 18 | 0 (0) | +9.54 [+3.03, +16.84] | differs / tie |
| mix-claude-chatgpt | seg-qwen3.5-4b-cluster | 14 | 0 (0) | +9.54 [+2.69, +17.55] | differs / tie |
| mix-claude-chatgpt | qwen3.5-27b-teacher | 15 | 0 (0) | +11.08 [+3.69, +19.44] | differs / differs |
| mix-claude-chatgpt | seg-qwen3.5-2b-bf16-cluster | 17 | 0 (0) | +12.92 [+6.21, +20.66] | differs / differs |
| claude-sonnet5.5 | qwen3.5-27b-teacher | 10 | 0 (0) | +7.69 [+0.92, +15.59] | differs / tie |
| claude-sonnet5.5 | seg-qwen3.5-2b-bf16-cluster | 18 | 0 (0) | +9.54 [+2.83, +17.08] | differs / tie |
| gemini3.7-flash-gateway | qwen3.5-27b-teacher | 10 | 0 (0) | +7.69 [+0.33, +15.91] | differs / tie |
| gemini3.7-flash-gateway | seg-qwen3.5-2b-bf16-cluster | 18 | 0 (0) | +9.54 [+2.30, +17.43] | differs / tie |
| chatgpt-gpt6.2-sol | qwen3.5-27b-teacher | 13 | 0 (0) | +7.38 [+1.43, +14.42] | differs / tie |
| chatgpt-gpt6.2-sol | seg-qwen3.5-2b-bf16-cluster | 15 | 0 (0) | +9.23 [+4.12, +15.21] | differs / differs |
| glm5.3-flash | qwen3.5-27b-teacher | 12 | 0 (0) | +6.77 [+0.94, +13.76] | differs / tie |
| glm5.3-flash | seg-qwen3.5-2b-bf16-cluster | 14 | 0 (0) | +8.62 [+3.63, +14.47] | differs / differs |
| gemini3.8-flash-text | seg-qwen3.5-2b-bf16-cluster | 15 | 0 (0) | +8.31 [+2.55, +14.97] | differs / tie |
| gemini3.8-flash | seg-qwen3.5-2b-bf16-cluster | 13 | 0 (0) | +8.00 [+2.40, +14.61] | differs / tie |

Neutralised, every one of the 16 pairs still clears 0. These are the verdicts an owner look at those gaps could move; no truth is changed here.

## The picks the floor would have moved on 2026-11-18 (c1 figures; not changed: the owner kept the interval-only rule)

The settings solver's profile tests run on a scratch table that reads the floor column. Profiles that keep their pick: D3 (the Claude plan only: Claude), D4, D5 (a Claude plan and a Gemini key: Claude), B1-B4, C (the 2B already), and any profile with an OpenAI key, where ChatGPT or the mix still differs from the 2B.

| profile | pick now | with the floor |
|---|---|---|
| D1, a Gemini key on a 16 GB Mac | gemini3.8-flash-text (87.7%, $1.68) | seg-qwen3.5-2b-8bit (79.4%, $0) |
| D1, Gemini and OpenRouter keys | glm5.3-flash (82.8%, $1.16) | seg-qwen3.5-2b-8bit |
| D1, only g2 and the 2B usable | gemini3.8-flash (87.4%, $3.61) | seg-qwen3.5-2b-8bit |
| E, a cluster with a Gemini key | seg-qwen3.5-4b-cluster (82.8%) | seg-qwen3.5-2b-bf16-cluster (79.4%) |
| an Anthropic key only on a Mac (no test case; by the rule) | claude-sonnet5.5 (88.9%) | seg-qwen3.5-2b-8bit |

## Measurement card

- **Truth.** Owner-ruled Stanton and RG165 (truth photo labels), with W46.seg-truth-owner-fixes' eight corrections; the two unknown RG165 gaps leave 325 of 330 document pages. Truth has been re-judged only where models disagreed; the agreed-gap audit (seg-truth-audit.md) asks the owner about agreed gaps.
- **Selection.** The whole frozen test boxes; no gap or document chosen by any route's answers.
- **Comparison.** Same pages, same windows (offset 0), each route's own frozen rule and level, as in the settings table; each route's count is checked against its table figure before any pair is formed.
- **Noise.** The paired interval covers document sampling on these two boxes. It does not cover window placement (Gemini 3.7's offsets move pages exact 2.5 points on g1, 5.2 on g2: seg-g2-offsets.md), which pairing on the same windows takes out of the comparison, nor a rerun: a fixed window does not give a fixed answer. Byte-identical vLLM reruns of the self-hosted students moved a box 1.4-3.2 points (SEG-10), and the 'with the floor' column carries the historical 3.2 for every pair with a student and 0 for cloud routes. The matched GLM repeat reports cloud rerun movement separately.
- **Scope.** Pages exact with no checking only. Not a forecast for other material; per-box intervals are not formed (two boxes); checking cost and after-checking figures are compared as before.

