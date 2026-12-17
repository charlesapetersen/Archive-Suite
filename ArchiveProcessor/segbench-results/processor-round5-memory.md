# Processor on an 18 GB M3 Pro, 15 December 2026

Grouping local requests by model saved **4 minutes 16 seconds in tagging** on 50 scans. Each run made the same 52 managed calls during tagging. Model loads fell from 42 to 9. The largest process was still the model worker, at about 10.15 GB decimal (9.45 GiB, under `LocalModelSupervisor.memoryCeilingGB`'s 10.0 GiB / 10.74 GB decimal ceiling). The Mac paged during both runs.

## Matched runs

| Measure | Before | Grouped requests |
| --- | ---: | ---: |
| Elapsed time for 50 scans | 48m 01s | 43m 49s |
| Tagging time for 17 segments | 16m 05s | 11m 49s |
| Model loads during tagging | 42 | 9 |
| Peak app footprint | 855 MB | 844 MB |
| Peak worker footprint | 10,144 MB | 10,146 MB |

Each run used the same windowless driver. It bypassed the optional Gemma label reader in both runs. See the separate run below for the cost of that stage.

| Stage | Managed calls in each run | Seconds before → after | App MB before → after | Worker MB before → after |
| --- | --- | ---: | ---: | ---: |
| Orientation | 0 | included in reading → 7.35 | included → 681 | included → 0 |
| Reading | 51 LightOnOCR-3 4B | 1447.76 → 1454.95 | 855 → 844 | 7813 → 7890 |
| Label checks | 0 | 4.90 → 1.63 | 364 → 371 | 6159 → 5895 |
| Boundaries | 18 Qwen3.5 2B | 294.12 → 288.02 | 196 → 352 | 6070 → 5844 |
| Writing PDFs | 0 | 167.97 → 166.09 | 749 → 731 | 3863 → 3645 |
| Tagging | 26 LightOnOCR-3 4B, 13 Qwen3-VL 8B, 13 Qwen3.5 4B | 965.07 → 709.33 | 435 → 476 | 10144 → 10146 |

Grouping cut tagging time by 26.5%, from 56.8 to 41.7 seconds per segment. Thirteen of the 17 segments received both specialist calls. The reader loaded 16 times during tagging before the change and three times afterwards. Each specialist dropped from 13 loads to three. The other 26 calls work on separate metadata tasks. Combining their prompts would change what we ask the model to do. No reading speed gain was evident.

All 50 output PDFs in each run had an image on the first page and extractable text on the second. All 50 catalogue files matched after removing generated identifiers and revision fields. Page statuses, classifications and rotation decisions matched. Both runs recorded zero tagging failures. **Five pages failed OCR in both runs.** Four sparse folder tabs returned empty readings, including three photographed upside down. A sideways index with dot leaders reached the generation cap. The files matched the five reported examples by digest. A text page can contain a failure message. These are still failures. Rotation, fallback and backend differences are tracked under `W50.beta2-proc-r5-local-pipeline-parity`.

## Memory observations

The windowless tests did not reproduce the reported 1,940 MB app peak or 862 MB in 33 large allocations. They cannot establish how much memory an open review window retains. At roughly ten-second intervals the highest observed charges for large allocations fell from 142.4 to 124.2 MB, small allocations from 348.9 to 338.6 MB and shared image surfaces from 142.3 to 123.1 MB. The charged neural allocation row was zero where reported. Other uncharged memory appeared in that category. This cannot establish that the system unloaded Vision.

| Approximate stage | Large allocations MB before → after | Shared surfaces MB before → after |
| --- | ---: | ---: |
| Orientation and reading | 142.4 → 124.2 | 142.3 → 123.1 |
| Boundaries | 50.1 → 93.4 | 32.7 → 33.8 |
| Writing PDFs | 103.0 → 122.4 | 93.9 → 73.7 |
| Tagging | 46.3 → 87.8 | 43.5 → 46.9 |

The external samples are grouped by approximate cumulative stage times. The skipped label stage was shorter than the sampling interval. Some stages retained more memory after the change. Do not sum the maxima.

Peak system swap in use was 7,802 → 7,096 MiB. During approximately the tagging interval, the Mac read 2.08 → 4.68 GB from swap and wrote 2.91 → 5.39 GB to swap (16 KiB pages). Other processes also used the Mac. These counters show active paging and provide no evidence of a reduction in paging attributable to Processor. The 8B model still needs substantial working memory.

## Run with the label reader enabled

The full run took **53m 29s**. Gemma 3 12B made **45 calls in 623.61 seconds**, 13.86 seconds per successful page. It skipped all five failed readings, including the four folder tabs. The largest worker footprint in this stage was 9,573 MB decimal (8.92 GiB). The model loaded once. This is a per-page cost even on pages that turn out to be ordinary documents.

| Stage | Calls | Seconds | App MB | Worker MB | Loads |
| --- | --- | ---: | ---: | ---: | ---: |
| Orientation | 50 checks | 6.93 | 778 | 0 | 0 |
| Reading | 51 reader and 45 system checks | 1498.90 | 740 | 7885 | 1 |
| Label detection | 45 Gemma | 623.61 | 339 | 9573 | 1 |
| Naming collections | 4 reader | 10.51 | 261 | 8446 | 1 |
| Boundaries | 18 segmenter | 293.85 | 195 | 5779 | 1 |
| Writing PDFs | 0 | 173.47 | 744 | 3642 | 0 |
| Tagging | 18 reader, 9 image and 9 text | 600.10 | 446 | 10012 | 9 |
| Reading saved labels | 0 | 0.01 | 744 | 3553 | 0 |

Processor organized three collections, tagged 18 segments and recorded zero tagging failures. All 50 PDFs had an image, a text page and a readable catalogue companion. The same five pages failed OCR. Rotation decisions matched. The number of segments and field calls changed with the label decisions, so this run cannot establish a change in tagging speed.

The external model store became unavailable during three attempts. The completed measurement used a diagnostic build pointing only the model store at temporary internal copies of the same five installed revisions. The copies were removed afterwards. The production storage selection is unchanged. The first minutes overlapped a PDF contract test. Peak system swap in use was 7,093 MiB. External samples peaked at 128.1 MB for large app allocations and 122.8 MB for shared surfaces.

## How to repeat the measurement

Use a Debug build on an 18 GB Apple silicon Mac with the pinned reader, segmenter, label reader and both field models installed. Keep the Mac heavy-work lock for the entire run. Use 50–100 local copies with numeric filenames, including sparse labels, dense text and a sideways index. Keep source files, generated documents, logs and prompts private. Give each run an empty output directory and separate state and backup directories. The Debug Process Files driver accepts these settings in the windowless launch environment.

```sh
ARCHIVEPROC_HEADLESS=1 ARCHIVEPROC_WINDOWLESS_SMOKE=1 PROCESSFILES_TESTMODE=1 \
PROCESSFILES_TEST_STATE="$scratch/out/.processor-state" ARCHIVEPROC_TEST_BACKUP_ROOT="$scratch/backup" \
PROCESSFILES_TESTIN="$scratch/in" PROCESSFILES_TESTOUT="$scratch/out" PROCESSFILES_TESTKEY=local \
PROCESSFILES_MAXIMAGES=50 PROCESSFILES_TAGGING=automatic PROCESSFILES_COLLSEG=1 \
PROCESSFILES_SEGAPPROACH=local PROCESSFILES_ROTATION=agreement \
PROCESSFILES_MANAGED_READER=prithivMLmods/LightOnOCR-3-4B-MLX/8bit \
"$binary"
```

Add `PROCESSFILES_PROFILE_LABELS=1` for the full run with installed Gemma weights. The managed driver disables escalation and accepts review proposals. Wait for `TEST_DONE.txt`, stop the owned child and inspect the per-run manifest, gate record, `stages.txt` and `workers.txt`. Check failures individually before reporting throughput. A finished pipeline can still have unread pages. The `s/input` column divides each stage by the original input count, including failed pages. The regular app logs one summary per observed stage on exit, stores the rows on completed history entries and includes them in the optional run log. Resuming starts a new clock.

Physical footprint uses current process usage sampled at 250 ms intervals and transitions. MB are decimal (10^6 bytes); `LocalModelSupervisor.memoryCeilingGB` (10.0) and Apple RAM sizes use binary GiB (2^30 bytes; 10.0 GiB = 10,737 MB decimal). Brief spikes can escape sampling. Repeated visits to a stage accumulate elapsed seconds, calls and worker loads, retaining the maximum footprint of each process independently. The peaks can occur at different times. Managed calls identify the installed model. External POSTs use a generic route label to avoid publishing user-defined endpoints or model IDs. Counts include retries and local operations, so they are unsuitable for billing. Separately sample `footprint -p PID -f bytes` and system swap every ten seconds. Check swap-in and swap-out deltas with `vm_stat` to distinguish allocated swap from active paging.

## Memory and scheduling decisions

* Drain autoreleased image, recognition and PDF objects inside their work queues. Decode model thumbnails near the requested dimensions before rotation. PDF and archival export resolution stays unchanged. Cache a rotation decision and source identity, then release the orientation classifier and return unused allocator pages before loading the managed reader. A changed file is checked again. Later quality checks can still use system recognition. Framework caches and memory held by the operating system may remain resident.
* The pinned mlx-vlm 0.7.4 generation path builds a fresh attention cache for each request. The worker passes no reusable prompt cache. Release the request payload after decoding, limit reusable MLX allocations to 128 MiB and clear them after the generation frame returns, including a disconnected stream. This limit leaves live weights, images and the current context intact. Reducing the output cap could silently lose the end of a long page.
* Keep the measured 8-bit 4B reader and the 4-bit field models. Parameter count and precision both matter. The installed reader download is about 5.2 GB and the 8B image model about 5.8 GB. Neither number includes the working space for inference. A lower-precision reader would need a separate quality comparison.
* The [299-document field benchmark](item-fields-score.md#the-models-that-run-on-the-mac-w47wh-item-fields-mac) measured 15.52 s median and 9.01 GB peak for 8B with images versus 5.03 s and 4.76 GB for 4B with text. Among the drawn pairs, the image route got 105 of 120 filled titles right versus 55 of 102 for text. Text got 21 of 23 publication dates right versus 6 of 10 for images. These are different sets of filled fields. Keeping both specialists preserves field ownership. Each block of up to eight segments makes one pass per specialist over the eligible documents. Save each complete answer as it arrives. On interruption the incomplete answers in the current group may need recomputing.
* Only newly created, regenerable staging directories receive the backup exclusion on supporting filesystems. Final files inherit their destination's backup policy. Recovery journals, working catalogue exports, original media and user folders remain eligible. No backup service is stopped.

## Measurement card

* **Truth.** This measures execution, memory and output agreement. There was no transcription scoring or model-authored ground truth. The owner reported the original interactive symptoms.
* **Selection.** Fifty real archival scans in a private scratch copy of the reported batch, in fixed numeric order. No filtering by reader success. The public and owner accuracy benchmarks do not measure this workflow.
* **Comparison.** Debug builds on the same M3 Pro. The first optimized run and the comparison build used the same base (`6df314b5a`), inputs and automatic settings. The comparison build had the driver and recorder instrumentation only. It counted managed model requests. The updated recorder also counts system operations separately. The matched pair used an earlier version of the recorder before the addition of the per-input column. A later build exercised the installed Gemma route separately. All local model runs cost $0.
* **Noise.** One run per configuration, optimized first. Other workloads and cache state varied. An overlapping launch stopped early in the baseline reading stage. There are no paired intervals or measured rerun floor for these whole-run numbers. Small differences in peak memory and stage time are inconclusive.
* **Scope.** This tests the local route with automatic acceptance of review prompts. Interactive review, different machines, cloud readers and accuracy changes need their own evidence. The fast box and folder detector is a separate item, `W50.beta2-proc-r5-fast-box-folder-detector`.
