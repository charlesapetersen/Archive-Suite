# W46.seg-general-eval-ship — sealed five-box comparison

2026-12-13 · private cloud reference replay, `$0` subscription routes · panel digest
`9e89a684a77825fd1541a8d1aa393f4f3d68977d4699e3585315d2b860c570f1`

## Decision

Keep `shipped-c1` as the default Mac segmenter. The selected `seed-47` challenger is not promoted.
It reduces checking load substantially, but its raw grouping regression on non-periodical material fails the
explicit promotion bar requiring no material regression in non-magazine exact grouping. No app wiring,
packaging, or live-owner sanity check was performed because those steps apply only if the challenger wins.

This was first written as not a borderline result requiring an owner choice (measurement review pass 23 found
that the plan sent this shape to the owner; see the owner blind check below): on the sealed shelf, `seed-47` drops raw exact
pages from 100.0% to 84.6% on the historical-papers box and adds a false split. The pooled raw exact-page
drop is 5.75 points. After simulated checking both arms reach 100.0%, but the review-load gain does not
cancel the stated raw-quality guardrail.

## Owner blind check, 2026-12-16 (W46.seg-seed47-blind-check)

Measurement review pass 23 found that the decision above should have gone to the owner, so the owner made a
blind check of the sealed shelf on 2026-12-16. It covered 12 gaps: the 6 where either arm differs from the
cloud reference, plus 6 seeded controls. No arm, reference or model answer was shown. The owner ruled 7 gaps and
marked 5 unsure. On the ruled gaps, each arm made one false split and neither missed a start:

| Gap | Reference | shipped-c1 | seed-47 | Owner |
|---|---|---|---|---|
| box-02 59/60 | same | same | new | same (seed-47's extra split confirmed) |
| box-03 40/41 | new | new | same | same (shipped-c1 error, reference wrong) |
| box-03 22/23 | new | same | same | same (covering letter and its enclosure; reference wrong) |
| box-03 44/45 | new | same | new | unsure ("part of a larger handbook") |
| box-01 55/56, 56/57 | new | same | same | unsure (handwritten notes) |

So the box-02 regression above is real but is offset by a shipped-c1 false split that the reference
hid. The reference itself made two false splits on the ruled gaps, which means the exactness figures above
understate both arms somewhat. The 34.26-checks saving counts flags, not agreement with the reference, so the
check leaves it unchanged. Controls: 4 of 6 agreed with the reference; the other 2 were marked unsure.

Owner call, 2026-12-16: no default change on this evidence. Instead, run both arms side by side on the large
collections the owner processes over the next two weeks (W46.seg-seed47-ab-owner-collections), then decide.
`shipped-c1` stays the default until then. The answers, key and rulings are kept out of Git as labels, at
`/Volumes/Archive Test/ArchiveSuiteRehearsal-offload/W46.seg-general-eval-ship/seed47-blind-check-2026-12-16/`
(SHA256SUMS.txt), with the working copy in `~/Library/Caches/ArchiveSuiteRehearsal/W46.seg-seed47-blind-check/`.

## Frozen inputs and routes

The panel contains five unseen 72-page boxes (360 photos), with box-01 through box-03 sealed as the permanent
test shelf (216 pages) and box-04/box-05 retained as development material. Original photos, labels, Apple
Vision text, and response receipts remain private in the local benchmark cache.

| Arm | Model/build | Weight digest | Windows | Threshold |
|---|---|---|---:|---:|
| `shipped-c1` | shipped 2B, c1 confidence | `e4e00067…2b4463` | 125 | 0.995 |
| `shipped-c3` | shipped weights with c3 prompt | `e4e00067…2b4463` | 125 | 0.995 |
| `seed-47` | c3 challenger, logit mean disagreement | `c1a8e5ad…312ef9` | 125 | 0.99593 |

ChatGPT `gpt-6.2-sol` and Gemini `gemini-4-hydrogen-low` each passed the two-window pilot and answered
all 125 windows. The approved subscription replay cost $0. Codex was already complete before resumption;
the resumed run added only Gemini's missing 25 receipts.

## Sealed test-shelf result

| Arm | Raw exact grouping | Raw gap accuracy | Missed starts | False splits | Checks / 100 pages | After-review exact grouping |
|---|---:|---:|---:|---:|---:|---:|
| `shipped-c1` | 92.53% | 98.11% | 4 | 0 | 64.35 | 100.0% |
| `shipped-c3` | 92.53% | 98.11% | 4 | 0 | 64.35 | 100.0% |
| `seed-47` | 86.78% | 97.64% | 4 | 1 | **30.09** | 100.0% |

`seed-47` saves 34.26 checks per 100 pages (paired whole-collection bootstrap 95% interval:
8.33–54.17), with no missed-start change. Its raw exact-page change is −5.75 points (bootstrap
interval −15.38 to 0.00), and false splits increase by one (interval 0–3). Leave-one-collection-out
checking savings are 47.22, 31.25, and 24.31 per 100 pages.

| Box | Material | c1 raw exact | seed-47 raw exact | c1 checks/100p | seed-47 checks/100p | c1 / seed-47 missed starts | c1 / seed-47 false splits |
|---|---|---:|---:|---:|---:|---:|---:|
| box-01 | periodical archive | 84.62% | 84.62% | 44.44 | 36.11 | 2 / 2 | 0 / 0 |
| box-02 | historical papers | 100.00% | **84.62%** | 77.78 | 37.50 | 0 / 0 | 0 / 1 |
| box-03 | technical and business papers | 91.23% | 91.23% | 70.83 | 16.67 | 2 / 2 | 0 / 0 |

The periodical slice ties on raw grouping and the challenger improves its check load. The non-periodical
slice is not uniformly safe: box-02 is the decisive regression. Development boxes are reported for context,
not promotion: box-04 is 58.21% vs 35.82% raw exact, and box-05 is 100.00% vs 100.00%.

## Separate 93-gap pilot and resource checks

The earlier 93-gap screen remains separate: shipped c1 was 88.17% gap-accurate with 10 false splits and
one false merge; seed 47 was 86.02% with 13 false splits and no false merges. It selected seed 47 for this
full replay but is not combined with the sealed-shelf score.

Three alternating Mac runs passed the speed/resource gate. Median fresh load was 1.4 seconds for both arms;
warm throughput was 5.9 seconds/page for c1 and 5.6 for seed 47 (0.9492 ratio). Both peaked at 4.1 GiB
MLX memory, had zero swap growth, and reached pressure level 2 at most. The loopback Processor proof on
21 development pages also passed (median stage 140.3 seconds c1 vs 133.0 seed 47; no challenger swap).

## Reproduction and privacy

The scorer was run with `seg_general_cloud_score.py` after all 125 Gemini receipts were present. The full
receipt set and source material stay in `~/Library/Caches/ArchiveSuiteRehearsal/W46.seg-general-eval-ship/`
and are intentionally not committed. The committed JSON is the aggregate measurement card; it contains no
photos, OCR text, labels, or individual cloud responses.
