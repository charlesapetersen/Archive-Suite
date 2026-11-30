# Processor and Live Capture guided session — returned notes

## Part 1 — Process Files (2026-11-28)

Run date: **2026-11-28** on `main` (`7446318c` / `ceac134b`), using fresh scratch tree `~/Library/Caches/ArchiveSuiteRehearsal/processor-session-2/`.

**Scope completed tonight:** Tasks **1, 2, 3, and 6** (First launch/Settings, nested folder-tree Process Files, flat Process Files + Document Segmentation Review, Help/History/Quit).
**Deferred to tomorrow (2026-11-29):** Tasks **4 and 5** (Live Capture wired + staging/relay). Latest `ArchiveCapture` debug APK was built and installed on the owner's Android phone (`46141FDAQ003SS`) during Task 4 prep; `~/Library/Caches/ArchiveSuiteRehearsal/processor-session-2/` is kept in place for tomorrow's Live Capture run.

### Notes form

Severity: **B** it stopped me or got something wrong · **A** annoying, slowed me down · **C** cosmetic · **?** just a thought or a question.

| # | Task | What I expected | What happened | B / A / C / ? | Filed item |
|---|---|---|---|---|---|
| 1 | 1 | Zero Keychain prompts when inspecting Settings | Clicking **Settings ▸ Accounts** triggered **5 Keychain password prompts** (launch itself had 0). | **B** | `W40.fix-processor-accounts-keychain-prompts` |
| 2 | 1 | Key privacy/workflow choices prominent in Settings | **Keep pages on this Mac** and **This Mac and How you work** are buried far down Settings; should be prominent near the presets. | **A** | `W40.fix-processor-settings-reorg-and-search` |
| 3 | 1 | Clean, minimal Settings UI | **"You set this on 2026-11-28"** notes add textual clutter and aren't useful. | **C** | `W40.fix-processor-settings-reorg-and-search` |
| 4 | 1 | Clear single explanation when cloud models gray out | Cloud models gray out under *Keep pages on this Mac*, but the reason is repeated on every model so many times users will gloss over it. | **A** | `W40.fix-processor-settings-reorg-and-search` |
| 5 | 1 | Concise in-app UI; detailed docs external | **Compare routes & trade-offs (Advisor)** and **Local models** (and the app broadly) are far too text-heavy. Move detailed guides/scoring explanations to a website/docs; use simple visual ratings for local models; never say *"the owner"* in UI; don't assume users know *"NES"*. | **A** | `W40.fix-processor-ui-copy-and-text-reduction` |
| 6 | 1 | Easy way to find settings | Settings has so many controls it needs a **search bar**. | **A** | `W40.fix-processor-settings-reorg-and-search` |
| 7 | 1 | Appearance setting easy to locate | **Dark/Light mode** is buried far down Settings; should be in a separate **General** or **Appearance** tab. | **A** | `W40.fix-processor-settings-reorg-and-search` |
| 8 | 1 | Legible Light mode | **Light mode** needs more contrast (appears mostly white). | **A** | `W40.fix-processor-settings-reorg-and-search` |
| 9 | 1 | Self-explanatory buttons | **"Reset"** in Settings is confusing — reset from what, and how is it different from toggling on/off? | **A** | `W40.fix-processor-settings-reorg-and-search` |
| 10 | 2 | Clear folder-tree intake wording | Folder-intake prompt says *"Read the folders inside"* — *"Preserve the folder tree"* would be much clearer. | **A** | `W40.fix-processor-ui-copy-and-text-reduction` |
| 11 | 2 | Usable post-intake collection/route sheet | Post-intake **"Compare routes and trade-offs"** sheet had only **Cancel** enabled (**Save Answers** and **Apply to this collection** both grayed out) and an overwhelming wall of text. | **B** | `W40.fix-processor-post-intake-advisor-disabled` |
| 12 | 2 | Clear path to start Apple Vision run | Blocked from starting with *"Turn off collection ID to process without LLM judgment"* and no clear way/button to turn it off (especially odd on folder-tree intake). Also a ton of **"Newspaper layout allowance"** text on the main screen. | **B** | `W40.fix-processor-vision-collection-id-block` |
| 13 | 2 | Accurate pre-run estimate | After turning off Collection ID, estimate showed **Free** and **segmentation cost $0** (odd when off) and **no time estimate**. | **A** | `W40.fix-processor-vision-collection-id-block` |
| 14 | 2 | Clear folder-level mapping dialog | **"What do these folders name?"** appeared right after turning Collection ID off (felt strange), and its **"Start without saving"** button is very confusing. Needs a full clarity/simplification pass across buttons and text. | **A** | `W40.fix-processor-ui-copy-and-text-reduction` |
| 15 | 2 | Clear file status in file pane | File pane marked one image as **"90 degrees"** without explaining what that means to a user. | **C** | `W40.fix-processor-ui-copy-and-text-reduction` |
| 16 | 2 | Responsive PDF writing | **"Writing the PDFs"** stage felt stuck / took a long time (did eventually finish). | **A** | `W40.fix-processor-pdf-write-slowness` |
| 17 | 2 | Actionable poor-OCR warning | Post-run notice *"Apple Vision flagged one page as potentially read poorly"* doesn't say *which* page, gives no way to fix it, and dumps irrelevant details about how the Apple Vision test was done. | **A** | `W40.fix-processor-flagged-page-actionable` |
| 18 | 3 | Clean tagging options | Remove **"Copy Source File Tags"** from Tagging (corpus holdover). | **A** | `W40.fix-processor-main-dropdowns-and-tagging-cleanup` |
| 19 | 3 | Main window synced with Settings | LLM Tagging (*"Automatic (LLM)"* — unclear which model) and Segmentation dropdowns are active in the main window even when set to Apple Vision with no local model downloaded. Reconcile with Settings or remove the main-window dropdowns. | **A** | `W40.fix-processor-main-dropdowns-and-tagging-cleanup` |
| 20 | 3 | Block Start or prompt download when local model is missing | Selecting an undownloaded local model (small Qwen + GLM) allowed **Start**, then every page failed instead of prompting to download first. | **B** | `W40.fix-processor-undownloaded-local-model-start` |
| 21 | 3 | Way to dismiss OCR Failures page | **OCR Failures** page has **no Cancel button**. | **B** | `W40.fix-processor-undownloaded-local-model-start` |
| 22 | 3 | Logical Settings tab placement | **Local models** are misplaced under the **Accounts** tab in Settings. | **A** | `W40.fix-processor-settings-reorg-and-search` |
| 23 | 6 | Handbook, Run History & Processing History reachable | **Help** menu has no **Handbook** or **Run History**, and **Processing History** isn't visible anywhere. | **A** | `W40.fix-processor-help-and-history-menus` |

