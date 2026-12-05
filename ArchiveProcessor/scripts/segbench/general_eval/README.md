# Prepare a private blind boundary evaluation

This is the operator guide for [the ship plan](../../../../execution-plans/items/W46.seg-general-eval-ship.md).
The student and adjudicator guides are generated as `00_READ_ME_FIRST.html` inside each assignment, with the same worked rules in `START_HERE.html`. The owner-facing [OneDrive sampling checklist](HOLDOUT_CHECKLIST.md) can be handed over after the candidate clears the Mac screen.

## Rehearse on invented photos

From this directory's parent (`ArchiveProcessor/scripts/segbench`), run:

```sh
python3 -m unittest -v test_seg_general_eval test_seg_general_eval_score
python3 prove_seg_general_eval.py --out "$(mktemp -d)/proof"
```

Use Python 3.11 or newer and Pillow. The browser proof additionally uses Playwright for Python and a local Chrome installation. It creates all inputs itself, extracts every phase's ZIPs to temporary paths outside the repository and opens them with network access disabled in a fresh headless browser. Review the guide, the rules disclosure and working-layout screenshots at 1280×800. The proof also opens every delivered JPEG, checks orientation on the invented pages, and feeds the actual downloads into the fold and scorer. All scratch files stay under the proof directory.

## Freeze a final panel

Wait for the candidate gate. Refresh both verified build digests and document the frozen inference and review protocol before opening any final output. Use the approved private handoff location:

```sh
umask 077
work="$HOME/Library/Caches/ArchiveSuiteRehearsal/seg-general-eval"
mkdir -m 700 -p "$work/sources"
chmod 700 "$work"
run_eval() { python3 seg_general_eval.py --work "$work" "$@"; }
```

Copy the owner's small sample under `sources/`. Keep originals read-only. Check the shooting order for missing files and split at actual discontinuities. Freeze explicit material strata and balanced quotas by collection. Prefer multiple disjoint contiguous runs per collection when doing so allows different people to review both arms across that collection. Use at least four readers with a separate adjudicator. The tool assigns four distinct people per run and rotates each role across collections. Assignments in a collection with very few runs inevitably cover fewer readers. Use the saved assignment map to check the allocation and student-time burden before distributing. Each reader gets both arms interleaved when their assignments support it and sees a given run only once across all rounds.

Create `inputs.json` in the private folder with these fields:

| Field | Contents |
|---|---|
| `seed` | Recorded integer seed for crop offsets, the overlap draw and allocation. |
| `readers`, `adjudicator` | Array of distinct reader names or coordinator-only codes and a separate adjudicator name or code. |
| `builds` | Object with `incumbent` and `challenger` keys and the verified 64-digit lowercase build digests as values. |
| `review_protocol` | Lowercase SHA-256 of the frozen protocol for windows, settings, Vision text, combining votes, fallback, review mode and calibration. Keep the protocol beside the inputs. |
| `exclusions` | Object with `training`, `screen` and `pilot` inventories. Each has `aliases` and `hashes` arrays. The training inventory includes both training sets. Additional inventories can be included. |
| `near_duplicate_check` | Record how the panel was checked for renamed, re-encoded or cropped copies. Exact hashes alone miss these. |
| `runs` | Array of objects with distinct `run` names, canonical `collection`, optional `aliases`, `material`, starting source position `first` (positive integer) and a consecutive, ordered `pages` array. Each page record has `file` (relative to `sources/`) and `turn` (clockwise correction after camera orientation, 0/90/180/270). Optional `take` chooses a contiguous slice of that length at a seeded offset. Supply disjoint ranges within each collection. |

Before freezing, review orientation with the existing four-turn Vision helper (`ocr_orient.swift`) or check copied images by eye. Use the correction only when the upright orientation is clear. The packet builder fixes camera orientation and the recorded correction, copies pixels into new JPEGs, and omits original filenames, embedded metadata, tags and sidecars. The pictured contents are still archival material. Each packet has only the pair photographs and the immediately adjacent context where available. No truth or suggestions enter the initial packets. The task judges whole photographs, so there are no text highlights or unrelated fields to copy into the answer file.

```sh
run_eval freeze
run_eval reference
```

The tool requires 8–10 collections and 1,000–1,500 within-run gaps. It stores selected original and re-encoded image hashes and assignments under `frozen/` before inference. It draws the nearest whole number to 20% of all gaps, proportionately across collection and material strata using the largest remainders. The assignment seed is reproducible. Each freeze also generates a fresh secret so a packet token cannot be worked back to its reader or role.

