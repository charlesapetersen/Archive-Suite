# Larger document segmenters for the Mac and GPU clusters

Keep the shipped 2B in Processor while the whole-agreement 2B trained on the expanded collections (“strict-all”)
goes through the queued blind evaluation. Defer a 9B fine-tune and a separate 27B fine-tune. The available results
show where review is still needed. They leave open whether more model capacity would reduce that work.

## What the 2B screen leaves to fix

Strict-all trained on 6,785 image windows and grouped 676 of 1,063 resolved pages exactly, up from 607 for
the shipped 2B. The paired collection sensitivity interval for the gain was −2.33 to +9.52 percentage points.
A replay of all five cached arms gives the error overlap below. The strict-all columns are from the existing score.
The shared columns count only gaps every arm got wrong in the same direction.

| Box | Strict-all false splits | Shared false splits | Strict-all missed starts | Shared missed starts |
|---|---:|---:|---:|---:|
| Stanton | 10 | 8 | 3 | 2 |
| RG 165 | 1 | 1 | 0 | 0 |
| Sasha | 12 | 2 | 2 | 1 |
| CREST | 1 | 1 | 4 | 1 |
| Lincoln | 42 | 32 | 1 | 0 |
| Lincoln II | 39 | 26 | 1 | 0 |
| **Total** | **105** | **70** | **11** | **4** |

The two Lincoln boxes account for 81 of the 105 remaining false splits, including 58 that all five arms made.
The earlier Lincoln adaptation with 200 reviewed examples cut false splits from 41 to 10 on the next box of the
same collection, and lost one catalogue start. That establishes that examples can change the error pattern. It
also explains why missed starts belong in the acceptance criteria. On CREST, strict-all lost 11 exactly grouped
pages and missed two more starts than the shipped 2B. Three of its four missed starts were correctly called by
at least one of the other 2B recipes. That gives the blind evaluation a specific regression to investigate.
Different 2B recipes correcting different gaps is evidence of disagreement. The replay looked up what was correct
after scoring and did not test a rule that could pick the right answer in advance.
[Mac screen](seg-general-train.md), [Lincoln continuation](seg-adapt-lora.md).

## 9B on the Mac

