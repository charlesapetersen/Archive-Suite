# Printed note links — the one target case (owner, 2026-12-10)

<!-- plan-status: reference — scope and ship bars cited by the open W52.note-link-* items, not a staged plan (W52.ops-plan-completeness-guard) -->

This replaces the scope and ship bars of `W52.proc-note-link-def-and-router` (and the bars that
`W52.proc-note-link-vlm-mac-verify` and `W52.proc-note-link-vlm-ship` inherit). Everything else the item was
doing moves behind 2.0 (list at the end).

## Why

Readers find footnotes easily: they sit on the same page. The hard thing for a reader is finding the right
page for an endnote. So the feature is worth shipping when it reliably takes a reader from an endnote number
in the text to its entry in the book's Notes section.

## The target case

A well-scanned monograph with numbered endnotes (1, 2, 3 …, restarting by chapter or not) collected in a
single one-column Notes section at the back of the book, with a good text layer.

- **2-up books are split into single pages first.** Every 2-up (facing-page) book scan is split into single
  pages before anything reads it, so Apple Vision, the trained model and any other reader each see one page.
  Today only photo intake splits facing pages (`OCRProcessor+FacingSpreads.swift` skips PDFs); the matcher's
  own gutter split (`PrintedNoteLinks.splitColumns`) works on lines read from the whole spread. Extend the
  split to 2-up PDF books and measure on the split pages.
- **Endnotes only.** Footnote linking is out of scope for this item.
- **One-column Notes section at the back.** Two-column Notes sections and per-essay or per-chapter Notes in
  edited volumes are nice to have, not needed to ship.
- **Numbered markers.** Symbols and daggers are rare in endnotes; nice to have, not needed.
- **Good scans and good text.** Worn or low-quality scans are nice to have, not needed.

## Models

On-device only for the linking itself. No subscription or paid model reads pages for linking. Consider every
on-device model the app downloads, not Vision alone:

- Apple Vision (positions of every line; the matcher keeps Vision's geometry).
- The trained 4-bit `Qwen3-VL-4B-Instruct` superscript localizer from `W52.proc-note-link-vlm-localize`.
- The app's downloadable readers, as candidates for reading superscripts or note numbers Vision misses:
  PaddleOCR-VL 1.6, LightOnOCR-3 4B, Falcon-OCR, Qwen3-VL-8B, Qwen3.5-9B, Qwen3.5 4B and Gemma 3 12B
  (`LocalModelSupervisor.swift`, `ManagedLocalOCR.swift`, `VisionOCRKit/ModelDownloads.swift`).

The evaluation reference is not linking: it stays as the owner set it on 2026-12-10 (Claude Sonnet 5.5
drafts through `claude -p`, Claude Haiku 4.5 gives the second reading, blind to every arm's output).

## Speed

Quality comes first, within reason (an 18 GB Mac running the book overnight is acceptable). Do not assume it
must be fast: run the trained model on every page if that gains links. Where a faster setting costs at most
about one point of exact links and no wrong links, prefer the faster one, and report both.

## How it is measured

- **Fresh books** nobody tuned on, disjoint from every earlier note-link work (training, validation, the
  sealed 8, the diagnostic books): at least six well-scanned one-column-Notes monographs with numbered
  endnotes, including at least two that were scanned 2-up, plus one no-notes control for false links.
- **Arms on the same split pages:** pinned matcher (pre-fix Vision); fixed matcher with Vision; fixed matcher
  with the trained model on every page and target-gated; and each on-device reader that helps.
- **Score:** exact links (the click lands on the right Notes entry) per book and pooled; wrong links among
  emitted links; duplicates; earlier Vision links lost; links on the control; whole-book time and peak memory.
- **Report each book.** A book whose Notes section is not recognised gets few or no links; say which books
  and why, since a silent zero is the failure readers would notice.

## Ship bars (session-drafted 2026-12-10; the owner may change them)

On the fresh books, pooled: **at least 90% exact links**, **at most 1% wrong links** among emitted links,
**0 duplicates**, **0 Vision links lost**, **0 links on the control**, and the Notes section recognised in
every target book. Earlier diagnostic figures for this case: 54/54 and 83/88 exact with the trained model,
0 wrong. A result short of the bars goes to the owner with the figures; withholding the feature is his call
(owner, 2026-11-18).

## Queue place (owner, 2026-12-10)

This item sits at the back of the 1.0 queue, after W52.newspaper-clipping-column-gate, followed by
W52.proc-note-link-vlm-mac-verify and W52.proc-note-link-vlm-ship.

## Behind 2.0 (filed 2026-12-10, each blocked on `W50.v2-release`)

- `W52.note-link-footnotes` — same-page and 2-up footnotes, including the measured stronger-reader gain on
  footnote numbers (Claude relabel: 0/41 → 41/41 and 18/54 → 50/54 numbers on two diagnostic books).
- `W52.note-link-endnote-layouts` — two-column Notes sections and per-essay or per-chapter Notes in edited
  volumes.
- `W52.note-link-symbols` — symbol and dagger markers, including dense tabular daggers (needs retraining).
- `W52.note-link-low-quality` — worn and low-quality scans and poor text layers.
- `W52.note-link-llm-reader` — an optional subscription or cloud reader for note numbers, with its privacy and
  cost question for the owner.
