# Manual archive review implementation plan

W49.manual-archive-review-design · 2026-11-30 · code traced at `d264c0f2`. Build under
W49.manual-archive-review. The fixture walkthroughs below specify expected behaviour for implementation.

## Where the work starts

| Entry | What the user does | Where it fits |
| --- | --- | --- |
| Reader-first for filed PDFs | Select files or choose the current folder in the Library and open **Review Documents…**. Keep the Inspector for quick field corrections during ordinary reading. | Reader already has the root permission, file selection, page viewer, catalogue ownership checks and undo history. A Reader-only review editor would leave Processor's photo workflow with its own grouping and tagging implementation. |
| Same editor in both apps | Choose **Review Documents…** in Reader for filed PDFs or **Review Saved Photos…** in Processor for originals. Either entry opens the same sequence of page review, document fields and save preview. | Share the draft and review controls in source. Each app owns its input picker, history, file permissions and writer. One implementation keeps the two journeys consistent while letting each app show the actions its inputs support. |

Use the second approach with Reader as the entry for filed PDFs. From Processor, pick or drop a
folder of photos in the saved-photo entry, including a folder acquired without Live Capture. From
Reader, begin with the active selection or deliberately choose a folder within the granted root.
Scope the folder review to PDFs directly in that folder and show its count before opening. Use a
bounded read-only inventory for that action so untagged legacy scans can be reviewed alongside
listed PDFs without changing Library discovery. Start with just the selected rows when invoked
on a selection. Show which files were skipped or are unavailable. Preserve the user's explicit
page order once the draft begins. Processor can reuse `ProcessFilesTree.collect` and the existing
subfolder choice. Check that images are locally available under the selected roots. Existing
catalogue membership and legacy classification can seed suggestions that the user can correct.

The placement trade-off can be resolved in the implementation. A person browsing filed PDFs can
stay in Reader. A person with originals has a direct entry in Processor. Both learn the same
editor and each can quit and resume in the app that opened the draft. Sharing the running session
between apps would require file permission and draft handoff across the Reader sandbox. Keep
each draft in its opening app's Application Support in this implementation.

## A continuous review in both apps

1. Start with a filmstrip, a page preview and the current box and folder. Seed a stable order with
   the suite's natural path ordering. Show folder changes and allow explicit reordering. Keep an
   image and its verified OCR companion page together as one review unit. For a searchable page,
   show the available text with its image. For uncertain page roles, expose the actual pages for
   manual review. Any changes to order or view rotation begin in the draft.
2. Mark a start, continue through its pages, then choose **End document & tag**. Show the card with
   own Date and uncertainty, Sent with, subjects and descriptive fields. A box or folder label
   ends the preceding document's range and opens a label card for the new container. A new box
   clears the inherited folder. Keep the marker image and its provenance in the outline. An
   excluded page stays visible as skipped and can be restored.
3. **Save document & continue** writes the card to the draft and moves to the next unfinished
   page. Valid missing dates or subjects can be left unassessed. Use the suite date parser and
   subject entry. A field applies to the draft on Return or leaving it, a subject is added on
   Return, and an invalid typed value stays visible until corrected or discarded. Store pending
   field text so a quit or failed save can return to the same edit.
4. Reopen any completed group from the outline. Reorder, move a page, split, or join. Show the
   affected groups before recording the change. Preserve old fields in history, and require an
   explicit choice for conflicting dates, titles and evidence before filing a joined group.
   On a split, ask which group carries the original fields and retain evidence only for the pages
   it supports. Recheck enclosure links if their target changes. Bulk subjects offer explicit
   add/remove on selected documents, show mixed values and list affected files or groups. Clearing
   a value is explicit. Browsing across a mixed field keeps the existing values.
5. Preview the exact draft revision, including output page ranges, source pages, dates, subjects,
   marker scope, skipped items, destination names and any conflicts. Users can save verified groups
   incrementally and continue with the remaining draft. Distinguish **Save changes to existing
   files** from **Export reviewed copies** by using separate actions with concrete target lists.
   Show actual results per group or file, including already saved, blocked and retryable items.

