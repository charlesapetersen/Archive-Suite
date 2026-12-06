Reference detail moved out of `CLAUDE.md` by W40.docs-startup-size (2026-10-29); `CLAUDE.md` holds the rules. It adds mechanism and history; it never relaxes a rule in `CLAUDE.md`, and a rule stated more strictly here still binds.

# Archive Notes — Reference

Read on demand. The rules a session must obey, including the code invariants that used to sit inside the
Implementation Map, are in [`CLAUDE.md`](CLAUDE.md).

## Implementation Map

```
macOS/Sources/ArchiveNotes/
  ArchiveNotesApp.swift            @main; Notes + Extracts windows + Settings + FormatCommands;
                                   injects ZoteroStatusModel into both windows; NotesAppDelegate
                                   (NSApplicationDelegateAdaptor) owns the EditorFlushRegistry +
                                   applicationShouldTerminate bounded editor-flush on quit (W7-S6)
  ArchiveNotesCommands.swift       Format menu, SourceBlockCommands (⌘⇧V), ZoteroCommands
                                   (Note ▸ Attach Zotero Link…), ExtractCommands (Extract ▸ Create
                                   Extract ⌘⌥E / Append to Extract…, W7-S2), LayoutCommands (View ▸
                                   Side by Side / List Above Note, W48), DebugBlockCommands
  Store/
    RootFolderStore.swift          Security-scoped bookmark to the Notes library; none chosen (first launch,
                                   needsLibrary) or one that no longer opens leaves no store: no hidden default;
                                   records each open on Open Recent (W49.notes-library-ux)
    RecentLibraries.swift          File ▸ Open Recent: bookmark + path per library, newest first, 10 at most;
                                   in memory only under the UITest fixture; choosing one runs
                                   StoreFolderChooser.use (LibraryActions, ArchiveNotesCommands.swift)
    StoreFolderChooser.swift       File ▸ New Library… / Open Library… and a library opened from Finder: the
                                   `.archivenotes` package (com.archivenotes.library, Info.plist); adopts a
                                   library in place or makes an empty one, never replaces, refuses anything
                                   else; enclosingMarker (stat sees an ungranted parent's marker) and the
                                   "inside an archive?" question when a parent can't be looked at; opens a newly
                                   made first library immediately, and restarts for other switches.
                                   Each store has its own index file
                                   (NotesModel.indexFileName)
    RootMarkerStore.swift          Idempotent .archive-suite-root.json lifecycle
    NotesPassagePayload.swift      Copy-in-Notes → paste-into-Extract pasteboard payload
                                   (com.archivenotes.passage; snapshot bytes per segment) (W7-S1)
  Index/
    NotesIndexer.swift             @MainActor driver — incremental build, parallel extraction, search;
                                   read-only filename/title diagnostic, including unchanged-mtime renames (W9.d12d);
                                   prune via pure `pruneDecision` two-emission gate (empty-snapshot-safe,
                                   W8-S3) — refuses to prune on an empty/unsettled snapshot; init(index:)
                                   DI (one shared sqlite handle) + indexGeneration/isIndexReady completion
                                   signal + awaitSettled() the app path awaits after the disk build (W8-S7 §3.4);
                                   `failure` (unavailable/incomplete) — isIndexReady means SETTLED, not
                                   healthy, so the health claim lives here → sidebar banner (W23.m9)
    OrganizationStore.swift        @MainActor — folder tree + memberships + templates + organization.json;
                                   subtreeItemIDs(of:) cycle-safe subtree membership union (W6-S4 scope);
                                   deleteFolder + moveMembership (the MOVE seam, insert-before-delete so
                                   the item is never member-less) are all-or-nothing, and in-memory state
                                   moves ONLY after the DB transaction commits (W23.m13);
                                   beginHardDelete/endHardDelete/isHardDeleting — a UUID refcount (nestable)
                                   making BOTH minting seams (addMembership, moveMembership) refuse an item
                                   whose confirmed delete is in flight, so nothing follows a note into the
                                   Trash (W23.h3-fu)
  Links/
    NotesDeepLinkRouter.swift      Parses `archivenotes://open` and retains the latest request until
                                   `NotesModel.isIndexReady`; then hands it to the model's shared
                                   `openItem` channel exactly once (W9.b5)
    ReaderRootStore.swift          @MainActor — GUID-keyed security-scoped bookmarks to Reader roots
                                   (grant / look-up / stop-scope); the only writer of readerRootBookmarks
    SourceArchiveInfo.swift        W47.ct-zotero: a Reader source's archival location for its chip and its
                                   CSL-JSON for Copy for Zotero (ArchiveCore ZoteroExport) and the source Add
                                   to Zotero sends with its subjects as tags (ZoteroConnector); the exact granted
                                   path only, its own short scope, read off main
    ReaderLinkResolver.swift       THE archivereader:// resolve seam, in TWO stages (W23.m14): resolveExact
                                   is the walk-free main-actor stage (unknown root / containment refusal /
                                   exact hit, else .needsBasenameSearch) and `nonisolated static
                                   scanForBasename` is the off-actor basename walk — cancellable (checked
                                   every 64 entries), bounded (BasenameScan.defaultLimit, an order of
                                   magnitude above the real corpus), progress-reporting. There is NO
                                   synchronous full-walk API by design; `resolve` is async-only so a
                                   main-actor archive walk cannot be reintroduced. A search that did not
                                   finish is .searchIncomplete(scanned:), NEVER .notFound. Containment for
                                   BOTH stages is ReaderRootContainment (same file): canonical
                                   (resolvingSymlinksInPath) on both sides + component-wise ancestry, so a
                                   symlink can't leave the granted root by either door — the exact path or
                                   a basename match, which is skipped (walk continues) if it escapes (W23.l1)
  Core/
    NotesModel+TagRename.swift     Tags ▸ Rename Tag… and Merge over every note and extract (renameSubjects:
                                   one rewriteSubjects transaction per note, front matter then mirror; undoRename
                                   puts back only what it changed), recorded in each reachable archive's
                                   ArchiveCore TagChangeLog; other apps' changes read into tagChangeOffers,
                                   applied or skipped (W40.tag-rename-suite)
    NotesModel+TagsWindow.swift    Window ▸ Tags' list (ArchiveCoreUI TagsWindowModel over every note's and
                                   extract's subjects, built off the main actor) and its writer, which runs a
                                   plan through NotesNavigationModel.applyTagPlan (renameSubjects; a remove is a
                                   rename to nothing), one Undo in the Tags window (W40.tag-window-notes)
    NotesModel.swift               @MainActor UI façade (§16.1) — owns the shared OrganizationStore
                                   (+ index/root in the app path); @Published folder tree + scope;
                                   async create/rename/move/delete folders + selection scope (W6-S2);
                                   shared item source (allItems + reloadItems/replaceItems) for the
                                   per-window list VMs (W6-S3); itemsGeneration counter (bumped in replaceItems)
                                   drives the editor's reactive provenance-chip title refresh;
                                   cancellable off-main smart-folder saved-query counts (W9.d9); create/append
                                   route the extract through openItem for select+raise (W14.4 b/c);
                                   search(_:) FTS façade + createSmartFolder
                                   (W6-S4); NoteStore-backed delete path — strandedByDeletingFolder
                                   (fresh read), trashItems (to the store's Trash/, Put Back + Undo — W40.fix-notes-delete-undo; drops an index row only once
                                   NoteStore.itemExists says the note is gone, returns the survivors — W23.m12;
                                   holds OrganizationStore's hard-delete window for the whole call, so no
                                   replicate/move can follow a note into the Trash — W23.h3-fu),
                                   deleteFolderDeletingStranded
                                   (batched), titles(for:) (W6-S5); templates — @Published templates +
                                   reloadTemplates, assignTemplate/effectiveTemplate (resolver + lazy
                                   dangling-cleanup)/templates(matching:), create/duplicate/rename/delete
                                   template, newItem(kind:in:from:) instantiation (W6-S6); mutateItem
                                   write path (load→atomic .md save→one-row re-index→publish) behind
                                   setDate/setDateUncertain/setQuality (W6-S7; Quality mirrors Q1–Q3 and
                                   date mirrors existing Year/Month/Day/Decade facets on the note's own
                                   `.md`) and
                                   loadBody/setBody (W7-S1a, body markdown⇄(trailingBodyRaw,blocks));
                                   openItem(id:block:)/pendingOpen/consumeOpen — the shared cross-window
                                   jump-to-source channel + resolvePassage (W7-S3); bootstrap now runs
                                   buildIndexFromDisk (owns a NotesIndexer, (re)builds the disposable index
                                   from disk, awaits settle) + @Published isIndexReady/indexGeneration
                                   deterministic index-ready signal (W8-S7 §3.4)
    NotesNavigationModel.swift     @MainActor per-window item-list VM (full NotesFilter w/ kindFilter
                                   proxy — per-window default + persistence via persistingKindTo (W7-S4);
                                   sort / selection / displayed + displayedGeneration +
                                   instanceCounts); observes shared allItems + scope (mirrored from the
                                   delivered @Published value); recompute() = scope → user filter →
                                   keyword FTS (bm25, debounced, relevance auto-sort, generation guard) →
                                   order; clearUserFilters / saveAsSmartFolder (W6-S3/S4); replication +
                                   delete-last-instance guard — removeMembership (replicant→quiet,
                                   last→pendingDeletion modal), confirmDeletion/cancel (FRESH re-check
                                   at confirm), move/replicate, locations(of:) (W6-S5); windowKind +
                                   showingTemplates (templates-manager mode) (W6-S6)
    NotesItemDrag.swift            Pure id-only pasteboard codec (JSON [uuidString], custom UTI +
                                   .string) + ⌥=replicate/plain=move resolution; foreign→[] (W6-S5);
                                   folder providers carry a distinct type and always propose move (W9.d12c)
    NotesSort.swift                NoteSortField (title/date/kind/quality/relevance) + NoteSortDescriptor
                                   + deterministic nil-last multi-level sort over ItemSummary (W6-S3;
                                   adapts Reader LibrarySort)
    NoteTextStats.swift            Pure word/character count of a body's visible text (block headers,
                                   images, link targets, Markdown markers left out) for the inspector's
                                   Info section (W49.notes-polish-small)
    ItemSummaryDisplay.swift       Pure item-list cell rendering: displayDate (decade/year/month/day),
                                   qualityStars, displayTags (W6-S3);
                                   sourcesText (count for extracts, blank otherwise) (W7-S4);
                                   displayDate/dateColumnText(calendarsEnabled:) — day dates in the
                                   item's display calendar when Settings allows (W24.cal1-toggle)
    DisplayCalendarSettings.swift  Settings key `displayCalendarsEnabled` (default off) + `shown`: a
                                   stored ISO day in an item's calendar, Julian marked "(O.S.)";
                                   display only — front-matter `display_calendar`, never the date
    NotesFolderNode.swift          Id-keyed folder-tree node + buildNormalForest (group-by-parentId,
                                   sortOrder→name sort, distinct-subtree counts, orphan/cycle-safe)
                                   + smartFolderNodes (W6-S2)
    NotesAppSettings.swift         Browser layout/window persistence: NotesLayoutSettingsKey (an.* keys)
                                   + NotesLayoutSettings(reading:) (validated, clamped) + NotesAppSettings
                                   point-of-use accessor (window size, hidden columns) — mirrors Reader AppSettings;
                                   NotesLayoutMode + the stacked list's clamp/stackedListRange (W48);
                                   fixture-harness window closes cannot overwrite the shared size (W21);
                                   windowKindFilter(for:)/setWindowKindFilter per-window kind featuring (W7-S4);
                                   windowHiddenColumns(for:)/setWindowHiddenColumns per-window column visibility —
                                   Note window defaults to hiding the always-blank Sources column (W14.4d)
    NotesTagVocabulary.swift       Managed-token vocabulary (title-cased subjects + canonical Q1–Q3 +
                                   existing Year/Month/Day/Decade date facets; Q0/unrated has no Finder
                                   token)
    NotesTagProjector.swift        THE audited Finder-tag mirror — projects front-matter onto .md files;
                                   isScratchPath + a DEBUG scratch-write guard (test/GUI-drive contexts
                                   only, off in the real app, out of Release) mechanically refuse a tag
                                   write outside scratch (W8-S2 §5)
    NoteExport.swift               File ▸ Export… / Print… (W49.notes-export-print): NoteExportComposer (one
                                   Markdown text per item, with saved Zotero references and visible source lines),
                                   NoteExportRenderer (attributed text, PDF via a print-to-temp job, images read
                                   through AssetPathResolver), NoteExportWriter (separate or combined documents,
                                   with per-note asset paths in combined Markdown; NoteExportDestination guards
                                   all writes against the library and archive folders)
    ExtractBuilder.swift           @MainActor — selection/payload → note-passage Blocks + createExtract/
                                   append (snapshot copy via NoteStore.importAsset), defaultTitle
                                   (which is also the .md FILENAME, so its stripping pass resolves
                                   backslash escapes and exempts code spans + fenced blocks —
                                   W3.notes-image-label-trailing-backslash — and DROPS an image but
                                   REDUCES a link to its label, the label then going through the same
                                   escape pass: W3.notes-extract-title-link-markdown),
                                   extract-references-notes-only coercion; PassageSelectionSource seam (W7-S1);
                                   passagePayload (copy side) + pastedExtractMarkdown (paste side) (W7-S2);
                                   pastedExtractMarkdown(from:importingAssetsVia:) imports paste bytes into
                                   the extract's assets/ + rewrites refs on collision (W14.3)
    NotePassageSource.swift        NotePassageBlockMap (pure chip-delimited block-ordinal map, shared with
                                   the S3 jump-to-source side) + EditorPassageSource (the live
                                   PassageSelectionSource over a value snapshot of the editor text —
                                   D7 independence; snapshotMarkdown → CommonMark + inline-image bytes) (W7-S2)
    InlineImageMarkdown.swift      The ONE owner of the `![alt](path)` grammar — AND of the bang-less
                                   `[label](dest)` LINK form, since CommonMark's image is a link with a
                                   bang in front; both are built from one referenceSource(image:
                                   allowEmpty:), so they cannot drift (W3.notes-extract-title-link-
                                   markdown) — escape-aware pattern
                                   (possessive: backtracking here is waste), emit(alt:path:), the
                                   label escape/unescape pair (CommonMark ASCII-punctuation rule), and
                                   the destination pair destination(_:)/decodeDestination(_:): both of
                                   CommonMark's spellings, bare-with-balanced-parens for reading and
                                   `<…>` for writing anything with `( ) < > \`, whitespace or a control
                                   char (W3.notes-image-dest-paren — lenient read, strict write, so a
                                   hand-edited path heals on its next save). Used by MarkdownBridge's two
                                   emit sites + its parse pattern, and by ExtractBuilder — both
                                   strippedTitleLine (the SAME grammar or an escaped alt / a
                                   parenthesised path survives stripping and becomes an extract's title)
                                   and the asset re-key, which spells its string match with
                                   destinationLiteral rather than interpolating `](ref)`
                                   (W3.notes-thumb-line-duplicates-fu1). isEscapable(_:) exposes the
                                   CommonMark ASCII-punctuation set as the ONE authority on which
                                   backslashes are escapes — the title path resolves them too, and two
                                   private copies of that set is how these two came to disagree
                                   (W3.notes-image-label-trailing-backslash)
    NotePassageResolve.swift       Pure jump-to-source + provenance-chip logic over the in-memory
                                   [ItemSummary]: resolve(anchor:)→PassageResolution taxonomy, chipLabel
                                   (live title, snapshot fallback), isSourceMissing, scrollRange
                                   (#block-n ordinal→NSRange via NotePassageBlockMap), openAction
                                   (which window selects+scrolls vs reports-missing vs ignores) (W7-S3)
  Editor/
    EditorTextView.swift           NSTextView subclass (TextKit 2 enforced, undo/find, rich text,
                                   list keyboard: Tab/Shift-Tab indent, Return continue,
                                   Backspace-at-start outdent, paste/drag image + text); large
                                   styled paste defers main-actor conversion one turn (W9.d11); copy(_:) +
                                   passageCopyHandler / passagePasteHandler seams (W7-S2 copy/paste)
    MarkdownEditorView.swift       NSViewRepresentable: two-way binding, debounced write-back,
                                   freeze-during-edit, raw-toggle (⌘/), bridge-backed styled mode,
                                   selected body identity reloads before jump scroll; initial focus token
                                   retries after load; extracts reveal block 0 on load + mode switch;
                                   rebuild styled editor after raw→styled so TextKit restores chip views
                                   (W9.d12a; block thumbnails stay inline in the body by design),
                                   hard-parse-failure stays raw + reports banner (W9.d7),
                                   EditorAssetStore plumbing, onRevealBlock seam, insertBlock method;
                                   EditorFlushBox handle → force a synchronous write-back (W7-S1a);
                                   onJumpBlock + passageSummaries (chip live-title resolve) +
                                   EditorScrollRequest scroll-to-block (token-coalesced) + onScrollOutcome
                                   stale-ordinal report (W7-S3)
    NoteBodyEditorModel.swift      @MainActor — owns the editor body for ONE selected item; autosave-
                                   safe across selection switches (captures loadedID at schedule time,
                                   flush-outgoing-before-load, drops superseded loads via a generation,
                                   same-id reselect no-op); injected load/save/flushEditor seams (W7-S1a);
                                   loadedID @Published so the pane gates a jump-to-source scroll (W7-S3);
                                   flushPending() (both-debounce flush) for the app-terminate path (W7-S6)
    EditorFlushRegistry.swift      App-level per-pane flush registry (EditorFlushRegistry — each
                                   NoteEditorPane registers its flushPending on appear; paneClosed drops
                                   it only once saved, else keeps it + UnsavedDraftVault copy + Retry) +
                                   TerminateFlushCoordinator (flush OR timeout; failure → copies + Retry /
                                   Don't Quit / Quit alert). Backs NotesAppDelegate's terminate flush (W7-S6,
                                   W40.fix-notes-failed-save-close)
    MarkdownBridge.swift           Parse (Markdown→styled NSAttributedString) + serialize (back to
                                   CommonMark), both main-actor-bound by AppKit styling and attachments
                                   (W9.d11); block-header chips (<!-- block: --> → chip attachments);
                                   parseWithStatus reports hard failure for raw→styled switch (W9.d7);
                                   inline images (![alt](path)); buildInsertableBlock seam; idempotent;
                                   ordered lists renumber from each level's first ordinal (W9.d12b);
                                   onJumpBlock + passageSummaries thread note-passage chip jump + live
                                   title/missing resolve into BlockHeaderAttachment (W7-S3); underline is
                                   written <u>…</u> and highlight <mark>…</mark> (CommonMark has neither),
                                   opened and closed where the style starts and ends (TagWriter); a typed
                                   `<` that could open a tag is written `\<` (W40.notes-underline-highlight)
    MarkdownAttributes.swift       Custom NSAttributedString.Key defs (noteBlockKind, noteInlineCode,
                                   noteImageRelPath, noteBlockSource, noteHighlight, presentation-only
                                   pending thumbnail identity) + MarkdownStyler (semantic→visual) +
                                   InlineTagStyle (pairs <u>/<mark> per paragraph on parse; an unpaired
                                   or empty pair stays raw HTML; strippingTags for the search index)
    InlineImageAttachment.swift    NSTextAttachment for inline images (thumbnail + rel-path,
                                   Missing/Blocked placeholder kinds); app-wide thumbnailCache keyed
                                   by cacheKey = maxPixels + the file's VERSION (size + ns mtime,
                                   one stat) + path, derived here and never caller-supplied
                                   (W23.m11 / m11-fu); EditorAssetStore protocol
                                   (resolve → AssetResolution; resolveAsset convenience),
                                   ScratchAssetStore (test impl), ItemAssetStore (production:
                                   @MainActor sync name-reserve → async NoteStore.writeReservedAsset
                                   byte-write; single name arbiter) (W7-S5)
    AssetPathResolver.swift        THE inline-image READ seam: resolves one ![](…) reference inside one
                                   item's assets/ dir or refuses it — syntactic gate (assets/-rooted,
                                   no .., not absolute/remote) + canonical containment
                                   (resolvingSymlinksInPath + component-wise ancestry, so a symlink
                                   inside assets/ can't escape). Typed AssetResolution; `resolved`
                                   carries the canonical URL (W23.m3)
    StrayImageAdoption.swift       images a body names outside assets/: classify (inside the note's
                                   folder → copy; outside → user picks once; missing → Blocked),
                                   rewrite the references; ItemAssetStore.adoptStrayImages copies
                                   (W49.notes-auto-copy-images)
    BlockHeaderAttachment.swift    NSTextAttachment + view provider for source-block header chips
                                   (W47.ct-zotero: a Reader source's chip adds its container line and Copy
                                   for Zotero, through SourceArchiveInfo)
                                   (SourceAnchorBox ref wrapper, non-editable chip with Reveal button,
                                   TextKit 2 view provider); W4 seam: onRevealBlock callback; W7-S3:
                                   note-passage chips get a "Jump to Source" button (onJump) + prefer the
                                   source's live label (passageLiveLabel) + grey a removed source
                                   (passageSourceMissing)
    EditorFormatting.swift         FormattingState + FormattingContext (ObservableObject; currentItemID/
                                   Title/DateDisplay/Kind + weak notesModel) + EditorFormatting actions
                                   (bold/italic/underline/highlight/code/link/heading/list/blockquote/
                                   code-block/indent/
                                   outdent) + insertTestBlock + pasteSourceBlocks + createExtract/
                                   appendToExtract + makeNotePassageSource (W7-S2) + FocusedValue key.
                                   indent/outdent have NO toolbar button or Format-menu item: they are
                                   reached only from EditorTextView's Tab / Shift-Tab (outdent also from
                                   Return or Backspace on an empty list item). A Zotero block chip shows
                                   the ref's stored citation, else its item key — nothing fetches one for
                                   it except Auto-fill (only NoteZoteroInspector fetches)
    FormattingToolbar.swift        SwiftUI toolbar reflecting + driving formatting state (bold/italic/
                                   underline/highlight/code/link, heading menu, lists, blockquote, code block — no indent)
  Views/
    NotesBrowserView.swift         3-pane browsing shell (folder tree │ item list │ detail) for the
                                   Notes + Extracts windows (W6-S1); list/divider/detail in one AnyLayout,
                                   side by side or stacked (list above note, an.layoutMode/an.listHeight 160 pt up;
                                   the list gives way so the note keeps 320 pt; W48); @AppStorage panel widths + tree
                                   toggle, NotesWindowAccessor window-size persistence; owns a per-window
                                   NotesNavigationModel (@StateObject seeded from window kind); item pane =
                                   kind Picker + NotesTableView, detail = selected-item header + NoteEditorPane +
                                   NoteTagBar; NoteInspectorPanel at the window's right (an.inspector, outside the
                                   panes' layout so it runs full height stacked; View ▸ Show/Hide Inspector ⌥⌘I,
                                   toolbar an.inspector.toggle, an.showInspector/an.inspectorWidth 220–360 pt;
                                   W40.notes-detail-layout) holds NoteMetadataInspector, and NoteTagBar(inInspector:)
                                   while the tag bar is hidden; View ▸ Hide Folders/Note Header/Formatting Bar/
                                   Tag Bar (an.showTree/.showNoteHeader/.showFormattingBar/.showTagBar,
                                   W40.notes-window-panes); settled empty-library, empty-folder,
                                   and no-match guidance over the list (W9.d8)
                                   (W6-S3); .task bootstraps the store. Toolbar kind label + "New" menu (both
                                   kinds, own first; New from Template ▸ both kinds' templates; another kind
                                   goes to its window via openItem). File ▸ New Note ⌘N / New Extract ⌥⌘N =
                                   NewItemCommands via focused NewItemAction (W40.fix-notes-new-note); item
                                   pane swaps to TemplatesManagerView in templates mode (W6-S6). Hosts the
                                   hidden `an.status.indexReady` a11y probe the GUI harness polls (W8-S7 §3.4)
    TemplatesManagerView.swift     Per-window templates manager (shown in the item pane in templates mode):
                                   list all templates + New/Duplicate/Rename/Delete via NotesModel (W6-S6);
                                   selecting a template opens its body in the detail editor, which
                                   autosaves it (W9.d3). A name is edited in its row (Return, double-click,
                                   Rename…); File ▸ New Template… opens its New sheet through
                                   nav.newTemplateRequested (W40.fix-notes-templates); its row menu has
                                   Assign to Folder ▸ (W40.fix-notes-template-fields)
    TemplateInspector.swift        The inspector in templates mode: the selected template's folders (list,
                                   remove, Assign to Folder ▸ = TemplateFolderMenu) and the fields its notes
                                   start with (date + uncertain, quality, tags as deltas) via
                                   NotesModel.setTemplate*/addTemplateTag; FolderTemplateInspector = the
                                   selected folder's template picker when no note is selected
                                   (W40.fix-notes-template-fields)
    NotesFolderTreeView.swift      Left pane — mutable id-keyed folder tree (recursive ForEach / per-level
                                   DisclosureGroup + two-way @State selection sync, Smart Folders / Folders
                                   sections, All Notes pseudo-row, context-menu create/rename/delete) (W6-S2).
                                   Smart rows show live saved-query match counts, including zero (W9.d9).
                                   Sibling reorder persists sortOrder; dragging a folder onto another reparents
                                   through NotesModel.moveFolder with cycle refusal (W9.d1). Folder-row note
                                   drop delegate reads AppKit bytes/NSString, proposes plain=MOVE / ⌥=REPLICATE,
                                   captures drop-time source/modifiers before provider callbacks (W9.d12c) + batched
                                   delete-last-instance guard (fresh stranded read → §5 confirm) (W6-S5).
                                   Templates anchor row + folder "Template ▸" assignment submenu
                                   (None / each template / Manage…) → NotesModel.assignTemplate (W6-S6)
    NotesTableView.swift           Center pane — virtualized item table (NSViewRepresentable +
                                   NSTableViewDiffableDataSource<Int, UUID> + ColumnPickerHeaderView
                                   hide/show + secondary sort + ContextMenuTableView). Columns
                                   kind/title/instances/date/quality/sources/tags; sources = distinct
                                   source notes for extracts (blank for notes, W7-S4); inline title rename
                                   via Shift–Return/double-click/context menu (identity-bound, rejected save restores
                                   display); inline Quality menu (None/1–3, W9.d4); Date and Tags cells edit in
                                   place by double-click or Edit Date / Edit Tags (W40.notes-detail-layout). Adapts Reader AppKitTableView
                                   (no NSTokenField) (W6-S3). Drag source (NotesTableDataSource
                                   pasteboardWriterForRow, id-only) + accent-glyph replicant title styling (W6-S5)
    QualityControl.swift           Inspector facet buttons plus compact borderless list menu; both call
                                   the existing quality setter (W9.d4)
    NotesTagRenameSheets.swift     Tags menu sheets: Rename Tag…, Find Similar Tags… (ArchiveCore TagSimilarity),
                                   Tag Changes from Other Apps…; they only choose, the navigation model writes
                                   with one Undo (W40.tag-rename-suite)
    NotesTagsWindow.swift          Window ▸ Tags (and Tags ▸ Tags Window): the shared TagsWindowView, Show Notes,
                                   and Tag Changes from Other Apps as a section (W40.tag-window-notes)
    NoteBulkInspector.swift        The inspector with several notes selected: Quality and Tags (add on Return,
                                   ✕ removes) for them all, each note saved on its own; `NoteBulkTags` counts
                                   the tags across them, also for the row menu's Remove Tag (W49.notes-multiselect-actions)
    NotesFilterBar.swift           Item-list filter bar: kind segmented control · keyword search (FTS,
                                   bm25 relevance as-you-type) · quality ★1–★3 toggles · tag chips
                                   (all must match; Any is Advanced Search's) · year date range + its own
                                   clear · Advanced Search button · Save-as-Smart-Folder / Clear All (W6-S4,
                                   W40.fix-notes-filter-bar); the Reader's In effect row of removable
                                   chips (`Models/NotesActiveFilters.swift`), led by an unsaved Advanced
                                   Search with Edit…; Clear All leaves that search too, a smart folder
                                   stays (W40.fix-notes-clear-all-advanced)
    NotesAdvancedSearchSheet.swift The Advanced Search form: rule rows, live count, Search, Save as Smart
                                   Folder…, Edit Smart Folder… in place (W40.notes-advanced-search)
    NameEntrySheet.swift           The one "give it a name" sheet (folders, templates, smart folders):
                                   focused field, Return/Escape, no blank names (W40.fix-notes-visual-polish)
    LocationsInspector.swift       Inspector "Locations" — every folder the selected item is in, each
                                   a scope shortcut + guarded Remove (replicant→quiet, last→modal) (W6-S5)
    (DateFieldEntry.swift          moved to ArchiveCore Tags/ in W40.suite-date-design, the suite's one date field)
                                   Pure rules behind NoteMetadataInspector's date fields: `parse` reads
                                   one typed date at the precision typed (1960s, 1968, March 1968,
                                   12 March 1968, 1968-03-12; no picker, no Set/Clear — applied on
                                   Return or leaving the field, emptied clears; W40.fix-notes-date-entry),
                                   `commit` composes the written string, and the note shown when a day
                                   the month cannot have is dropped (W23.l4). An empty date or a whole
                                   day is typed in the item's display calendar (when Settings allows)
                                   and converted to the ISO day (W24.cal1-validator)
    NoteTagBar.swift               The tag bar under the editor (an.tagbar, W40.notes-detail-layout): tags as
                                   tokens with a remove ×, wrapping to 3 lines then scrolling (FlowLayout);
                                   `edits` turns the list's Tags cell into adds/removes. Add/remove subjects through ArchiveCoreUI's SubjectEntryField
                                   (W40.fix-notes-tag-entry): autocompletes from other notes' tags,
                                   Return/comma add and keep the keyboard, Tab takes the suggestion, no
                                   Add button; edits queue and save in order. Retries the exact failed
                                   delta rather than silently dropping it (W9.b3). The Retry button is
                                   per-session view state (@State failedEdits), gone after a relaunch; what survives is
                                   NoteStore's pending-subjects journal, so the user repeats the edit and
                                   it still removes the old subjects. Nothing retries automatically
    NoteTitleTextField.swift       AppKit inline-title field: Return/Escape/blank semantics and
                                   identity-guarded failed-save restoration (W9.b3); also the list's Date
                                   cell (commitsEmpty: an emptied date clears; DateFieldEntry.listEdit)
    NoteTagsCellField.swift        The list's Tags cell while edited in place (double-click / Edit Tags):
                                   a token field over the cell with TagEntry autocompletion; Return or
                                   leaving saves to the item it began on, Escape writes nothing
    NotesContextMenu.swift         Item-row NSMenu builder (closure-trampoline): Add to Folder ▸ /
                                   Open (also focuses the editor) / Reveal / Copy Link (W9.b9) / Duplicate
                                   (⌘D, DuplicateNoteFlow; W49.notes-polish-small) / New from Template / Set Quality +
                                   confirmed whole-item Delete; Export… / Print… of the clicked rows
    NoteExportFlow.swift           The folder panel (remembered format, optional Combine into one file
                                   in list or oldest-first order), alerts and print panel. Saves every open editor first.
                                   (W9.d2); Add/Move folder and scoped Remove — the a11y/keyboard drag path (W6-S5)
    NotesWindowAccessor.swift      NSViewRepresentable reaching the hosting NSWindow (restore/remember
                                   window size, DV-1 pattern; Reader's WindowAccessor is private)
    NoteEditorPane.swift           Center pane: FormattingToolbar (raw toggle at its row's end; raw or bar
                                   hidden, the toggle floats in the editor's corner) + MarkdownEditorView,
                                   BOUND to the selected item's body via NoteBodyEditorModel (load-on-
                                   select + autosave + flush-on-switch, W7-S1a); publishes the item's
                                   id/title/date to FormattingContext for W7 Create-Extract; wires
                                   Reveal (NSWorkspace.open) + Preview (popover) callbacks; W7-S3 jump-to-
                                   source: onJumpBlock→NotesModel.openItem (publish) + observes pendingOpen
                                   → openAction → select + scroll-to-block (consume, gated on loadedID)
    PanelDivider.swift             Draggable divider (copied from Reader), either axis: a native AX splitter
                                   over a width, or (axis .vertical) the stacked list's height (W48)
    NotesSettingsView.swift        ⌘, Options — Zotero section (enable / clipboard-detect / citation
                                   style / advanced host+port), @AppStorage-bound (§D.8); Dates
                                   section "Show dates in other calendars" (W24.cal1-toggle). Enable,
                                   clipboard-detect and style apply at once; host+port are read only at
                                   launch (ArchiveNotesApp builds the ZoteroClient once), so a changed
                                   port needs a relaunch
    ThumbnailImageCache.swift      @MainActor NSCache<NSString, NSImage> (300 count / 64 MB)
    NotesPDFPaneView.swift         Notes-side PDFPaneController + PDFPaneView (read-only, no-persist)
    ReaderPreviewPopover.swift     NSPopover PDF preview via ReaderLinkResolver; degrade messages for
                                   needsRootGrant / renamedCandidate / notFound / searchIncomplete
                                   (renamedCandidate is a message naming the found file — no button to
                                   preview, open or re-link it; searchIncomplete says the search "did not
                                   finish… may still be there").
    PreviewCloudFile.swift         The preview's open: never downloads a dataless cloud placeholder
                                   (stat + guarded open); "Download and Show" downloads on request
                                   (W49.notes-s007-fix).
                                   Shows the walk-free answer immediately and, when a basename search is
                                   needed, a live "N items checked" state it cancels on dismiss/re-show
                                   (PreviewSearchModel, generation-scoped so a finished search's straggler
                                   ticks can't inflate the next one's count) (W23.m14).
                                   SourceBlockPreviewState (ObservableObject bridge for @EnvironmentObject;
                                   archive grant revisions refresh round-up year suggestions)
    CollectionRecordLookup.swift   W46.settings-reader-notes: the Processor's record of each collection a note's
                                   linked PDFs sit in (ArchiveCore CollectionSettingsRecord), under granted roots
                                   only, with RoundupYearSuggestion's scope lease and checks; at most four; the
                                   inspector shows them with ArchiveCoreUI's CollectionRecordContent
    RoundupYearSuggestion.swift    Exact linked-PDF year reads in already-granted roots; own short scopes,
                                   marker/containment checks, cancellation, no scans or automatic writes
  Zotero/
    ZoteroSelectLink.swift         Pure total parser for zotero://select/… links (§D.2)
    ZoteroClient.swift             actor — probe cascade (BBT→localAPI→unavailable), CSL fetch,
                                   citation fetch, in-memory cache, injected ZoteroTransport (§D.3/D.4);
                                   URLSessionZoteroTransport has an init(session:) DI seam (W8-S5 tests)
    ZoteroAutoFill.swift           CSL→front-matter mapping (date+precision/title; never authors) +
                                   AutoFillPlan (per-field diff, fill-empty default policy) (§D.4/D.5)
    ZoteroAutoFillModel.swift      @MainActor confirmation view-model + exact-one attached-reference
                                   resolver: per-field toggles; confirm delegates to NotesModel's atomic
                                   transaction, refreshes a source-block display or note ref citation,
                                   cancel writes nothing (§D.5, W9.b1)
    ZoteroAutoFillSheet.swift      SwiftUI confirmation sheet: field-by-field current→proposed diff,
                                   Cancel/no-write and Apply/error states (W9.b1)
    ZoteroClipboardDetect.swift    Pure clipboard-detect: (pasteboard string, attached links) →
                                   fresh ZoteroRef? (canonical-dedup); no NSPasteboard dep (§D.5)
    ZoteroStatusModel.swift        @MainActor bridge: backend availability (cancellable Task),
                                   frontmost-gated clipboard detection (changeCount-gated, no timer),
                                   and CSL + configured-style citation fetch for auto-fill (W9.b1)
    ZoteroUITestTransport.swift    DEBUG-only in-process deterministic Zotero responses, gated by the
                                   GUI test launch argument; never opens a socket (W9.b1)
    ZoteroChipView.swift           Reusable Zotero pill (SwiftUI) + pure ZoteroChipPresentation
                                   (label/glyph/a11y); click → NSWorkspace.open(selectLink) (§D.5)
    NoteZoteroInspector.swift      Note-level Attach to note + persisted citation chips (W9.b2), separate
                                   from editor source blocks; save link first, fetch citation with spinner /
                                   offline warning + Retry. Model transactions preserve concurrent edits.
                                   Editor clipboard dedup uses the selected note AND its source blocks,
                                   re-evaluating on selection/store changes with unchanged clipboard bytes.
    ZoteroSettings.swift           ZoteroSettingsKey + ZoteroSettings (validated resolve from
                                   UserDefaults, defaults, clientConfig) + ZoteroSettingsStore
                                   (point-of-use accessor); gates probe/clipboard-detect (§D.8)
  Sources/
    SourceBlockPaster.swift        Pasteboard → source blocks: custom UTI + plain-text URL fallback,
                                   thumbnail asset import, entry-count cap (100); W9.b4 render fallback
                                   keeps its durable block before asynchronously upgrading the thumbnail
    PassagePasteboard.swift        com.archivenotes.passage codec (W7-S2): write/read NotesPassagePayload
                                   (custom UTI + plain-text fallback) for copy-Notes → paste-Extract (§5)
  Views/
    SourceBlockThumbnailRenderer.swift  Exact-known-root Reader page resolver + scoped `PDFThumbnailer`
                                   render for text-only pasted page links; no prompt, scan, or root mutation

macOS/Tests/ArchiveNotesTests/
  ArchiveCoreWiringTests.swift     DurableLink/RootMarker from Notes target
  NotesAppSettingsTests.swift      20 tests: isolated-defaults layout persistence/clamping, including
                                   harness-close suppression + ordinary-close write-through (W21)
  NotesFilterTests.swift           NotesFilter defaults/isEmpty/Codable/Equatable + matches (all facets,
                                   ALL/ANY, date range, membership), tolerant decode (W6-S4)
  NotesAdvancedSearchTests.swift   Every rule field/operator, groups, the filter-bar conversion against
                                   NotesFilter.matches, text rules on a real FTS5 index, the model end to
                                   end (unsaved scope, save, edit in place, counts) (W40.notes-advanced-search)
  NotesReplicationTests.swift      16 Tier-2 scratch-store tests: guard (replicant-quiet / last→pending
                                   no-mutate / confirm→Trash / cancel-noop / fresh re-check TOCTOU ×2 /
                                   captured-value confirm), move/replicate (incl. smart-folder refusal),
                                   batched folder-delete, stranded fresh read, locations (W6-S5)
  NotesItemDragTests.swift         6 tests: id-codec round-trip, malformed/foreign→[], ⌥/plain op (W6-S5)
  NoteStoreTests.swift             20 tests: create/load/rename/delete/allItemIDs/assets/sanitize/mdURL;
                                   repeated-save body/header/thumb fixed points on scratch stores
  RootMarkerStoreTests.swift       6 tests: fresh/idempotent/corrupt-guard/empty-preserved/concurrent-first-touch/JSON-round-trip
  NotesTagProjectorTests.swift     9 adversarial tests: unreadable-abort, lossless, remove-only-managed,
                                   collision-dedup, verify-re-read, no-label, concurrent-third-party,
                                   boundary-guard, recover-managed
  NotesTagProjectorSafetyTests.swift  17 crown-jewel safety tests (W8-S2/W19.q4/W9.b3, Tier-2, scratch .md +
                                   data-fork byte-equality): §3 read-failure aborts (no []-coercion,
                                   neighbors untouched), concurrent-projections-never-corrupt (both racing
                                   subjects survive — §10 closed the lost-update race, W15.tu4), §5 unmanaged-tag
                                   lossless + legacy-marker strip, §6 "ArchiveSuite" as an ordinary subject,
                                   §8/§9 disk-backed
                                   verify + reconcile-via-fresh-delta, §5 no-op no-mtime-churn,
                                   title-casing, Q1→Q3 / Q0-clears quality projection, §7 label-never-
                                   written, isScratchPath predicate + scratch-guard-live-under-XCTest;
                                   metadata-edit extension covers UUID rename, subject retry/relaunch,
                                   facet ownership and concurrent deltas
  NoteMetadataEditingTests.swift   Tier-2 scratch store edits: UUID-folder rename + body/label/unmanaged
                                   tag preservation; subjects/retry/relaunch, date ownership transfer,
                                   and concurrent body/title/tag deltas (W9.b3)
  NoteTitleTextFieldTests.swift    Inline Return/Escape/blank/rejected-title semantics without a window
                                   (W9.b3)
  QualityWriteTests.swift           9 scratch-store tests: 0...3 canonicalization, Q1...Q3 projection
                                   + clear, unrelated-tag/label preservation, Q-looking-subject ordering,
                                   and actor-revision Q1→Q3 / Q3→body race reconciliation for Finder tags,
                                   index, and live list
  DateTagProjectionTests.swift     Six scratch-store date cases: decade/year/month/day transitions + clear;
                                   date-looking subjects/external matching tags + parser precedence; date +
                                   Quality coexist; stale body/date race; template creation; malformed and
                                   unsupported-width dates invent no facet (W19.date); ExtractCommandTests
                                   separately pins default-date projection when an extract is created
  NotesIndexTests.swift            16 tests: bm25 ordering, sanitizer, mtime-skip, prune, WAL,
                                   search, summaryRoundTrip, org tables exist; + W8-S3: reindex-
                                   replaces-body, prune-gate ×4 (empty-snapshot-never-wipes /
                                   two-emission / transient-drop / confirmed-only), org-graph DB
                                   persist+reload (folders+memberships+template assignments)
  NotesIndexReadyTests.swift       7 tests (W8-S7 §3.4): NotesIndexer completion signal (fresh-not-ready,
                                   empty-scope-settles, build-indexes+settles, awaitSettled idle fast-path,
                                   coalesced-chain-settles-once) + NotesModel.buildIndexFromDisk (populates
                                   list + flips ready; no-indexer store still ready)
  NotesIndexRecoveryTests.swift    4 tests (W23.m9): open() is all-or-nothing — a corrupt file (SQLite opens
                                   it, then fails on the first PRAGMA) must leave NO handle, so replacing the
                                   file and reopening works; org tables reachable on the retry; close ×2 safe
  NotesIndexerFailureTests.swift   9 tests (W23.m9): query/summary + build over a dead index report
                                   `.unavailable` instead of an empty answer; a failed build STILL settles
                                   (the guard against hanging awaitSettled/bootstrap); recovery clears it;
                                   NotesModel surfaces it (real notes + dead index ⇒ Ready but reported);
                                   Outcome→Failure mapping + message plurals
  OrganizationStoreTests.swift     13 tests: system-folder seeding, create/rename/move(cycle-guard)/
                                   delete(reparent+orphans), replication add/remove/wasLastInstance/
                                   forceRemove, template assignment+inheritance, JSON+DB round-trip
  OrganizationFileTests.swift      3 tests: round-trip, loadMissing, atomicWrite
  OrganizationAtomicityTests.swift 16 tests (W23.m13, Tier-2): deleteFolder / move / deleteTemplate are
                                   all-or-nothing, memory never ahead of the disk. Real SQLite fault
                                   injection — a BEFORE DELETE…RAISE(ABORT) trigger via the DEBUG-only
                                   NotesIndex.executeForTesting seam, TARGETED BY ROW for the batch case
                                   (an all-rows refusal can't tell a rollback from a half-applied batch);
                                   2 fixture-honesty tests; the divergence tests compare memory AGAINST
                                   the DB, since pre-fix memory alone looked correct
  HardDeleteWindowTests.swift      10 tests (W23.h3-fu, Tier-2): nothing may be filed onto a note being
                                   trashed. 5 on the refcount itself (both minting seams refused, nesting
                                   composes, an unbalanced end is a no-op, per-item scope); 3 drive a real
                                   replicate/move INTO the open window from the DEBUG-only
                                   NotesModel.hardDeleteWindowHookForTesting seam (deterministic — the
                                   production race is sub-millisecond, so racing tasks would prove nothing),
                                   over both hard-delete callers; 2 on window balance, incl. a trash the
                                   disk refuses (UF_IMMUTABLE) leaving the survivor still fileable
  VirtualFolderReplicationTests.swift  7 tests (W8-S4, §1.5, Tier-2): item-in-K-folders=K-memberships,
                                   replicate=membership-row-not-a-copy, remove-replicant-only, remove-
                                   last→.wasLastInstance (fires ONLY on the last, no mutation), moveFolder-
                                   preserves-memberships, smart-folder=query-with-zero-rows, cycle-guard-on-
                                   reparent — all on a scratch OrganizationStore (temp index.db)
  ItemSortDateTests.swift          13 tests: (date,precision)→sortDate parity table (decade/year/month/day/
                                   medieval-842/uncertain/malformed/no-precision) + W8-S4 cross-impl parity
                                   guard (Item.sortDate ≡ ArchiveCore DocumentTags.sortDate — divergence tripwire)
  TemplateTests.swift              19 tests (W6-S6): TemplateResolution (nearest-ancestor / self-over-
                                   ancestor / blank / dangling-reported / dangling-fall-through / cycle),
                                   NoteStore template CRUD + no-leak + rename-on-save, NotesModel
                                   assign/effective-dangling/delete-clears-assignments/new-from-template/
                                   blank-defaults-Inbox+Extracts/kind-filter; template fields carry into a
                                   new note, tag deltas, a tagged template's note mirrored to Finder (the
                                   template file untagged), foldersAssigned (W40.fix-notes-template-fields)
  TemplateInspectorRenderTests.swift  2 headless render guards: the template and folder inspectors draw,
                                   seeded with the stored values (W40.fix-notes-template-fields)
  EditorBindingTests.swift         9 tests: TextKit 2, undo/find bar, raw-mode font, write-back
                                   flush, programmatic suppress, mode-switch undo-clear/text-preserve,
                                   lint (no .layoutManager in Editor/); serialization debounce/flush
                                   preserves the latest snapshot (W9.d12b)
  MarkdownBridgeTests.swift        31 tests: per-construct idempotency (h1–h6, bold, italic,
                                   bold+italic, inline code, link, ul, ol, blockquote, code block,
                                   code block+lang), mixed doc, second-round-trip no-op,
                                   unknown-styling-drops-text-preserved, Apple-parser semantic
                                   snapshots, block-kind stamping, text-never-dropped; + W8-S1:
                                   attributed→md→attributed structural idempotency (per-char
                                   fingerprint), mid-paragraph unsupported-attr degrade, relative
                                   image-ref through bridge
  AssetPathResolverTests.swift     11 tests (W23.m3): the read-seam resolver in isolation, on mktemp
                                   items/{A,B} — reported ../OTHER traversal, traversal from inside
                                   assets/, escaping symlink, symlink into a sibling assets-elsewhere/,
                                   non-assets / absolute / ~ / remote refs all refused; own asset,
                                   nested subdir, same-item symlink, symlink-aliased item dir resolve;
                                   dangling ref stays .missing. Each escape case first asserts the bytes
                                   ARE reachable under the pre-fix rule
  InlineImageReadSeamTests.swift   8 tests (W23.m3): the resolver's two consumers honour it — renderer
                                   shows Blocked (not another item's image) with rel-path + serialization
                                   intact, Missing stays distinct, both placeholders draw differently;
                                   ItemAssetStore/ScratchAssetStore containment, nil-itemID resolves
                                   nothing; a passage snapshot embeds only the item's OWN bytes
  NotesFrontMatterTests.swift      9 tests (W8-S1): all-known-keys round-trip, unknown-key byte-for-byte
                                   (canonical) + repositioned-preserved, minimal-defaults, missing-id
                                   typed-throw, edge-whitespace-scalar characterization, + seeded
                                   splitmix64 fuzz (2000 garbage→no-crash/typed-only; 600 corrupt-fronts
                                   →idempotent-or-typed + unknown-never-dropped; 400 well-formed Items
                                   →byte-idempotent). Found+fixed the flow-list quote data-loss bug.
  BlockHeaderTests.swift           6 tests (W8-S1): every §6 kind round-trips, unrecognized header
                                   fields verbatim, headerless-body=single-freeform-region, malformed
                                   header degrades to freeform (text preserved), canonical §6 wire
                                   strings parse
  FormattingActionTests.swift      22 tests: per-action apply-then-serialize (bold, italic,
                                   inline code, bold+italic, link apply/remove, h1/h2/heading→plain,
                                   ul/ol/blockquote/code-block toggle + toggle-twice-no-op), state
                                   query (bold/heading/list reflected correctly)
  ImageSerializationTests.swift    13 tests: attachment↔![alt](path) round-trip, missing-asset
                                   preserves path, multiple/empty-alt/second-round-trip, image+bold,
                                   scratch-store write+disambiguate+resolve, attachment metadata,
                                   downsample, parse-with-asset-store
  BlockChipTests.swift             22 tests: multi-block round-trip, reader-page/zotero/note-passage,
                                   unknown-fields preserved, absent-header=freeform, malformed tolerated,
                                   chip-first-char, consecutive-chips, second-round-trip-no-op,
                                   header line/fixed-point table (including hostile field values), thumb
                                   insertion/deletion/escaping, insert-block seam, leading-text preserved
  SourceBlockPasterTests.swift     28 tests: payload→entries (page/doc/invalid/oversized/multi/
                                   terminator-bearing-rel), scanURLs (page/doc/multi/non-archive/empty/
                                   non-PDF; and W3.notes-paste-url-line-split: two links over LF·CRLF·
                                   lone-CR, plus page/doc pairs over paste-only VT·FF·U+2028·U+2029,
                                   parser-scope guard, single terminated line, blank/junk lines,
                                   percent-encoded %0D rejected), thumbnail
                                   import (page/doc/collision), pasteboardHasArchiveLinks (UTI/text/no),
                                   readPasteboard (UTI/text/empty), block header §6 round-trip
  PasteboardPassageTests.swift     18 tests (W7-S2): write→read round-trip (incl. asset bytes),
                                   plain-text fallback, prefer-UTI, degrade nil (text-only/malformed/
                                   empty), payload→note-passage blocks bridge, notes-only coercion
                                   (keep well-formed / drop reader-source + malformed→freeform);
                                   passagePayload (selection→payload) + pastedExtractMarkdown (paste
                                   side) + copy→paste provenance round-trip + system-RTF representation
  ExtractCommandTests.swift        6 tests (W7-S2): NotesModel.createExtract (files in Extracts home +
                                   indexed/listed + on-disk note-passage block) / into explicit folder /
                                   empty-selection no-op+status / appendToExtract cross-note segment /
                                   existingExtracts sorted
  NotePassageSourceTests.swift     13 tests (W7-S2): blockRanges (empty / plain / prose+chip / starts-with-
                                   chip / two-chips, all disjoint-covering), selection→passage (single /
                                   cross-block / empty / discontiguous-in-doc-order), snapshotMarkdown
                                   (serialize / image-bytes-by-bare-name / empty), live-init value-copy
  NotePassageResolveTests.swift    20 tests (W7-S3): resolve ×4 outcomes, chipLabel live/fallback/format,
                                   isSourceMissing, scrollRange in/out-of-range/nil/empty, openItem token
                                   re-fire, resolvePassage, openAction (select-scroll / kind-mismatch
                                   opens the featuring window (W9.b5-fu1) / extract target /
                                   missing-on-note-window-only)
  ReaderLinkResolverTests.swift    resolve/unknown-guid/missing/renamed/traversal/grant/wrong-guid/
                                   special-chars + Notes deep-link router (including pre-index hold,
                                   one-time forward, repeat) + root-store; an unavailable saved root
                                   requests access before any basename scan, never a false missing-source result
  ReaderLinkScanTests.swift        10 tests (W23.m14): resolveExact defers the walk (and still answers
                                   the cheap cases); the walk runs OFF the main thread even when started
                                   from it (proved structurally — the raw progress callback runs on the
                                   scanning thread, so Thread.isMainThread answers directly); bound and
                                   cancellation both report .searchIncomplete, NEVER .notFound; cancel
                                   lands mid-walk and stops it early (gated on a parked progress tick, so
                                   it's deterministic, not a race); an unwalkable root isn't absence; the
                                   fallback still finds a moved file; progress reaches the main actor and
                                   its readout is monotonic + generation-scoped
  ReaderLinkContainmentTests.swift 10 tests (W23.l1): a symlink can't leave the granted root by either
                                   door — escaping file/dir symlink refused on the exact path, escaping
                                   basename match skipped by the walk (and the contained twin still
                                   offered); each escape case first asserts the PRE-FIX rule accepted the
                                   fixture, so none is vacuous. No-regression side: in-root symlink
                                   resolves, symlinked ANCESTOR root resolves, dangling symlink still
                                   falls through to the search; plus the predicate itself (component-wise
                                   ancestry, both path spellings of one file)
  DurableLinkE2ETests.swift        4 tests (W8-S9): the durable-link scenario — link round-trip +
                                   resolve, computer-move re-grant by GUID, unknown-GUID/wrong-folder
                                   needs-regrant (never silent), renamed-candidate; hermetic (scratch
                                   temp dirs + snapshot/restore readerRootBookmarks)
  SourceBlockViewTests.swift       7 tests: ThumbnailImageCache (set/miss/removeAll), controller
                                   no-crash, chip Reveal+Preview buttons, MarkdownBridge onPreview
                                   threading, buildInsertableBlock preview, reveal URL validation
  ZoteroClientTests.swift          23 tests: probe (BBT/localAPI/unavailable/cache-TTL/reset),
                                   fetch CSL (BBT/localAPI/cache-hit/unavailable-throws/citation/group),
                                   CSL mapping (year/month/day precision, literal/given-family name parse),
                                   cache store (round-trip/loadMissing/cacheKey) — via a protocol-level
                                   ZoteroTransport stub (never builds a URLSession)
  ZoteroLocalServerTests.swift     5 tests (W8-S5, §1.8): the REAL transport over an in-process
                                   URLProtocol stub (no network egress) — item metadata parse+auto-fill
                                   +citation, attachment ref parse/fetch (D8), multi-ref note round-trip
                                   +fetch, degrade-when-down (closed→.unavailable, never throws to caller),
                                   bounded request timeout (hang→URLSession timeout fires). Pointed at a
                                   non-default port to prove the Config base-URL seam
  ZoteroAutoFillTests.swift        28 tests: CSL date-parts→precision (year/month/day, 3-digit year,
                                   out-of-range m/d, raw-year fallback, no-decade), title mapping,
                                   authors never proposed, AutoFillPlan fill-empty/replace/no-op, apply-selected,
                                   view-model confirm/cancel (fill-empty, replace-with-confirm,
                                   no-write-on-cancel, stamps only the matching ref), plus scratch
                                   atomic commit for a source-block attachment preserving a concurrent body edit (W9.b1)

packages/ArchiveNotesCore/Sources/ArchiveNotesCore/
  Models/
    NotesFilter.swift              The filter bar's state + matches(_:folderItemIDs:) (kind/quality/
                                   date-range for any own date and optional sent-with date —
                                   /tags ALL|ANY/title-substring/graph folder-membership/round-up),
                                   tolerant init(from:) (W6-S4). Smart folders store rules instead:
    NotesAdvancedSearch.swift      Advanced Search rule tree (W40.notes-advanced-search): fields, rows,
                                   groups, NotesRuleContext (FTS hits + folder subtrees), filter-bar →
                                   rules (NotesAdvancedSearch(filter:keyword:)), narrowed(by:). What a
                                   smart folder's queryJSON holds and what NotesModel.scope is. Shared
                                   parts: ArchiveCore Search/AdvancedSearchRules.swift
    MarkdownSearchText.swift       Removes inline tags for search and passage matching
  Store/
    Item.swift                     Item/UnknownKey domain models; normalizedDate is THE
                                   write-path date normalizer (decade floors; month/day downgrade to the
                                   finest precision the string supports — incl. an impossible day, W23.l4)
    Template.swift                 Template projection (id/name/kind) + pure TemplateResolution
                                   (nearest-ancestor walk + dangling detection, §16.4) (W6-S6)
    FrontMatterCodec.swift         YAML front-matter codec; `additional_dates` holds own date maps
                                   and one `sent_with` entry. Unreadable entries round-trip verbatim.
    BlockParser.swift              Block/SourceAnchor + HTML-comment header parser
    NoteStore.swift                actor — UUID-folder CRUD, atomic writes, coordinated Trash delete
                                   (file-presenter refusal preserves the note, W9.d12c) and assets;
                                   container-generic workers also back template storage under
                                   Templates/<uuid>/ (create/load/save/delete/allTemplates) (W6-S6);
                                   writeReservedAsset (pre-named, no re-disambiguation, never-overwrite,
                                   component-boundary) + nonisolated static path helpers + rootURL (W7-S5);
                                   allItemRefs() read-only enumeration for the full index (re)build (W8-S7)
    SourceAnchor+NotePassage.swift note-passage provenance anchor factory + notePassageTarget parser
                                   (reuses ArchiveCore.DurableLink §8.2 URL) (W7-S1);
                                   [Block].distinctSourceNoteCount for the extract Sources column (W7-S4);
                                   notePassageSourceUsage groups inspector provenance by source (W9.d10)
  Index/
    NoteIndexRow.swift             NoteIndexRow (extraction payload) + ItemSummary (list/sort projection);
                                   both carry sourceCount/sourceNoteCount (distinct source notes) (W7-S4)
    NotesIndex.swift               actor — FTS5 + items table + org CRUD (folders/memberships/templates);
                                   extract_sources serves reverse provenance by source note UUID (W52.notes-extract-back-index).
                                   First open against an older cache marks extracts for a Markdown reread;
                                   the normal indexing pass backfills them and retains the folder graph.
                                   allSummaries() list projection (W6-S3); items.source_count column +
                                   additive migration (W7-S4); open() is ALL-OR-NOTHING — a failed
                                   PRAGMA/migration/schema step discards the handle (W23.m9);
                                   multi-row org transactions deleteFolderGraph / moveMembership /
                                   deleteTemplateAssignments — whole methods, NOT an exposed BEGIN/COMMIT
                                   (invariant: no suspension between BEGIN and COMMIT) (W23.m13)
    OrganizationRecords.swift      Folder, membership and template-assignment records
    OrganizationFile.swift         Atomic export/import of org graph to organization.json
  Zotero/
    ZoteroRef.swift                ZoteroRef/ZoteroLibrary/ZoteroRefKind value types (§D.1)

packages/ArchiveCore/              Shared read-side contract — see root CLAUDE.md repo map
  Tags/                            DocumentTags, GeneratedTags, TagReading, TagEditing, TagWrite
  PDF/                             ExtractedContent (PDFHeaderParser), PDFFormatStatus
  Links/                           DurableLink, RootMarker, ArchiveLinkPayload + UTI
  Thumbnails/                      PDFThumbnailer actor, ThumbnailCacheKey (disk LRU)
  Calendars/                       DisplayCalendar: show a stored ISO day as Julian / English-1752 /
                                   French Republican / Hebrew / Islamic and back (W24.cal1-core);
                                   display only — storage and GregorianDay unchanged
```

