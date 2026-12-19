# Setup Wizard processing estimates

The wizard uses time per input photo for a standard Process Files batch. It adds the active software stages and uses the same total to check the time limit. Human review, model downloads, quota resets, provider batch queues and PDF imports are outside this estimate.

## Apple Vision on the reference Mac

On 16 scratch JPEGs, two runs on the 18 GB M3 Pro (6 performance cores, macOS 27.2.1) took **54.61 and 53.90 seconds**, or **3.41 and 3.37 s per input**. Both runs succeeded on all 16 pages, wrote 16 PDFs and 16 catalogue companions, and left one uncertain rotation unturned. The reading stage took 17.04 and 17.05 seconds and included the checked rotation and image preparation. PDF and catalogue output took 37.54 and 36.82 seconds. The remainder was under 0.03 seconds in each profiled run. At the midpoint rate, 2,000 comparable photos are about **1 hour 53 minutes**. The previous 0.19-second figure was a standalone OCR measurement.

The input panel was the [same 16 photos used for the standalone comparison](ocr-time-like-for-like.md), excluding its warm-up. The run used the Debug Process Files driver, standard JPEG sizing, checked rotation, Apple Vision with language-model judgment off, and automatic grouping, dates, tags and collection naming off. The driver ran windowlessly under the Mac heavy-work lock. Its opt-in `PROCESSFILES_PROFILE=1` writes the timed pipeline stages and monotonic total to the scratch run's `stages.txt`. Originals, outputs and logs stay private. The two runs cost $0.

## Automatic stages

The [50-scan LightOnOCR Process Files runs](processor-round5-memory.md) supply the on-device stages. The run with the segmenter, tagging and dating, but without the Gemma label reader, took **43m 49s (52.58 s/input)**. That includes 7.35 s for orientation, 1,454.95 s for reading, 288.02 s for 18 group proposals, 709.33 s for tags, dates and field work on 17 segments, and 166.09 s for PDF output. Five pages failed OCR, and all 50 received PDF output. The run with Gemma label reading and naming took **53m 29s (64.18 s/input)** at a different document count. Gemma and collection naming accounted for 623.61 and 10.51 seconds. The newer label detector can avoid many Gemma calls. The wizard uses the old label pass as a cautious allowance when those weights are in the plan.

The wizard transfers the ratio of app reading time to standalone reading time from LightOnOCR to other downloadable readers. It adds local grouping when the planned weights are available and local metadata by estimated document count (one document per three pages by default). The app changes the pipeline when the chosen models or features change. Download space may enable extra stages or another reader. The accuracy figure belongs to the selected reader and the material mix. The 10, 20 and 32 GB choices are disk space for weights. The separate hardware memory check still determines which readers fit.

Subscription and API times combine the measured local PDF output time with route-table reading, grouping and metadata estimates. The subscription estimate uses `LocalAgentConfig.defaultConcurrencyCap` (currently `1` page at a time; previously `2`). Metadata uses the measured gateway dating pace as a proxy, and some grouping estimates have weaker evidence. The remote figures are planning estimates assembled from components, with no full-batch calibration for those services.

The Antigravity CLI (`agy`) estimate reads `gemini-helium-app` (29.71 s/page median, 95.96 NES on the owner's 96; `helium-app-request-96.md`) or `gemini4-hydrogen-app` (11.47 s/page median, 96.26 NES on 96/96; `hydrogen-app-request-96.md`), chosen by `WritingProfile.geminiSubscriptionRoute` since `e2a1bd2db` (defaulting to `gemini-helium-low` on clean/routine material and `gemini-4-hydrogen-low` on Hebrew/tabular/non-Latin; note at concurrency `1`, `gemini-helium-app`'s 29.71 s/page puts the default 1,000-page / 8-hour batch at 8.90–9.48 h, under review in `W46.p25-helium-quota-and-default`). Both rows cover the 96 only, whose truth was drafted by Gemini 3.8 Flash, a relative of the scored models. Until 17 December 2026 the wizard borrowed the Gemini 3.5 Flash API row (2.95 s a call) and saved `gemini-3.5-flash`, a name `agy` refuses. Gemini adds no grouping time, because the app's Gemini grouping voter needs an API key; with only `agy`, grouping falls back to manual or to local weights already installed.

Weekly use: the low-tier allowances (600 pages a week for Claude, 500 for ChatGPT, 700 for Gemini, five and ten times those for the middle and high tiers) are assumptions with no provider source and no measured owner week. Every share they drive is shown as "roughly … (assumed allowance)". Only a Claude plan replaces them with a rate calibrated on the account's own usage.

## Predicted against the Round 6 batch

