# Printed-note definitions and target-gated VLM routing

**W52.proc-note-link-def-and-router · 2026-12-10 · in progress (diagnostic results; the fresh untouched-book check is pending)**

The 4-bit local VLM found 228 of 307 body markers on the sealed 8-book panel, but only 95 became exact
links, because the matcher could not read the note definitions on four books
([earlier results](note-link-vlm-localize.md)). This item fixes the definition side in
`PrintedNoteLinks.swift`, sends the VLM only to pages that have a parsed note waiting for a marker, and
checks both on fresh books nobody tuned on.

## What changed in the matcher

| Failure on the sealed panel | Fix |
|---|---|
| A journal issue whose articles each end in their own NOTES section, part-way down one column (`fresh-bm-2`: 0 links in 425 pages) | Per-article Notes sections. A piece whose own heading was not read cannot take the next piece's notes: its body is cut at a restart of the marker numbers that repeats numbers already used. A backmatter whose chapters each carry a Notes heading keeps the old path. |
| Footnote numbers that Vision lost entirely: worn superscripts read as "#" (`fresh-sym-2`: 0 of 41 note starts began with their number) | When the footnote block has exactly as many indented note starts as there are consecutive body markers above it, and no readable label, they pair in reading order. |
| A raised note number and the line text disagree ("2" raised over "25 Derek…", "6 Mathematically…" under a raised 26) | The body markers above settle it; a reading cut short of the other yields to the longer one if it is marked. |
| 2-up spreads carry both halves' footnote rules, and a rule has no horizontal extent, so each half saw two rules and gave up (`fresh-2up-1`) | Each half uses the rule whose notes answer the most markers above it, then the one above footnote-sized type. |
| Dirty scans add stray markers ("4", "41") that vetoed a page's footnotes under the half-must-match rule | Markers far outside the page's note numbers no longer count against it. |

## Diagnostic replay (sealed panel, now tuning data)

Replayed on the cached whole-book evidence with zero VLM inference: the strict-box scorer and scratch-PDF
readback of the sealed run. The pinned matcher reproduced the sealed figures exactly (63 and 95). These
books were inspected while making the fixes, so the figures below are diagnostic, not final.

| Arm (307 references, 66 control pages) | Pinned matcher | Fixed matcher | Wrong / scored links | Duplicates | Earlier exact links lost | Control-page links |
|---|---:|---:|---:|---:|---:|---:|
| Corrected Apple Vision | 63 | **78** | 1 / 79 | 0 | 0 | 0 |
| Frozen 4-bit Qwen3-VL-4B, heuristic routing (single pass) | 95 | **125** | 1 / 126 | 0 | 0 | 0 |
| Frozen 4-bit Qwen3-VL-4B, target-gated routing (simulated) | — | **116** | 1 / 117 | 0 | — | 0 |

Per book (VLM arm): `fresh-bm-2` 0 → 16, `fresh-2up-1` 5 → 12, `fresh-sym-2` 0 → 7; `fresh-bm-1` 32,
`fresh-bm-3` 54, `fresh-sym-1` 3, `fresh-sym-3` 1 and the control book unchanged. An independent adversarial
review (Claude Sonnet 5.5) traced two wrong-link paths in the first per-article version (an earlier Notes
heading sending a chaptered backmatter through it, and a short unheaded piece restarting at 1); both are
closed and covered by tests, and the stricter acceptance it asked for cost 3 links on `fresh-2up-1`.

## Target-gated Stage-1 routing

The VLM now runs only on pages whose parsed note definitions the matcher left unlinked
(`PrintedNoteLinks.unlinkedTargets`; a footnote block whose labels OCR lost counts as a target too), not
on every page a loose cue flagged. Simulated with zero inference: the cached VLM markers are kept only on
gated pages, and the cost is the cached tiles of those pages. A gated page the old router never sent to the
VLM has no cached output; there were 43 such pages, which stay at baseline here.

