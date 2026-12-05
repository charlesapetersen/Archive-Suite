# W52.gpt-note-link-vlm-pilot — Printed note references through the ChatGPT subscription

On the 81 frozen development pages, GPT-6.2 Astra matched Gemini 4 Neon on every page by the W49 scoring rule. GPT-6.1 Terra missed one marker in the one-column footnote article. Both GPT models matched **83 of 84 backmatter endnote links (98.8%)**, with zero unmatched links across the full set. The results support both GPT models as alternative detectors on these development works.

| Detector, low effort | Usable replies | Marker recall | Links matched | Backmatter endnote links matched | Unmatched links | Median Codex seconds |
|---|---:|---:|---:|---:|---:|---:|
| GPT-6.2 Astra | 81/81 | 144/144 (100.0%) | 114/144 (79.2%) | 83/84 (98.8%) | 0 | 6.20 |
| GPT-6.1 Terra | 81/81 | 143/144 (99.3%) | 113/144 (78.5%) | 83/84 (98.8%) | 0 | 4.09 |
| Gemini 4 Neon, current replay | 81/81 | 144/144 (100.0%) | 114/144 (79.2%) | 83/84 (98.8%) | 0 | — |

Every accepted marker label matched the reference multiset on its page for all three detectors. All 162 GPT replies were usable marker-box JSON. The original W49 Neon run reported 105/144 pooled links (72.9%) and 74/84 backmatter endnote links (88.1%). The archived replay reproduces those counts. Replaying the same Neon boxes with the current linker yields nine more endnote links, eight on the facing-page monograph and one on the single-column article. The paired comparisons use that current replay.

| Development layout | Pages | Reference markers | Astra links | Terra links | Neon links, current replay |
|---|---:|---:|---:|---:|---:|
| Single-column footnotes | 14 | 13 | 8 | 7 | 8 |
| Single-column backmatter endnotes | 19 | 45 | 45 | 45 | 45 |
| Whole book with footnotes | 20 | 42 | 21 | 21 | 21 |
| Facing-page spreads with backmatter endnotes | 15 | 39 | 38 | 38 | 38 |
| Author–date control | 13 | 5 | 2 | 2 | 2 |

## Paired page comparisons

Differences are first model minus comparator in percentage points, with 95% resampling intervals. Marker recall and link coverage have the same paired differences in each row. Page counts use link coverage. Unmatched-link differences were zero in every comparison.

| First model vs. comparator | Pooled difference (95% interval) | Pooled page wins / ties / losses | Backmatter endnote difference (95% interval) | Backmatter page wins / ties / losses |
|---|---:|---:|---:|---:|
| Astra vs. Neon | 0.00 (0.00 to 0.00) | 0 / 81 / 0 | 0.00 (0.00 to 0.00) | 0 / 34 / 0 |
| Terra vs. Neon | −0.69 (−2.26 to 0.00) | 0 / 80 / 1 | 0.00 (0.00 to 0.00) | 0 / 34 / 0 |
| Astra vs. Terra | +0.69 (0.00 to +2.26) | 1 / 80 / 0 | 0.00 (0.00 to 0.00) | 0 / 34 / 0 |

Terra responded faster on 78 of 81 paired pages. Its median advantage on the same page was 1.79 seconds, measured from Codex turn submission to completion. Terra's footnote miss came from a missing marker in a usable reply, so an invalid-JSON or unmatched-link retry would miss it. A retrospective combination taking Terra on the two known endnote works and Astra on the other works would retain 114/144 links at a 5.22-second median. That combination depends on knowing the note layout in advance.

## Measurement card

- **Truth.** Gemini 4 Hydrogen (Low) froze 144 marker annotations on December 3, 2026, before the W49 linker runs. The scorer checked the original truth file hashes. The freeze is model-labelled, with no documented owner adjudication. Neon shares the truth model's Gemini family. A marker match counts the label on the source page, including repeated labels. The reference identifies the destination type (same page or elsewhere in the work). Exact destinations and note text were outside the annotation scope, so the wrong-link tally counts excess links and destination-type mismatches.
- **Selection.** The original 81 JPEGs at 240 DPI from five W49 development works, including whole short works and the preselected monograph pages. The two endnote layouts account for 34 pages and 84 markers. Selection predates the GPT runs. Holdout works remain sealed.
- **Comparison.** GPT-6.2 Astra and GPT-6.1 Terra each received one frozen JPEG and the W49 marker-box instructions per ephemeral signed-in Codex thread at low effort. The transport instruction tells Codex to use the image attachment directly. Requests included no reference answers, OCR text or book identifiers. Replies used the integer `[ymin,xmin,ymax,xmax]` schema on a 0–1000 scale. An unusable completed reply scores as an empty detection. All three arms use the same cached Vision text, rules and raised labels in `PrintedNoteLinks.find(in:)` at `42ddda8af`, the current linker revision for this run. Their predictions replace the body marker inputs on the sampled pages. The comparator uses the original Neon cache matched by work and page. The account guard confirmed included usage before each group of requests. Additional charges were **$0**.
- **Noise.** The comparisons pair the same pages and resample pages within each work 5,000 times. The 95% intervals pool marker counts across the resampled pages. They describe variation within these works. There is one prediction per image and route, so there is no measured rerun floor. An interval spanning zero is inconclusive. The endnote result comes from two works.
- **Scope.** This is a development comparison of label detection and linker replay. Marker recall measures labels independently of box placement. Link coverage measures page-and-destination-type matches. New books, exact note destinations, book-length run time and production app routing would need their own evidence.

## Reproduce locally

Run from the suite root using the segbench Python environment. `status` and `score` are offline. `collect` uses the signed-in ChatGPT account and fills only missing replies in the private rehearsal cache. The scorer recompiles the standalone Swift replay driver with the current linker and writes the aggregate JSON. The bench build reads that file directly.

```sh
python3 ArchiveProcessor/scripts/segbench/note_link_vlm_chatgpt.py status
python3 ArchiveProcessor/scripts/segbench/note_link_vlm_chatgpt.py collect --limit 40
python3 ArchiveProcessor/scripts/segbench/note_link_vlm_chatgpt.py score
python3 ArchiveOCRBench/build.py
```

[Original W49 pilot](note-link-vlm-pilot.md) · [Aggregate counts and paired page results](gpt-note-link-vlm-pilot.json)