## Draft, provenance and recovery

- Keep a shared, UI-free draft model with stable IDs for sessions, source occurrences, review
  pages, logical groups and markers. A photo source stores its app-local grant/path, file identity
  and byte fingerprint. A PDF source stores the root instance, canonical relative path, physical
  identity, content generation, observed companion revision or legacy facts, and physical indices.
  For adopted split documents, also pin the resolved owner occurrence, document ID and observed
  field envelopes. Path, timestamp, catalogue ID and digest each serve as evidence. A resumed
  write requires a verified occurrence and the owning writer's checks.
- Store order, membership and page role independently of filenames, along with rotation, excluded
  pages, the active cursor, unfinished card and completed groups. Store box and folder anchors as
  distinct container facts. Represent untouched, intentional clear and entered value separately.
  Reuse `ArchiveDate`, `DateFieldEntry`, `TagIdentity` and catalogue field types. Keep a document's
  own, sent-with and publication dates separate from any folder date. A manual entry records user
  origin and supporting page or marker when known. Existing OCR and parsed labels are evidence.
  A later OCR read leaves the confirmed value and its check intact.
- Use a per-draft, app-local atomic checkpoint with expected revision and one editing instance.
  Persist each accepted command and its inverse together, before advancing the cursor. Save the
  working card separately from a completed document within that checkpoint. Recover the last
  verified revision if persistence fails. Surface a damaged draft and retain it for recovery.
  On restart, recheck grants and identity, and preserve work on sources that went missing or
  offline. Offer reselect and verify, refresh and reconcile, or skip. Verify again between preview
  and save. A changed draft or a replaced or changed input invalidates the affected preview.
- Keep two undo experiences. Draft Undo/Redo survives restart and is one step per boundary move,
  tag batch or other command. Verified metadata saves use the receiving writer's undo and checks.
  Reader's container undo is currently window-local and stamp-guarded. Label that limit for
  any container save. A derivative filing returns a receipt and keeps the review editable for a
  revised export. Reversing a draft command after filing creates a new proposal, with the prior
  output available at the recorded location. Retrying a frozen operation first inspects its
  receipt and destination. Reuse its operation ID and verify the same bytes before reporting
  success. For Reader export, which presently has no durable receipt, record destination proof,
  names and expected pair digests before calling the publisher. Reconcile a crash after publishing
  by verifying the actual pair before treating it as complete. Conflicting or uncertain output
  remains visible for recovery.

## Processor photo intake and offline execution

`OCRView.startBlockedReason` checks `visionWorkflowIsSupported`. With Apple Vision and text-only
LLM judgment off, `visionTaggingUnavailable` blocks every mode except No tagging and the separate
local-image Auto date exception. This includes Manual (human), even though `TaggingMode.human` has
`llmTags == false`. `visionCollectionIDUnavailable` is a separate check for loose photos that
would need collection inference. Choosing Human can also inherit a configured automatic boundary
route. Relaxing one UI check would leave those other decisions in effect.

Add an explicit local manual run policy, frozen on Start and resume. With that policy, Start
checks source access and local draft recovery. The user chooses the output before filing. Use
manual segmentation and human metadata with optional Apple Vision reading through
`PageReaders.visionReader`. The same workflow can start without OCR. Reuse a verified reading when
its source, rotation and reader settings match. Show failed, skipped and reused OCR clearly and
continue to offer image review. Record **OCR not requested** separately from failed or empty OCR
in the output and catalogue. A skipped read leaves the photo available as an image page.
Use no provider credentials, CLI sign-in, cloud downloads, model
downloads, batch, remote segmentation, judgment, correction, gateway, cascade or automatic
metadata/dating routes. A local text or marker proposal, if exposed, requires user acceptance.
Typed box and folder names come from the review cards. Collection ID inference stays outside this
policy. Preserve the ordinary Process Files routing for its existing entry point.

