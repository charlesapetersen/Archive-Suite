# Archive Notes — Known Issues & Gotchas

Running log of quirks, risks, and things verified/unverified for the Notes app. Keep current.
(Sibling logs: `../ArchiveReader/KNOWN_ISSUES.md`, `../ArchiveProcessor/KNOWN_ISSUES.md`.)

Fixed, changed and verified entries, and the 2026-07 build-out logs, are archived in
[`KNOWN_ISSUES_HISTORY.md`](KNOWN_ISSUES_HISTORY.md) (W49.notes-docs-hygiene, 2026-11-25). This file keeps the
open limits, any entry whose disposition is still `(queued: …)` or `(asked: …)`, and the build/test gotchas.

## FIXED (W50.rc3-bound-write-notestore, 2026-12-12) — NoteStore wrote some library files by path

About twenty writes in `NoteStore.swift` (recovered drafts, recovery replace, receipts, a new note, the
xattr-preserving body save, rename to title, the Trash move, asset imports) wrote by path after `pinToLibrary` had
checked each folder (S-142), so a library folder swapped by another process in the middle of one call was a
remaining window. `pinToLibrary` now returns the folders it walked, held open; each of those writes goes through
them by descriptor, with the chain rechecked before and after and the change undone if a folder moved. Only the
send-on to the Finder's Trash (`trashItem`, which has no descriptor form) stays a path call; it moves a folder out
of the library, never into it. (accepted: fixed history)

## FIXED (2026-12-08) — macOS cache cleanup could interrupt the Notes unit suite

On a low-space Mac, system cache cleanup killed the hidden Notes test host during the Julian-date render check.
The gate retries the complete Notes unit suite once when the Xcode result and macOS log both identify that interruption.
(accepted: fixed by the RC2 health gate follow-up)

## FIXED (W50.rc2-notes-s206-verify, 2026-12-07) — A large paste could change a different note or the Raw buffer

Plain-text paste now inserts immediately at every size. Switching notes or entering Raw mode keeps the
paste with the original note. Pasted Markdown markers stay literal when the note is reopened.
(accepted: fixed by W50.rc2-notes-s206-verify)

## FIXED (W50.rc2-notes-s180-verify, 2026-12-07) — Open Note in Shortcuts could falsely report success

The shortcut reports an error for an invalid note destination or when the Notes window is still connecting.
It acknowledges valid UUIDs and links once Archive Notes accepts the request.
(accepted: fixed by W50.rc2-notes-s180-verify)

## FIXED (W50.rc2-notes-s213-verify, 2026-12-07) — An active keyword search could show stale results

Reload Library and editor saves now refresh the active keyword matches, relevance ranks and excerpts.
The search keeps the current query and table sort.
(accepted: fixed by W50.rc2-notes-s213-verify)

## FIXED (W50.rc2-notes-s171-verify, 2026-12-07) — A list refresh could lose a linked note selection

Notes checks the current filters when opening a link, so the refreshed list keeps the note selected and the passage open.
(accepted: fixed by W50.rc2-notes-s171-verify)

## FIXED (W50.rc2-notes-s209-verify, 2026-12-07) — An invalid quality rating could crash or stall the list

The list's Quality menu now shows a dash and reports “None” to assistive technology for ratings outside 1–3.
(accepted: fixed by W50.rc2-notes-s209-verify)

## FIXED (W50.rc2-notes-s177-verify, 2026-12-07) — The context menu could stall after Select All

The menu now checks delete eligibility with a set of note IDs. Bulk deletion still stages the selected
notes in list order. The 100,000-note synthetic case built the menu in 172–225 ms in the Debug SwiftPM harness.
(accepted: fixed by W50.rc2-notes-s177-verify)

## FIXED (W50.rc2-notes-s176-verify, 2026-12-07) — A note drag could remove the placement from the wrong folder

Changing folders during a drag or while the list refreshes could make the drop remove a different placement.
A move now uses the folder that supplied the dragged row. Option-copy and a drag from All Notes add a placement.
(accepted: fixed by W50.rc2-notes-s176-verify)

