# Archive Suite — where an item sits in its archive (`SPEC/containers.md`)

## Purpose & status

Repository, collection, accession, series, box and folder for every item, worked out from the label photos (Route
A) or a labelled folder tree (Route B), and corrected by the user in one place, the Reader. The design, the measured
corpus figures and the owner's approval (2026-11-13, `W47.ct-design-ok`) are in
`execution-plans/containers/00-plan.md`; the readers per field are measured in
`ArchiveProcessor/segbench-results/ct-read.md`. This document is the contract every app keeps. The model is
`packages/ArchiveCore/Sources/ArchiveCore/Containers/` (`W47.ct-spec`); the inference that fills it from markers,
folder names and the level map is `ContainerInference` and `ContainerPatterns` there (`W47.ct-infer`). When this file and the code disagree, fix one of them in the same
commit.

There is no production material yet (owner, 2026-08-01), so the shape may change outright. `schemaVersion` exists so
that an older build leaves a newer document alone. It is not there to carry a migration.

**File safety.** Writing the container file and the level map is a new write class in the corpus: **new files only**,
inside the hidden `.archivesuite` folder (which also holds the user's item-field values, `item-fields.json`, written
the same way: `SPEC/tag-format.md` §Field checks); no file outside it is rewritten, renamed, retagged or moved, and nothing is
deleted. Tier-2, tested on scratch copies (Reader Core Directive). Both files are found by their path, never by a
Spotlight query (Wave 26). `CorpusWalker` skips hidden folders, so neither is ever indexed or shown as a document.

## The fields