`SegmentationPlan.combinedWindow` and `OCRProcessor.runPostOCRStages` already send manual boundaries
with Human tags to `performManualSegmentAndTag(autoDate: false)`. Reuse the filmstrip, kind/rotation
controls, card and save-and-advance pattern from `ManualSegmentTagView`. That view runs after OCR
and uses Processor job indices, completed page paths and in-memory review history. Its
`persistManualSegmentAndTagProgress` checkpoints completed segment data. Use the common draft for
arbitrary order, reopening earlier groups and restoring a partly typed card. Keep existing
post-OCR state for the regular pipeline. Pass an explicit approved draft to the current
materialization and catalogue-filing path. Verify that the actual output order and membership follow
the approved draft, including when standard Processor merge preferences differ.

## Write boundaries

| Action | Boundary and guard |
| --- | --- |
| Preview, reorder, exclude, split, join, enter labels | Read-only inputs and app-local draft/work files. Retain source bytes and paths. Resolve grants afresh and refuse links, offline placeholders or replacements on the affected operation. |
| Reader metadata in a legacy root | `TagInspectorView` routes to `TagEditorView`. Use the Reader tag actions and `TagWriter` → `ArchiveCore.CoordinatedTagWriter`, which freshly reads and verifies exact Finder-tag deltas. Use the existing container/item-field editors where the values belong in those records. Preview the per-file delta and keep unrelated tags, case and label metadata. Marker and read-state changes require deliberate selection and review. |
| Reader metadata in an adopted root | `CatalogueInspectorView` and `NavigationModel+CatalogueEdits` → `CatalogueWriter` and its journal. Resolve a merged PDF by selected physical page and verify unique split owners in the same root. Deduplicate document edits per owner occurrence and document ID, file edits per occurrence. Show stale overlapping edits for reconciliation and use existing verified disjoint-save semantics. Unavailable records stay unavailable. |
| Change box/folder labels on filed material | Offer an explicit, separately previewed container edit through Reader's existing editor and `ContainerFileStore`. Compute the affected on-disk range with `ContainerOrder` and inherited levels, including files outside the draft. Show that range before applying. Guard against a stale or unreadable container document. Reader's combined PDF can contain several logical documents but container runs are keyed by physical filenames. Show marker pages and their provenance in the derivative preview. Retain reviewed labels in the draft and state which labels will be carried only as source context, with the separate container edit available where the scope fits. |
| New order or membership from filed PDFs | Existing `CatalogueEdit.Target` supports file fields, owned-document fields and page view rotation. Save reviewed structure as a derivative outside the protected roots through `SegmentPDFExport` page-copy/verification code and `SegmentExportDestination` exclusive folder publication. The existing combine command's selection minimum, filename order and membership inference are specific to that command. Feed explicit pages and groups from the draft, including a single source PDF. Keep scan/text pages, rotations, supported annotations and links, with fresh output IDs and exact input page provenance. A link or evidence pointer that cannot be remapped unambiguously gets an explicit warning. Preserve the original in the source record. Leave original archive links resolving to the original files. |
| New output from saved photos | Use the Processor PDF/A producer, `ProcessorCatalogueFiling` and `CataloguePairFiler`. Choose a separate local destination and freeze the output plan before writing. Reject destination overlap by resolved root identity and path components, including a flat photo folder. Manual fields go in the authoritative catalogue companion. Record source-page mapping and exact original bytes through verified Preservation copies. File box/folder markers and guard their runs using the same container scope checks as existing filing, only over the new output. Retain all intake originals through success, failure and retry. |

Reuse the container inference and inheritance logic for accepted labels. Give the source-to-output
map relative paths or original intake names, source physical indices, digests, available catalogue
IDs and revisions, roles and any applied rotation. Keep machine paths and bookmarks in the local
draft. Write each metadata, container or derivative business operation through its existing
boundary. Track partial success across independent operations and retry only the outstanding
ones. Bound large reviews to the active selection or folder and load thumbnails lazily. Stage
one bounded export at a time since the existing Reader combine path holds the prepared bytes in
memory. Show a specific reason if a proposed export exceeds the supported budget.

## Implementation and scratch acceptance

