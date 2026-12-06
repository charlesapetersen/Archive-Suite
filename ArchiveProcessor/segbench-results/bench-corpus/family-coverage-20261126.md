# W46.ocr-family-coverage: readers from families never measured, on the 895 and the 96

The [December 5 rescore](../ocr-96-rescore-truth-fixes.md) updates the DeepSeek and MinerU owner-panel figures in the aggregate JSON. The tables here record the original run.

The owner asked on 2026-11-17 for readers from families the bench had never measured. Four came back from Sherlock.
**CHURRO-3B leads N6 (Devanagari print)** at 91.97 strict, +13.30 points (+11.72 to +14.98) over Xiaomi-OCR-0,
the next Settings candidate. It also leads after the eight test-image matches are excluded. All 40 pages come from
Naval Kishore Press. CHURRO trails Qwen3.6 27B on L1 and L2 (−5.16 and −7.88). L2 includes 20 Bentham pages
from a source shared with CHURRO-DS, out of 80 English-handwriting pages. On the owner's 96, olmOCR-2 7B (92.45) and Chandra-2
(92.32) read better than LightOnOCR-3 4B (+3.0 and +2.9, intervals clear of 0) but stay behind Qwen3.6 27B (−1.9 and
−2.0) and the cluster leader Qwen3.5 27B (95.40). dots.ocr is behind on both sets. DeepSeek-OCR-2 and MinerU2.5-Pro
failed in the first batch. Both later completed. [Rerun results](#completed-rerun) include a new Chinese-print leader. No API fees.

## Runs and failures

Sherlock batch 20261117-214529, submitted by the owner's session, collected 2026-11-26 (artifact
`$AGENT_STATE/artifacts/ocr-family-coverage-20261117`, copied to `family-{895,96}` in the shared Sherlock results cache).
One CPU setup job (52765234, 10 min), then one GPU job per model and set, the 96 after the 895. The routes are each
family's card route through vLLM 0.31.0 in process (`sherlock/family-coverage/family_run.py`, batches of 16), greedy,
8,192 new tokens, the frozen page JPEGs. The prompt, model revision and reduction to text per route are in the item's
kit and `ArchiveOCRBench/data/family-coverage-20261126.json`; every `prepared.json` reports `sha_check: matches`.