Every field is optional; most collections have only some. A value is the text as written on the label or in the
folder name; how it is shown (title case, the user's standard names) is §Showing a value. The
key is the JSON name; the segbench name is `ct_truth.py` `FIELDS_REV`.

| key | segbench | example | home level | CSL |
|---|---|---|---|---|
| `repository` | repository | Hoover Institution Archives | collection | `archive` |
| `place` | place | Stanford, CA | collection | `archive-place` |
| `collectionTitle` | collection_title | Albert Glotzer papers | collection | `archive_collection` |
| `collectionSubtitle` | collection_subtitle | Correspondence and writings | collection | `archive_collection`, after a colon |
| `collectionNumber` | collection_number | Mss 1036, SC0122, RG 165 | collection | `call-number` |
| `accession` | accession | 91006-10.V | collection | `note`: `accession: …` |
| `series` | series | Series II | collection | `note`: `series: …` |
| `seriesTitle` | series_title | Manuscripts | collection | `note`, after the series |
| `container` | container | Box 17, Carton 9, Folio 3 | box | `archive_location` |
| `boxTitle` | box_title | Subject file | box | `archive_location`, in brackets after the container |
| `folder` | folder | 8 | folder | `archive_location` |
| `folderTitle` | folder_title | Reports 1959-1960 | folder | `archive_location`, after the folder |
| `date` | date | 1946-2001 | the run's own | not exported |
| `other` | other | a barcode, "Restricted" | the run's own | not exported |

- `series` and `accession` hold a value only when the label or name says "Series", or "Accession" / "ACCN";
  an unlabelled number goes in `other` (owner's sheet notes, 2026-11-05).
- `container` is the type and its own number: "Box 34" for "Box 34 of 201". `folder` is the folder's number
  alone; a folder marked "5-9" is container "Box 5", folder "9".
- `date` and `other` describe the container they were read from, not its items; they are kept for the user and the
  folder-date rule (§The folder-date rule) and are not exported to Zotero.

## A value and its source

Each field holds `{ "value": V, "source": S }`, and may add `reader` and `confidence`:

| key | meaning |
|---|---|
| `value` | A string. `""` set by the user means "none here": it hides a value from any other source. An empty value from any other source is no value. |
| `source` | `path` (the folder tree, Route B), `label` (a label read, Route A) or `user`. |
| `reader` | For `label`: the route that read it, e.g. `vision+parser`, `gpt-5.6-luna`, `gemma-3-12b`, `qwen3-vl-8b`. Kept when the user confirms. |
| `confidence` | Optional, 0 to 1: the reader's own, or the measured rate for that field and route. A display hint, never a rule. |
| `at` | When the value was set (ISO 8601). |

**Precedence: user, then label, then path.** A re-read never overwrites a `user` value. A label value is a proposal
until the user confirms it; confirming makes it `user` and keeps `reader`. The readers per field (owner,
2026-11-13): box and folder numbers from Vision + parser; repository, collection title, collection number and date
from GPT 5.6 Luna on the gateway, else Gemma 3 12B, proposed and confirmed once per run; accession from Luna, else
Vision + parser; collection subtitle, box title, folder title and other marks from the user. The Processor asks Gemma
on a server on the same Mac that lists it, or uses the local reader downloaded with the operator's consent
(W49.proc-gemma-offer-download). If no model supplies values, the label card says which text the parser used.
When a run uses the app-managed Qwen3-VL 8B and the Processor finds no separate Gemma server, it can fill a
missing box or carton number from the label photo. Process Files and Live Capture at Finish do this in a separate
pass after Gemma. The proposal must be a single explicit Box or Carton number. The parser and operator keep
precedence, and Qwen supplies only the box or carton number.

`path` values are worked out from the tree and the level map each time they are read and are **never stored**, so
renaming a folder renames its value. A stored `path` value from another writer is read as `path`.

## Runs and the inheritance rule

A **run** is a record per container, not per item. It has a `level` (`collection`, `box` or `folder`), a `start`
(the file name it begins at) and its `fields`. A box or folder label photo starts a run of its level at itself, the
item type telling which (`SPEC/tag-format.md` §Item type; a "No Folder" sheet is recognised by its text and starts a
folder run with no fields). The user may start a run anywhere ("set for selection" splits runs; it puts a `date` or `other` value in folder
runs).

- **Order.** Files are taken in Finder's order within one directory: `localizedStandardCompare`, ties broken by
  plain string comparison (`ContainerOrder`). Hidden files and folders take no part. The Processor files names
  that start with a six-digit number (`000001 Collection Name.pdf`; five digits before 2026-11-20, never renamed),
  and this order compares that number by value, so a folder holding both widths keeps its filing order.
- **Cover.** A run covers the files from its `start` up to, not including, the next run of its own level or a
  shallower one (a new box ends the folder run; a new collection ends both). Its `start` need not exist: a run
  begins where its name would sort, so removing the label photo does not move the run.
- **Live runs.** At any file at most one run of each level is live, shallow to deep: the collection run, the box
  run inside it, the folder run inside that. Runs cover only files directly in their directory, never a
  subfolder's.
- **Masking.** Taking the live runs shallow to deep, a run of level L hides every value an earlier live run gave a
  field whose home level is L or deeper. A new box therefore clears the folder fields and the container, even
  where its own label read gave no number. `date` and `other` take the level of the run that holds them.
- **Where a value is kept.** A value lasts as long as the run that holds it. So a label read stores each value in
  the run of its field's home level: a box label's collection title and series go into the collection run live at
  that box, and carry across boxes; its container and box title go into the box run. Only a box label starts or
  changes a collection run. With none live it starts one at itself. A read agreeing with the live run
  (`ContainerNames.key`) fills in the fields that run lacks, so a later box's accession reaches the earlier boxes of
  the same collection. A read naming another title or collection number starts a new collection run with the read
  alone; one differing only in another field (a new series or accession) starts one holding the live run's values
  with the read over them, so the title and repository carry on. Where a differing value is the user's, nothing
  changes and a warning says so. A folder label's box number is not stored: it is not a check on the box run (owner, 2026-11-13), and a folder
  run holding a container would outrank the box label's read.
- **Directories.** The container file's `directory` block applies to every file in the directory and below. Path
  values (from the level map) apply the same way.
- **Choosing a value.** For each field the candidates are, most specific first: the unmasked values of the live
  runs, deepest run first; then the path values in the file's own name (§Name patterns); then the file's own
  directory's `directory` block, then its path values; then the parent's, and so on up to the archive root. The candidate with the highest source wins, and among the same source
  the most specific. A disagreement between candidates (the tree says Box 12, the label Box 13) is a warning shown
  by `W47.ct-infer`, never resolved silently. A box number lower than the one before is not a warning (27% of
  steps between box photos go down), nor is a folder label naming another box (Vision misreads it about one time in
  five) (owner, 2026-11-13).

One correction to a run fixes every item under it.

### The folder-date rule (`W47.ct-folder-date`)

Owner, 2026-10-31: a dated folder dates the otherwise undated documents inside it; the form, 2026-11-19
(`W47.ct-folder-date-owner-ok`). `ContainerFolderDate`:

- **Only a confirmed date.** A file takes the `date` of the folder run live at it only where that value's source is
  `user` (set or confirmed). A label read nobody confirmed dates nothing: Vision + parser's own single-year read held
  for 44% of the documents inside, the owner-checked date for 88% (`segbench-results/folder-date.md`). A box or
  collection run's date and a user's empty value date nothing. The run's first file is covered (a run the user split
  starts at a document); a folder photo is never dated as a document.
- **Reading the value.** A year (`1953`), a range (`1965-1967`, `1966-70`, `1965 to 1967`; a two-digit end before the
  start is the start year alone), a decade (`1960s`), a month and year (`Feb. 1970`, `February 12, 1970`) or a numeric
  date, month first (`6/2/61`, `2/1970`; a two-digit year only with a day, so `6/12` dates nothing), or in the
  Processor and the Reader day first when the collection's `numericDatesDayFirst` is on (`SPEC/collection-settings.md`;
  `6/2/61` is then February). Localized Western month names, such as `26 février 1789`, can supply a month.
  Years default to 1800 through 2030 and follow the collection's `dateYearRange` when set. With
  `dateOldStyleDualYears` on, an unambiguous consecutive abbreviated pair such as `1741/2` gives the later year,
  provided both years are in range. The source text remains the evidence. Other values date nothing.
- **What a document takes**, by the span in years, inclusive: one year as it is, with its month (never a day), and no
  `Date Uncertain`; 2 to 7 years the mid-point year (an even span the earlier middle year) with `Date Uncertain`;
  8 to 19 the decade holding most of its years, a tie going to the earlier, with `Date Uncertain`; 20 or more nothing.
- **Precedence.** A document's own date, from its text or its page image, comes first, followed by an established
  covering letter's year (step 3a). A stamped date comes before the folder's date (step 3b) and the neighbour
  estimate (W49.folder-date-stamp-first, owner call 24). An enclosure's stamp also stands when its cover got its
  year from a folder. Without a stamp, if the cover's year matches the folder's confirmed single year, the
  folder's form applies. A dated document in the folder does not date its neighbours by this rule.
  The Live Capture phone date still wins over all. A decade takes no phone month.