## FIXED (W50.rc2-notes-s178-verify, 2026-12-07) — Stale Zotero auto-fill could overwrite a newer edit

If a selected title or date changed after the confirmation preview, Apply preserves the saved note
and asks the user to reopen auto-fill to review the current values.
(accepted: fixed by W50.rc2-notes-s178-verify)

## FIXED (W50.rc2-notes-s179-verify, 2026-12-07) — Equivalent Zotero links could disable auto-fill

Notes identifies a Zotero item by its library and item key. Auto-fill accepts supported spellings of
the same link and refreshes their citations in both note metadata and source blocks.
(accepted: fixed by W50.rc2-notes-s179-verify)

## FIXED (W50.rc2-notes-s169-verify, 2026-12-07) — Put Back could silently leave a restored note out of the list and search

If Notes puts a note back on disk but cannot index it, Put Back and Undo now say that the note may
be missing from the list and search. File ▸ Reload Library retries the index update from the saved note.
(accepted: fixed by W50.rc2-notes-s169-verify)

## FIXED (W50.rc2-notes-s163-verify, 2026-12-07) — Delayed index writes could bring back a deleted note's search results

The index discards rows captured before a note was moved to Trash. Put Back reads the restored note
again and returns it to All Notes and keyword search.
(accepted: fixed by W50.rc2-notes-s163-verify)

## FIXED (W50.rc2-notes-s164-verify, 2026-12-07) — A stalled folder save could hang Quit

After editor saves finish, Notes gives the library's folder file up to five seconds to finish saving.
If it is still busy, Notes cancels Quit and keeps the committed folder changes on this Mac. The save
can finish in the background, and you can then quit again.
(accepted: fixed by W50.rc2-notes-s164-verify)

## FIXED (W50.rc2-notes-s162-verify, 2026-12-07) — Unreadable notes could go missing from search without a warning

When Notes cannot read or decode a note during indexing, the search warning counts it and explains that
results may be missing or out of date. Reloading after the files are readable restores their current text
to search and clears the warning after a successful pass.
(accepted: fixed by W50.rc2-notes-s162-verify)

## FIXED (W50.rc2-notes-s167-verify, 2026-12-07) — A parent cycle could hide folders on open or reload

When imported folders point back to one another, Notes lifts one folder in each cycle to the top level
so the folders and the notes filed in them are visible again.
(accepted: fixed by W50.rc2-notes-s167-verify)

## FIXED (W50.rc2-notes-s161-verify, 2026-12-07) — Overlapping commands could remove a note's last placement

Notes now finishes saving each folder placement change before the next command checks the note's folders.
When two commands remove a note from its two folders, the second asks for confirmation and keeps the last
placement until you confirm. Repeated adds to the same folder keep one placement.
(accepted: fixed by W50.rc2-notes-s161-verify)

## FIXED (W50.rc2-notes-s160-verify, 2026-12-07) — A stale index could erase another Mac's folder changes

Notes adopts the synced folders on a clean launch or through File ▸ Reload Library. If a local save
is still pending when different folders arrive, Notes keeps both copies and reports the conflict.
An older Notes version can leave a pending marker without a local recovery record. Notes keeps the
marker and reports the pending save because it cannot tell which Mac owns it.
(accepted: fixed by W50.rc2-notes-s160-verify)

## FIXED (W50.rc2-notes-s159-verify, 2026-12-07) — Styled saves could break code samples that contain Markdown fences

Editing a note in styled mode now preserves literal fence lines inside code samples. When the note
reopens, the sample stays intact and the following prose stays outside the code block.
(accepted: fixed by W50.rc2-notes-s159-verify)

## FIXED (W50.rc2-core-s139-verify, 2026-12-07) — Template autosave could overwrite edits made outside Notes

If another editor saves different text while you edit a template in Notes, autosave preserves that file
and keeps your draft as a separate template with “Recovered draft” in its name. Outside changes to
metadata are kept when you save a body edit. (accepted: fixed by W50.rc2-core-s139-verify)