## Distribute privately, fold and lock

Only the coordinator sees `frozen/`, assignment maps, raw returns, inference records and the private score. Deliver only the assigned `document-review-<token>.zip` to the owner, who separately distributes the ZIPs and returns the downloaded answers. Each reader and adjudicator should receive their own packet without the other files in its staging folder. Before handing over real ZIPs, extract them into a fresh private scratch path, open both HTML pages offline and check every image and display rotation. Use the proof script as the interaction checklist. For a reader with several packets, keep the returned files in their phase-specific directories.

```sh
run_eval adjudicate "$work/reference-answers"
run_eval lock "$work/adjudication-answers"
```

Use `run_eval lock` with no answers directory if adjudication produced zero ZIPs. The validator accepts only complete returns for every issued packet and requires active time for each set. Incomplete backups can still be used by the reader to resume. The adjudicator sees unsigned choices for all disagreements and unsure pairs. The private ledger retains both originals and their notes. It records raw agreement and agreement among pairs both readers resolved. The adjudicator may leave a pair unsure. Inspect the notes and resolve any operating error before locking.

Owner handoff note for each packet:

> Thank you for helping us keep photographed letters, reports and articles together for researchers. Unpack the attached folder onto your Desktop or Documents, then open **00_READ_ME_FIRST.html**. It includes three examples and instructions for saving and taking breaks. When every pair is answered, click **Save Backup File** and send the file named in the guide back to me through this private channel.

## Time the matched correction and score

Prepare `predictions.json` from the two frozen Processor runs only after confirming their build digests. The `panel` value is the SHA-256 of the canonical contents of the generated `frozen/panel.json` (`seg_general_eval.digest` on the parsed file). Its `arms` object contains `incumbent` and `challenger`. Each has:

- `build` and `review_protocol` matching the freeze.
- `requests`, the same matching fingerprint of exact Processor window inputs and settings, including Vision text and input images, for both arms.
- `gaps`, one record per frozen gap in index order. Each has `choice` of `new`, `same`, `box`, `folder` or `null` for unresolved output, and a Boolean `check` with the review flag. Every missing suggestion is flagged for checking.
- `failed_windows`, the count of failed windows in each frozen run, in panel order, including failures handled by the frozen fallback.

```sh
run_eval timed
run_eval score "$work/browser-answers"
run_eval score "$work/processor-answers" --mode processor
```

The browser timed packet gives both arms the same offline interface. It shows the anonymous suggestions and their check flags to the assigned reader. Its active clock starts after setup and stops on Pause, loss of focus, or export. Use those returns for rehearsal or report them separately as browser timing.

For the ship plan's timing gate, replay the same two sets of suggestions and flags in the **same Processor review mode** with the frozen order and participant assignments. Capture active time separately by run, including inspection and correction, pausing during breaks and excluding setup and inference. The tooling accepts normalized Processor returns with the same packet filename and fields as the browser exports. The private coordinator maps each reviewed run and corrected gap to the ordered runs and gaps in `timed/assignments.json`, supplies `active_ms` (whole milliseconds), fills each answer's `choice` and optional `note` (empty string is valid), and records `mode: "processor"`, the matching `packet` token, `position: 0`, `turns: {}` and `updated: 0`. Keep the original Processor outputs and timing ledger beside the normalized returns for audit. The score distinguishes native returns from browser exports. Track actual time by role against the study budget of 6–15 student hours (including the preliminary review) and up to 45 owner minutes.

The report compares exact document grouping by page and also supplies document counts. It uses common reference support, excluding edge documents and any document that an unsure gap could change. A missing prediction reduces coverage and cannot make an affected document exact. Missed starts and false splits are counted over resolved reference gaps with predictions, including breaks next to dividers. Coverage, unresolved outputs and failed windows have their own counts. Minutes per 1,000 pages use all photos in each assigned run once per arm. The report includes paired 95% whole-collection bootstrap intervals, leave-one-collection-out changes, the collections needing a blinded repeat, and time by role. Keep the 100-gap pilot and its 93 resolved decisions in a separate report, with missing predictions counted and no timing or agreement attributed to it.

Apply the ship plan's repeat, Mac resource, owner escalation and packaging rules after review. Browser results and a rehearsal panel cannot pass the corresponding ship criteria. Keep study inputs, files, screenshots and all individual results out of Git. Share aggregate results only after review.
