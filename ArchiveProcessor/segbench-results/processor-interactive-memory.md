# Processor memory follow-up: review windows and the tagging worker, 16–17 December 2026

`W50.beta2-proc-r5-interactive-memory-followup`, after the Round 5 audit ([processor-round5-memory.md](processor-round5-memory.md)).
Measured on the 18 GB M3 Pro (worker) and in the Tart VM (review windows). Figures in decimal MB unless marked GiB.

## Review windows (the 1.94 GB interactive peak)

The owner's 33 `Malloc Large` regions of about 26 MB each match a 2448 × 3264 scan decoded at the 3000 px review
cap (27.0 MB). Only `ZoomableImageView`'s default and the Segment & Tag Quick Look ask for 3000 px, and both show one
scan at a time. No Processor view keeps an image cache, and every thumbnail grid uses 160–320 px.

`ScanMemoryUITests` (Debug-only `-APUITestScanMemory`) steps one review window through 40 synthetic 2448 × 3264
scans, half of them turned, in the VM and reads the app's footprint. One run each, peak MB before and after
the thumbnail fix (`ArchiveThumbnail.loadImageThumbnail` had kept a PNG re-encoding beside a lazily decoded
bitmap, about 7.6 MB extra per 3000 px scan; it now hands back the decoded bitmap):

| Window | Before | After |
|---|---:|---:|
| Segment & Tag | 280 | 217 |
| Label confirmation | 277 | 248 |
| Manual tagging review | 187 | 175 |
| Document review | 107 | 104 |

No window kept scans it had already passed, before or after. The 1.94 GB peak was not reproduced. The owner's
session also had OCR running (109 MB Neural Engine). OCR decodes up to `activeProcessorCount − 2` pages at
once, at full size (2448 × 3264 is 32 MB), which is not the 26 MB size and does not come to 33.

## Tagging worker (the ~10 GB peak)

`scripts/segbench/worker_peak.py` starts the app's own `LocalModelWorker.py` with the app's installed runtime
(mlx-vlm 0.7.4, MLX 0.32.4) and Qwen3-VL 8B 4-bit (revision `defcdea7`). It sends one item-field request of N
synthetic 960 × 1280 page JPEGs (the app's 1280 px long edge) with a marked-text prompt of about 260 words a
page, and reads the worker's `ri_lifetime_max_phys_footprint`, the figure `StageMetrics` records. Each row is a
fresh worker run through the heavy lock. Weights alone load at 6,077 MB.

| Pages | Variant | Peak MB (GiB) | MLX peak in vision / after | Request s |
|---:|---|---:|---|---:|
| 1 | as shipped | 7,431 (6.92) | | 13.8 |
| 4 | as shipped | 8,624 (8.03) | | 72.5 (hit 1,024 tokens) |
| 4 | as shipped, 256 tokens | 8,626 (8.03) | 7,353 / 7,697 | 37.4 |
| 4 | KV cache 8-bit (from token 5,000) | 8,647 (8.05) | 7,353 / 7,697 | 36.6 |
| 4 | KV cache 8-bit from token 0 | 9,273 (8.64) | 7,353 / 8,355 | 38.5 |
| 10 | as shipped | 10,588 (9.86) | | 83.7 |
| 10 | as shipped (probe) | 10,179 (9.48) | 8,959 / — | 81.4 |
| 10 | prefill step 512 | 10,410 (9.69) | | 83.3 |
| 10 | prefill step 512 (probe) | 9,967 (9.28) | 8,959 / 9,262 | 1,160 (Mac under load) |
| 10 | vision one image at a time | 9,802 (9.13) | 7,568 / — | 80.9 |
| 10 | vision one image at a time (repeat) | 10,117 (9.42) | 7,557 / 9,333 | 81.3 |
| 10 | vision one at a time + prefill 512 | 10,233 (9.53) | 7,568 / 9,262 | 82.9 |
| 10 | KV cache 8-bit, either start | stopped by the heavy lock over 10.8 GB (11.0 and 11.4 GB) | | |

What this shows:

- The peak grows by roughly 0.35–0.4 GB a page, from 7.4 GB at one page to 10.2–10.6 GB at the app's ten-page
  cap (about 15,500 tokens, 1,200 of them per page). The ten-page request reproduces Round 5's 10,146 MB.
- With all ten pages encoded at once, the vision encoder's MLX peak is 8,959 MB. Encoding one image at a time
  lowers it to about 7,560 MB. The language prefill that follows still reaches 9,260–9,330 MB: its attention
  cache is about 2.3 GB at 15,500 tokens. The worker's total peak is therefore unchanged within the rerun spread
  of about ±0.4 GB, with or without the change.
- The prefill step (mlx-vlm already defaults to 2,048) moves nothing outside that spread.
- This mlx-vlm's 8-bit KV cache raises the peak instead of lowering it. Quantizing during prefill holds both
  copies.
- The worker's cache limit (128 MB) and its `clear_cache` after every request were already in place.

No setting that leaves the request unchanged lowers the ten-page peak. What lowers it is fewer tokens per request:
fewer pages per call or a smaller long edge. Each changes what the model reads, so it needs the item-field
accuracy measured before any default changes (queued: `W52.proc-mac-item-fields-peak-tradeoff`).

## How to repeat the measurement

```bash
PY="$HOME/Library/Application Support/ArchiveProcessor/Local Models/v1/env/bin/python"
python3 ops/autonomous/heavy-run.py run -- "$PY" ArchiveProcessor/scripts/segbench/worker_peak.py --pages 1 4 10
# variants: --prefill-step 512 · --kv-bits 8 [--kv-start 0] · --env W50_PROBE=1 [--env W50_VISION_PER_IMAGE=1]
```

Review windows: `VM_KEEP=1 ONLY_TESTING=ArchiveProcessorUITests/ScanMemoryUITests ops/gui/vm-gui-runner.sh processor xcuitest`.

## Measurement card

- **Truth:** none needed. These are memory and time readings, not accuracy scores. The worker's replies were
  not scored.
- **Selection:** synthetic pages of fixed size, chosen only for their pixel dimensions (the app's 1280 px long
  edge for the worker; the owner's 2448 × 3264 camera size for the review windows). No route or text chose them.
- **Comparison:** same worker script, model revision, runtime, prompt and pages in every row. Only the named
  setting differs. Review-window rows: same scans and steps, before and after one commit.
- **Noise:** one run per row. Two unchanged ten-page runs differ by 409 MB, and swap and other sessions on the
  Mac move the footprint, so treat any gap under about 0.4 GB as a tie. The MLX peaks inside the worker repeat to
  within 11 MB.
- **Scope:** synthetic pages cost the same tokens as real ones at the same size, but replies to them run
  shorter or longer than a real document's. Nothing here measures the accuracy of a smaller request. Review
  windows were measured in the VM at one run each; the owner's own 1.94 GB session was not reproduced.
