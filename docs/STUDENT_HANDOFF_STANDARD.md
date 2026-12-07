# Student Handoff & Usability Standard

**Owner directive (2026-12-04):** Every evaluation sheet, review packet, transcription bundle, or dogfooding guide handed to a student worker must be **completely self-contained, explicit, and written for a humanities student with limited technical knowledge**. Because the owner hands these packets off externally, iterative back-and-forth to clarify rules or fix confusing interfaces is costly — **usability and clarity must be built in and verified before handoff**.

Applies to every student-facing task across Archive Suite, including `W46.newspaper-photo-truth-student-pack`, `W46.seg-general-eval-prep` / `W46.seg-general-eval-ship`, `W46.truth-96-human-keyed`, `W46.ocr-cells-l4-more`, and `W50.rc-student-dogfood`.

---

## 0. Default Distribution Method: Private Google Apps Script Web App + Google Drive (owner, 2026-12-07)

**Default for all browser-based student and collaborator work:** Serve the worksheet as a **private Google Apps Script web app backed by the owner's personal Google Drive** (rather than emailing offline ZIP packets). Offline ZIP packets are now the fallback only when a task genuinely requires offline work or local desktop software (such as `W50.rc-student-dogfood` cold-install testing).

Why: Offline `file://` HTML packets fail on Windows when opened inside a ZIP preview, lose `localStorage` across browsers or lab PCs, and prevent students from switching between Windows and Mac computers.

Every cloud-distributed worksheet must provide:
- **Private Drive staging:** Keep all archival images, manifests, and saved JSONs inside a private (unshared) folder in the owner's Google Drive (`ArchiveSuite-Student-Work/` or task subfolder). Never publish archival images to public hosting (including public GitHub Pages).
- **Single private link per worker:** Issue each student a personal token URL (`?t=<random-token>`) validated server-side against a private `access.json` in Drive. Requests without a valid token must see an access-denied screen with zero images or data exposed.
- **Zero-friction Windows & Mac compatibility:** Works in Chrome, Edge, Safari, and Firefox with no installs, no unzipping, and no student logins required.
- **Continuous automatic cloud saving:** Cache locally in the browser and auto-save to Drive (~1 second after typing pauses, and immediately on answer clicks, page flips, finish/flag actions, or tab hide) using `LockService` + server-side timestamp/conflict guards so switching computers or leaving a stale tab open never overwrites newer work. Update the JSON file in place so Drive preserves automatic revision history.
- **Visible save status & backup controls:** Show a live `"Saved to cloud at 2:14 PM"` indicator (with an unmistakable retry warning on network failure), a `beforeunload` warning if a cloud save is mid-flight, and **Download Backup** / **Restore Backup** buttons so prior offline work can be imported cleanly.
- **Drop-in schema compatibility:** Keep the Drive JSON format identical to what the local import/fold/scoring script expects, and archive the Apps Script deployment once the task finishes.

---

## 1. Plain Language & Zero Internal Jargon

Write **every** visible heading, button label, tooltip, instruction page, and email-ready handoff note in plain English for a non-technical reader:

- **Never expose internal repo concepts:** no queue tags (`W46.*`, `W50.*`), no prompt IDs (`c1`, `c3`), no model names (`Qwen3.6`, `Gemini`, `GPT`, `MLX`), no developer terms (`JSON schema`, `localStorage`, `SHA-256`, `DOM`, `Terminal`, `stdout`, `git`), and no abbreviations without spelling them out.
- **Name files cleanly for humans:**
  - Put `00_READ_ME_FIRST.html` (or `.pdf` / `.txt`) and `START_HERE.html` at the top level of the unzipped folder.
  - Hide technical assets (`images/`, `data/`, scripts) inside a clearly named subfolder (`support_files/` — with a note `"Do not move or rename this folder"`).