| Book | Pages | Heuristic routed pages / tiles | Gated pages / tiles | VLM exact (heuristic → gated) |
|---|---:|---:|---:|---:|
| `fresh-ctrl-1` (no notes) | 1,374 | 833 / 6,214 | 98 / 744 | 0 → 0 (0 control-page links) |
| `fresh-bm-3` | 669 | 487 / 5,600 | 388 / 4,771 | 54 → 54 |
| `fresh-bm-2` | 425 | 256 / 1,656 | 71 / 409 | 16 → 14 |
| `fresh-2up-1` | 252 | 226 / 5,676 | 106 / 2,499 | 12 → 10 |
| `fresh-sym-3` | 251 | 49 / 508 | 7 / 38 | 1 → 0 |
| `fresh-bm-1` | 250 | 208 / 4,900 | 182 / 4,396 | 32 → 31 |
| `fresh-sym-2` | 127 | 83 / 713 | 47 / 470 | 7 → 7 |
| `fresh-sym-1` | 13 | 11 / 131 | 5 / 55 | 3 → 0 |
| **Panel** | **3,361** | **2,153 / 25,398** | **904 / 13,382** | **125 → 116** |

Gating cuts tiles by 47% across the panel and by 88% on the no-notes book (cached VLM time 6,046 s →
726 s there), and keeps 116 of 125 links. The 9 it loses are on pages where Vision parsed no note
definition at all, so the VLM's markers had nothing to wait for until it found them; `--route-mode all`
remains the opt-in whole-book pass for such books.

## Re-reading the footnote zone

Apple Vision on a 300-DPI crop of the lower page (the same reader, more pixels per glyph) does not recover
the lost note numbers: note starts that begin with their reference label go 0/41 → 0/41 on `fresh-sym-2`
and 18/54 → 13/54 on `fresh-2up-1`. Replacing the zone lines also broke the label-less pairing on
`fresh-sym-2` (7 → 0 exact) and added one wrong link on `fresh-2up-1`. A cropped Vision re-read is
therefore not the fix (`note_link_zone_reread.py`).

A stronger reader does recover them. Claude Sonnet 5.5, through `claude -p` on the subscription ($0, Read
tool only; the Processor's Local Agent route), was asked for the printed number and first-line box of every
footnote beginning in the same crops. Each number it returned relabels the Vision line at that place when
Vision's text has no readable label; Vision's geometry is kept (`note_link_zone_llm.py`, replies cached).

| Book (scored pages) | Note starts read with their label: Vision → Claude | VLM exact links: Vision lines → Claude-relabelled | Wrong | Lost |
|---|---:|---:|---:|---:|
| `fresh-sym-2` (20 crops) | 0/41 → **41/41** | 7 → **27** of 41 | 0 → 0 | 0 |
| `fresh-2up-1` (24 crops) | 18/54 → **50/54** | 12 → **21** of 54 | 0 → 1 | 0 |

A first version that relabelled the line with the largest overlap put three labels one line off (three
wrong links); relabelling the line whose top is nearest the reader's line, within half a line, leaves one.
The reader is not deterministic: a second run of the same 44 crops gave 47/54 rather than 50/54 on
`fresh-2up-1` (the cached replies are the second run). These are diagnostic books, so the gain is an
upper bound until the fresh-book check.

## Measurement card

**Truth.** Diagnostic: the sealed panel's frozen reference (dual-model pixel consensus, checksums checked on
every replay). Final: pending — a fresh reference drafted by Claude Sonnet 5.5 (owner, 2026-12-10), blind to
the teacher reference and to every matcher and VLM output, with Claude Haiku 4.5 as the second reading.
**Selection.** Fresh books: hash-ranked within scout strata before any run (`note_link_def_router_panel.py`).
**Comparison.** Same evidence, same scorer, pinned versus fixed matcher. **Noise.** Single deterministic
replay. **Scope.** Diagnostic figures do not settle the item; see the fresh-book section when it lands.