The map grows with each wave (W2 storage, W3 editor, W4 linking, W5 Zotero, W6 viewers,
W7 extracts, W8 tests).

## §Keyboard map (the menu bar — `ArchiveNotesCommands.swift`; checked by `MenuShortcutTests`)

Audited across the suite by `W40.fix-suite-shortcuts` (2026-11-06); the shared table, with the keys each command has
in the Reader and the Processor, is in `ArchiveReader/REFERENCE.md` §Keyboard map, *Across the suite*.

| Menu | Command | Key |
|---|---|---|
| File | New Note · New Extract · New Template… | `⌘N` · `⌥⌘N` · — |
| File | Choose Archive Folder… · New Library… · Open Library… | `⇧⌘O` (the Reader's key) · — · — |
| File | Export… · Export Listed… · Page Setup… · Print… (W49.notes-export-print) | `⇧⌘E` · — · `⇧⌘P` · `⌘P` |
| Edit | Paste as Source Block(s) | `⇧⌘V` |
| Edit | Find ▸ Find… · Find Next · Find Previous · Use Selection for Find (the Mac's own, `TextEditingCommands`; the editor's find bar) | `⌘F` · `⌘G` · `⇧⌘G` · `⌘E` |
| Edit | Search Library · Advanced Search… | `⌥⌘F` · `⇧⌥⌘F` |
| Go | Back · Forward | `⌘[` · `⌘]` |
| Go | Enclosing Folder · All Notes · Inbox | `⌥⌘←` · — · — |
| Go | Previous Note · Next Note | `⌥⌘↑` · `⌥⌘↓` |
| View | Focus Folders · Focus Notes List · Focus Editor · Focus Inspector | `⌘1` · `⌘2` · `⌘3` · `⌘4` |
| View | Show/Hide Folders · Show/Hide Inspector · Show/Hide Note Header · Formatting Bar · Tag Bar · Layout (Side by Side / List Above Note) | `⌃⌘S` · `⌥⌘I` (`⌘I` is Italic) · — · — · — · — |
| Format | Bold · Italic · Underline · Highlight · Inline Code · Link… | `⌘B` · `⌘I` · `⌘U` · `⇧⌘H` · `⌥⌘C` · `⌘K` |
| Format | Body · Heading 1–6 | `⌥⌘0` · `⌥⌘1`–`⌥⌘6` |
| Format | Bulleted List · Numbered List · Blockquote · Code Block | `⌥⌘U` · `⌥⌘O` · `⌥⌘Q` · `⌥⌘K` |
| Note | Copy Link · Attach Zotero Link… · Auto-fill from Zotero… | `⇧⌘C` (the Reader's Copy Link(s)) · `⌃⌘Z` · `⌃⌥⌘Z` (Z for Zotero) |
| Extract | Create Extract · Append to Extract… | `⌥⌘E` · — |

- Return opens the selected note for editing. Shift–Return starts renaming it. The row menu shows both shortcuts.
  Escape returns from the editor or library search to the notes list and keeps the search query. In-note Find uses
  the editor's native find bar. `⌘/` switches between styled and raw Markdown.
- Go history restores the visited window, folder or smart folder, and selected note or source passage. Previous and
  Next Note follow the current list order. Focus Folders or Focus Inspector opens that pane if hidden. The Go, View,
  Edit and row menus are the discovery points for navigation.
- `W40.fix-notes-zotero-paste` (notes-2 rows 27, 28): ⌘V of a paste made only of `zotero://select/…` links attaches
  each as Attach Zotero Link… does (not in an extract or raw Markdown, where it stays text); a greyed Auto-fill shows
  why on a greyed line under it and in its tooltip (`ZoteroAutoFillMenuState`).
- Changed by `W40.fix-suite-shortcuts`: the lists were `⇧⌘U`/`⇧⌘O`, and ⇧⌘O is Choose Archive Folder… in every app
  of the suite (notes-1, row 1), so both lists joined the other block formats on ⌥⌘. Choose Archive Folder…, Copy
  Link and Find had no key.

## Core Directive — file safety (detail)

- **Store location.** The store is an `.archivenotes` library package the user makes (New Library… on the welcome
  screen or in File; the Save panel proposes `~/Documents/Archive Notes.archivenotes`) or opens (Open Library…, or a
  double-click in Finder), bookmarked as `notesStoreRootBookmark` (owner, 2026-11-20, call 24;
  W49.notes-store-format). There is no hidden default: the container folder
  `Application Support/ArchiveNotes/Store` used before is no longer opened, and nothing was migrated from it,
  because there is nothing to migrate. The search index stays in the container, one file per library.
- **Why the corpus is read-only by discipline, not by the OS.** The sandbox has `files.user-selected.read-write`
  and `ReaderRootStore` mints the Reader-root bookmark without `.securityScopeAllowOnlyReadAccess`, so a granted
  archive root *is* writable from Notes.
- **Projector detail.** The sent-with date (`W37`) projects into the same date facets and ledger as the item's own
  date. Quality has no ownership ledger, which is why a hand-applied `Q` token is replaced on the next save
  (`W19.q4`, "replaces stale Q"). The vocabulary is the shared subject, Quality and date contract (overview
  decisions **D2/D4/D9**).

## Stack & build (detail)

- **ArchiveCore dependency** — `packages/ArchiveCore` (local Swift package): shared tags, PDF parsing, durable
  links, suite marker.
- **GUI harness (W8-S7/S8, complete).** `scripts/make-notes-fixture.sh` builds a scratch store at
  `~/Library/Application Support/ArchiveNotes/AN-GUI-Fixture` (notes + reader-page/Zotero/extract items,
  replicated membership, embedded Reader corpus) and prints its path for the app's `#if DEBUG`
  `-ANUITestStorePath` override. `scripts/gui-drive-notes.sh` is the sourced cliclick/osascript drive library;
  it reads tags to assert. The `ArchiveNotesUITests` XCUITest suite (G0–G17 catalog, plus G18–G20 and the
  `NotesE2*Tests`, journey, layout, visual-review and accessibility classes beyond it) joined the VM lane on
  2026-07-30, so it is part of the periodic health gate (`AUTONOMOUS_GUI_VM_APPS="reader notes"`) and the fixture
  is built inside the VM on demand. README, check catalog and the owner-eye checks (G2 typing, G6/G11 external
  launch, chip-button clicks): [`scripts/GUI-HARNESS.md`](scripts/GUI-HARNESS.md).
- **Render guards.** `W9.b4` adds a scratch-only Notes renderer regression for exact-root Reader-page
  thumbnails, while Reader's `DocumentRenderGuardTests` decodes the production copied-link PNG and applies
  `RenderProbe` pixel assertions.
- **Durable-link E2E (W8-S9).** `scripts/e2e-durable-links.sh` is a build-free filesystem proof that a
  `reader-page` link survives a computer move (same GUID, new absolute path → still resolves; guarded teardown)
  and that an unknown GUID matches no actual original or moved marker (W9.d12). `DurableLinkE2ETests` proves the
  resolver logic in the unit gate. Both are GUI-free.
- **Signing.** Rationale, the `ops/setup-signing-cert.sh` setup and the library-validation caveat are in the
  root [`CLAUDE.md`](../CLAUDE.md) §*Conventions*; that caveat is why the Debug entitlements carry
  `disable-library-validation` + `get-task-allow`.

## `00-overview.md` is the interface spec — keep it (owner decision 2026-07-29) — the reasoning

It is cited **65 times across 38 tracked files**, overwhelmingly from **source and test comments** —
`NotesModel`, `MarkdownBridge`, `FrontMatterCodec`, `BlockParser`, `Item`, `NoteStore`, `Template`, the whole
`Zotero/` group, `NotesGUITests`, `DurableLinkE2ETests`, `scripts/e2e-durable-links.sh`, and
`packages/ArchiveCore`'s date-sort parity tests — spanning 31 distinct sections: §2 (locked decisions D1–D10),
§3.x (domain model), §5 (front-matter schema), §6 (block + round-trip policy), §7, §8.x (durable links), §9,
§10, §13, §15.x (future lines), §16.x (interface contract), §D.x (Zotero).

Deleting or relocating it means rewiring all 65 references inside shipped code for no functional gain. Promoting
it to `SPEC/` would make a Notes-internal document a cross-app contract, dragging every future edit through the
all-three-apps Tier-2 unit for no functional gain. (No longer an *owner* gate: SPEC edits were de-gated
2026-08-13, but the coupling cost stands, which is what the argument rests on.)
