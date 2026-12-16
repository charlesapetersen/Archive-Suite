# Setup Wizard processing estimates

The wizard uses time per input photo for a standard Process Files batch. It adds the active software stages and uses the same total to check the time limit. Human review, model downloads, quota resets, provider batch queues and PDF imports are outside this estimate.

## Apple Vision on the reference Mac

On 16 scratch JPEGs, two runs on the 18 GB M3 Pro (6 performance cores, macOS 27.2.1) took **54.61 and 53.90 seconds**, or **3.41 and 3.37 s per input**. Both runs succeeded on all 16 pages, wrote 16 PDFs and 16 catalogue companions, and left one uncertain rotation unturned. The reading stage took 17.04 and 17.05 seconds and included the checked rotation and image preparation. PDF and catalogue output took 37.54 and 36.82 seconds. The remainder was under 0.03 seconds in each profiled run. At the midpoint rate, 2,000 comparable photos are about **1 hour 53 minutes**. The previous 0.19-second figure was a standalone OCR measurement.

The input panel was the [same 16 photos used for the standalone comparison](ocr-time-like-for-like.md), excluding its warm-up. The run used the Debug Process Files driver, standard JPEG sizing, checked rotation, Apple Vision with language-model judgment off, and automatic grouping, dates, tags and collection naming off. The driver ran windowlessly under the Mac heavy-work lock. Its opt-in `PROCESSFILES_PROFILE=1` writes the timed pipeline stages and monotonic total to the scratch run's `stages.txt`. Originals, outputs and logs stay private. The two runs cost $0.

## Automatic stages

The [50-scan LightOnOCR Process Files runs](processor-round5-memory.md) supply the on-device stages. The run with the segmenter, tagging and dating, but without the Gemma label reader, took **43m 49s (52.58 s/input)**. That includes 7.35 s for orientation, 1,454.95 s for reading, 288.02 s for 18 group proposals, 709.33 s for tags, dates and field work on 17 segments, and 166.09 s for PDF output. Five pages failed OCR, and all 50 received PDF output. The run with Gemma label reading and naming took **53m 29s (64.18 s/input)** at a different document count. Gemma and collection naming accounted for 623.61 and 10.51 seconds. The newer label detector can avoid many Gemma calls. The wizard uses the old label pass as a cautious allowance when those weights are in the plan.

The wizard transfers the ratio of app reading time to standalone reading time from LightOnOCR to other downloadable readers. It adds local grouping when the planned weights are available and local metadata by estimated document count (one document per three pages by default). The app changes the pipeline when the chosen models or features change. Download space may enable extra stages or another reader. The accuracy figure belongs to the selected reader and the material mix. The 10, 20 and 32 GB choices are disk space for weights. The separate hardware memory check still determines which readers fit.

Subscription and API times combine the measured local PDF output time with route-table reading, grouping and metadata estimates. The subscription estimate uses the app's two-request CLI limit. Metadata uses the measured gateway dating pace as a proxy, and some grouping estimates have weaker evidence. The remote figures are planning estimates assembled from components, with no full-batch calibration for those services.

## Extrapolating to another Mac

Only the parallel Apple Vision reading component uses a hardware adjustment. Process Files sets its Vision worker count from the Mac's performance cores, so the wizard uses the ratio to the six workers in the reference, bounded to 0.5–2×. It labels that component extrapolated when the worker count differs on Apple silicon. The adjustment approximates changes in parallel capacity. It cannot measure per-core speed, Neural Engine contention or how the OS schedules a particular image.

PDF assembly also runs image and text-layer work and writes files serially, so a CPU multicore score would confound CPU, recognition and storage throughput. MLX alternates image processing and generation, and may page on a memory-constrained Mac. GPU compute scores and memory bandwidth describe different parts of that work. One reference Mac provides no calibration for transferring those scores into useful seconds. Those components retain the measured reference pace. Network time has no Mac speed multiplier. Effects of PDF settings, scan size, document counts, system load and network speed remain uncertain.
