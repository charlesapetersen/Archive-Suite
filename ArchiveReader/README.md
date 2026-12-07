# Archive Reader

A native macOS app for reading and triaging historical PDFs, including PDFs filed by
[Archive Processor](../ArchiveProcessor/README.md). Built for historians and archivists working
through thousands of scanned documents.

Archive Reader is the *reading & triage* companion to Archive Processor's *capture & tagging*: find
tagged PDFs, list them in chronological order, filter by tag / quality / read-state, search the
OCR text, read them two-up (image + OCR text), copy text and file links, edit tags, and mark
documents Read as you go.

## Install

Requires **Apple silicon (M1 or later)** and **macOS 14 Sonoma or later**. Open the notarized
Archive Suite DMG and drag Archive Reader to Applications. [Suite downloads](../README.md#install)

Try the [Quick Start](../docs/QUICK_START.md#2-open-the-pdf-and-copy-its-page-link-in-archive-reader)
with the sample archive.

## Archive storage

Reader preserves source PDFs and images in place. In Catalogue Mode, a deliberate metadata edit
saves to the matching `<PDF filename>.archivesuite.json` record. Choosing an archive folder can
create the small identity file `.archive-suite-root.json`. Keep it with the folder so copied
archive links still work when the folder moves.

Reader also opens legacy Finder-tagged folders, where deliberate Finder-tag edits remain available.
To carry those tags forward into catalogue records, review and copy the archive using the one-way
adoption tool. Later edits to the catalogue belong in the companions.
[Legacy Finder-tag adoption](../SPEC/adoption.md) ·
[Catalogue saves and recovery](../SPEC/catalogue.md#guarded-local-saves-and-recovery)

Keep your working archive on a local disk. Cloud drives can interrupt access or split PDFs from
their companions. Reader warns when macOS identifies the selected folder as cloud-managed.

## What it does

- **Browse ordinary PDFs** by choosing **File ▸ Use Catalogue Companions for This Folder**.
  Reader selects Catalogue Mode automatically when a first scan finds catalogue companions and no
  legacy `Read` or `Unread` PDFs. It lists the PDFs and searches their existing text. A first metadata
  edit, container change, or Manual Review creates a verified catalogue companion beside the relevant
  PDF. Browsing alone writes no companion, and the original PDF bytes are preserved.
- **Find** PDFs by walking the archive folder directly. In legacy Finder-tag mode, the list includes
  PDFs tagged `Read` or `Unread`. A warm start shows the local index while Reader checks the folder
  for changes.
- **Navigation window** shows Flag, Document date, File name, File tags, Quality and Read on a fresh
  setup. Needs attention appears when the library has files to check. Use **View ▸ Columns** or
  right-click a table header to add Type, Capture marker, Container or Item fields. Right-click a header
  to choose a secondary sort. Filter by read state, file name and OCR in the top row. **Filters** opens
  quality, tags, dates and containers, with removable chips for the filters in effect.
- **Search OCR text** finds words across document OCR. Processing headers with provider and model names
  are available under **Any text** in Advanced Search. When no direct match exists in the text index,
  Reader can match a similar spelling for one word in a query of up to six words. Eligible words have
  4–24 characters and use Latin, Greek, or Cyrillic letters, including accented spellings. The preview
  highlights the spelling on the page. In Advanced Search or a Smart Folder, choose **OCR text ▸ allows similar spellings**.
  Search also finds unspaced Chinese, Japanese and Korean text, as well as Arabic, Hebrew, Greek and
  Cyrillic words. Turn on **Filters ▸ Historical Spelling Folding** to find pairs such as *iustice* and
  *justice* or *Müller* and *Mueller*. It also lets unaccented Greek and unvocalized Hebrew and Arabic
  queries find marked forms. The option starts off each time Reader opens and applies to indexed text,
  including Advanced Search and Smart Folders.
- **Container metadata** updates while the archive is open when Processor changes a folder's container file.
  Open **Filters ▸ Containers ▸ Container Levels…** to describe what the folders represent.
- **Inspector** (View ▸ Show/Hide Inspector, ⌥⌘I, as in Archive Notes; Edit Info until 2026-11-11) toggles a resizable right-hand panel for one file or a group: tags, date and Sent-with date, Quality, marker color, read state and flag — safely. It stays open while browsing, follows the selection or open document, and remembers its visibility and width.
  Catalogue fields appear when populated and can be added from **Add Field…**. In Finder-tag archives,
  open **Checks**, **Container**, or **Item type** to see the secondary fields.
- **Copy file links** (`file://` URL / path / Markdown / HTML) for single files or groups.
- **Copy archive links** (`archivereader://`, ⇧⌘L in the Selection menu or the toolbar; ⌥⌘L in a document copies its page) that
  keep working after the folder moves. To open one, paste it into Archive Notes, Apple Notes, Mail or Messages
  and click it, or paste it into Safari's address bar; Archive Reader opens the document.
- **Selection ▸ Export** saves finding aids as CSV, TSV or Markdown and references as RIS or BibTeX.
  Use the current list or the selection for a finding aid. **Copy Archival Location** copies the repository,
  collection, box and folder. **New Note in Archive Notes** creates an Inbox note with a source link to the
  selected file. The actions are also available in the row's right-click menu.
  See [Research exports and Notes handoff](../SPEC/research-exports.md).
- **Save selected segments as one PDF** from **Selection ▸ Export**. Select two or more PDF segments and
  review the document and page order. Give the export a name and choose a folder outside the archive.
  Reader creates a new folder with the PDF and its catalogue record together. The catalogue keeps each
  logical document's own details, page roles and rotations. It also records each page's source path,
  page number and source PDF fingerprint. Open the export folder in Catalogue Mode to browse those
  document records. Reader asks for a different name if the chosen name is already in use. It stops
  the export if it cannot verify a page or preserve an annotation, such as an interactive form field.
- **Mark Read/Unread** in one keystroke. The toolbar offers Mark Read for an unread selection and
  Mark Unread when its read-state files are already read. Read files drop out of an Unread view.
- **Document window**: two-up viewer (image left / OCR text right), independent per-pane zoom, a
  draggable splitter (default ⅔ : ⅓), keyboard-driven page-scroll + document cycling, intelligent copy
  (line-break-aware, de-hyphenating), and in-document Find. Preview's page views, in the document
  window and the preview sheet: **View ▸ Show Thumbnails** (⌥⌘2) is a sidebar of the scans of every open
  file, the file on view marked; **View ▸ Contact Sheet** (⌥⌘6) shows every PDF page of every open file
  as a numbered tile in one grid that fills the window and reflows when it is resized, as Preview does,
  OCR pages included, each file's heading on its first tile and the file on view tinted; the same item, now **Hide Thumbnails** (⌥⌘2 again), returns to the page alone. Click a
  thumbnail or tile to read it. Both are also toolbar buttons, and draw from the on-disk thumbnail cache. Window tabbing is disabled to keep pages and
  windows distinct.
- **Printed note links** open when you click a linked marker in the PDF. **Page Links** beside the page
  number and **Go ▸ Links on This Page** let you choose a link from a menu. Use **Go ▸ Back** (⌘[) to
  return to the passage at its previous zoom. **Go ▸ Forward** (⌘]) returns to the note.
- **View Original** in the document status bar opens the verified preservation copy behind the focused page. Search, notes and links continue to use the reading PDF.
  If the original is downloaded in Finder or restored from a backup, choose **Check again**.
- **Settings** (⌘,) groups preferences under **General**, **Reading & Copy**, and **Advanced / Library**.
- Fully keyboard-operable.

## Work with several archive folders

Choose **File ▸ Add Archive Folder…** to open another folder alongside the one already open.
When there are several folders, use **All Files** to search them together, or select an archive or
subfolder in the sidebar to narrow the results. The **+** next to **Archives** adds another folder.
Right-click an archive there to remove it from the workspace.

Search, filters, smart folders, and container values cover the open archives. If two files have the
same name, Reader shows which archive and folder each file is in. Each archive keeps its own folder
access and exclusions. In **Settings ▸ Advanced / Library ▸ Excluded folders**, choose the archive
whose exclusions you want to change. An archive link opens the file or page in the folder where it was
copied, including after that folder moves. Open that archive in Reader before following its link.

The folder opened with **Choose Archive Folder…** is the primary archive for metadata edits. Additional
folders can be browsed and cited from the same workspace. To make one of those folders the primary
archive, remove the current primary archive from the sidebar. Reader takes the next available archive.

## Review filed PDFs

From the Library, choose **File → Review Documents…** to use the selection or review the PDFs
directly inside an archive folder. Folder review also includes untagged PDFs. In the review,
mark the start and continuation pages, choose **End Document & Tag**, and enter the fields.
You can close the review mid-card and resume it from the same menu. The outline lets you
correct earlier groups and add or remove subjects across selected documents.

**Save Changes to Existing Files…** previews updates to the catalogue companions in Catalogue
Mode, or to Finder tags and item fields in legacy mode. **Review Updated Fields…** shows filed
changes you can accept as the basis for the next save while keeping your draft decisions. **Save Existing Container
Labels…** previews changes to matching filed runs, including files outside the review. Use the
Library's Edit menu to undo a verified save. Container and item-field undo belongs to the
current Reader window.

**Export Reviewed Copies…** writes a separate PDF and catalogue companion outside the archive.
It preserves the reviewed page order and records where each page came from. Keep the exported
PDF and companion together. Durable links to the original documents continue to open the originals.

## Building

Prereq: Xcode 16+ (macOS 14+ target). The `.xcodeproj` is **generated** by XcodeGen and not
committed — run bootstrap first:

```bash
./bootstrap.sh
open macOS/ArchiveReader.xcodeproj
```

Bootstrap installs XcodeGen when needed, stages the statically linked page-copy library,
and generates the project. The first build of that library needs CMake (`brew install cmake`)
and downloads checksum-pinned qpdf and libjpeg-turbo source releases. Later worktrees reuse the
local build cache. Reader uses the library in its sandbox without launching a PDF command-line tool.

Or run the launcher here (or `reader` through the suite root's launcher): it builds Release if the build
is missing or older than the Reader's sources or the shared packages it compiles in, then opens the app.
`--debug` uses the Debug build.

Headless build / CI check:

```bash
cd macOS && xcodegen generate && \
  xcodebuild -scheme ArchiveReader -configuration Debug -derivedDataPath ./build/DD build
```

Regenerate with `xcodegen generate` whenever files are added — `project.yml` is authoritative;
never hand-edit the `.pbxproj`.

The glyphless OCR regression in `SegmentPDFExportTests` attaches the published body-only and
full-book PDFs to the XCTest result. To check their PDF/A-2b conformance, export the PDF
attachments with `xcrun xcresulttool export attachments` and run `verapdf --flavour 2b` on both.

## Project docs

- [CLAUDE.md](CLAUDE.md) — authoritative project guide: Core Directive, verified corpus facts, the
  `TagWriter` safety protocol, architecture, keyboard map, options, edge-case rules, decisions.
- [AGENTS.md](AGENTS.md) — multi-agent / worktree workflow and verification policy.
- [KNOWN_ISSUES.md](KNOWN_ISSUES.md) · [POTENTIAL_FEATURES.md](POTENTIAL_FEATURES.md).

## Architecture (short)

Swift 6 · SwiftUI (+ AppKit where needed) · PDFKit · `ArchiveCore.CorpusWalker` for discovery (a direct
filesystem walk — **no Spotlight**), `CorpusWatcher` (FSEvents) for live updates and a SQLite
`LibraryIndex` for warm start · `NSURL` resource values for tags · `NSFileCoordinator` for safe
metadata-only writes · system SQLite FTS5 (no third-party deps) for the disposable content/full-text
index. XcodeGen build. v1 sandboxed to a user-granted archive root; non-sandboxed whole-Mac search is a
long-term maybe and is **not** the mere entitlement flip this file used to claim (see
`POTENTIAL_FEATURES.md`). Domain logic lives UI-free in `Core/`; what the apps share (tags, PDF reading,
durable links, the suite marker, the tag writer) is in the suite's `packages/ArchiveCore`.