| Reader | Model (revision) | 895 job | 96 job | Outcome |
|---|---|---|---|---|
| olmOCR-2 7B fp8 | `allenai/olmOCR-2-7B-1025-FP8` (`40bd7202`) | 52765236 | 52765237 | complete |
| Chandra-2 | `datalab-to/chandra-ocr-2` (`af93b47d`) | 52765243 | 52765248 | complete |
| dots.ocr | `rednote-hilab/dots.ocr` (`c0111ce6`) | 52765252 | 52765254 | complete |
| CHURRO-3B | `stanford-oval/churro-3B` (`ca2150ea`) | 52765261 (its 455) | — (FarmShare's 96 stands) | complete |
| DeepSeek-OCR-2 | `deepseek-ai/DeepSeek-OCR-2` (`aaa02f38`) | 52765255 | 52765256 | **failed at load**, 96 cancelled |
| MinerU2.5-Pro-2605 1.2B | `opendatalab/MinerU2.5-Pro-2605-1.2B` (`08aaea84`) | 52765258 | 52765260 | **failed at load**, 96 cancelled |

- **The two failures** are one cause. vLLM 0.31 picks its new (v2) GPU model runner when `VLLM_USE_V2_MODEL_RUNNER`
  is unset, and that runner refuses a v1 logits processor class at engine load: `NGramPerReqLogitsProcessor is not a
  subclass of vllm.v1.worker.gpu.sample.logits_processor.LogitsProcessor` (DeepSeek's recipe processor), and the same
  for mineru-vl-utils 2.0.9's `VllmV1NoRepeatNGramLogitsProcessor`. Both died within a minute, before the pilot read a
  page. The kit now sets `VLLM_USE_V2_MODEL_RUNNER=0` for any route with such a processor (vLLM 0.31's `envs.py`: set
  to 0 it is False, the v1 runner) and records it in the settings; the three-page pilot gate will show at once if that
  runner is gone too. Their rerun is a new small pack, `W46.ocr-family-coverage-rerun`.
- **CHURRO-3B's 895 row** joins its 455 Sherlock readings to the FarmShare 440 (churro-1855420, its XML reduced by the
  same `churro_text`). Its pilot read one page of the 440 (`ocrd__aepinus_bekentnis_1548…_0007`); that page keeps its
  FarmShare reading, as the 440 row always had it. The two runs differ in hardware and vLLM version, not in prompt,
  preset or token cap.
- No page raised an error. A cap (8,192 tokens reached) or an empty reply scores 0 strict.

## Reading accuracy

NES %, failed pages as 0 (strict) and on each reader's own answered pages. The 96 are the 99 owner pages without the
three agreement letters; the bench headline sets p081 apart. Incumbents are the bench's rows.

| Set | Reader | Answered / n | Strict NES | NES answered | Caps |
|---|---|---:|---:|---:|---:|
| owner96 | olmOCR-2 7B (Sherlock) | 96/96 | 92.45 | 92.45 | 0 |
| owner96 | Chandra-2 (Sherlock) | 96/96 | 92.32 | 92.32 | 0 |
| owner96 | dots.ocr (Sherlock) | 95/96 | 90.52 | 91.5 | 3 (of 99) |
| owner96 | CHURRO-3B (FarmShare, 2026-10-18) | 94/96 | 89.09 | 91.07 | 2 |
| owner96 | qwen3.6-27b | 95/96 | 94.35 | 95.34 | |
| owner96 | lightonocr3-4b | 96/96 | 89.43 | 89.43 | |
| public895 | CHURRO-3B (455 Sherlock + 440 FarmShare) | 767/895 | 67.80 | 79.12 | 128 failed |
| public895 | Chandra-2 (Sherlock) | 771/895 | 60.73 | 70.50 | 123 |
| public895 | olmOCR-2 7B (Sherlock) | 693/895 | 53.45 | 69.04 | 182 |
| public895 | dots.ocr (Sherlock) | 715/895 | 52.72 | 65.99 | 174 |
| public895 | qwen3.6-27b | 798/895 | 63.26 | 70.95 | |
| public895 | lightonocr3-4b | 810/895 | 62.88 | 69.48 | |

On the 96 by kind (strict): olmOCR-2 typewritten 95.07, printed 91.70, handwritten 88.38; Chandra-2 94.30, 91.88,
89.48; dots.ocr 95.72, 87.69, 82.46. The kind leaders are hosted routes (typewritten 98.8, printed 96.3, handwritten
95.8); among cluster routes Qwen3.5 27B leads (97.61 typewritten, 95.13 printed). None of the three leads a kind.

The 895 by stratum (strict NES, 80 pages a stratum, L9 15, N 40):

| Reader | L1 | L2 | L3 | L4 | L5 | L6 | L7 | L8 | L9 | N1 | N2 | N3 | N4 | N5 | N6 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| CHURRO-3B | 83.2 | 65.7 | 94.3 | 52.4 | 62.8 | 69.4 | 53.9 | 92.6 | 40.2 | 69.2 | 3.3 | 84.7 | 57.9 | 46.2 | **92.0** |
| Chandra-2 | 85.9 | 72.5 | 94.2 | 59.3 | 54.2 | 34.9 | 38.2 | 86.0 | 63.8 | 54.0 | 10.6 | 51.2 | 36.0 | 65.5 | 67.4 |
| olmOCR-2 7B | 87.9 | 74.3 | 93.8 | 60.6 | 45.4 | 34.4 | 18.0 | 87.2 | 7.9 | 29.5 | 6.3 | 16.6 | 2.5 | 55.6 | 79.2 |
| dots.ocr | 76.2 | 65.3 | 93.7 | 60.6 | 46.9 | 24.2 | 18.7 | 87.4 | 57.4 | 29.5 | 8.7 | 16.3 | 13.1 | 79.3 | 64.8 |
| qwen3.6-27b | 88.4 | 73.5 | 96.0 | 69.3 | 50.5 | 46.3 | 34.1 | 86.2 | 93.6 | 43.6 | 17.1 | 41.4 | 45.8 | 80.7 | 63.3 |
| xiaomi-ocr-0 | 85.3 | 76.1 | 93.1 | 52.2 | 58.1 | 47.1 | 43.9 | 88.6 | 95.2 | 31.4 | 27.1 | 39.7 | 11.1 | 79.7 | 78.7 |

CHURRO's L5-L8, N1, N3 and N4 are its FarmShare readings, unchanged. Full 440/455 subsets and every stratum figure:
`family-coverage-20261126.csv`; per-page scores: `-pages.csv` and `../ocr-scorers-pages.csv`.

## Paired differences

New reader minus incumbent, NES points, 95% bootstrap interval (`ocr_new_open_paired.py`, `../new-open-paired.json`).
Under the tie rule (owner, 2026-11-24) a gap under 0.5 points is a tie and the interval makes none.

| Set | Reader | Against | Strict | Both answered | n both |
|---|---|---|---:|---:|---:|
| owner96 | olmOCR-2 7B | qwen3.6-27b | −1.90 (−4.48 to +0.84) | −2.79 (−4.97 to −1.01) | 95 |
| owner96 | olmOCR-2 7B | lightonocr3-4b | +3.02 (+0.41 to +5.93) | +3.02 (+0.41 to +5.93) | 96 |
| owner96 | Chandra-2 | qwen3.6-27b | −2.03 (−5.08 to +1.09) | −3.06 (−5.66 to −1.01) | 95 |
| owner96 | Chandra-2 | lightonocr3-4b | +2.89 (+0.21 to +5.75) | +2.89 (+0.21 to +5.75) | 96 |
| owner96 | dots.ocr | qwen3.6-27b | −3.83 (−6.91 to −0.82) | −3.88 (−5.76 to −2.23) | 94 |
| owner96 | dots.ocr | lightonocr3-4b | +1.09 (−2.20 to +4.39) | +1.80 (−1.03 to +4.93) | 95 |
| public895 | CHURRO-3B | qwen3.6-27b | +4.54 (+2.50 to +6.58) | +7.70 (+6.38 to +8.99) | 707 |
| public895 | CHURRO-3B | lightonocr3-4b | +4.92 (+3.06 to +6.71) | +8.34 (+7.23 to +9.48) | 726 |
| public895 | Chandra-2 | qwen3.6-27b | −2.53 (−4.11 to −0.93) | −1.06 (−2.07 to −0.10) | 716 |
| public895 | Chandra-2 | lightonocr3-4b | −2.15 (−3.58 to −0.72) | +0.24 (−0.75 to +1.18) | 731 |
| public895 | olmOCR-2 7B | qwen3.6-27b | −9.81 (−11.54 to −8.12) | −3.59 (−4.57 to −2.61) | 656 |
| public895 | dots.ocr | qwen3.6-27b | −10.54 (−12.14 to −8.97) | −6.71 (−7.77 to −5.67) | 670 |

The pick questions, strict, per stratum (n 80, N6 40):

- **N6 (Devanagari print):** CHURRO-3B − Xiaomi-OCR-0 +13.30 (+11.72 to +14.98); − Infinity-Parser2-Pro
  +13.71 (+10.17 to +17.52). Chandra-2 − Xiaomi −11.29. The full-set measured runner-up is olmOCR-2 7B.
- **English hands:** CHURRO-3B − Qwen3.6 27B L1 −5.16 (−8.84 to −2.16), L2 −7.88 (−14.39 to −1.94), L3 −1.69; −
  Infinity L1 −8.91. Chandra-2 − Infinity L1 −6.24, L2 −7.56. Infinity-Parser2-Pro stays the L1-L3 cluster pick.
- **Forms (L4):** best new reader olmOCR-2 and dots.ocr at 60.6; Chandra-2 − Qwen3.5 27B (the pick) −10.70 (−17.74 to
  −4.08). No change.
- **Newspapers (L9), N2, N5:** every new reader trails the pick by 13 points or more.

### N6 after excluding CHURRO-DS test-image matches

Strict normalized edit similarity (NES, 0–100). Scores average every page in each column, with failed replies
scored zero. The measured ranks compare routes with a score record on every page.

| Route | All 40 Naval Kishore Press pages | 32 pages without a test-image match |
|---|---:|---:|
| CHURRO-3B | **91.97** | **92.91** |
| olmOCR-2 7B (measured runner-up on 40) | 79.25 | 79.53 |
| Xiaomi-OCR-0 (next Settings candidate on 40) | 78.67 | 79.65 |
| Infinity-Parser2-Pro (measured runner-up on 32) | 78.26 | 81.19 |

Join the eight N6 entries in [the hash results](churro-overlap.json) to the
[public per-page scores](../ocr-scorers-pages.csv) using the corpus runner's page-key format
(`devanagari__` plus the benchmark page ID with slashes replaced by underscores). The hash comparison found
24 of 895 images in the 1,170-page CHURRO-DS test split (20 exact byte matches and four perceptual matches).
The 32-page comparison still samples the same collection. Source sharing and individual training membership
are separate questions. The hashes establish image matches to the published test split only. For example, the
CHURRO-DS test split lists Bentham and the benchmark includes 20 Bentham images, but none of those 20 matched.

## Speed

One Sherlock card per job, 48 or 80 GB, type not recorded. Collector seconds are the pilot plus the full pass, batches
of 16; model load is beside it and Slurm start-up is not counted. A page's own seconds are its batch's wall time, so
they are not a one-page latency.

| Set | Reader | Collector s | Load s | Pages/hour/GPU | Slurm elapsed |
|---|---|---:|---:|---:|---:|
| public895 | olmOCR-2 7B | 3,900 | 131 | 826 | 1:07:44 |
| public895 | Chandra-2 | 3,801 | 178 | 848 | 1:06:43 |
| public895 | dots.ocr | 2,891 | 116 | 1,115 | 0:50:24 |
| public895 (its 455) | CHURRO-3B | 2,122 | 96 | 774 | 0:37:15 |
| owner99 | olmOCR-2 7B | 73 | 129 | 4,909 | 0:03:52 |
| owner99 | Chandra-2 | 64 | 139 | 5,534 | 0:03:37 |
| owner99 | dots.ocr | 256 | 101 | 1,391 | 0:06:11 |

The 895's capped pages run to 8,192 tokens and dominate its time; the 96 has almost none. The batch used 3.94
GPU-hours (Slurm elapsed, the two failed loads included) and 10 CPU minutes, against the preparation's 9 expected and
40 reserved.

## Measurement card

- **Truth:** frozen public transcriptions on the 895 (not owner-checked); on the 96 the adjudicated panel truth with
  the owner's corrected hand sheet, drafted by Claude Opus 5.5 and Gemini 3.8 Flash. None of the four readers or its
  family drafted it. CHURRO-DS used Gemini 2.5 Pro to suggest corrections to its own transcriptions. The N6
  benchmark truth is the Naval Kishore Press collection's published ALTO/PAGE transcriptions
  (`src_devanagari.py`). The image matches give no evidence about who wrote either transcription.
- **Selection:** the same frozen 895 and 96 every open reader read; no selection by a tested reader or by ABBYY text.
  The readers were chosen by family before any read a page (owner, 2026-11-17).
- **Comparison:** each family's card route and prompt, reduced to text by its own format, greedy, 8,192 new tokens,
  the same image bytes (sha256 checked per page on the 96). Settings that differ from a card (temperature 0 where
  olmOCR's pipeline samples at 0.1 with retries; a 8,192 cap where dots.ocr allows 24,000) are kept for comparability
  and listed in the kit. Route comparison, not a model comparison under one prompt.
- **Noise:** n 895 (40-80 a stratum) and 96, seeded paired 95% bootstrap intervals, one greedy reading each; the
  practical floor of 0.5 points is the tie rule. CHURRO's N6 lead over Xiaomi is more than 26 times that floor.
  The 32-page scores are descriptive means.
- **Scope:** whole-page transcription only. dots.ocr's layout boxes are saved (`boxes` in each record) and not
  scored. CHURRO-3B weights carry the Qwen research licence and CHURRO-DS is for research use only.
  N6 measures one collection, and specific image membership in training is unknown. DeepSeek-OCR-2 and
  MinerU2.5-Pro results are below. Mac performance and table-cell reading (`W46.ocr-cells-l4-more`) remain open.

## Completed rerun

DeepSeek-OCR-2 completed in private Colab on November 29. MinerU2.5-Pro completed on Sherlock on November 27.
Both were rescored locally. Strict normalized edit similarity (NES) gives an empty or capped reply zero.
Answered NES averages only usable text.

| Reader and input | Answered | Strict NES | Answered NES | Empty / capped |
|---|---:|---:|---:|---:|
| MinerU2.5-Pro, 96 owner photos | 96/96 | 90.43 | 90.43 | 0 / 0 |
| DeepSeek-OCR-2, 96 owner photos | 95/96 | 83.02 | 83.89 | 0 / 1 |
| MinerU2.5-Pro, 895 whole public pages | 835/895 | 51.73 | 55.44 | 60 / 0 |
| DeepSeek-OCR-2, 895 public pages with Processor newspaper layout | 856/895 | 40.21 | 42.04 | 0 / 39 |
| MinerU2.5-Pro, 880 public pages excluding newspapers | 820/880 | 50.96 | 54.69 | 60 / 0 |
| DeepSeek-OCR-2, 880 whole public pages excluding newspapers | 841/880 | 39.64 | 41.48 | 0 / 39 |

On the owner photos, MinerU scored 96.18 on typescript, 90.75 on print and 75.47 on handwriting.
DeepSeek scored 94.49, 78.71 and 58.52. On the full panel, MinerU trailed Qwen3.6 27B by 3.92 points
(95% interval −7.07 to −0.59) and the FarmShare Qwen3.5 27B by 4.93 (−7.50 to −2.51).
DeepSeek trailed Qwen3.6 27B by 11.33 (−15.75 to −6.94). MinerU's 60 public blanks completed the GPU
call. The layout stage returned only image-category blocks, which the family text route omits.
DeepSeek's capped outputs were partial transcriptions and were scored zero.

**Chinese print (N5).** MinerU scored 91.12 on all 40 pages. It leads the measured routes on this set, up
8.83 points over the prior cluster leader Ling3 Flash VL (95% interval +3.02 to +15.13) and 7.12 over
Gemini 3.7 Flash (+3.03 to +11.70). CHURRO remains the measured leader on Devanagari print (N6).

**Whole-page newspaper inputs (L9).** MinerU's own layout and reading routine scored 96.80 on 15/15.
It is the highest measured open whole-page route on these pages, 0.96 points above FarmShare Qwen3.5
27B (−1.26 to +3.73) and 0.01 below Gemini 3.7 Flash (−2.62 to +2.30). This sample is small and 14
pages come from the same source. These are benchmark rankings. The app's newspaper and reading settings
were outside this rerun.

### Newspapers on the Processor crop plan

All three readers received the same 948 ordered region images on 14 newspapers, including outside-line
crops, and the same full image for the one page where the app fell back to whole-page reading.
Each capped crop makes its assembled page incomplete. Prior reports also show scores for the text
that was delivered, including partial assemblies. Those figures used a different rule for capped pages.

| Reader | Complete / 15 | Strict on all 15 | Strict on 14 region-routed pages | Whole-page fallback strict |
|---|---:|---:|---:|---:|
| DeepSeek-OCR-2 | 15/15 | 73.10 | 75.74 | 36.20 |
| PaddleOCR-VL 1.6 BF16 | 11/15 | 61.65 | 66.06 | 0.00 (capped) |
| OvisOCR3 BF16 | 11/15 | 54.01 | 57.59 | 3.95 |

Across the same 15 pages, DeepSeek led PaddleOCR by 11.45 strict points (95% paired interval
−4.57 to +30.99) and OvisOCR3 by 19.09 (−1.10 to +41.49). These intervals reflect how much the
small sample and its capped pages affect the differences. The earlier delivered scores were 76.67
for PaddleOCR and 70.16 for OvisOCR3. A complete DeepSeek assembly has the same strict and delivered score.

### Runtime and settings

- MinerU used the pinned `08aaea84` checkpoint, mineru-vl-utils 2.0.9 and vLLM 0.31's v1 GPU runner.
  It first detected layout on the full JPEG, then read the blocks with the client's native prompts.
  The engine context was 8,192 tokens. The client surfaces a truncated block as an error and its
  successful records do not carry per-block token counts. Public Slurm job 53897393 took 9m 25s
  (438.5 s collecting, 108.0 s loading). Job 53897414 took 3m 12s for the 99 owner inputs
  (57.2 s collecting, 113.3 s loading). Three agreement letters were outside the 96 accuracy pages.
- DeepSeek used the pinned `aaa02f38` checkpoint with vLLM 0.31's v1 runner, the `Free OCR.` prompt,
  greedy decoding, an 8,192-token output cap, 30-token n-grams and a 256-token repetition window.
  Its Sherlock retry got past the runner error, then failed on a Triton compilation error. The Colab
  run used the corrected Triton setting. After a 76.18 s load, Colab recorded 327.79 s for the owner
  set and 5,027.60 s for the 880. In the newspaper session it recorded 60.96 s loading, 439.97 s reading
  regions and 38.24 s for the single fallback. Timings use different machines and concurrency.
  Local reconciliation used no additional GPU time or paid API calls.

### Measurement card for the rerun

- **Truth** uses the same frozen public transcriptions and the same owner-adjudicated panel as above.
  Claude Opus 5.5 and Gemini 3.8 Flash, neither of them a rerun model, drafted the owner truth. The
  95-page bench headline sets aside the owner's uncorrectable reference.
- **Selection** includes all 895 public and 96 owner pages. Neither OCR reader nor ABBYY selected them.
- **Comparison** verifies whole-image hashes against the original launch manifests and the three
  newspaper archives against each other, in region order. The public 895 DeepSeek figure combines
  the two input routes listed above. MinerU and the 880-page DeepSeek arm use full JPEGs.
- **Noise** uses 2,000 seeded resamples of paired page differences. The practical tie floor is 0.5 NES
  points. The 15 newspapers and 40 Chinese-print pages represent their frozen collections.
- **Scope** is text transcription on these inputs. Mac speed, table-cell fidelity, and deployment
  settings were outside the run. Images, truth text, and raw outputs remain private.

[Aggregate data and per-stratum figures](family-coverage-rerun-20261130.json).
To reproduce from the artifact directory using the shared scorer environment and heavy-work lock:

```sh
python3 ops/autonomous/heavy-run.py run -- \
  "$HOME/Library/Caches/ArchiveSuiteRehearsal/torch-env/bin/python" \
  ArchiveProcessor/scripts/segbench/ocr_family_rerun_report.py \
  "$AGENT_STATE/artifacts" /tmp/family-coverage-rerun.json
```

## Reproduce the original batch

From `ArchiveProcessor/scripts/segbench/corpus`, with `SH=~/Library/Caches/ArchiveSuiteRehearsal/sherlock-results`
and `RC="~/Claude/Long term storage/FarmShare-20261019/recovery"`; scorer environment rapidfuzz, sacrebleu==2.5.1,
regex, numpy; every command under `python3 ops/autonomous/heavy-run.py run --`. `family-sacct.txt` is the artifact's
sacct.tsv as `JobID|JobName|State|Elapsed|AllocTRES`. `churro-3b-joined/` holds the 455's records plus the FarmShare
440's with `raw` reduced by `farmshare_results.churro_text` (the 440's copy of the pilot page wins).

```
farmshare_expanded_report.py --manifest "$RC/manifest-895.jsonl" --base "$RC/manifest-440.jsonl" \
  --name family-coverage-20261126 --out ../../../segbench-results/bench-corpus \
  --route "olmocr-2-7b=$SH/family-895/olmocr-2-7b-fp8/results/ocr/olmocr-2-7b-fp8:native" \
  --route "chandra-ocr-2=$SH/family-895/chandra-ocr-2/results/ocr/chandra-ocr-2:native" \
  --route "dots-ocr=$SH/family-895/dots-ocr/results/ocr/dots-ocr:native" \
  --route "churro-3b=$SH/family-895/churro-3b-joined:native"
farmshare_truth96.py --out ../../../segbench-results/farmshare/truth --sacct "$SH/family-sacct.txt" \
  --route "olmocr-2-7b=$SH/family-96/olmocr-2-7b-fp8:native" --route "chandra-ocr-2=$SH/family-96/chandra-ocr-2:native" \
  --route "dots-ocr=$SH/family-96/dots-ocr:native"
```

Then from `..`: `ocr_rescore.py --merge <route> --merge-set owner96|public895` for each route, `ocr_new_open_paired.py`,
`ocr_pages_export.py`, and from the repository root `python3 ArchiveOCRBench/build.py`. No inference is needed.