1. Extract the draft, identity checks, history and restart state. Reuse `ArchiveCoreUI` for shared
   controls and its `SubjectEntryField`. Keep app-dependent panels and write adapters in the apps.
   Exercise grouping and mixed-value edits as pure model tests.
2. Wire the Processor photo entry, local-policy preflight, optional Vision and draft review before
   filing. Add an offline contract test with persisted remote settings turned on. Reuse finalization,
   catalogue and preservation paths for the verified derivative.
3. Wire the Reader entry, catalogue/legacy metadata preview and guarded apply, and extend the
   defensive page-copy path for explicit derivative structure. Verify PDF and companion after
   export. Keep quick field corrections available in the ordinary Inspector.
4. During implementation, use scratch inputs for Tier-2 adversarial review and functional tests,
   the write-surface lint and its mutation proof, package/app tests for touched boundaries, and
   focused off-screen UI tests for review, cancel, quit/reopen, and save.

| Synthetic fixture | Walkthrough and expected result |
| --- | --- |
| Saved photos, `01-box7.jpg`, `02-folder3.jpg`, `03-letter-p2.jpg`, `04-letter-p1.jpg`, `05-map.jpg` | Mark Box 7 and Folder 3. Move page 1 before page 2 and end the letter. Enter `12 March 1958` and `Housing`. Quit while typing the map's subjects. Reopen at that card with the letter's order and tags saved. Undo and redo the order. Finish the map card and undo and redo a bulk addition of `Planning` to both groups. File the letter and leave the map in draft. Compare JPEG hashes and paths before/after, verify PDF page order, OCR roles and Preservation mapping, fail filing after the first name claim and retry to one verified pair. Repeat with no OCR, with Vision, and with remote routes plus Collection ID preconfigured. Observe zero provider calls on Start and resume. |
| Legacy PDFs, `A01.pdf` and `A02.pdf` (scan and OCR pairs), untagged `A03.pdf` (one scan) | Open a folder review and include `A03.pdf`. Preview a subject addition to A01/A02, with the subject already present on one and an unrelated `Read later` tag on the other. Only the missing subject is added. Undo preserves the unrelated token. Then regroup A02/A01 as a two-page letter and keep A03 separate. Export both groups in one PDF outside the root and verify five physical pages, two logical documents, the image/OCR pair order, source indices and original link targets. Cancel before save, use a conflicting destination name, and replace A02 after preview. Each rejects or cancels the affected operation while leaving the originals and existing destination intact. |
| Adopted PDFs, `B01.pdf` and `B02.pdf` (one split document), `B03.pdf` (two documents) | Select the split files and add a subject. Preview and verify one write to the unique owner. Preserve both files’ file-level facts. Select the second document by physical page in B03. A disjoint edit can merge, while a changed subject envelope, missing owner, second owner occurrence or replaced PDF stops the affected write. Undo keeps an unrelated edit saved after the action. Export a corrected grouping with a new ID and provenance. Source bytes, paths, tags, untouched companion envelopes and original links match their appropriate before-state. |
| Marker and interruption | Put a box marker before a folder marker, then a second box marker. Check that the last box ends the folder range and that a filed container preview includes affected unselected files. Change the live container stamp after preview. Refuse the stale write. Kill after a draft checkpoint, after one metadata save in a batch, and after a derivative publish before its app receipt. Recover the cursor, inspect per-occurrence results, and avoid overwriting or duplicating a verified export. |

Evidence anchors include the current [Reader segment-export scratch tests](../ArchiveReader/macOS/Tests/ArchiveReaderTests/SegmentPDFExportTests.swift),
[Reader write rules](../ArchiveReader/CLAUDE.md#safety-protocol--tagwriter-the-single-write-choke-point-for-all-tag-edits),
[catalogue save and filing contract](../SPEC/catalogue.md#guarded-local-saves-and-recovery),
[container marker rules](../SPEC/containers.md#route-a-markers-into-runs) and
[Processor recovery rules](../ArchiveProcessor/CLAUDE.md#-recovery-core-directive-data-safety--bulletproof-and-always-recoverable).
