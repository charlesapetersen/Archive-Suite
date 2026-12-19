# Archive Processor

A native macOS app that reads historical scans and photographs with Apple Vision, downloadable local
models, or cloud models. Archive Processor files reading PDFs with catalogue companions that store
subjects, dates and other archive metadata.

Built for archivists, historians, and researchers working with large digitized document collections.

**Archival Photos** (**Process Files** and **Live Capture**) and **Scanned PDFs** are the top-level modes of the main window.

- **Archival Photos — Process Files** — drop in images (or a folder) and run OCR + tagging + organization as a batch.
- **Archival Photos — Live Capture** — photograph documents with an **Android or iPhone** companion app and stream them to the Mac; optionally OCR/tag/PDF **each segment as you shoot** so processing finishes with capture.
- **Scanned PDFs** — make books, articles, and pre-compressed PDFs searchable (or extract `.txt`/`.json`/`.jsonl` text) for Zotero or a general PDF reader, preserving outlines, crop boxes, printed page numbers, born-digital pages, and pre-compressed JBIG2 streams, with optional annotation preservation, note/contents linking, facing-page spread splitting, and mid-book crash-resume.

Use the **Tools** menu for one-off diagnostics and **Settings** (⌘,) to configure processing and output.

Keep your source files in a folder on this Mac, outside iCloud Drive, OneDrive, Google Drive, Dropbox
or another cloud drive. Cloud storage can download many files at once or split PDFs from their
companions. Processor warns before reading a selection
that macOS identifies as cloud-managed.

## Install

