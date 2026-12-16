# Round 6 page-kind measurement

The collection wizard counts newspapers as print. It now skips the extra banded newspaper read and the photograph check when measuring the mix. Callers that use newspaper layout still use the banded read. The wizard uses the classifier's confidence for all three kinds.

For an image file, the classifier uses the default Apple Vision transcription's line boxes and confidence. A later Apple Vision read reuses the same pass when file version, turn, speed, languages and vocabulary match. PDFs rendered for sampling and photos for which that reading is unavailable still use the classifier's own text request. A separate cache holds the small classifier summaries so they do not evict the text. A failed Vision request remains retryable.

The form check runs on pages with at least 100 recognized lines and on any page whose form score with zero table evidence is at least 0.005. At a score below 0.005, full-page table coverage would still require over 1,450 detected cells to make the bundled model choose Form. The old cache recorded at most 308 cells. Replaying this screen on 184 cached images would omit 111 table requests and preserve all 20 form calls. On the 895 cached public images it would omit 609 requests and preserve the original zero form calls. The public set therefore measures the cost of the screen on ordinary pages and supplies no positive form check. The extra dense-page safeguard leaves room for tables beyond the cached range.

## Replay time

The 40-photo measure took **35.24 s before and 21.25 s after** (40% less total time). The median fell from 0.54 to 0.44 s/page. Removing the layout read alone took 20.52 s on its first replay. The three arms called the same 22 typewritten, 14 printed and four handwritten pages, with 19 below 0.8 each time.

On 178 public pages the wizard path took **149.47 s before the shared pass and table screen, and 117.11 s after** (22% less total time). The median fell from 0.59 to 0.49 s/page. All 178 kind calls matched across those arms. The shared pass alone took 140.42 s on this set.

## Three-way routing and fallback

| Labelled kind | Right | Below 0.8 | Wrong at or above 0.8 |
|---|---:|---:|---:|
| Typewritten | 20/24 | 8 | 0 |
| Printed | 44/54 | 22 | 4 |
| Handwritten | 74/90 | 9 | 13 |

At 0.7, 21 of the 168 public pages would use fallback and 23 would get a confident wrong-kind call. At 0.8, 39 use fallback and 17 get a confident wrong-kind call. This replay supports keeping the 0.8 cutoff.

For example, with Apple Vision for typed pages at 0.19 s/page, OvisOCR3 for print at 10.98 s/page and LightOnOCR-3 for handwriting and fallback at 23.8 s/page, the eight uncertain typed pages add 189 seconds and the 22 uncertain printed pages add 282 seconds. The nine uncertain handwritten pages already have that reader. The fallback adds an estimated 7.85 minutes over routing by the labels, before model loads and pipeline parallelism.

The legacy-signal and updated-signal replays got the same scores on the 147 layout pages. They correctly identified 30 of 32 whole newspapers, six of 11 clippings and 87 of 104 other pages under the old benchmark definition. The preset expects all 11 clippings and 104 other pages to avoid the newspaper layout. Commit `cec7a723a` widened that layout rule to admit narrow clippings before this work. The cached pre-change line geometry also reproduces the five clipping and 17 other-page changes when replayed with that rule. The existing pin remains in place. The owner-panel assertions passed with the updated classifier.

## Why the photos showed as unreadable

Build 5566 showed 19 low-confidence calls after the Round 3 reporting fix. The earlier code put every missing classifier result in the unreadable count, including Vision failures on decoded files. All 40 scratch copies of the earlier selection opened in ImageIO, including all 21 Motion Photos. All 40 also returned a kind in the replay before and after the speed changes. The earlier build had no request-level diagnostics for those abstentions, and the retained macOS logs for the original session contain no matching Vision diagnostic. The trigger for the 37 earlier abstentions remains unknown.

## Measurement card

- **Truth.** The 40 scratch photos have no verified per-page kind labels and support timing, decoding and call stability. The public kind labels come from the [existing frozen source strata](kind-atrium.md#4-the-895-public-pages). Each stratum supplies a document kind and can contain exceptions. The existing [page-kind gate](page-kinds.md) includes the older labelled owner panel used to fit the weights and a separate newspaper panel.
- **Selection.** Replayed the earlier deterministic 40-photo draw. Sampled the cached public manifest in sorted stratum order with Python `Random(5016)`, 24 pages each from L3 and L8 and 10 from each other stratum. The three-way table leaves out the 10 L4 ledgers. Newspapers count as printed.
- **Comparison.** Used the same scratch bytes and a fresh headless Processor launch for each arm, on the same Mac with macOS 27.2.1. Timings include decoding and Vision calls and start after app launch. The replay driver reads tab-separated ID, file and optional one-based PDF page rows via `OCRPAGEKIND_TIMING_LIST` and writes kind, confidence and seconds to `OCRPAGEKIND_TIMING_OUT`. Use `OCRPAGEKIND_TIMING_LAYOUT=1` for the full layout path. The layout pin's control uses `OCRPAGEKIND_KINDS_LEGACY_SIGNALS=1` with the existing layout list. The build is Debug.
- **Noise.** One run per arm, with each page paired to itself. A 4,000-draw bootstrap gives 95% intervals of 0.13–0.60 s/page saved on the 40 photos and 0.14–0.23 s/page saved on the public pages. The intervals measure uncertainty within these samples. Cold model load and shared machine load can affect individual runs, so small timing differences between the two wizard runs are treated as tied.
- **Scope.** Kind agreement and routing projections measure different outcomes from OCR transcription quality. The fallback estimate uses earlier Apple Vision timings and the measured pace of [the local readers](../macOS/Sources/ArchiveProcessor/Models/LocalModelRoute.swift). The combined Round 6 check still owns the interactive wizard and end-to-end Process Files batch. [Round 6 findings](../../execution-plans/items/W50.beta2-proc-r6-findings.md)