### Verified working (runtime evidence)

- **Task 1:** Zero Keychain prompts at launch; Settings ▸ Output shows Preservation originals ON and the old Finder-tag mirroring switch is gone.
- **Task 2:** *About the collection* stayed quiet when changing the output folder; duplicate photo cleanly rejected (*"Already listed"*, count stayed at 8); rotation review rotated all 8 pages accurately; `out-tree/` filed all 8 PDFs under `Box 1/Folder A/` and `Box 1/Folder B/` with adjacent `.archivesuite.json` companions, zero Finder tags (`xattr` verified), matching base-filename Preservation Copies (`00001 — RG 165.jpg`, etc.), and clean PDFs in Preview.
- **Task 3:** Working pass + **Document Segmentation Review** succeeded cleanly.
- **Task 4 prep:** Latest `ArchiveCapture` debug APK built and installed on owner's Android phone (`46141FDAQ003SS`).

## Part 2 — Android Live Capture (2026-11-30)

The operator used a physical Android phone, the Mac app, synthetic pages and the existing rehearsal folders. The phone app was updated in place before USB and recovery. The newer debug build included the fix for reopening with unsent photos and was signed with the same certificate as the previous debug build.

| Check | Result |
|---|---|
| Wi-Fi and QR Re-pair | The Mac showed Connected. The first photo appeared in Live Capture and the Backup Folder. Re-pair restored the connection with the same rows. |
| Phone tags and markers | After End segment, the Mac card showed Q2 and February 1961. Both Box and Folder photos arrived. The filed catalogue recorded both marker types and the document's date and quality. |
| Process live filing | Finish waited on Drive after sending all four photos over Wi-Fi. Cancel finish kept them. Stopping the now-idle connection let rotation review or collection naming open. Three PDFs and three catalogue records filed under the rehearsal output. All four originals were present before filing and retired from the live backup after success. The recorded Wi-Fi run used Gemini 2.5 Flash Lite with separate image output and Preservation copies disabled. The run did not record a charge total. |
| Wired and transport switch | QR pairing over USB succeeded. The first wired batch contained five photos across four groups and ran in Process live. Once it was filed, the operator explicitly verified Stage for later. One new wired photo staged without OCR and stayed in the Mac list when USB was unplugged and the phone re-paired over Wi-Fi. |
| Phone and Mac recovery | Two unsent photos stayed visible after Android Force stop and offline relaunch. They uploaded after Wi-Fi returned. The Mac reopened with the three staged photos and received both additional photos taken while it was closed. The backup held five distinct readable originals. |
| Stage for later handoff | Process Files received exactly five photos. Apple Vision recorded 5 succeeded, 0 failed, and $0. Three PDFs and three catalogue records filed in the separate scratch output, with five preservation copies matching the camera originals byte for byte. The backup retained all five originals and the session recorded five completed handoffs and zero active photos. |