Requires **Apple silicon (M1 or later)** and **macOS 14 Sonoma or later**. Open the notarized
Archive Suite DMG and drag Archive Processor to Applications. The same DMG includes Archive Reader,
Archive Notes and Agent Tools. [Suite downloads and phone setup](../README.md#install)

Try the [Quick Start](../docs/QUICK_START.md) to file a sample PDF and open it in Reader.

## Features

### Cloud and on-device OCR

Processor supports API keys from Anthropic, Google Gemini, Mistral, OpenAI and OpenRouter.
Gemini 4 Hydrogen is the initial Gemini and OpenRouter choice for cloud OCR and the unified metadata call that uses that reader's text model.
Gemini 3.8 Flash is available for faster reads at lower estimated cost. Anthropic, Gemini and Mistral
offer batch processing through direct API keys. See the [benchmark measurements and API rates](../ArchiveOCRBench/README.md#gemini-4-hydrogen). [Provider and model reference](REFERENCE.md#llm-provider--model-selection)

- Also supports an **OpenAI-compatible API Gateway** (custom base URL + model ID) for self-hosted or proxied endpoints, with user-supplied pricing for cost estimates — including a one-click **"Fill in OpenAI preset"** that prefills OpenAI's public endpoint, model, and pricing (a custom base URL then covers **Azure OpenAI** / proxies)
- Or a **Local Agent CLI backend** — for an enterprise/subscription **Claude Code**, **Antigravity CLI** (`agy`, Google sign-in), or **OpenAI Codex** entitlement with **no API key**: pick *Local CLI Agent* in Settings, point it at the installed CLI, and OCR runs through your existing subscription login (a guided *Set up* wizard for Claude Code and the Antigravity CLI, and a *Detect & Verify* check, are built in; Codex is chosen in the Settings tool picker). Only Claude Code has been checked end to end so far. Batch mode is skipped on this path; cost shows "Included in your subscription — usage limits apply."
- **App-managed local models** read difficult scans or handwriting on the Mac after a one-time
  download. Open **Settings ▸ Models** to see the models offered for your memory and their download
  sizes. Processor sets up the shared MLX runtime and loads one model at a time. More capable
  readers can require 16 GB or more of memory, and first reads include model-loading time.
  [Local model benchmarks](REFERENCE.md#local-model-benchmarks)
- Switch providers and models at any time (in **Settings**)
- API keys stored securely in macOS Keychain
- Cost estimation displayed before processing (standard pricing, and batch pricing too when batch mode is on)
- Custom OCR prompts — append additional instructions to the default OCR prompt
- **Image-grounded OCR correction** — in Settings › Advanced, enable **Correct OCR against the page image**.
  This adds one paid OpenRouter request per eligible page, sending its image and initial transcription to Qwen3.6 27B
  on Chutes. The first reading is kept on a failed, blank, or cut-off reply. When the text changes, the PDF
  credits the initial reader and the corrector. Standard Process Files runs with a direct API or Apple Vision can use
  it. The output collection can block the call through its sharing settings. The switch starts off and shows both
  benchmark comparisons. A forced stop can leave a provider charge for a request that has yet to return.
- Image resolution scaling — **size-based** (target a fraction of a standard image size; see below) to lower API cost and time, downscaling large files more

### First launch

Open **Setup Wizard** at first launch or choose **Open Setup Wizard…** in Settings ▸ General.
The **Process Files** sidebar opens the same wizard for the selected output folder.

1. **Your Materials** counts images and PDF pages throughout a folder and samples up to 40 pages
   for document types. Or choose the types yourself. Add years, languages, scripts, vertical text
   and original spelling as needed. Typical scripts appear first. Search for any others.
2. **Budget, Time & Priority** sets a batch amount in US dollars, a time limit in hours and your
   preferred balance of accuracy, cost and time. Enter 0 for free options. An explicit amount can
   replace a zero default for one collection. A monthly limit still applies.
3. **Recommended Setup** highlights a reader. Choose one for all collections or leave the choices
   unchecked to keep your reader. For **Local AI on this Mac**, choose a disk allowance and storage
   location. The plan includes document breaks when space permits. Storage changes and confirmed
   downloads take effect immediately. You can also connect a subscription or an API key.
4. **Features** offers grouping, separate choices for subject tags and date suggestions, review of uncertain rotations and naming.
   **Skip features** saves the preceding steps and keeps your current feature settings. If you
   switch to Local AI with grouping enabled, Processor uses the installed local model for
   document breaks or asks you to mark them by hand.
   Review the planned models and folder here. **Finish & download** starts the downloads.
   **Download & skip features** keeps your current feature choices. To wait, check **Download
   later in Settings › Models**. Follow each download in **Process Files** or **Settings › Models**.

**Back** revisits your answers. On the first step it leaves setup. **Advanced…** includes exact
percentages, individual choices and the **Range** charts. Use **Apply** there to switch to the
listed settings.

### Guided API-Key Setup

In **Recommended Setup**, choose **API keys** and **Set up API keys…**.
You can also manage keys in **Settings ▸ APIs**. Check your provider’s pricing and data terms
before running a batch.

- Step-by-step instructions with the exact console page to open for each provider
- Paste-and-validate: a key that doesn't look right gets a warning, and **Validate key** confirms it with a
  cheap live call to the provider (no page is read) and saves it once it passes — so a mistyped or
  wrong-provider key is caught immediately. A separate **Test OCR on a sample page** button then reads one
  synthetic page, if you want to see it work
- Per-provider status chips in Settings show at a glance which keys are set and working
- Keys are stored only in the macOS Keychain — never in code, config files, or logs

### PDF Output

Choose the reading layout in **Settings ▸ Output ▸ PDF format**.

- **Image + separate text page** produces a two-page PDF for each scan, with the image first
  and its OCR text second. Merged documents keep that order for each scan.
- **One searchable page where possible** fits an invisible text layer onto the image so you can
  search and select text where it appears. Handwritten, mixed and register pages keep the separate
  text page. Per-format choices are in **Settings ▸ Advanced**.

### Multi-Page Document Merging

When enabled, continuation pages are merged into a single PDF with their document start page. A multi-page letter produces one multi-page PDF rather than separate files per page.

### Image Orientation Correction

Archive Processor checks whether each page is upright. In the recommended mode, two models on this Mac check the page first. If they cannot settle it, a remote gateway or OpenRouter can ask Gemini 3.7 Flash. The run estimate includes those calls. For folder photographs, the app uses the folder tab to judge orientation. In Settings you can choose a comparative model check on every page, use only the Mac's Vision detector, or turn rotation checks off. If a comparative check gets no usable vote, the app falls back to Apple Vision and reports the failed check and any pages left unturned in the run summary. The optional run log names the affected files.

In the rotation comparison, the routes using 3.8 Flash and 3.7 Flash each got 116 of 119 held-out
pages right at all four turns. Both started with the same local check.
For dating documents with no year in their text, swapping in 3.8 Flash for the image step found
52 of 91 years (57.1%) versus 53 of 91 (58.2%) with 3.7 Flash. Across all 227 scored documents,
the counts were 183 and 184. Both routes supplied a false explicit year on 14 of 90 undated
documents. The 3.8 run used Google AI Ultra through Colab and kept the 3.7 text pass for dating.
[Gemini 3.8 Flash comparison](segbench-results/model-sweep-owner-gemini.md)

Use **Settings › Output › Review rotation before saving** to choose **Uncertain rotations only**, **All pages**, or **Off**. A previously enabled review opens with **Uncertain rotations only**, and the pass is skipped when the detector is confident about every page. The pass comes before document review in Process Files and opens at Finish in Live Capture. The rotation controls show a live preview, and `[`/`]` rotate the focused page in 90° increments.

### Document Classification

Every image is automatically classified as one of:

- **Box Label** — photograph of an archival storage box
- **Folder Label** — photograph of a folder tab or divider
- **Document Start** — first page of a new document
- **Document Continuation** — subsequent page of the same document

Mistral (which uses a dedicated OCR endpoint without prompt support) classifies via text heuristics instead; for pre-OCRed PDFs it uses a short text-only Mistral chat call. Apple Vision returns no classification unless its text-only LLM judgement is turned on.

In **Settings › Processing**, **Review document breaks before filing** starts on. For a fresh Process Files run with
model-proposed document boundaries, turn it off to skip the whole-run review before tagging. The run still
confirms detected box and folder labels, checks flagged boundaries when a window model is used, and shows any
rotation, final tagging and collection-name reviews that apply. In Manual Tagging, Undo and Redo reopen the card where a date, subject, quality, or covering letter changed. In Segment & Tag, Undo can return a saved group to the filmstrip. A further Undo can reopen the same group to revisit an earlier date or subject. Use Redo to restore decisions in order. The last Save keeps the review open until you click Finish.
With Collection ID enabled, the run also saves this preference for the separate per-collection review on Resume.

### Previous-page image context

Optionally send the **previous page's image** alongside the current one to improve classification
(box / folder / document continuation). It is used only when the OCR model's own page labels segment the run
(Automatic tagging with Manual segmentation), and not for pre-OCRed input; it roughly doubles per-image cost and
**keeps OCR running in parallel**. (An earlier free-text
"previous text context" slider was removed; OCR always runs in parallel now, across a configurable worker
pool — *Settings › Parallel OCR workers*, default 4.)

### Interrupted runs

A standard Files run saves each page's reading as it lands, with the output path it was given, in
`~/Library/Application Support/ArchiveProcessor/pending_run.json` (the run's manifest, kept until the run finishes). After a quit,
a crash or **Stop**, the **Interrupted Run** box offers **Resume Run**: it reuses every saved reading and output
PDF (rebuilding only a PDF that has gone missing), reads only the pages not yet read, with the run's own model and
settings, then goes on to tagging and organizing. What it costs:

- **Quit** while pages are being read asks first: **Quit When Pages Are Saved** finishes the pages in flight and
  starts no new one, so nothing is read twice; **Quit Now** loses those pages, which a resume reads again.
- **Stop** (the Cancel button, ⌘.) while pages are being read does the same wait: the pages in flight are saved,
  no new one starts, and the run stops with its manifest kept. The button then reads **Stop Now**, which stops at
  once (for a page that hangs) and loses those pages. A mixed run's PDF half waits the same way for the page it is
  reading, which its recovery record then keeps.
- **While a batch is being submitted**, quit and Stop wait for the provider's reply too, since a create request cut
  off leaves its outcome uncertain (below). **Quit When the Batch Is Recorded** quits once every job is in the
  recovery journal, and Resume collects the results after relaunch; Stop waits the same way and then cancels the
  jobs with the provider. **Quit Now** and **Stop Now** cut the request off as before.
- **A crash** loses only the pages in flight at that moment (at most one per OCR worker).
- **Sleep**: while a run reads pages the app holds off idle sleep (not while it waits on a review sheet). Closing the lid still sleeps the Mac; the run
  carries on after waking, and a page whose request failed meanwhile is offered for retry at the end of the pass.
- **If the input folder changed in between**: the run reads its own list of files, not the folder. A page moved,
  renamed or deleted since is named in the Interrupted Run box and fails without being sent unless you put it
  back; files added since are not part of the run; a file replaced at the same path keeps its saved reading if it
  was already read, and is read as it is now if not.
- A crash during tagging or collection review starts that step again (its OCR is not repeated).

### Batch Processing

Anthropic, Gemini, and Mistral support batch processing for lower-cost, asynchronous OCR (OpenAI's Batch API is a later phase):

- Toggle batch mode in the UI
- Batch state persists to disk — survives app restarts
- Resume pending batches with a single click
- Cancel running batches (server-side cancellation)
- Cost estimator shows batch discount (50% for all providers)

If the provider explicitly refuses the first batch request, the status shows the HTTP code and the
provider's reason. Fix the cause before starting again. An earlier acknowledged job stays available
for Resume if a later request is refused.

#### If a batch submission reports an uncertain outcome

Very rarely, the provider can accept a batch and its reply can be lost on the way back (a dropped
connection at exactly the wrong moment). The app never guesses in that situation: it stops, keeps the
recovery journal, and says

> Batch submission outcome is uncertain. No server job was acknowledged, but a create whose reply was lost
> may still have been accepted. The recovery journal was kept. Check the provider's batch console for a job.
> Review before retrying.

**Do not just press Resume — check the provider's own console first.** The app cannot list your batches
on the provider side, so it cannot tell whether that batch exists there; retrying blind is the one way to
pay for the same pages twice. Nothing has been lost either way — your originals are untouched and no
output was written.

- **Anthropic** — Console → *Batches* (https://console.anthropic.com)
- **Gemini** — Google AI Studio / Cloud console → *Batch jobs* (https://aistudio.google.com)
- **Mistral** — La Plateforme → *Batch* (https://console.mistral.ai)

Look for a job created in the last few minutes with roughly your page count. If one is there, let it
finish and resume from it; if there is none, the submission never landed and it is safe to run again.

The sibling message *"Batch submission stopped after N server jobs had been created"* is the case where
the app **does** know what it made. Read the sentence that follows it, because it is the one that tells you
whether Resume is enough:

- *"The recovery journal was kept, so Resume can pick the batch up."* — the benign case. All N jobs are
  recorded; press Resume. **A Stop pressed mid-submission normally lands here.** A job the provider created
  in the instant Stop arrived is still written into the journal, and you will see the sentence *"A paid batch
  job was created just as Stop landed. Its server ID was added to the recovery journal, so Resume can still
  reach it."* The submission stops either way — Stop is never answered by creating more jobs.
- *"…but K server jobs are missing from it, so Resume will not reach them."* — K jobs were created and
  billed, but the app could not write their IDs down (a failed journal write, or a Stop that arrived after
  the journal had already been removed). Resume collects the rest; the K missing ones need the provider
  console, as above.
- *"No recovery journal is on disk…"* — the app has no local record at all. Go to the provider console.

The count in that message is always the number of jobs the app **created**, not the number it managed to
record — it is never quietly rounded down to what survived (W16.bat3-fu2).

#### If a finished chunk comes back with no pages

A batch is sent as one or more chunks, and a chunk the provider reports as *finished* is expected to carry
pages. If one comes back empty, the app re-reads it for a few minutes — a job can flip to "succeeded" a
moment before its results are attached, and that resolves itself. If it is still empty it says

> A finished batch chunk returned no pages after 5 checks. Its files are reported as failed; nothing was
> marked complete for it.

and then lets the run finish normally. Two things matter here. That chunk is never written off as done, so
nothing claims pages arrived that did not. And the run is not held hostage to it: every other chunk still
lands, the files from the empty chunk are listed as failed like any other failure, and the retry pass can
re-run just those pages. Files whose pages had already been retrieved on an earlier pass stay done.

This is rare and means the provider reported a finished job it then had nothing to hand back — for example a
result file asked for long after the provider stopped keeping it (Gemini discards batch output after about
two days). Look the job up in the provider's console before re-running the pages, since re-running them is a
new, billable request.

### Automatic Retry

- **Auto-retry:** a rate-limited request (429) is retried with exponential backoff, and files that still fail on rate limits or server overload (429, 503, 529) get one more automatic pass about 10 seconds later
- **User retry dialog:** After auto-retry, remaining failures prompt a dialog where you can retry them. A retry uses the run's own provider, model and key (only the image rotation can be changed). The retry loop continues until all files succeed or you choose to continue.

### Document Segmentation & Tagging

Choose **Tagging mode** and **Segmentation** in Settings › Processing, under **Documents and tagging**.
Use **Dating** under **Dates and names** to turn automatic date suggestions on or off. You can
suggest dates while entering subjects by hand or skipping subject tags. Keep Dating off to
generate subject tags without suggesting a document date. You can still type dates during manual
review. Process Files shows both settings before Start.

Processor groups continuation pages with their document start, with box and folder labels as
boundaries. With automatic subject tagging and Dating on, supported cloud routes use one metadata
request per document for subjects, dates, correspondents, item fields and enclosure links. Dating
by itself uses the date-reading route. Separate evidence checks can make additional requests. Review the suggestions before
filing. Reader gets the saved fields and document membership from the catalogue companion.
[Metadata request and evidence checks](prompts.md#11-the-one-metadata-call-tags-date-names-item-fields-enclosure)

### Custom Tag Vocabularies

Define a controlled vocabulary for subject tags to ensure consistent tagging across a collection:

- **Manual entry** — type the allowed tags directly, one per line
- **Import from CSV** — load a controlled subject-tag vocabulary from a CSV/text file via the **Import from CSV** button or by **dropping** the file onto the vocabulary editor

When a vocabulary is defined, the LLM is constrained to choose only from the provided terms.

### Collection Segmentation & Organization

When collection segmentation is enabled:

1. Identifies archival collections from box label OCR text via LLM
2. Clusters similar collection names (handles variations in case, abbreviation, punctuation)
3. Normalizes the suggested names to title case with consistent formatting
4. Organizes output PDFs into collection folders with sequential naming (`000001 Collection Name.pdf`; a folder filed earlier with five-digit names keeps them, and numbering continues past its highest number)

### Review saved photos

Choose **File → Review Saved Photos…**, then select or drop the folder that holds your photos.
Mark document starts and continuations, add box or folder labels, and choose **End Document &
Tag** to enter fields and continue. The review saves each decision on your Mac so you can quit
mid-card, return to it, or revise earlier groups. Select completed documents to apply subjects
in bulk or export only part of the review.

You can work from the photos alone, call **Read with Apple Vision** for a page, or enable Vision
for unread photos when starting the review. A verified reading can be used again at the same
rotation and Vision settings. All grouping and metadata decisions are yours.

**Export Reviewed Copies…** shows the filenames, page order and OCR status before filing
PDF/A copies, catalogue companions and exact Preservation copies in a separate folder. If an
export is interrupted, **Recover Prior Export…** opens its saved filing plan.

### Interactive Review Workflow

The processing workflow includes multiple interactive review points with pause/resume control:

#### 1. Segmentation Review (after OCR)
A full-screen dialog showing all files with:
- Scrollable thumbnail grid with adjustable size slider (60–800px)
- Classification radio buttons per file (New Document, Continuation, Box, Folder)
- Full keyboard navigation:
  - `1`–`4` — set classification (`1` and `2`, the document classes, only where they are shown)
  - `↑`/`↓` — navigate between files
  - `Return` — confirm and proceed

Use **Undo** (⌘Z) and **Redo** (⇧⌘Z) while reviewing a run. In runs with held PDFs, you can go back from
Automatic Review or Manual Tagging to a page classification, a flagged split, or an earlier rotation.
Undo from the whole-run skim can also reopen box and folder confirmation. When the whole-run skim is off,
Undo still stops at rotation and label confirmation when they apply. In Segment & Tag, Undo can restore an
angle from Review Rotation directly in the filmstrip.

The **Back to Segmentation** button reopens page choices when label confirmation follows the page review.
Manual Tagging can restore a date edit when Redo brings back that card's original page grouping.
Auto-date keeps your entered dates and refreshes a suggestion when its reading input changes.
Resume keeps the selected draft. Undo and Redo track edits made during the current app session.

#### 2. Tagging Review (after tag generation)
Review generated tags in the file pane. Double-click any file to edit its classification. Options to:
- **Undo** and **Redo** revisit individual review decisions.
- **Redo Segmentation & Tagging** requests a fresh tagging pass.
- **Complete** continues to collection organization.

#### 3. Collection Name Review (final step)
Review and correct the suggested names before filing. Enter one folder name for each box, or one name for the run if no box labels were found. Your spelling is kept and surrounding spaces are trimmed. The sheet shows a correction hint and disables **Confirm and Organize** until each name is valid. Press Return or leave a field to make its edit available to the review’s **Undo** and **Redo** controls.
With No tagging, Undo can reopen an earlier page or label decision from Collection Names. With Automatic tagging and Full manual segmentation, the same history can also reopen Automatic Review, and you can go back from Automatic Review to an earlier page decision. When collection naming follows manual tagging, Undo can return to the earlier tagging card or saved photo group. Completed paid batches and searchable PDFs can use the history with per-page or window segmentation when the run has a private working copy for every page.

### Help, run history, and tools

Use **Help › Handbook** for the Settings Handbook. **Help** also offers **Copy Diagnostics Info**,
**Export Logs…**, **Report a Bug / Send Feedback…**, and **Check for Updates…**.

**Help ▸ Run History** and **Tools ▸ Processing History** open the same window. It shows past Process
Files runs with the provider, model, file counts and estimated cost.

The **Tools** menu also offers two OCR diagnostics.

- **Compare Models** — run one image through several provider/model combinations side by side, with diff highlighting, and adopt a model directly from the results.
- **Test Resolution** — OCR one image at 10, 20, 40, 60, 80 and 100% resolution and compare each reading with the full-size one (a similarity score and a word diff), then adopt a resolution. It shows the text, not the cost, and needs an API key, so it doesn't run with Apple Vision.

### Settings window (⌘,)

Use **Search Settings** from any Settings tab to jump to a setting.

| Tab | What you can change |
| --- | --- |
| **General** | Scope, Setup Wizard, Keep pages on this Mac, workflow presets and appearance |
| **Processing** | Reader, document grouping, subject tagging, numeric date order and the processing estimate |
| **Output** | PDF format, rotation, preservation copies and subject vocabulary |
| **Capture** | Live Capture processing mode, container labels and Google Drive relay |
| **Models** | Download and manage local readers and layout helpers |
| **Subscriptions** | Command-line agent setup and the weekly subscription budget for Setup Wizard recommendations |
| **APIs** | API keys, data-training rules, spending limits and overnight batch pricing |
| **Advanced** | Historical dates, stamp and image dates, optional JPEG export, document break connection override, experimental routes and custom backends |

**Item fields on this Mac.** With fresh OCR and automatic tagging, a Mac model or Local Agent run suggests kind and byline from Qwen3-VL 8B and publication date from Qwen3.5 4B. The Reader's Checks section
marks the suggestions as lower confidence and lets you confirm them. Turn off **Fill item fields on this Mac**
under **Settings › Processing** to stop the two calls.

Download the models in **Settings ▸ Models** for the app-managed route. Item-field requests on this
route stay on the Mac. The benchmark measured about 15.5 seconds and 9.0 GB peak for the 8B call
and about 5.0 seconds and 4.8 GB peak for the 4B call per document. Reading the pages and loading
or switching models add time.

The estimate in **Processing** updates as you change settings and shows cost and processing time
for 1,000 pages.

- **Cost** — broken out by phase: OCR, **rotation** (LLM rotation calls, which weren't counted before), tagging, collection ID and segmentation, with a standard total and, when batch mode is on, a batch total. Apple Vision, the Local Agent and a gateway with no pricing show a note in place of dollar figures.
- **Time** — an estimate of *processing* time (network + LLM generation only, not human interaction), broken out per phase, calibrated from measured latencies and the pipeline's concurrency (OCR 4-wide, tagging 6-wide; rotation overlaps OCR). Interactive (non-batch) processing; batch mode returns asynchronously.

### Size-based image resolution

The image-resolution slider is a **target fraction of a standard image size** (default 3 MB, configurable in Settings), not a fixed percentage of each file's dimensions. At 100% it targets the standard size, so **larger files are downscaled more** while average/small files are left full-resolution — evening out cost and time across a collection. Batch runs don't do this yet: they scale every image by the plain slider percentage, so at 100% a large scan goes up whole.

### Catalogue companions

Process Files and Live Capture file each new PDF with a matching `<PDF filename>.archivesuite.json`.
The companion stores the PDF's current archive fields and its link to the document. Filed PDFs
carry their archive metadata in the companions. A merged document
has one PDF and one companion. When a document is split across PDFs, keep all of its pairs together
so every page can find the companion that owns the shared document fields. OCR text stays in the PDF.

If filing stops after preparation, **Resume Run** can finish the saved pairs locally. A row retry
after filing creates a new pair alongside the earlier pair. In Live Capture, Finish verifies the
pairs before releasing the saved source photos.

### Preservation copies

**Keep untouched originals** is available in **Settings ▸ Output**.
To also export a JPEG, enable **Also export a separate JPEG image** in **Settings ▸ Advanced** and choose its size. This is off by default.
Keeping them adds the size of the intake files
to your archive. Processor shows the known size before filing. Live Capture keeps the exact bytes
the Mac received from the phone, and Process Files keeps the native files you admitted.
In Finder, each new copy takes the filed PDF's base name and keeps its original extension.
When several originals make up one PDF, each gets a page suffix such as ` - page 3`.

Archive Reader can show the original behind a reading page. To transfer an archive with its originals,
include the reading PDFs, their catalogue companions and the matching **Preservation** folder. Sharing
only a PDF leaves the originals behind. [Preservation format](../SPEC/catalogue.md#preservation-copies)

### Pre-OCRed PDF Input

Process PDFs that already contain OCR text (e.g., from a previous run):

- Extracts text without API calls
- Classifies via text-only LLM calls (no image processing)
- Applies tagging and collection segmentation to a new output copy
- Preserves the original PDF bytes and any original signature. Inputs that cannot be safely copied,
  such as signed or encrypted PDFs, are reported without filing a derivative.

### File Input

- **Drag and drop** images onto the app window
- **File selection** via standard macOS open panel
- **Directory selection** — when a selected folder contains subfolders, **Preserve Folder Tree** includes their files
  and puts the PDFs in matching output folders. **Only Top-Level Files** adds the selected folder's own files.
  Before processing a tree, **Save Labels and Start** records what each folder level represents in Archive Reader.
  **Skip Labels and Start** still files PDFs in the tree. Folder labels use the folder names, even with Collection ID off.
- Supported formats: JPEG, PNG, TIFF, HEIC, plus PDF (a multi-page PDF is read again page by page; with pre-OCRed input, PDFs only)

Open **Setup Wizard…** from the **Processing** menu or use **Settings ▸ General**.
In **Advanced…**, **Save answers** keeps your current reader. **Apply** also makes the listed changes.

### Other Features

- **Cost estimator** — shows estimated cost before processing, updated dynamically as options change
- **Progress tracking** — real-time status messages and progress bar
- **Error display** — full error text visible in the file pane
- **Log file** — Turn on *Write a processing log file* in Settings to save a text file after processing. It lists the full source path and reason for each failed input.
- **Secure networking** — ephemeral URLSession, retry with backoff on transient errors, cellular network support

## Live Capture (phone companion + streaming)

Photograph documents with a phone and stream them straight into the pipeline — no scanner, no manual import. This is the **Live Capture** tab plus a companion app for **Android** (`ArchiveCapture/`, Kotlin + Jetpack Compose + CameraX) or **iPhone** (`ArchiveCaptureiOS/`, SwiftUI + AVFoundation). Both companions speak the same streaming protocol and offer the same capture workflow; pick whichever phone you have.

**On the phone:** shoot document pages with a full-resolution shutter; mark **Box** (red) and **Folder** (purple) with dedicated buttons; **End segment** finishes a document. Minimal on-phone tagging per segment: **Quality** (Unrated or Q1–Q3, with a per-page Q3 override via long-press) and **year/month**. Photos and their grouping/tags are written to disk immediately and uploaded via a durable, auto-retrying queue — so a photo (which can't be re-taken) is never lost, even across an app crash or an unplugged cable. (On Android, if the phone's saved record was out of date when the app died, the photos it recovers are held on the phone until you tap **Review** to tag and send them.) As each segment is confirmed on the Mac, its photos **leave the phone** (with a transfer animation), so images stream to the Mac in segments rather than piling up on the device.

**Pairing.** Start **Live Capture** on the Mac. Choose a connection on the phone and scan the Mac’s
QR code. Use **Re-pair** on the phone to switch to another Mac or connection. Queued photos stay
on the phone until they can be sent. [Android](ArchiveCapture/README.md#pair-with-the-mac) ·
[iPhone](ArchiveCaptureiOS/README.md#pair-with-the-mac)

**Connections.** Wi-Fi uses unencrypted HTTP and is for trusted networks. Both phones support USB.
For networks that block direct connections, use the Google Drive relay with a build that offers
Cloud mode. Sign in with the same Google account on both devices and start Live Capture after
signing in on the Mac. Android’s signed APK was checked on a physical phone with the relay.
The iPhone Wi-Fi and Drive checks on TestFlight are pending.

**On the Mac**, use the tag card to add subjects and adjust the phone’s date or quality rating.
Filed PDFs carry those choices in the catalogue companion. In the tag field, use ↑/↓ to pick a
suggestion, Tab to complete it and Return to add it. Return on an empty field saves and advances.

**Backup folder.** Every photo received from the phone is also kept in a durable, easy-to-find folder — **`~/Pictures/Archive Processor Live Capture`** — until the run's output is fully written. A **Backup Folder** button in the Live Capture tab opens it in Finder, so if anything goes wrong you can recover and copy the original photos yourself (they can't be re-taken).

**Two processing modes.** Choose one at the top of Live Capture before shooting, or in Settings › Capture.
After the Mac receives the first photo, **This session** shows the mode in use. The **Next session** picker
sets the mode for the next batch.

- **Stage for later** — captures collect in Live Capture; send them to Process Files for a normal batch run.
- **Process live** — each segment is **OCR'd on arrival**, tagged (Mac subjects, or the LLM), turned into a **PDF + a renamed copy of the original image** (dual output), merged if multi-page, and staged — all while you keep shooting. At **Finish session** you confirm each collection's name (auto-suggested from the box label's OCR, **fuzzy-matched against existing output folders** so you can append to one). New files are numbered continuing an existing collection's sequence. Processing is durable and resumable: a mid-session crash reloads the staging manifest and never re-OCRs already-processed segments; failed-OCR segments can be retried.

If the output collection says its pages must not train a provider’s models, Live Capture checks the session’s
reader and any backup readers before processing. If a route may train, the Mac keeps receiving photos into the
Backup Folder and pauses processing. Choose **Run anyway** to continue, or **Cancel** to leave the photos waiting.
After changing the reader or account settings, open **Review training warning…** and select **Check Settings again**.
OpenRouter’s instruction to refuse providers that may train still applies when you continue.

## Architecture

- **Language:** Swift (macOS app + iPhone companion), Kotlin (Android companion)
- **UI:** SwiftUI (macOS native + iPhone companion), Jetpack Compose + CameraX (Android); iPhone capture uses AVFoundation
- **Concurrency:** Swift async/await with TaskGroup for parallel processing (Swift 6 strict concurrency)
- **PDF Generation:** Core Graphics with DCTDecode JPEG embedding and CTFramesetter for text layout
- **Archive metadata:** `.archivesuite.json` companions for filed PDFs via ArchiveCore
- **Networking:** URLSession with automatic retry and exponential backoff. Live Capture rides one transport-agnostic ingest seam: a lightweight `NWListener` HTTP receiver for the LAN/USB routes (Bearer-token auth; `GET /ping`, `POST /photo`, `POST /segment/complete`, `POST /session/complete`, `POST /phone/status`, `POST /session/disconnect`), plus a Google Drive object-store relay (`RelayObjectStore`/`FileRelay`) for the wireless cloud fallback
- **Settings sharing:** durable settings persist in `UserDefaults`/`@AppStorage` (shared across the main window and the Settings window) + Keychain for API keys
- **Key Storage:** macOS Keychain via Security framework
- **Project Generation:** XcodeGen (`project.yml`)

## Known limits

Live Capture over Wi-Fi uses unencrypted HTTP. The wizard’s document-kind measurement requires
macOS 26 or later. The optional Apple Intelligence reader requires macOS 27, while built-in Apple
Vision is available on macOS 14. Local readers need a one-time download and sufficient memory.
[Known issues](KNOWN_ISSUES.md) · [Settings Handbook](REFERENCE.md#settings-handbook)

## Building

**Quick start:** `./bootstrap.sh` — installs XcodeGen (if needed) and generates every Xcode project; pass `--open` to also open the macOS app. Then build & run in Xcode. (Manual steps are below if you prefer.)

The `.xcodeproj` is **generated and not committed** (`project.yml` is authoritative), so a fresh clone has no project file: run `./bootstrap.sh` (or `xcodegen generate`) before opening or building — otherwise Xcode/`xcodebuild` reports a missing project. For the manual path, install XcodeGen once: `brew install xcodegen`.

**macOS app:**

```bash
cd macOS
xcodegen generate                 # required after clone, and whenever files are added
open ArchiveProcessor.xcodeproj   # build & run in Xcode (macOS target)
```

Headless build (CI / quick check):

```bash
cd macOS && xcodegen generate && \
  xcodebuild -scheme ArchiveProcessor -configuration Debug build
```

Regenerate with `xcodegen generate` whenever files are added — `project.yml` is authoritative; never hand-edit the `.pbxproj`.

**Android companion (optional, for Live Capture):**

```bash
cd ArchiveCapture
./gradlew assembleDebug        # → app/build/outputs/apk/debug/app-debug.apk
```

Sideload the APK to an Android phone, then pair by scanning the QR shown in the Mac app's Live Capture tab (LAN, or USB via `adb reverse`). The iPhone pairs the same way, choosing Cable for the USB route.

**iPhone companion (optional, for Live Capture):**

```bash
cd ArchiveCaptureiOS
xcodegen generate
open ArchiveCaptureiOS.xcodeproj
```

Build and run on an iPhone with Xcode (iOS 17+; camera capture needs a physical device — the simulator has no camera), then pair by scanning the QR shown in the Mac app's Live Capture tab (LAN). `project.yml` is authoritative; regenerate after adding files.

## Project Structure

```
ArchiveProcessor/macOS/Sources/ArchiveProcessor/
├── ArchiveProcessorApp.swift          # App entry point (+ Settings scene, ⌘,)
├── ContentView.swift                  # Root view: Process Files / Live Capture / Tools tabs
├── Models/
│   ├── ProviderModels.swift           # LLMProvider, LLMModel, TaggingMode, RotationMode, GatewayConfig, OCRResult
│   ├── ModelSelectionStore.swift      # User-added custom model IDs (Manage custom models…)
│   ├── ProviderKeySpec.swift          # Per-provider key format/validation specs (guided setup)
│   ├── CostEstimator.swift            # Pre-processing cost calculation
│   ├── TimeEstimator.swift            # Per-phase processing-time estimates
│   └── KeychainHelper.swift           # Secure API key storage
├── OCR/
│   ├── OCRProcessor.swift             # Core @MainActor orchestrator: stored state + member types (methods live in the extensions below)
│   ├── OCRProcessor+{Pipeline,OCR,Tagging,ReviewFlows}.swift  # method clusters split by concern (for concurrent work)
│   ├── OCRProcessor+Types.swift       # top-level review/tag model types (CollectionReviewItem, ManualTagSegment, …)
│   ├── OCRPrompt.swift                # Prompt builder and response parser
│   ├── AnthropicClient / GeminiClient / MistralClient / VisionClient / OpenAICompatibleClient (gateway)
│   ├── BatchOCR.swift                 # Batch clients for all three providers
│   ├── ImageEncoding.swift            # Image downscaling / base64 encoding for API calls
│   ├── KeyValidator.swift             # Live key check via one cheap call (guided setup)
│   ├── SampleOCRTester.swift          # Optional sample-page OCR test via a synthetic-token page
│   ├── PDFGenerator.swift             # Output PDF creation
│   ├── PDFTextExtractor / PDFToImageConverter
│   ├── RotationDetector / LLMRotationDetector   # local Vision + LLM rotation
│   ├── PageVisionCache.swift          # One Vision pass per page, turn and request profile, shared across stages
│   └── NetworkSession.swift           # URLSession with retry logic
├── Tagging/
│   ├── DocumentSegmenter.swift        # Document boundary detection
│   ├── TagGenerator.swift             # LLM-based tag generation
│   ├── CollectionSegmenter.swift      # Collection identification and organization
│   ├── MacOSTagger.swift              # Legacy source tags and tags on working copies
│   ├── ProcessorTagsWindow.swift      # Window ▸ Tags: rename, merge, remove over both vocabularies
│   └── SystemTagsProvider.swift       # Subject autocomplete over the persisted TagVocabulary
├── Capture/                           # Live Capture
│   ├── CaptureModels.swift            # CapturedPhoto, CaptureGroup, MacSegmentTags
│   ├── CaptureSession.swift           # Session state, durable manifest, pairing, mode
│   ├── SessionProcessingConfig.swift  # A run's ResolvedRunConfig + its keys (Settings/ResolvedRunConfig.swift)
│   ├── LiveCaptureProcessor.swift     # Streaming coordinator (OCR→tag→PDF→stage→finalize)
│   └── LiveCaptureTestDriver.swift    # Test harness driving the live-staging pipeline
├── Net/
│   ├── CaptureServer.swift            # NWListener HTTP receiver (Bearer token)
│   ├── USBBridge.swift                # adb reverse tunnel for USB pairing (Android)
│   └── USBMuxBridge.swift             # usbmux tunnels for USB pairing (iPhone)
└── Views/
    ├── OCRView.swift                  # Process Files UI — main view (controlPanel + filePanel)
    ├── OCRView+*.swift                # extracted sheets/rows/diff: FileRowView, OCRRetrySheet, Segmentation/DocumentSegment/Collection review sheets, ModelSelection/ModelTestResults/ModelTestTypes, Resolution drop/test sheets, WordDiff
    ├── SettingsView.swift             # Settings window (⌘,), tab search and Handbook links
    ├── ManageModelsView.swift         # Add/remove custom model IDs
    ├── ProviderKeyWizard.swift        # Guided first-run BYO-key setup
    ├── ToolsView.swift                # Compare Models + Test Resolution + Processing History
    ├── LiveCaptureView.swift          # Live Capture UI (pairing, status, tag card)
    ├── CollectionFinalizeSheet.swift  # End-of-session collection naming
    ├── BoxFolderConfirmSheet.swift    # Confirm box/folder markers during review
    ├── ManualSegmentTagView.swift / ManualTaggingSheet.swift  # Manual segmentation + tagging UI
    ├── TagInputField.swift / KeyboardTokenField.swift         # Keyboard-driven tag entry
    ├── ArchiveThumbnail.swift / ZoomableImageView.swift       # Thumbnail + pan/zoom image views
    └── DropReceiver.swift             # Native NSView drag-and-drop handler

ArchiveCapture/                        # Android companion app (Kotlin + Compose + CameraX)
└── app/src/main/java/com/archiveprocessor/capture/  # capture/, data/, net/, ui/

ArchiveCaptureiOS/                     # iPhone companion app (SwiftUI + AVFoundation, XcodeGen)
└── Sources/ArchiveCaptureiOS/
    ├── App.swift / ContentView.swift  # Entry point; Connect ⇄ Capture screen switch
    ├── Net/                           # MacEndpoint (QR parse), MacClient (ping/postPhoto/complete)
    ├── Capture/                       # CaptureModels, SessionStore (durable JSON), CaptureViewModel
    ├── Camera/CameraController.swift  # AVFoundation photo capture
    └── UI/                            # CameraPreview, QRScannerView, ConnectScreen, CaptureScreen, SegmentTagSheet
```

## Potential Features

The planned/wishlist backlog — search & browse, exports (CSV / IIIF / EAD), hierarchical tags, handwriting mode, local models, and more — is tracked in [POTENTIAL_FEATURES.md](POTENTIAL_FEATURES.md).