## FIXED (W50.rc2-core-s141-verify, 2026-12-07) — A restored copy could hide the genuine note in search

Notes skips a Markdown file whose ID differs from its folder's ID. Opening or saving the
mismatched copy reports the two IDs and leaves the file intact. The genuine note remains
searchable. (accepted: fixed by W50.rc2-core-s141-verify)

## FIXED (W50.rc2-core-s135-verify, 2026-12-07) — Reload Library could keep search results from before a restore

Reload Library now picks up the title, search text, and source links of a restored note even when
the restored file has an older modification time. A queued update from a superseded file cannot
put that version back into search. (accepted: fixed by W50.rc2-core-s135-verify)

## FIXED (W50.rc2-core-s136-verify, 2026-12-07) — Oversized imported numbers could stop indexing or folder restore

Notes keeps imported date and quality metadata in Markdown. Dates outside the supported range have
no date sort key, and ratings outside the three-star scale appear unrated in summaries. Folder sort
orders retain their full values when restored or updated. (accepted: fixed by W50.rc2-core-s136-verify)

## FIXED (W50.rc2-core-s138-verify, 2026-12-07) — Reopening a note could cut off a Zotero title or citation

Notes now preserves line breaks in Zotero titles and citations when saving and reopening a note.
(accepted: fixed by W50.rc2-core-s138-verify)

## FIXED (W50.rc2-core-s137-verify, 2026-12-07) — Editing a note could truncate imported metadata

Saving an unrelated field now keeps the full text of unrecognized multiline metadata, including
blank lines between paragraphs and trailing blank lines. The scratch save test also verifies the
Markdown body byte for byte. (accepted: fixed by W50.rc2-core-s137-verify)

## FIXED (W50.rc2-core-s200-verify, 2026-12-07) — Long multilingual titles could make notes unreadable

Note filenames now use up to 200 UTF-8 bytes for the title stem and cut only between whole characters.
Copies and recovered drafts keep their labels, and the full title remains in the Markdown metadata.
An embedded NUL is stripped from the filename. (accepted: fixed by W50.rc2-core-s200-verify)

## FIXED (W50.rc2-notes-s207-verify, 2026-12-07) — Formatting could skip autosave and Undo

Bold, Italic, Inline Code and link edits now schedule autosave and support Undo and Redo.
Inserting a URL with Unicode characters places the cursor after the entire link.
[Original VM reproduction](../verification/evidence/notes/W50.rc2-vm-explore-notes.md#cold-start-zotero-and-writing).
(accepted: fixed by W50.rc2-notes-s207-verify)

## FIXED (W50.rc2-core-s140-verify, 2026-12-07) — A failed Trash receipt could lose a note's folders

Notes writes the Trash receipt before moving the note and keeps its current folder placements if
the write or move fails. Put Back restores the recorded folders that still exist. For an older
Trash entry with a missing or unreadable receipt, it restores the note and reports that its previous
folders could not be read. (accepted: fixed by W50.rc2-core-s140-verify)

## FIXED (W52.onboarding-cold-start-ux, 2026-12-06) — Making the first library restarted Notes

New Library… opens a freshly created first library in the same process. The welcome screen explains
where to keep the library, and a cloud location still prompts before creation.
(accepted: fixed by W52.onboarding-cold-start-ux)

## ✅ FIXED (W52.notes-chip-vertical-padding, 2026-12-05) — Source chips crowded adjacent prose

The editor adds six points of paragraph spacing above and below Reader, Zotero and note-passage source
chips. The spacing lives in the editor's paragraph style, so Markdown saves preserve the note's bytes.
(accepted: fixed in W52.notes-chip-vertical-padding)

## ✅ FIXED (W52.notes-export-fixes, 2026-12-05) — Note-level Zotero references in Export and Print

Exports and printed notes now show the saved Zotero links and any cached citations from the note inspector.
The output uses the citation text already saved in the library. (accepted: fixed in W52.notes-export-fixes)

## ⚠️ LIMIT (W40.fix-notes-choose-store, 2026-10-29; narrowed by W49.notes-store-format, 2026-11-20) — a library inside an archive no Suite app has used is not recognised

The store is an `.archivenotes` library (File ▸ New Library… / Open Library…, owner call 24). Both refuse a
Reader archive, any place inside one, a place inside another library, and anything that is not a library
(`StoreFolderChooser.check` / `placeCheck`; the next launch checks again). A place counts as inside an archive
when a parent holds an `.archive-suite-root.json`, or when it is under an archive granted with Choose Archive
Folder…. Measured 2026-11-20 with the production entitlements: the sandbox will not list an ungranted parent but
lets `stat` see the marker in it, on the Desktop too, so an archive the Reader or Notes has opened (both write
the marker) is recognised without a grant. The earlier entry's "the parents are usually unreadable" was wrong.
What is left: an archive whose top carries no marker, because no Suite app has used it, has nothing to recognise,
so a library can be made inside it. Nothing already in the archive is changed then; the package is added beside
it. When a parent cannot be looked at at all (`stat` fails other than "not found"), Notes asks "Is it inside an
archive?" and offers Choose Archive Folder… first (accepted: owner, 2026-11-20, call 24, chose this question as
the remedy; a folder with no marker anywhere above it carries no sign to detect).