### Findings queued from Part 2

| Observation | Follow-up |
|---|---|
| Opening Settings › Capture asked for the Keychain password twice. The tab reads the two saved Google Drive credentials on opening. | `W40.fix-android-walkthrough-capture-keychain` |
| The tag card showed `1961-02` in the editable field and **Date: Feb 1961** below. The operator wants **Feb 1961** once in the field. | `W40.fix-android-walkthrough-segment-date` |
| The Box and Folder dialogs both need a usability review. Their previews were sideways. Live processing supplies the estimated rotation to the label reader, while the dialogs display the raw photo. Manual rotation review comes at Finish. | `W40.fix-android-walkthrough-label-dialogs` |
| The two handwritten labels did not auto-fill. The walkthrough did not establish whether handwriting, orientation, reading or parsing caused the misses. | `W40.fix-android-walkthrough-label-reading` |
| Finish on the Wi-Fi run showed **Waiting for Drive to check for more photos**. The session had old saved relay reports with no pending hold and all four originals were already on the Mac. Stop followed by Finish let filing proceed. | `W40.fix-android-walkthrough-drive-finish` |
| The operator intended to stage the first wired batch, but **Finish Session (4)** revealed that the batch was processing live. The saved mode was still Process live at intake. | `W40.fix-android-walkthrough-capture-mode` |
| The operator could not find Start after handoff, and had to turn off Collection ID after selecting Fast & Free to run the staged photos with Apple Vision alone. | `W40.fix-android-walkthrough-start-visible`, `W40.fix-android-walkthrough-vision-collection-id` |
| Writing PDFs still felt slow. The operator suggested showing more of what is happening and checking whether it can be faster. This run did not measure per-step timings. The [previous profiling results](../../SUITE_TODO_DONE.md) put most of the cold write delay in searchable text placement. | `W40.fix-android-walkthrough-pdf-progress` |
| The test subject was absent from the filed record. The walkthrough did not confirm the operator entered and saved it, so this is a reproduction check. | `W40.android-walkthrough-subject-verify` |

The walkthrough exercised direct capture. It did not run the separately gated signed Android Google Drive check or the optional stale-QR case.