- **Always start by explaining *why* they are doing this work and what the benefits will be (owner, 2026-12-05):** Open both `00_READ_ME_FIRST` and the top of `START_HERE.html` with a brief, motivating plain-English note explaining the real historical/research purpose of the task and how their careful work directly improves archival tools for historians.
- **Keep explanations in collapsible drop-downs or disclosures (owner, 2026-12-05):** Never leave long instruction blocks permanently pinned on screen where they crowd the image and workspace. Put the opening "Why this work matters" note, "How to do this task", and decision rules inside clean collapsible drop-downs (`<details>` / disclosure panels or a toggleable drawer) so students can read them once at the start, collapse them out of the way, and reopen them anytime.
- **One clear "How to Start" and "How to Finish & Send Back" box** at the top of `00_READ_ME_FIRST`:
  1. **Unzip first (critical):** Explicitly instruct Mac and Windows students to **unzip/extract the folder onto their Desktop or Documents before opening anything** — warning in bold that opening `START_HERE.html` directly inside a ZIP preview will fail to save their work.
  2. **Use one browser on one computer:** Explain plainly that progress saves automatically inside that browser, and they should click **Save Backup File** at the end of every sitting so nothing is lost if they switch browsers or clear history.
  3. **Exact return deliverable:** Name the exact file(s) to send back (e.g., `your-name-answers.json` or `your-name-feedback.docx`) and show a screenshot/description of the exact button that downloads it.

---

## 2. Human Ergonomics Inside Every Browser Sheet

In addition to the standing sheet rules in `CLAUDE.md` (point-at-text boxes without revealing any model answer, optional notes per item that never trigger keyboard shortcuts, unasked fields listed, upright images with rotation that rotates boxes too):

- **Visible, clickable buttons for every control** — never hide zoom, pan, rotate, back/undo, skip/unsure, or save behind keyboard shortcuts alone. Shortcuts may exist as optional accelerators shown quietly on hover or in a small legend, and must **never** fire while typing in a text or note box.
- **Comfortable reading, intuitive zoom, and unobstructed text (updated 2026-12-05):**
  - Readable font sizes (≥15–16 px prose), generous spacing, calm neutral contrast.
  - **Intuitive zoom & pan:** Provide smooth pointer-centered wheel/pinch zoom, a clear zoom slider or clickable **Zoom In / Zoom Out / Fit Page / Zoom to Highlighted Area** buttons with live percentage readout, click-and-drag pan, and **Rotate 90°** (rotating highlight boxes with the image).
  - **Handle bounding boxes that obscure text:** Whenever highlight/bounding boxes are drawn over page images, provide an unmistakable control to deal with boxes that overlap or obscure characters — at minimum a one-click **Hide / Show Boxes** toggle (plus a hold-to-peek shortcut or thin outline-only / low-opacity option) so the student can always inspect the raw underlying ink cleanly.
- **Unmistakable progress & safe saving:**
  - Always-visible progress indicator in plain words (e.g., `"Page 4 of 19 · 8 items left on this page"`).
  - Visible **"Saved automatically at 2:14 PM"** status indicator plus a prominent **"Download Backup / Export Answers"** button and a **"Load Previous Backup"** button so a student can safely resume on another day or machine without losing a minute of work.
  - Clear **Back / Undo** button so accidental clicks are painless.
- **No silent surprises:**
  - If a task measures active working time (e.g., `W46.seg-general-eval-ship`), provide an obvious **"Pause Timer (Taking a Break)"** button and explain in plain English that breaks should be paused and do not count against them.
  - Always include a **"Not Sure / Hard to Read"** option and an **"Add a Note"** box so the student never feels forced to guess wildly.

---

## 3. Explicit Decision Rules & Worked Examples (Leave Nothing Unspoken)

Every packet must include a **self-contained Quick Reference Guide** (both in `00_READ_ME_FIRST` and via an always-accessible **"Rules & Examples"** button inside the sheet) that settles every recurring edge case with concrete examples — **plus 2–3 short worked examples or a 2-minute practice warm-up** before scored items begin:

### A. OCR Checking & Transcription Packets (`W46.newspaper-photo-truth-student-pack`, `W46.truth-96-human-keyed`, `W46.ocr-cells-l4-more`)
Must state explicitly, with short before/after examples:
- **Spelling & original errors:** Transcribe/select **exactly what is printed or written on the page**, including archaic spellings, printer typos, or unusual punctuation (do *not* silently modernize or fix spelling).
- **Line-break hyphens:** State plainly whether to join hyphenated end-of-line words or keep them as printed (matching the exact scorer convention for that packet).
- **Torn, cut-off, faded, or illegible text:** Show the exact choice/notation (`Not Sure`, `[illegible]`, or typing only what is genuinely visible) and when to flag a whole page as unreadable or wrong-page-type.
- **Newspapers, columns, headers & ads (`W46.newspaper-photo-truth-student-pack`):** Explain column reading order (top-to-bottom within one column, then left-to-right), how to handle headlines, subheads, photo captions, datelines, running page numbers/mastheads, and partial neighboring columns or ads clipped at the photo edge.
- **Ledgers & tables (`W46.ocr-cells-l4-more`):** Explain ditto marks (`"` / `do.`), blank cells, crossed-out/overwritten numbers, marginal totals, and column-header continuation across pages.
- **When to use the Note box:** Give 2–3 concrete examples (e.g., *"image is cut off on the right"*, *"neither option matches — the page actually says X"*, *"this is a magazine ad, not a newspaper"*).