## ⚠️ LIMIT (W40.root-marker-auto, 2026-11-06) — Choose Archive Folder… gives a plain folder an archive identity

File ▸ Choose Archive Folder… now writes `.archive-suite-root.json` (kind `reader`) into a folder that has none,
as the Reader does when a folder is chosen, so the two apps agree on a folder with no step to know. It is
created once and never rewritten. It is refused, with nothing written, for a folder that holds the notes store
or is inside it, one inside or holding an archive already granted to Notes, one named like the Reader layout's
`Archival Photos` or `Archival Photos JPEGS` folder (the Reader's root is the folder holding them), one whose
parent carries a marker, and one that cannot be written. The bookmark is made before the file, so a refused
grant writes nothing. With a link in hand (the preview popover) Notes never creates one: a fresh identity
could not be the one the link names, so a folder without one is "not the archive this link was copied from".
A subfolder of an archive whose top carries a marker is refused, even when the archive was never granted
(`stat` sees the marker; measured, W49.notes-store-format). A subfolder of an archive with no marker anywhere
above it cannot be recognised, so picking one gives that subfolder an identity of its own; when a parent cannot
be looked at, Notes first asks "Is it the top folder of its archive?". No existing file is changed; the small
file can be deleted. Tests: `ReaderRootChooserTests` (scratch folders) (accepted: owner, 2026-11-20, call 24,
chose the question as the remedy; an unmarked archive carries no sign to detect).

## ⚠️ LIMIT (W49.storage-notes-zotero, 2026-11-27) — a source whose PDF cannot be read exports no tags

Copy for Zotero, Add to Zotero and the year suggestion read a source's catalogue record (SPEC/containers.md §Zotero
"Catalogue sources"), and gather an old file's tags and header only when its PDF provably carries no
catalogue identity, so that a PDF separated from its record never exports an earlier correction as current. A PDF
whose content cannot be read cannot be shown to be old: a cloud file not downloaded, a PDF locked with a password,
or one Core Graphics cannot open or whose metadata is not XML. Such a source exports its file name, container and
link with the line `Catalogue record unavailable: …`, and offers no year. Downloading the file, or opening it
without a password, makes it readable. (accepted: the identity is in the file's content, and catalogue reads never
download, SPEC/catalogue.md §Scoped reads)

## W40.fix-notes-empty-open-library-truncation (2026-12-05) — full-width library buttons