- **Where.** Process Files' automatic dating route, for a file tagged where it already is (the pre-OCRed route,
  output = source), from its folder's container file, read and never written. A new output is not dated by it: its
  name was never in the runs, it would sort into another batch's run, and collection organisation renames and moves
  it. Its `Date evidence:` line is `folder; from <the run's first file>; "<the date>"; gave <date>[, Date Uncertain]`
  (`SPEC/tag-format.md`). The
  manual tagging modes' auto-date (the tagging sheet and the manual segment card) take it the same way, on the same
  files, into the date they fill; the sheet puts no cover's year into a card's own date (its Sent With carries it),
  so there an enclosure takes the folder's. A date confirmed in the Reader after the run is offered there for the
  documents already written (below).
- **Live Capture** (`W47.ct-folder-date-live`). A document's run is the session's own: it is in the folder run of the
  last box or folder marker captured before it, where that marker is a folder whose card the user saved with a date
  (Save makes every value `user`); a box ends it. Documents are tagged as they stage, before any file name exists, so
  the session's markers, not a container file, decide it: a run already in the collection folder chosen at Finish
  dates none of the session's documents. A card saved after a document was tagged re-dates eligible documents at
  Finish without a call, regenerating their staged output. A rotation correction can reveal a stamp that replaces a
  staged folder date. A marker filed by an earlier Finish, or whose photo was deleted, leaves its date in place
  until stronger evidence is found. The evidence line names the folder (`folder; from the
  folder; "<the date>"`), as the folder photo's filed name is not known until Finish. The phone's date wins.