### B. Document Boundary / Segmentation Packets (`W46.seg-general-eval-prep`, `W46.seg-general-eval-ship`)
Must state explicitly, in plain English (zero `c1`/`c3` terminology), with concrete examples:
- **New Document vs. Continuation:** Clear visual/textual cues for a new document (new letterhead, date, salutation, headline, page 1, change of handwriting/paper/topic) vs. a continuation (page 2+, mid-sentence carry-over, same letter's signature page).
- **Cover letters & enclosures:** State the exact rule for whether an attached memo, clipping, or enclosure counts as a **New Document** or part of the cover letter, with one concrete example.
- **Articles inside a magazine, newsletter, or newspaper issue:** State the exact article-within-issue rule in plain English (when a new article/feature starts vs. when it continues across pages or around ads).
- **Special pages:** Explicitly state how to mark **box/folder divider labels**, **blank pages / backs of letters / envelopes**, **duplicate retakes of the same page**, and **rotated/upside-down pages**.
- **Blindness & timing:** Explain plainly that suggested breaks (if shown in a timed review pass) are unlabeled so they should judge honestly based on the images, and remind them to pause the timer during breaks.

### C. Cold-Install App Dogfooding Guide (`W50.rc-student-dogfood`)
Must assume zero macOS developer experience:
- **Exact install steps:** Opening the `.dmg`, dragging the apps into `Applications`, handling any macOS Gatekeeper / Privacy prompts, and installing the phone companion (TestFlight or Android APK) with plain screenshots or numbered steps.
- **Exact end-to-end checklist:** A short, realistic 6–8 hour sequence (capture/import a small set of real or coursework archival photos → process in Archive Processor → read/search/tag in Archive Reader → take 3–5 notes with page links in Archive Notes → test Zotero export).
- **Simple fill-in-the-blank feedback log:** A ready-to-edit document/table with columns (**Step**, **What I expected**, **What happened**, **Confusing wording / friction**, **Screenshot or exported log file?**) plus exact 3-step instructions for **Help ▸ Export Logs…** — so the student knows immediately what counts as a helpful bug/UX report.

---

## 4. Mandatory Pre-Handoff Usability Check (Before Passing to the Owner)

Before any session marks a student-packet prep item complete or hands a local ZIP path to the owner:

1. **Unzip the final ZIP into a clean temporary directory** outside the repository (verifying zero broken relative links, zero missing images, and zero absolute `/Users/...` host paths).
2. **Open `00_READ_ME_FIRST` and `START_HERE.html` offline** in a fresh isolated headless browser profile (no network, no repo access) and verify:
   - Every image loads upright with aligned highlight boxes (where applicable).
   - Collapsible explanation drop-downs start readable and collapse cleanly without crowding the working area.
   - Intuitive zoom, pan, rotate, bounding-box hide/peek toggle, back/undo, note typing (confirming zero accidental shortcut firing), backup download, and backup reload all work.
   - Exporting answers produces a valid file that the project's `fold` / scoring script accepts cleanly.
3. **General UI review & jargon pass (updated 2026-12-05):** Review the actual rendered layout on a standard laptop viewport (e.g., 1280×800 / 1440×900) for visual clutter, awkward scrolling, cramped controls, or obscured text, and read the entire student-facing instruction text from top to bottom as a first-year history graduate student — confirming the opening "Why this work matters" explanation is clear, removing any remaining internal tag, model name, or unexplained technical term, and verifying every decision rule above is answered explicitly.
4. **Respect privacy & handoff boundaries:** Stage the verified ZIP only in the specified private local folder and report its exact path to the owner. Never send anything to any person or external channel.