The No Library Open screen shortened **Open Library…** to **Open Librar…** on macOS 14.8.7 and 15.7.7.
Both library buttons now use their ideal widths. `NoLibraryOpenLayoutTests` checks that the buttons keep
those widths under a narrow layout proposal. The visual recheck on Sonoma and Sequoia is part of `W50.rc-reverify`.
[Sonoma audit](../verification/evidence/core/W50.rc-older-macos-functional.md)
(accepted: layout fix implemented, W40.fix-notes-empty-open-library-truncation)

## ✅ FIXED (W49.notes-lines-after-html, 2026-11-19) — Returns after raw HTML are kept

Owner call 20: keep what I type. Returns typed after text ending in raw HTML read from a file were dropped on save:
- **After an HTML block** (`<div>…</div>`, `<!-- … -->` on its own line), the Returns are kept at the end of the note,
  before a block or a chip, before text, and in a quote. The block ends at a blank line, which is written first, and
  each further Return is a line break (`</div>`, a blank line, `\` lines, then `&nbsp;`). (accepted: fixed,
  W49.notes-lines-after-html).
- **An HTML block is one newline from what follows it** in the editor, as other blocks are. The blank line that ends it
  in the file showed as an empty line, so one Return typed after it came back as two. (accepted: fixed,
  W49.notes-lines-after-html).
- **After HTML inside a paragraph** (`a <b>x</b>`), Returns are written as after any text. (accepted: fixed,
  W49.notes-lines-after-html).
- **Still dropped after an HTML block that a blank line does not end:** an unclosed `<!--`, `<pre>`, `<script>`, `<?`
  or `<![CDATA[`, or a headerless chip's opener. The block runs to the end of the text, so a Return cannot be written
  outside it. (accepted: platform fact, CommonMark ends these blocks only at their closing marker).
- **A `<div>` block that holds an unclosed opener line (`<div>`, `<!-- x`, `</div>`) now keeps its Returns.**
  Parsing with source positions whenever `<` is present keeps adjacent CommonMark HTML blocks as separate runs, and
  `MarkdownStyler` stamps each HTML block with a distinct `.noteHTMLBlockID` so `htmlBlockEndsAtABlankLine` judges
  only the last block's opening line. (accepted: fixed, W49.notes-html-block-starts).

Evidence: `verification/evidence/notes/W49.notes-lines-after-html.md`.

## Styled Markdown constructs (W49.notes-editor-constructs)

Pipe tables keep editable source, including escaped pipes, surplus cells and the alignment row.
Tables at the top level show padded columns and a shaded header. A table or footnote inside a
quote or list keeps the containing block's source together. Inline HTML with attributes,
unknown tags and unmatched tags remains visible and inert.
The Format menu updates its task completion and footnote commands as the caret moves.

## Build/test gotchas (XcodeGen + Swift Testing, 2026-07-13)

- **`xcodegen generate` must run AFTER adding files.** XcodeGen expands the globbed source dirs into an
  explicit file list at *generation* time (not synchronized groups). If you add a `.swift` file to
  `Sources/`/`Tests/` **after** generating, the `.xcodeproj` won't reference it — it silently isn't
  compiled, and `-only-testing:…/NewSuite` matches 0 tests. In a fresh worktree: write your files first,
  *then* `xcodegen generate`, then build/test. (Confirmed: 0 → N pbxproj refs only after re-generating.) (accepted: build-tool behaviour to know, not an app defect).
- **`-only-testing:` / `-skip-testing:` don't select Swift-Testing suites here** (Xcode w/ MacOSX26.2 SDK).
  A `Target/SuiteType` (or `Target/SuiteType/func`) filter selects 0 for `@Suite`/`@Test` types; the XCTest
  "Executed N tests" summary also excludes Swift-Testing results (those print as `✔ Test "…"` lines). Read
  the `✔ Test`/`✔ Suite`/`Test run with N tests` lines to confirm a Swift-Testing suite ran, not the XCTest
  summary. A bare `-only-testing:<Target>` runs everything — this is the headless smoke path (the
  `performClick:` abort that used to make it red is fixed; see the RESOLVED note in `KNOWN_ISSUES_HISTORY.md`). (accepted: build-tool behaviour to know, not an app defect).