- **In the Reader, for documents already written (`W47.ct-folder-date-reader`).** When the user sets or confirms a
  folder run's `date` in the Inspector's Container section and the value dates documents, the Reader offers to date
  the run's PDFs (every file on disk the same folder run is live at) that take it: no date at all, including a
  document with no text, or a date whose evidence is an estimate or an earlier folder date,
  while page 2's evidence still names the file's date and `Date Uncertain` (W49.reader-finder-year-stands,
  W49.reader-finder-month-stands: a year, month, day or `Date Uncertain` changed in Finder, which records nothing, no
  longer matches it, so it is the user's and stands). A
  date with no evidence line (the document's text, or typed), one read off the page image or from a stamp,
  a covering letter's year (except the folder's own single year), a checked date, a date carried twice, a file tagged `Box`/`Folder` or whose
  page 2 classifies it so, and a placeholder's date (never opened, so its evidence is unknown) stand. Accepting
  writes the tags of the rule above through `TagWriter`, one undo group, no check, after first recording the evidence
  beside the files: page 2 is never rewritten, so `<folder>/.archivesuite/item-fields.json` keeps, per file, the date
  given and the `Date evidence:` value (`SPEC/tag-format.md` §The user's own value, `dates`). That record stands for
  page 2's evidence only while the file's own date and `Date Uncertain` are those it gave; an undo or a later edit
  of the date leaves it inert. If it cannot be saved, nothing is dated.
- **The dates a folder gave follow its date (`W49.reader-folder-date-undo`, owner 2026-11-19).** A date the folder
  gave is one whose evidence (the Reader's record while it holds, else page 2's line while it names the file's date)
  is a folder's, neither checked nor carried twice; a date the user changed or checked since, or one from the file
  itself, is not. Every edit of a folder run's `date` in the Container section (Change…, Confirm, None Here, Remove
  Your Value) offers again for the run the edited file is in. A date that still dates replaces the dates the folder
  gave with the rest (above). One that dates nothing (cleared, no longer the user's, 20 years or more) offers to take
  them away, but only where the run's confirmed date dated documents just before the edit (a box's date, an edit that
  changed nothing, or folder evidence from elsewhere offers nothing): where the Reader's record holds, the file goes
  back to the date it records the folder replaced, or to none (`W49.reader-folder-date-undo-fu`: a date deleted before
  the folder dated the file stays deleted); otherwise, where page 2's evidence is an estimate, a covering letter's
  date or a stamp previously replaced by a folder date and ends `gave <date>[, Date Uncertain]`, to that date.
  A year the file's `Sent With` also gives stands; otherwise its Year or Decade, Month, Day and `Date Uncertain` are removed. No check is written; one undo
  group. Accepting reads the folder's date again: one set since, or a file that left the run, changes nothing. The
  records of the files undated are retired; Undo Tag Change of that change revives them with the date, and Redo
  retires them again; a change of a file's date seen made in Finder or another app while the Reader runs retires its
  record for good. So the same date typed later in Finder, or put back by another change, is the user's. An Undo or Redo of the Container section's date edit itself
  offers as the edit does. A record holds only while the file's date tags are a form it gives (no Day without a Month, no Month or
  Year beside a Decade), so one added in Finder is the user's.

## The container file

`<directory>/.archivesuite/containers.json`, in the directory that holds the files it describes; it moves with the
folder. UTF-8 JSON, dates ISO 8601 in whole seconds (read with or without fractions), at most 64 MB (67,108,864 bytes). That size, the
same for the level map, the standard names and the item-field file, is what the corpus's largest folder (7,124 files)
needs with every file starting a run at every level and every field set (27.5 MB measured; a run is about 350 bytes
with one value), with room for longer values. A reader leaves a larger file unread; a writer refuses to write one, and
one that writes several folders together checks each before writing any (W49.ct-file-size-cap).

| key | meaning |
|---|---|
| `schemaVersion` | `2` adds revision ancestry for guarded local saves. Version 1 is readable. A reader leaves a newer version alone. |
| `revision` | A UUID for this snapshot, required in version 2. |
| `parents` | Direct parent revision IDs, required in version 2. A newly written file has none. A local edit has one and a verified sync merge has two. |
| `directory` | `{ "fields": { key: value, … } }`: values for this directory and everything below it. |
| `runs` | The runs, each `{ "start": name, "level": L, "fields": { … } }`, in order of `start`, then shallow to deep. At most one run per `start` and `level`; a reader keeps the first. |
| `updatedAt` | When the document was last written. |

Reading is lenient: an unknown field key, an unknown source or level, or a malformed value drops that value or run,
not the document, so the rest can be shown. A document without an integer `schemaVersion` is unreadable. A directory,
`.archivesuite` or document that is a link, not of the expected kind, too big or not JSON is left alone and reported.

**Versioning.** A build that adds a field, a source, a level or any key bumps `schemaVersion`. Reading notes every
value it drops (an unknown key that is not null, a malformed value, a duplicate run); a writer never overwrites such
a document (`ContainerFileStamp.droppedOnReading`), so an older build cannot erase a newer one's values even within
one version. The run order in a file does not matter; readers sort.

**Setting aside.** A document that is unreadable or holds values this build drops is shown as far as it reads, and
is replaced only on the user's explicit say-so (`write(…, settingAside: true)`): it is renamed, never deleted, to
`containers.json.set-aside-<yyyyMMdd-HHmmss UTC>-<id>` in `.archivesuite`, and the new document written in its place.
A newer document is never set aside. The same holds for an unreadable `container-names.json` (`writeNamesSettingAside`).
An undo puts the set-aside document back by swapping the two names (`putBackSetAside`, under the lock, only while the
file is still the one written), so the document written takes the set-aside name. If the volume lacks atomic swap,
Undo parks the inactive version at a recovery name, publishes a flushed copy of the active version at the set-aside name,
then atomically replaces the active file with the parked version. The active name remains present throughout.
Retrying an interrupted swap requires the same active stamp and checks any published backup against the active bytes.
Redo uses the same operation. The Reader offers setting aside in the Inspector when an edit is refused, naming the
file, what reads and the rename (`W49.reader-ct-set-aside`).

Writing (`ContainerFileStore.write`):
- opens the directory and `.archivesuite` without following a link at either, creating `.archivesuite` if it is
  missing (and only it: a missing directory is an error), and does every later step through that folder's
  descriptor, so a link swapped in cannot send the write elsewhere. Callers pass resolved paths: a directory that is
  itself a link is refused, for reading too;
- holds an exclusive `flock` on `.archivesuite` from the check to the rename, so two apps editing at once never
  overwrite each other unnoticed;
- refuses a document it cannot read, of a newer `schemaVersion`, holding values it dropped, or changed since the
  writer read it (inode, size, modification time and change time, `ContainerFileStamp`). A first document is put in place only if
  none appeared meanwhile (`RENAME_EXCL`). On a volume without `flock` or exclusive rename (exFAT, some network
  shares) the same checks run without them;
- on a supported local volume, flushes a staged version and atomically swaps it with an existing
  `containers.json` through `CatalogueWriter`. It verifies the new file and retains the displaced bytes under
  `.archivesuite-cloud-<before digest>-<after digest>.json`. An existing version 1 file has a parent ID derived
  from its exact bytes when an edit creates its first version 2 successor. Sync merges retain both parents
  and the provider copy. See [Catalogue Mode in a cloud-synced folder](catalogue.md#catalogue-mode-in-a-cloud-synced-folder).
- for the other JSON stores and version 1 containers on volumes without atomic swaps, it publishes from a
  staged temporary file. Version 2 containers require guarded swaps. Readers ignore interrupted temporary files.

## The level map (Route B)

`<root>/.archivesuite/container-levels.json`, in the folder a user chose as the root of a tree (a Reader archive
root, the output folder of a Process Files run given a tree). It applies to the tree under that folder; the nearest map
at or above a directory wins. The user confirms or edits the map explicitly, with the same writing rules as the
container file. Reading is strict: a role this build does not know makes the map unreadable, so it is left alone.

| key | meaning |
|---|---|
| `schemaVersion` | `2` adds the optional convention. |
| `levels` | The role of each depth below the root, first entry for its direct subfolders: `repository`, `collection`, `accession`, `series`, `box`, `folder` or `ignore`. A depth past the list names nothing. |
| `convention` | Optional folder naming convention: `unitedStates`, `ukTNA`, `french`, `german`, `spanish`, `italian` or `russian`. Omitted or `automatic` reads all conventions. |
| `overrides` | Relative path (names joined by `/`, as written) to `{ "role": R, "children": C? }`, for one directory. |
| `updatedAt` | When the map was confirmed. |

The Reader (`W47.ct-reader-view`) takes as the root of the tree the archive's main folder: the folder the user
granted, or its "Archival Photos" folder when it holds one. It offers the pre-filled map once per root after the
root's scan has settled. File ▸ Container Levels… opens the nearest map governing the selected sidebar folder
or, when there is no sidebar folder, the containing folder of one selected file. With no map for that branch, the
sheet offers a pre-filled map for the main folder. Save writes only the settings file shown in the sheet. A nearer
map this build cannot read still governs its branch. The branch gets no path values and the editor leaves the map alone.

**Route B in Process Files** (`W47.ct-processor-intake`, `ContainerTree`). A folder given to Process Files (dropped
or chosen) that holds accepted files in subfolders is read as a tree: its files depth-first, each folder's own files
in `ContainerOrder` and then its subfolders in the same order; hidden folders (`.archivesuite` among them), packages,
links to folders and depths past 12 are not entered. A folder holding folders is read so only when the user says so
(Process Files asks); then every folder of that drop is read as a tree, and otherwise a folder gives its own files,
as before. Each file keeps its folders from the given folder
down, that folder's own name first ("Glotzer papers/Box 17/Folder 8"), and its output is filed in the same folders
below the run's output folder, so the path values come from the output's own tree and are never stored. Each folder
on the way is made inside the one before it and must be a real folder, not a link; where one cannot be, the output
goes in the output folder itself and the run's summary names it. A run whose output folder is the given folder, inside
it or the folder holding it does not start, since its outputs would land among the sources. At Start, when the output folder has no level map, the map pre-filled from the
tree's folders (each file's, the given folder as level 1) is offered once; Save writes it there, and the run may
start without saving. Nothing is written into the given folder: the sources stay as they are. The pre-OCRed route
tags its inputs where they are and takes no tree. Collection organisation leaves a tree's outputs where the tree
put them, a merged document is merged within one folder and written beside its pages, and a label photo's run is
written in the folder its PDF was filed in (§Reading a label). A resumed run files each output where it began to.

- In `levels`, `ignore` occupies its depth and names no field ("ignore this level").
- An override with role `ignore` is a workflow folder ("05 Final Tagging"): it names no field and does not count, so
  its subfolders take the role it would have had. Any other override role names that directory's role, and its
  subfolders continue with the role after it in `levels`.
- A role that appears twice in `levels` (two series depths) is taken at the first depth at or after the current one.
- `children`, when set, is the role of the subfolders' depth (one of `levels`): `{ "role": "ignore", "children":
  "collection" }` on "05 Final Tagging/5 Priority 5" makes the folders under it collections.

Role to field: `repository` → `repository`; `collection` → `collectionTitle` (a collection number in the name, such as
`SC0122` or `Mss 1036`, goes to `collectionNumber`); `accession` → `accession`; `series` → `series`; `box` →
`container`; `folder` → `folder`, the rest of the name `folderTitle`. How a name splits is §Name patterns.

**Pre-filling** (`ContainerLevelMap.prefilled`, `ct_read.py` `level_map`). Each depth takes the role that at least
half its names suggest on their own, weighed once per file under them and counted by `ct_read.py`'s classes (a box
and folder name apart from a box name, a tie to the greater class name); a depth whose names suggest none takes the
role its neighbours imply: `ignore` below a box, folder or collection, `repository` above a collection, `collection`
above a box, folder, series or accession or below a repository. A workflow folder (two digits and a space: "05 Final
Tagging") becomes an `ignore` override, so it does not count as a depth. The user confirms or edits the map before
it is written. On the Route B tree set (`ct_trees.json`, 36 trees) the map is right for every tree and every field
matches (`ContainerInferenceTests`).

## Name patterns (Route B)

`ContainerPatterns`, the patterns `ct_read.py` scored (`segbench-results/ct-read.md` §Route B); a change here is
scored there too. Names read underscores as spaces; numbers lose leading zeros ("Folder 08" is folder `8`) and a
letter suffix is capitalised for legacy US/Stanford patterns. Every value is a `path` value.

| role | name | values |
|---|---|---|
| any box or folder | `B17F8`, `Box 10 - Folder 3`, `Bx 3 Fd 12`, `Box 2, Folder 4 - Reports` | container `Box 17`, folder, folder title after a dash or comma |
| box | `Box 17`, `Carton 9`, `Folio 3`, `B82`, `box_017`, `Box 1-3`, `Box 3 - Subject file` | container as type and number or range, box title after a spaced dash, comma or colon |
| folder | `Folder 8`, `F15`, `f. 5`, `ff. 1-20`, `Folder 08 - Correspondence` | folder number or range, folder title after it |
| box, folder | a name with no number ("Oversize", "Correspondence 1950") | box or folder title |
| series | `Series II, Manuscripts`, `Subseries 3`, `Entry 77` | series (`Series II`, Roman numerals in capitals), series title after it; otherwise the name |
| accession | `Accession 91006`, `Accn 91006`, `2005 Accession` | the number or year; otherwise the name |
| collection | `SC0122`, `Kristol papers, Mss 1036`, `SC0122 News Service`, `MC 1968 - Title`, `HUG(FP) 15.2` | collection number (`Mss`, `SC`, `RG`, `RU`, `R-MC`, `CBI`, `MC`, `M`, `HUG(FP)` and digits; before the title only unspaced or set off by a dash, comma or colon); the rest the title |
| repository | the name | repository |

A name suggests a role on its own (for pre-filling) by the same patterns, then "papers", "records", "collection",
"files", "diaries" or "manuscripts" for a collection and "archives", "library", "institution", "institute",
"society", "museum", "university", "college", "center" or "foundation" for a repository; a box name with a title
after it is not taken for a box ("Box 3 - Smith Papers" suggests a collection, as in `ct_read.py`). A file name carrying
both numbers (`Fromm, Box 2, Folder 4 - 0004.pdf`) gives the file a container and folder (`fields(ofFileName:)`).

### International folder names and folios

Automatic uses these patterns alongside the shared US/Stanford patterns. Choose **Folder naming convention**
in Container Levels to use one international pack alongside the shared patterns, or choose US / Stanford for
the shared patterns alone. Changing the convention updates suggestions in a new map and keeps the roles in
a saved map. The same map controls Reader's container fields and the shared export lookup.

| Convention | Collection | Series | Box or container | Folder or item |
|---|---|---|---|---|
| UK National Archives | | `FO 371`, `CAB 23`, `PREM 8` | `Piece 42` | `Item 7` |
| French | `Fonds des salines` | `Série C` | `Carton 12`, `Liasse 03` | `Dossier 4`, `Cote H 12` |
| German | `Bestand Bergamt` | | `Band 2` | `Signatur BA 2-17`, `Akte 17`, `Mappe 3` |
| Spanish | | | `Legajo 25`, `Caja 08` | `Expediente 3`, `Carpeta 2` |
| Italian | `Fondo Dogana` | | `Busta 14` | `Fascicolo 2` |
| Russian | `Fond 16` or `Фонд 16` | `Opis 2` or `Опись 2` | | `Delo 7` or `Дело 7` |

International container numbers keep the digits as written. `Carton` follows the shared normalization.
The Russian series and collection number have the same transliterated values for both spellings. A title
after a folder identifier is shown separately. In filenames, `folio 12r`, `ff. 8v–9r` and `л. 12 об.`
give `12r`, `8v, 9r` and `12v` in Other identifying marks. Here `r` is recto (front) and `v` is verso (back).
A bare folio identifier must occupy the entire stem. These are per-file values, so the two sides can have the
same container and different folios.

## Route A: markers into runs

`ContainerInference.applyMarkers` turns one directory's box and folder photos, each with its item type (the `Box` /
`Folder` tag, a root's colour setting for older material, or the page-2 Classification) and its label read, into
runs in the directory's container file, by §Runs and the inheritance rule. A folder photo stores its folder, folder
title, date and other marks, never a box number or collection field; a "No Folder" sheet (its text says "no
folder") starts a folder run with no fields. A run already at that start keeps every user value; a re-read replaces
the label values it reads and removes nothing, and applying the same reads twice changes nothing. A read never
hides a user value: a photo inside a run the user set, of its own level or deeper, starts no run (it would end the
user's run there), with a warning; except a photo the user marked as a start, the companion's Box or Folder button
(`ContainerMarker.startedByUser`), since starting a run there is the user's own act, so long as its run would cover
only files filed with it, none that was already in the directory (`recordMarkers`' `filedNow`). A value one box's read filled into an earlier run stays there if a re-read
changes it; the user corrects the run. The caller shows the result for the user to accept before anything is
written.

**Reading a label** (`ContainerLabelReader`, W47.ct-processor-capture). `parse` is `ct_read.py` `vision_read`, the
Vision + parser route as scored, from the photo's text lines and its item type. The Processor runs Apple Vision
(accurate) on the photo for those lines; where Vision reads nothing it parses the run's OCR text, reader
`ocr-text+parser`, a route not scored. `proposals` takes container, folder,
series and series title from it; repository, collection title, collection number, date and accession from a model's
reading of the photo when there is one, else from the parser; the container from the model only where the parser
reads none; and collection subtitle, box title, folder title and other marks from nobody, for the user to write. A
folder label keeps only folder, folder title, date and other marks. For a phone marker in Live Capture or handed off
from Stage for Later to Process Files, if the marker is still missing an identifier, the Processor also checks for an
explicitly written box number or folder number or letter, first in Vision's text and then in the page OCR text.
If the two readings give different identifiers, the field stays blank.
The marker card shows these proposals (through §Showing a value) and
prompts for manual entry when the identifier is missing. Every value is source `label` with its `reader` until
the user confirms it with Save. At Finish each filed marker's run starts at its own PDF in the collection folder.
Process Files writes label values as proposals for the Reader.

**Backfill** (`ContainerBackfill`, W47.ct-backfill). Route A for material photographed before the apps: the Processor's
Tools ▸ Read Box and Folder Labels takes a folder the user chooses and walks it as §Route B in Process Files reads a
tree (hidden folders, packages, links to folders and depths past 12 not entered; photos and PDFs only). A file is a
marker when its `Box` / `Folder` tag, or its Finder colour under the colours the user gives for older material (Red
a box and Purple a folder unless changed), names a type; nothing else is read from it but its tags. Each marker is
read as at capture (§Reading a label): Apple Vision on the photo, or on a PDF's first page rendered to a temporary
image, never the PDF's text layer; with the user's say-so, GPT 5.6 Luna on the gateway (real money: the estimate,
about $0.00084 a photo from `ct-read.md`, is shown first, and a read above $7 asks again) or Gemma 3 12B on this Mac.
Reads are kept app-side (Application Support), keyed by the file's path, size and modification time and by whether a
model read it, so reading again pays for nothing already read. Each directory's reads become a proposal
(`propose`: `applyMarkers` on its container file as it is, nothing written), shown as the runs it adds or changes with
its warnings. A directory is written only when the user accepts it (`accept`): only its
`.archivesuite/containers.json`, only if that file is still the one the proposal read (else the proposal is made
again and shown), never one that is newer, unreadable or holds values this build drops, and never through a link or
outside the chosen folder. The folder names are Route B: when neither the chosen folder nor a folder above it holds
a level map, the map pre-filled from its tree is offered and written there only on Save. Running it on a real corpus
is the user's own act from the app.

## Warnings

`ContainerInference.applyMarkers` and `.warnings` give the warnings; they are shown, never acted on.

- **Disagreement**: a file's candidates for a field name different values (`ContainerDisplay.disagreements`, so
  wordings under one standard name agree). Consecutive files with the same fields in disagreement are one warning. A
  field whose value is the user's is settled and not a disagreement: correcting or confirming a value in the Reader
  ends its warning (W47.ct-reader-edit).
- **A read against the user**: a label read names a different value from the user's on the run it falls in or
  starts; the user's value stands.
- **A photo inside the user's run**: a box or folder photo inside a run the user set, of its level or deeper; no run
  is started there.
- **A marker with no read**: a box or folder photo whose read gave nothing it stores ("No Folder" sheets excepted).
- **A long unmarked run**: in a directory with runs, more than 60 files in a row with no run starting among them
  (the owner's corpus: median 10 documents between markers, 90th percentile 56).
- Not warnings (owner, 2026-11-13): a box number lower than the one before, and a folder label naming another box.

## Showing a value (`W47.ct-normalise`)

Values stay as written; only what is shown changes (`ContainerDisplay`, `Containers/ContainerNames.swift`). The
comparisons in `ct_read.py` fold case, so they are untouched.

- **Title case.** A value written wholly in capitals is shown in title case by the suite's one rule
  (`Text/TitleCase.swift`, shared with the Reader's Copy Cleaned for Prose): "BOX 12" and "JANE DOE PAPERS" show as
  "Box 12" and "Jane Doe Papers"; acronyms, initials, Roman numerals and words with no vowel ("UCLA", "MSS", "II")
  stay. Mixed case is the writer's and is left.
- **Standard names.** The user may give one standard name to the wordings of a repository, a collection or any other
  field: "Special Collections, Example Library, Example University" and "Example University Library Special
  Collections" both show as "Example University, Example Library". Wordings match with case, accents, width and
  punctuation folded and `&` read as "and" (`ContainerNames.key`). A standard name is per field and shown as the
  user wrote it. An entry may also say which parts of a label go into which field: it gives text for other fields,
  which fill a field only where the record has no value of its own (a user's "none here" counts as one; the newest
  entry fills first), or it gives
  no text for its own field, which then shows nothing.
- A wording belongs to one entry per field; setting a new entry takes its wordings from older ones and comes first,
  so it wins.
- Two candidates under one standard name, or differing only in case, punctuation or spacing, are not a disagreement
  (`ContainerDisplay.disagreements`).

The names live in `<root>/.archivesuite/container-names.json`, beside the level map, for the tree under that root; the
nearest file above a directory wins. Same writing rules as the container file. Reading is strict, as the level map's:
a field or key this build does not know makes the document unreadable, so it is left alone.

| key | meaning |
|---|---|
| `schemaVersion` | `1`. |
| `names` | Newest first, each `{ "field": F, "variants": [wording, …], "fields": { F2: text, … } }`; the first that matches wins. |
| `updatedAt` | When the names were last changed. |

## Zotero (CSL-JSON)

`ContainerCSL` maps a record's shown values (`ContainerDisplay`: title case, standard names) to CSL-JSON variables;
`ZoteroExport` (ArchiveCore, `W47.ct-zotero`) adds the item's own fields and writes the export: Selection ▸ Export to
Zotero… in the Reader (a file, saved outside the archive folder), Copy for Zotero on a Notes source block (the
clipboard, for Zotero's File ▸ Import from Clipboard). No citation is formatted.

- `archive` = repository; `archive-place` = place; `call-number` = collection number.
- `archive_collection` = collection title, then `: ` and the subtitle when there is one.
- `archive_location` = the container, the box title in brackets, then `Folder <n>` (the number as written if it
  already says "Folder" or "f."), then the folder title, joined by `, `: "Box 17 (Subject file), Folder 8, Reports
  1959-1960".
- `note` (Zotero imports it into Extra), one line each: `accession: <accession>`, `series: <series>, <series title>`.
- An empty field is left out; nothing is invented.

### The export (W47.ct-zotero)

One item per document, `id` its file name (a repeat gets ` (2)`). Zotero 10's CSL-JSON importer keeps a variable only
where the item's Zotero type has a field for it and imports no tags (measured on Zotero 10.0.9's own
`itemFromCSLJSON`, `packages/ArchiveCore/Tools/zotero-import`), so a gathered value the type cannot hold is written
into `note` as a line, never dropped.

- **Sources for older PDFs.** Use the container as the apps show it, the date from Finder tags, and the item fields
  from the first text page whose header has any (tag-format §2-page PDF "Item fields"). Reader also applies saved
  item field corrections from its folder file. Material that predates the apps carries its tags and folders.
- **Catalogue sources (W49.storage-notes-zotero).** A PDF with a catalogue companion (SPEC/catalogue.md) is described
  by its record alone, read through `CatalogueSourceFacts` by Notes' Copy for Zotero, Add to Zotero and year
  suggestion, and by the Reader's export when the folder uses catalogue companions: the date, sent-with date and
  subjects; kind, title, byline, publication, printed date; senders, recipients and their places; the container from
  the folders as above. Tags, the page-2 header and `.archivesuite/item-fields.json` are not read for it,
  and a cleared field is absent. Notes reads the exact path its link names under the granted root, and the linked
  page's document (a file link: one item per document, in page order); nothing is searched for by name. A split
  document's owner elsewhere in the root is found by one walk of the root for an explicit export, never for the year
  suggestion. When the record cannot be used (companion missing beside a PDF that carries a catalogue identity,
  unreadable, newer, offline, ambiguous), the item carries only the file, its container and link, and the `note`
  line `Catalogue record unavailable: <reason>`; no earlier value stands in. Only a PDF with no companion beside it
  that opens and provably carries no catalogue identity (no catalog metadata, or XMP with no identity element) is
  gathered from its tags and header, including one the catalogue's strict read refuses (a symbolic or hard
  link); a PDF that cannot be shown to lack one (unreadable, locked with a password, a malformed identity, not downloaded) is
  unavailable. A document with no kind is a `document` with no genre.
  The Reader with catalogue companions off keeps the legacy gathering for every file, as its list does. Notes' own
  note metadata is never part of a source item. The export's status line counts the items, one per document.
- **Type** by the item-field kind, the closest type in Zotero 10.0.9's schema (`W47.ct-zotero-types`): `letter` →
  `personal_communication` (Letter); `telegram` and `memo` → the same, genre (Letter Type) Telegram / Memo; `report`
  → `report` (Report); `speech` → `speech` (Presentation), genre (Presentation Type) Speech; `press release` →
  `document`, genre Press release; `newspaper article` and `clipping` → `article-newspaper`; `magazine article` and
  `newsletter` → `article-magazine`; `journal article` → `article-journal`; `photograph` → `graphic` (Artwork),
  `medium` Photograph. Document is the generic type for a kind with no match. Zotero's Presentation has no archive
  fields, so a speech's `archive`, `archive_location` and `call-number` are also the first `note` lines, as the CSL
  variables Zotero reads from Extra. Nothing gathered fills Report's Institution or Presentation's Meeting.
  The `other` kind maps to `document`. Zotero's Document has no genre field, so a Document's genre is also the
  `note` line `genre: <genre>`, the CSL variable Zotero reads from Extra. A clipping's or newsletter's kind goes
  into `note` as `Document kind: <kind>`.
- **Title** = the item field's title; none is made up. **Author** = the byline's names (a list split at `; `), else the
  sender; each a CSL `literal` name, never split into given and family. A sender the byline does not name is
  `Sender: <names>` in `note`. **Recipient** = `recipient` on a Letter, else
  the `note` line `Recipient: <names>`.
- **Places.** The sending place is `publisher-place` (Zotero's Place) on Report and Presentation; on every other type
  (Letter and Document have no Place, an article's is its publisher's) the `note` line `Author place: <places>`. The recipient's place is always `Recipient place: <places>` in `note`.
- **Publication** = `container-title` on the article types, else `Publication: <name>` in `note`. The printed issue
  date is `Publication date: <date>` in `note`, never `issued` (FLD-6).
- **`issued`** from the tags: `date-parts` to the precision they give, a decade as `literal` (`1970s`), and `circa`
  when the date is speculative; `Date uncertain` in `note` when the tags say so. A month or day `issued` cannot carry
  (no year, or a day with no month) is `Month: <name>` / `Day: <n>` in `note`. A covering letter's date is
  `Sent with: <wire value>` in `note`, with ` (uncertain)` when its uncertain tag is set.
- **Subjects** (the tags' subjects, less `OCR Poor` and `OCR Failed`) as `keyword` for other CSL tools and as
  `Subjects: <a>; <b>` in `note`, which Zotero keeps. Add to Zotero (below) also sends them as tags.
- **`URL` and Extra (W52.zotero-reliable-bridge).** Both apps include the durable `archivereader://` link as `URL`.
  The CSL `note` and Zotero Extra start with `ArchiveSuite-ID` and `ArchiveSuite-Rev`. A catalogue source uses
  the owner file's ID and an `ArchiveSuite-Document` marker so documents in one PDF remain distinct. A source without
  a catalogue ID uses the root UUID and relative path. A file with one catalogue document also records that path
  identity so its earlier Zotero match survives catalogue adoption. Identity stays the same for links to different
  pages or JPEG partners. The revision
  is a fingerprint of the exported Title, Date, Archive Location (Box / Folder), and Sender / Author values.
  Extra then includes a speech's archive lines, `archive_collection: …`, `archive-place: …`, `accession: …`,
  `series: …`, the other lines above, and finally `File: <file name>`.