The combined Round 6 check (W50.beta2-proc-r6-combined-app-check, main `989eb57c3`) ran a real 50-scan Process Files batch with local models: LightOnOCR-3 reading, the Qwen3.5 2B segmenter, local tagging and dating, and Gemma label reading. It ran cold and then identically again. The shipped constants predict **3,245.49 s** for 50 pages with LightOnOCR at the default 17 documents. The table compares each component with the stage timings of both runs, taken from the driver's stage table in the check's private artifacts. The reading figure includes 8 Qwen3-VL handwriting reads and 19 (cold) or 28 (rerun) system OCR calls, which the LightOnOCR-only prediction does not model.

| component | shipped constant | predicted s | cold s | rerun s | cold − predicted |
|---|---|---:|---:|---:|---:|
| page reading | 23.5 s × 50 × the app/standalone ratio 1.238 | 1,454.95 | 1,337.83 | 1,361.60 | −117.12 |
| orientation, label detection, PDF output | 3.50 s × 50 | 175.07 | 206.39 (7.29 + 2.84 + 196.26) | 198.88 (7.10 + 1.87 + 189.91) | +31.32 |
| grouping | 17 windows × 16.00 s | 272.02 | 298.19 (18 calls) | 295.80 (18 calls) | +26.17 |
| tags, dates and fields | 17 documents × 41.73 s | 709.33 | 714.67 (32 segments × 22.33 s) | 752.25 (32 × 23.51 s) | +5.34 |
| Gemma label reading | 623.61 s allowance | 623.61 | 268.49 (16 reads) | 0.06 (all 16 reused) | −355.12 |
| collection naming | 10.51 s | 10.51 | 11.63 | 10.95 | +1.12 |
| outside the stage table | — | — | 1.84 | 1.84 | +1.84 |
| **total** | | **3,245.49** | **2,839.04** | **2,621.38** | **−406.45** |
| total without Gemma label reading | | 2,621.88 | 2,570.55 | 2,621.32 | −51.33 |

- The Gemma allowance is a deliberate buffer (`SetupProcessEstimate.swift`): it is Round 5's 45-call label pass, and the fast detector now reads each label once (268.49 s cold). It accounts for 355 of the 406 s by which the cold run came in under. The rerun reused every cached Gemma read, so its total is not a fair test of that line.
- **Two errors cancel in tagging.** The constant assumes a document every three pages at 41.7 s each; this batch had 32 segments, not 17, at 22.3 s each. Its 714.67 s lands within 5.34 s of the 709.33 s prediction only because the two errors offset each other. A batch with Round 5's document density but this batch's per-segment speed would come in near 380 s, and one with this density at Round 5's speed near 1,335 s.
- Without the Gemma line the prediction is 2% high on the cold run and within a second of the rerun. Reading came in 8% under; grouping, PDF output and tagging came in slightly over.
- One batch on one Mac. The scans differ from Round 5's, so the component gaps are context rather than calibration, and no constant changes on this evidence.

## Extrapolating to another Mac

Only the parallel Apple Vision reading component uses a hardware adjustment. Process Files sets its Vision worker count from the Mac's performance cores, so the wizard uses the ratio to the six workers in the reference, bounded to 0.5–2×. It labels that component extrapolated when the worker count differs on Apple silicon. The adjustment approximates changes in parallel capacity. It cannot measure per-core speed, Neural Engine contention or how the OS schedules a particular image.

PDF assembly also runs image and text-layer work and writes files serially, so a CPU multicore score would confound CPU, recognition and storage throughput. MLX alternates image processing and generation, and may page on a memory-constrained Mac. GPU compute scores and memory bandwidth describe different parts of that work. One reference Mac provides no calibration for transferring those scores into useful seconds. Those components retain the measured reference pace. Network time has no Mac speed multiplier. Effects of PDF settings, scan size, document counts, system load and network speed remain uncertain.

## Measurement card

- **Truth.** Wall time from the app's own stage table: the Process Files driver's `StageMetrics` for each run, not a model reading, so no drafter is involved.
- **Selection.** The Round 6 batch is 50 distinct scans (36 digest-matched Round 6 inputs, 14 rehearsal photos), chosen for the in-app check before this comparison; no scan was chosen by a predicted or measured time.
- **Comparison.** The prediction applies the constants shipped in `SetupProcessEstimate.swift` to 50 pages and the default 17 documents with LightOnOCR-3 as the reader; the runs used the same Mac (M3 Pro, 18 GB) and models as the constants' Round 5 source, but different scans and a page-kind plan that sent 8 handwritten pages to Qwen3-VL.
- **Noise.** One cold run and one rerun. Their non-cached stages differ by 1–5% (reading 1.8%, tagging 5.3%), so a component gap under about 5% is within run-to-run variation.
- **Scope.** One batch on one Mac. It checks the components against a real batch; it does not recalibrate any constant, and it does not test the subscription or API estimates, which have no full-batch measurement.