Qwen3.5-9B exposes the same `Qwen3_5ForConditionalGeneration` architecture as the 2B. The generic
`train_seg.py train` accepts a model and pinned revision, trains the language attention and feed-forward adapters
with the vision tower frozen, and checkpoints an interrupted one-epoch CUDA run. The `merge` command uses the
adapter's recorded base and revision. The `mac` command accepts `--bits 4` and quantizes the language model through
MLX-VLM. The old Colab pack and result verifier explicitly pin the 2B and four arms, and the Mac screen CLI
explicitly accepts only 8-bit builds. A matched 9B pilot would need a separately sealed 9B run and explicit
scoring support for the 4-bit build, keeping the original 2B verification intact. This is source and model
metadata verification. The complete 9B training, resume and conversion path remains untested.
[9B model card](https://huggingface.co/Qwen/Qwen3.5-9B),
[trainer and converter](../scripts/segbench/institutional-compute/train_seg.py),
[Colab verifier](../scripts/segbench/colab/seg_general_colab.py),
[Mac screen](../scripts/segbench/seg_general_screen.py).

The 9B's base weights are about 19.3 GB in bf16 before activations, optimizer state, and temporary buffers.
An A100 or H100 with 80 GB is a sensible pilot target. The 24 GB L4 leaves little headroom for this trainer's
seven-image windows. Strict-all on the A100 40 GB took 2 h 51 min and about 23.8 included units
(0.66 windows/s, 6.91 GiB peak CUDA allocation). As a sensitivity calculation, if the 9B were twice as slow
or three times as slow at the same unit rate, one full arm would use about 5.7 or 8.6 GPU-hours and 48 or 71
included units before setup, download and restart time. Those multipliers are scenarios and the assigned GPU
and unit rate are variable. A 96-window pilot with a stop and resume mid-epoch would measure windows/s, peak
memory and the allocation's actual unit draw. Estimate full training time as 6,785 divided by measured
windows/s, then add setup and restart overhead. [2B training receipt summary](seg-general-train.md),
[Colab resource limits](https://research.google.com/colaboratory/faq.html).

The published 4-bit 9B weights ran local single-page OCR on the 18 GB M3 Pro with a 7.48 GB MLX peak, a
9,096 MB peak process footprint and 37.6 seconds median per page. The strict-all 2B's eight timed segmentation
warm-up windows used 4.2 GB peak MLX memory and took 16.5 seconds per window. Those are different tasks.
Seven-page segmentation with Processor open could have different memory and latency costs. Earlier matched
compression tests on the 2B and 4B lost two to five points of exact grouping at 4-bit. A 9B comparison needs to
measure that loss directly.
[9B OCR measurements](ocr-mac-local-hw.md#speed-and-memory-qwen35-9b-mlx4),
[earlier Mac segmentation builds](seg-students.md#on-the-mac-w41seg-mac-model).

Revisit the pilot if the blind 2B evaluation finds recurring errors across independent collections where the
boundary evidence is already visible in the seven-page request and a larger-model comparison suggests it can
use that evidence. First compare the existing 2B with a base larger model on the same development requests.
A promising result can justify the 96-window 9B training pilot. Hold images, target labels and strict-all training
recipe fixed. For a full run, compare the original 9B, merged 9B in bf16 and its 4-bit copy on a matched subset to
separate training and compression effects. Confirm the 4-bit result against strict-all and shipped on new
collections. Require a repeatable improvement in exact grouping and less active review time per 1,000 pages,
with missed starts and per-collection regressions checked separately. Verify app-side load time, seconds per
page, memory pressure, swap and failed windows on the 18 GB Mac. One hundred preliminary untimed boundary
decisions, seven uncertain, cannot establish those gains.
[Queued blind evaluation and label pilot](../../SUITE_TODO.md#colab-month--general-segmentation-and-local-document-processing-owner-2026-11-29).

## 27B on a cluster

The Qwen3.5-27B teacher is the most useful first comparator because its historical replies and timing already
exist. On Sasha, the trained 2B answered 89.1% of known gaps correctly, followed by the trained 4B at 80.0% and
the 27B teacher at 67.4%. The 27B made 57 false splits. It did group 96.5% of Deaver's pages exactly in a
development run. On the earlier test boxes, reaching the review targets with its fitted confidence required
flagging every gap. In the Lincoln context run, the 27B's ordinary
request also made 42 false splits. On TABME++, with the same image-and-text requests for each model, the trained
2B grouped 57.5% of pages exactly and the 27B teacher grouped 54.9%. All four TABME++ arms shared 649 false
splits. The 27B did better on text alone there (59.8% exact), and that is a different modality. These are
comparisons against an unadapted 27B, using different historical builds and sometimes different scoring rules
from the Mac screen. They leave open the value of a matched 27B fine-tune. Qwen3.6-27B is another compatible
family candidate by model metadata, with no matched segmentation result here.
[Sasha results](seg-kit-gate-sherlock.md), [earlier teacher run](seg-teacher.md), [Lincoln context test](seg-context.md),
[TABME++ results](seg-tabme.md), [Qwen3.6-27B model card](https://huggingface.co/Qwen/Qwen3.6-27B).

At measured TABME++ throughput on one L40S with vLLM 0.31 at concurrency 16, the image-and-text routes processed
21,870 pages/GPU-hour (2B), 11,031 (4B), and 2,013 (27B FP8). At those rates 100,000 pages would use about
4.6, 9.1, and 49.7 GPU-hours respectively, with queueing, data staging, model startup and importing results
additional. Running 2B first and rerunning windows covering the equivalent of 10% of pages with 27B would use
about 9.5 GPU-hours total, or 2.1 times the 2B-only estimate. This assumes historical throughput and batching
carry over. Sparse selected windows, startup and queue waits can erase the savings for a small job. A 2B-then-human
review should be the baseline. A second model earns its place only if it covers enough real errors, introduces
few new ones, and reduces time to reach the same checked grouping quality.
[TABME++ throughput](seg-tabme.md#speed-on-one-l40s-concurrency-16-vllm-031).

If blind results suggest a useful group of hard boundaries, start with an inference comparison of at most
96 fixed windows across several development collections. Choose the flagged windows by a 2B-only rule (for example,
overlapping windows disagree about a boundary), include unflagged controls and measure how many errors the
rule misses. Run strict-all and the 27B FP8 teacher on the same GPU, using the same image and Vision-text requests.
Include a 9B comparator only if one is already available. Reuse replies when the checkpoint, input and serving
settings match, and run fresh if timing needs to be measured on that device. At stride three, 96 contiguous windows
cover about 300 pages. Historical throughput implies under 10 minutes of 27B inference there, before setup
and allowing for small-batch effects. Plan up to two GPU-hours on one 80 GB H100 for the bounded job, including
model cache misses and separate model starts. This is a planning allowance. Measure queue wait, load time,
actual memory, processing rate and included units on the assigned device. Full 27B bf16 weights alone use about
55.6 GB. An 80 GB GPU leaves limited room beyond the weights for seven-image training. A later training decision
would need a memory and resume pilot and its own full-run cost estimate. [27B base](https://huggingface.co/Qwen/Qwen3.5-27B),
[27B FP8 checkpoint](https://huggingface.co/Qwen/Qwen3.5-27B-FP8), [cluster profiles and memory budgets](../scripts/segbench/institutional-compute/README.md#presets-by-memory).

The kit already packs windows, runs them on Slurm and imports replies into the Mac bench cache by verified request
key. Processor's Institutional computing import accepts OCR transcripts with image hashes and provenance.
For offline boundary review in the app, a separate handoff would be needed to map returned votes to the exact
ordered inputs and show them as proposals in the normal review. A merged Mac model uses the existing
`train_seg.py check` manifest and held-out acceptance checks before Processor loads it. Qwen's candidate bases
are Apache-2.0. A reproducible kit can distribute code and pinned model references for use with permitted data.
Keep private inputs, OCR text and labels private. Before distributing a user-installable adapter or merged model,
check rights for the training material and clear the proposed publication. Include the applicable licence,
notices and identification of changes. [Cluster kit](../scripts/segbench/institutional-compute/README.md),
[Apache-2.0 §4](https://www.apache.org/licenses/LICENSE-2.0).

## Measurement card

- **Truth.** Identical to the [2B screen](seg-general-train.md#measurement-card), including owner-rulings,
  audited public labels and Lincoln II's catalogue-start reference. Lincoln and Lincoln II are two boxes of
  one collection. No new labels or review times were collected.
- **Selection.** All six frozen boxes and all 1,112 known gaps, against the same images and Apple Vision text.
  Excludes label-photo boundaries and unsure gaps. The analysis used cached responses from all 403 windows
  per arm, with no selection by a compared model or ABBYY text.
- **Comparison.** Replay `seg_general_screen.cached_answers` and `screen_box` with `outcomes_by_box`
  for each frozen arm. Check each saved build digest, the source and request digests, and all 30 model-by-box
  aggregates against the published [screen JSON](seg-general-train.json). Count each known gap where all five
  outcomes are `false_splits` or all five are `missed_starts`. Only the [aggregate](seg-general-scale.json) is published.
- **Noise.** The overlap counts are exact for those cached replies. Cache replay measures scoring repeatability.
  The screen's paired intervals describe sensitivity to the collection mix, and its historical per-box
  exact-grouping rerun floor is 1.4–3.2 points. The overlap itself has no rerun or uncertainty estimate.
- **Scope.** Error overlap identifies where the existing recipes agree. It cannot say whether more capacity
  would fix a gap. Larger-model speeds are historical or estimates. No larger-model pilot, fine-tune or Processor
  test was run, and the time a 9B or 27B would save a reviewer is unmeasured.
