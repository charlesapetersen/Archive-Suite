# Archive Notes

A native macOS app for **provenance-first note-taking** from archival sources. Built for historians
and archivists who read documents in [**Archive Reader**](../ArchiveReader) (its sibling) and want to
write notes and extracts that link *durably* back to the exact page they came from. The third app in
**Archive Suite** (this monorepo).

Archive Notes is the *think & write* companion to the Processor's *capture & tag* and the Reader's
*find & read*: take notes and build extracts from archival PDFs, keep a durable link to the source
page (survives a computer move), attach Zotero references, organize with folders / smart folders /
replication, and search everything full-text — designed to stay fast at **100,000 notes / 2 million
words**.

## Prime directive — file safety

- Archive Notes writes **only its own store** (UUID-folder Markdown + assets inside the `.archivenotes` library
  the user made with File ▸ New Library… or opened with Open Library…; the first launch offers `~/Documents`). The archive **corpus is read-only** — durable-link
  resolution and page rendering only; never a tag write, move, rename, or delete on a corpus file. (The
  code guarantees this, not the OS: a granted archive folder is writable from Notes' sandbox.)
- The **only** Finder-tag writer is `NotesTagProjector`, which mirrors a note's front-matter subjects,
  canonical Quality (`Q1`–`Q3`; 0/unrated has no Q tag), and date into the existing
  Year/Month/Day/Decade facets on that note's **own** `.md` file via
  `ArchiveCore.CoordinatedTagWriter` — never onto corpus PDFs. Front matter remains authoritative, and
  Notes records only the date facets it actually introduces so a matching third-party date tag stays
  untouched. `Q1`–`Q3` are always Notes' own: a hand-applied `Q` tag that front-matter does not hold is
  replaced or removed on the note's next save.
- Never test against the real store or corpus — scratch/`mktemp`/`TESTOUT` output only. Full protocol:
  [GUI_SAFETY.md](GUI_SAFETY.md).

## What it does

> **Status:** W0–W8 shipped — the app is built and **data-safe** (all five tag-safety invariants, the
> delete-last-instance guard, atomic writes, and autosave/flush are verified). The post-ship
> **gap-closure** pass (W9) that wired the last built-but-unexposed features closed 2026-10-11; its
> deferrals and deviations are in `../execution-plans/archive-notes/00-overview.md` §17.
> [CLAUDE.md](CLAUDE.md) is the authoritative record.

- **Notes** — a note is a single Markdown file with a title, date, quality rating, and
  subjects, all in durable YAML front-matter. Styled editor with a raw-Markdown toggle (⌘/).
  The styled editor keeps the lines you type. Markdown has no empty paragraph or empty list item, so
  the file holds an extra empty line next to a heading, list, quote, code block, raw HTML block or source block,
  or at the end of the note, as a line that is `&nbsp;` alone, and an empty list item as `- &nbsp;`. The raw
  view shows those `&nbsp;` lines; the
  styled view shows them as empty lines.
  Enter pipe tables and `[^label]` footnotes in Raw Markdown, then switch back to edit the table cells or
  ⌘-click a footnote reference to jump to its definition. Table column spacing refreshes when you switch
  back to styled or reopen the note. Create checkboxes with Format ▸ Task List and
  click a checkbox to change its state. Strikethrough is available in the formatting toolbar and menu.
  Inline HTML formatting supports bold, italic, underline, highlight, strike, superscript, subscript and
  line breaks. Other HTML remains visible as source.
- **Provenance** — paste a page/document link copied from Archive Reader to drop a **source block**
  with a chip that jumps back to (and previews) the exact source; links are GUID-based, so they
  survive the corpus moving to another computer (one re-grant).
- **Extracts** — build an extract from selected passages across notes; each extract carries its own
  title/date and an embedded, snapshot-independent copy of the source passage's bytes.
- **Zotero** — attach Zotero reference links and citation metadata to a note. Right-click a Zotero source chip
  or inspector entry and choose **Copy Scannable Cite** to paste a citation marker into a draft. Zotero's
  local API must be enabled.
- **Organize** — a mutable folder tree, **smart folders** (saved searches), and **replication** (one
  note in many folders as memberships, never copies) with a delete-last-instance guard. Templates
  per folder.
- **Search** — full-text, as-you-type search across titles, bodies, subjects and linked document names.
  Matching notes show a short excerpt with the original spelling highlighted. Search supports unspaced
  Chinese, Japanese and Korean text, as well as Arabic, Hebrew, Greek and Cyrillic words. Open
  **Search options** beside the search field and turn on **Historical Spelling Folding** to find pairs
  such as *iustice* and *justice* or *Müller* and *Mueller*, or to search Greek, Hebrew and Arabic
  with or without accent and vowel marks. The option starts off in each window and applies to
  indexed text in that window, including Advanced Search and Smart Folders.
- Two windows (**Notes** and **Extracts**), a virtualized list that stays smooth at scale, and
  keyboard-driven editing.

## Building

Prereq: Xcode 16+ (macOS 14+ target), `brew install xcodegen`. The `.xcodeproj` is **generated** by
XcodeGen and not committed — run bootstrap first:

```bash
./bootstrap.sh            # installs XcodeGen if needed, generates the project
open macOS/ArchiveNotes.xcodeproj
```

Headless build / CI check:

```bash
cd macOS && xcodegen generate && \
  xcodebuild -scheme ArchiveNotes -configuration Debug -derivedDataPath ./build/DD build
```

Regenerate with `xcodegen generate` whenever files are added — `project.yml` is authoritative; never
hand-edit the `.pbxproj`.

## Running & testing

```bash
./launch.sh notes         # from the repo root (build-if-stale, then launch)
cd ArchiveNotes && ./launch.sh   # …or from this app dir

./test-smoke.sh notes     # from the repo root — build + unit suite (no network, no corpus)
cd ArchiveNotes && ./test-smoke.sh
```

GUI verification uses the XCUITest harness (`ArchiveNotesUITests`) with a scratch fixture built by
[`scripts/make-notes-fixture.sh`](scripts/make-notes-fixture.sh) — its default generates the embedded
Reader PDFs and does not require any corpus — and driven by
[`scripts/gui-drive-notes.sh`](scripts/gui-drive-notes.sh) — see
[`scripts/GUI-HARNESS.md`](scripts/GUI-HARNESS.md). It is deliberately opt-in (off-screen via
`ops/gui/vm-gui-runner.sh notes xcuitest`), never part of the `ArchiveNotesUnit` smoke scheme. The
durable-link scenario has a build-free proof,
[`scripts/e2e-durable-links.sh`](scripts/e2e-durable-links.sh). **Never point any of these at the real
store or corpus** — [GUI_SAFETY.md](GUI_SAFETY.md).

## Project docs

- [DEVONthink tag seeding](tools/devonthink-import/README.md) — prepare an empty library with your tags ready to use.
- [CLAUDE.md](CLAUDE.md) — authoritative app guide: Core Directive, stack & build, the full
  Implementation Map.
- [AGENTS.md](AGENTS.md) — multi-agent / worktree workflow, ownership lanes, and verification policy.
- [GUI_SAFETY.md](GUI_SAFETY.md) — the test/GUI file-safety protocol (the one write surface,
  scratch-only rules, the DEBUG scratch-write guard).
- [SMOKE_TEST.md](SMOKE_TEST.md) — the manual/driven GUI smoke-test procedure and record.
- [KNOWN_ISSUES.md](KNOWN_ISSUES.md) — open limits; fixed history in
  [KNOWN_ISSUES_HISTORY.md](KNOWN_ISSUES_HISTORY.md).

## Architecture (short)

Swift 6 · SwiftUI (+ AppKit where needed) · PDFKit · system SQLite FTS5 (no third-party deps) ·
XcodeGen build · sandboxed; the store is an `.archivenotes` library package the user makes or opens
(File ▸ New Library… / Open Library…), kept by security-scoped bookmark; there is no hidden container store
(`W49.notes-store-format`). Depends on the
shared [`ArchiveCore`](../packages/ArchiveCore) package for tags, PDF parsing, durable links, and the
suite marker. The store is a set of UUID-folder Markdown notes (`NoteStore`), indexed into a
disposable FTS5 cache (`NotesIndex`); folders/memberships/templates live in an
`OrganizationStore` graph; `NotesTagProjector` is the single audited Finder-tag write surface. The index is
brought up to date from disk at launch and on File ▸ Reload Library, which also picks up notes and an
`organization.json` changed outside the app (a sync service, another Mac) without a relaunch. Domain
logic stays UI-free so the safety-critical write path is testable in isolation.