### Add to Zotero (W47.ct-zotero-tags)

Selection ▸ Export ▸ Add to Zotero in Reader and Add to Zotero on a Notes source block use the same bridge.
It first reads `GET /api/users/0/items` and the equivalent listing for each local group library. Enable
“Allow other applications on this computer to communicate with Zotero” in Zotero's Advanced settings.
If a check fails, the command stops before creating anything. Sources with unverified catalogue records are skipped.
Existing matches keep their Zotero metadata. When the archive revision changes, the review sheet shows differences
alongside the current Zotero fields. Open in Zotero selects the existing item, and Copy Updated Fields copies the
Archive Suite values for manual editing. The summary counts existing items, additions, and how many existing
items have changes to review.

Only new sources go to `POST http://127.0.0.1:23119/connector/saveItems`, with subjects as tags. Each request
contains at most 50 items and its own `sessionID`. Zotero saves them in its selected library or collection and
answers 201. `ZoteroConnector` contacts only the local server.

- **The items** (`ZoteroExport.connectorItems`) are in the translator form: what Zotero's importer
  (`itemFromCSLJSON`) makes of the export's CSL-JSON item, field for field (base field names, `creators` as
  `{creatorType, lastName, fieldMode: 1}`, an author a Presentation's `presenter`, `date` as Zotero writes it: "1959", "March 1959", "March 12, 1959" or the
  literal), checked against Zotero 10.0.9's importer for every document kind; plus `tags`, one `{tag}` per subject.
  Extra keeps its `Subjects:` line, so the two routes carry the same text.
- A failed create request stops the remaining batches and reports the number Zotero confirmed. Zotero imports the
  offline CSL-JSON export independently. The bridge checks the library when you choose Add to Zotero.
- **Checked live** on the VM's scratch Zotero (`packages/ArchiveCore/Tools/zotero-import/vm-zotero-live.sh`): every
  kind saved, read back through the local API with its fields and tags.

In Notes, **Note ▸ Export Folder Sources** uses the archive links in a selected folder and its subfolders.
**Add to Zotero** uses the same check and create flow. **Save CSL-JSON…** writes a single export file.
**Note ▸ Refresh Zotero Citations** re-fetches the selected notes' attached citations in the configured style,
using the Local API even if Notes has cached an earlier citation. If a reference fails to refresh, its saved
citation is kept. The command updates citation text and fetch timestamps in the notes.
