#!/usr/bin/env bash
# lint-write-surface.sh — enforce the Core Directive (ArchiveReader/CLAUDE.md) at the source level,
# across the Reader app target, its shared app sources, ArchiveCore, and the Notes rules it shares.
#
#   1) A Finder-tag write API (setResourceValue(s) / setxattr) may appear ONLY at the audited
#      write choke-point — ArchiveCore's `CoordinatedTagWriter` (Tags/TagWrite.swift).
#   2) NO file in either tree may call a move / rename / delete / trash / content-write API,
#      except at the individually audited sites in the ALLOW list below.
#   3) ArchiveCore and ArchiveNotesCore must remain UI-free: no `import AppKit` or `import SwiftUI` in its sources.
#      The suite's shared controls live in the package's separate `ArchiveCoreUI` target instead,
#      which rules 1-2 and the enumerator rule still read (gate-fix, 2026-11-06).
#
# Run before every commit; exit non-zero on violation. It is ALSO run by the daemon's health gate
# (`ops/autonomous/health-gate.sh`, step `write-surface-lint`, with its self-test alongside as step
# `write-surface-lint-proof`) — wired there by `W26.lint-fu` on 2026-08-07. ⚠️ That sentence is only
# worth having because the previous one like it was FALSE: the header claimed "also invoked by the
# autonomous build" and on 2026-08-05 that was measured to have no caller anywhere in `ops/`,
# `.claude/hooks/`, or any script. If you move or rename the gate step, fix this line with it.
#
# ── SCOPE (W26.lint, 2026-08-05) ─────────────────────────────────────────────────────────────
# `SRC` used to be just `macOS/Sources/ArchiveReader`, which left `packages/ArchiveCore`
# — where the actual write choke-point lives — entirely unlinted. That is where the Core
# Directive violation fixed in W26.deny sat. And because the Reader's own `TagWriter` is now a
# *delta adapter* over `CoordinatedTagWriter`, the app target has ZERO tag-write hits of its own:
# rule 1 was passing VACUOUSLY. Both trees are linted now, and the whole permitted tag-write
# surface of the suite is the three exact lines allowed below. W26.lint-fu then added the Notes
# tag-write and enumerator scopes; W9.c3 adds the UI-free ArchiveCore import boundary.
#
# ── ALLOWANCES ARE (file, exact source line) PAIRS — never whole files ────────────────────────
# A file-level exemption inside ArchiveCore would be a permanent unchecked hole in the package
# that is about to host the corpus walker (`execution-plans/despotlight.md` §7a.8). So an
# allowance pins the exact source line, and *reformatting an allowed line trips the lint on
# purpose*: re-audit the write, then update the pair here.
#
# ArchiveCore is shared with the Processor and Notes, which legitimately write files. Adding such
# a write to the package is therefore a Tier-2 change: audit the call, then add its exact line
# below. Do not widen a rule, delete a rule, or exempt a file.
#
# Two guards below make "✓ clean" mean something: a renamed source root fails loudly instead of
# being silently skipped by grep, and an allowance whose line no longer exists is reported STALE
# rather than sitting there as a pre-approved hole. Honest limit of matching on line *content*:
# a byte-identical duplicate of an allowed line, in the same file, would also be allowed. The
# allowed lines all reference locals that exist only inside the writer's coordination block, so a
# copy elsewhere would not compile — but line numbers were rejected as the alternative (they churn
# on every edit above the site, which is how an allowlist stops being read).
#
# ── RULE 3: no `errorHandler:`-less FileManager.enumerator (W26.walk1, 2026-08-05) ────────────
# That overload SILENTLY skips any directory it cannot descend into — no error, no count, and the
# caller's scan still looks complete (plan §4a.2, confirmed by measurement: without the handler a
# sealed directory was listed but never descended; with it, code 257 fired). It is one of the two
# ways the de-Spotlight fix could have reproduced the incident it exists to end, so it is banned
# in the linted trees rather than left to reviewer memory.
#
# Known shape it does NOT understand: a TRAILING-closure spelling — `.enumerator(at: …) { url, err
# in … }` — puts the handler outside the parentheses, so the rule reports it. That direction is
# fail-safe (a false alarm on honest code, never a silent pass), and the fix is to write the
# `errorHandler:` label. Say so here rather than let someone rediscover it as a mystery failure.
#
# ⚠️ The rule CANNOT be a grep. Measured while writing it: `enumerator(at:` matches ZERO
# occurrences in this repo because every call is written across lines, so the obvious rule would
# have passed vacuously — the worst kind of green (plan §7a.8). It therefore balances parentheses
# with perl to isolate the whole call, across however many lines it spans, and asks whether THAT
# text contains `errorHandler:`.
set -uo pipefail

# Repo root, so violation paths read the same way everywhere. `LINT_WRITE_SURFACE_ROOT` is a
# TEST-ONLY override (see scripts/test-lint-write-surface.sh) — never set it in a real run.
REPO_ROOT="${LINT_WRITE_SURFACE_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
cd "$REPO_ROOT" || { echo "✗ cannot cd to $REPO_ROOT"; exit 1; }

# ── SOURCE LISTS ARE PER-RULE (W26.lint-fu, 2026-08-07) ───────────────────────────────────────
# One list shared by all three rules forced an all-or-nothing choice about Archive Notes, an app
# whose whole job is writing `.md` files. Measured against `ArchiveNotes/macOS/Sources/ArchiveNotes`
# on 2026-08-07: rule 1 → **0 hits**, rule 3 → **0 hits**, rule 2 → **11 hits** (six in `NoteStore`,
# the rest its Zotero cache, organization file, inline-image attachments and root marker). Auditing
# those eleven would mostly amount to writing "NoteStore writes notes" eleven times, and an allowance
# list that says nothing is how an allowlist stops being read. `W26.lint-fu` posed exactly this
# choice — audit the eleven, or split the lists — and preferred this shape.
#
# So rules 1 and 3 cover Notes and rule 2 does not. That is a DECISION, not an oversight:
#   * rule 1 (tag write) — Notes projects Finder tags too, and it has no business writing one outside
#     ArchiveCore's choke-point. Zero hits today, so this is a live tripwire, not inherited debt.
#   * rule 3 (silent enumerator) — `W26.notesabsence` fixed the single hit Notes had; the rule is what
#     stops it coming back. This is the coverage `W26.lint-fu` asked for by name.
#   * rule 2 (destructive / content write) — deliberately NOT extended at the time. Adding the tree without
#     first auditing those eleven writes would simply turn this lint RED, and a RED lint nobody can fix in
#     one sitting is a lint that gets skipped.
# W50.rc3-bound-write (2026-12-12) did that audit: rules 2 and 4 now read both Notes trees, every existing
# write there is an allowance grouped under its reason (app-private, the library's descriptor writer,
# the New Library exception; the NoteStore actor's own saves joined the descriptor writer in
# W50.rc3-bound-write-notestore), and rule 2 also catches createDirectory,
# copyItem, linkItem, createSymbolicLink and setAttributes. A write to a user-approved destination goes
# through ArchiveCore's `ApprovedDirectory`; a new path-based write anywhere in these trees fails here.
# The Processor tree is in no list, also deliberately: its `MacOSTagger` is the suite's *fresh-write*
# tag adapter, so rule 1 there needs its own audit before the tree can be added.
SRC_READER="ArchiveReader/macOS/Sources/ArchiveReader"
SRC_CORE="packages/ArchiveCore/Sources/ArchiveCore"
SRC_NOTES="ArchiveNotes/macOS/Sources/ArchiveNotes"
SRC_NOTES_CORE="packages/ArchiveNotesCore/Sources/ArchiveNotesCore"
SRC_CORE_UI="packages/ArchiveCore/Sources/ArchiveCoreUI"   # the shared controls & UI helpers; UI by design

SRC_TAGWRITE=(    "$SRC_READER" "$SRC_CORE" "$SRC_NOTES" "$SRC_NOTES_CORE" "$SRC_CORE_UI" )
SRC_DESTRUCTIVE=( "$SRC_READER" "$SRC_CORE" "$SRC_CORE_UI" "$SRC_NOTES" "$SRC_NOTES_CORE" )
SRC_ENUMERATOR=(  "$SRC_READER" "$SRC_CORE" "$SRC_NOTES" "$SRC_NOTES_CORE" "$SRC_CORE_UI" )
SRC_UI_FREE=(     "$SRC_CORE" "$SRC_NOTES_CORE" )

# The UNION — every tree any rule reads. Guard (a) below existence-checks exactly these, so a tree
# that appears in a rule list but not here would never be checked, and a rename would put that rule
# back to being silently skipped by grep. Guard (a2) checks for precisely that drift.
SRCS=( "$SRC_READER" "$SRC_CORE" "$SRC_NOTES" "$SRC_NOTES_CORE" "$SRC_CORE_UI" )

SEP=$'\x1f'   # unit separator — cannot occur in Swift source, so a code line can't forge a key

# rule<SEP>path<SEP>exact source line (whitespace-trimmed). Every entry is an audited write.
ALLOW=(
  # The audited Finder-tag write choke-point: CoordinatedTagWriter's coordinated, metadata-only
  # write, plus its label restore on unintended drift. Re-audited for gate-fix (2026-10-17):
  # W40.fix-identity-url-cache (20e8f078) derives `target` from `writeURL.uncached` INSIDE the
  # metadata-only coordination block; identity/read guards and post-write verification still apply.
  "tagwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/Tags/TagWrite.swift${SEP}try (target as NSURL).setResourceValue(intendedTags, forKey: .tagNamesKey)"
  "tagwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/Tags/TagWrite.swift${SEP}try (target as NSURL).setResourceValue(intendedLabel ?? 0, forKey: .labelNumberKey)"
  "tagwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/Tags/TagWrite.swift${SEP}try (target as NSURL).setResourceValue(beforeLabel ?? 0, forKey: .labelNumberKey)"
  # §7a colour restore (W40.vm-macos27-reader, a39acd67/34007ecd), audited for gate-fix 2026-11-12:
  # `TagXattr.writeRawEntries` is module-internal and its only caller is CoordinatedTagWriter, inside the
  # same metadata-only coordination block, after the names write; it rewrites only the Finder-tags xattr
  # with the surviving tags' prior colours, and the writer re-reads and verifies names and colours after.
  "tagwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/Tags/TagReading.swift${SEP}return data.withUnsafeBytes { setxattr(rawPath, finderTagsXattrName, \$0.baseAddress, data.count, 0, 0) }"

  # RootMarker: creates the archive root's identity file (a NEW sidecar, under NSFileCoordinator,
  # adopting a racing winner rather than overwriting it). It never writes an existing corpus file.
  "destructive${SEP}packages/ArchiveCore/Sources/ArchiveCore/Links/RootMarker.swift${SEP}try data.write(to: coordURL, options: .atomic)"

  # PDFThumbnailer: its own disposable cache directory (write + LRU eviction). Outside the corpus.
  "destructive${SEP}packages/ArchiveCore/Sources/ArchiveCore/Thumbnails/PDFThumbnailer.swift${SEP}try data.write(to: fileURL, options: .atomic)"
  "destructive${SEP}packages/ArchiveCore/Sources/ArchiveCore/Thumbnails/PDFThumbnailer.swift${SEP}try? FileManager.default.removeItem(at: url)"

  # CataloguePDFCopy: both writes and cleanup stay inside a new private UUID scratch directory
  # under the system temporary directory. The producer provides bytes, never an output path.
  "destructive${SEP}packages/ArchiveCore/Sources/ArchiveCore/PDF/CataloguePDFCopy.swift${SEP}defer { try? fm.removeItem(at: dir) }"
  "destructive${SEP}packages/ArchiveCore/Sources/ArchiveCore/PDF/CataloguePDFCopy.swift${SEP}try original.write(to: input, options: .withoutOverwriting)"
  "destructive${SEP}packages/ArchiveCore/Sources/ArchiveCore/PDF/CataloguePDFCopy.swift${SEP}try patchBytes.write(to: patch, options: .withoutOverwriting)"

  # TagVocabulary: its own JSON cache of subject tag NAMES, at a URL the owning app injects (each app
  # keeps its own — the Reader is sandboxed, the Processor is not) and which is redirected to a scratch
  # directory under any self-test driver. The path is never a corpus path: nothing derives it from a
  # scanned file, the store holds strings rather than URLs, and it is never consulted by a write path.
  # Same shape of allowance as PDFThumbnailer above — a disposable, app-owned cache, rebuilt by walking
  # again. Introduced by `W26.vocab` (`a90bbc8`), which did not run this lint; the allowance is being
  # added in the same item's completing commit rather than left for someone to discover.
  "destructive${SEP}packages/ArchiveCore/Sources/ArchiveCore/Tags/TagVocabulary.swift${SEP}try? data.write(to: fileURL, options: .atomic)"

  # ReaderCatalogueCacheWriter (W49.reader-catalogue-scale): the catalogue list saved for the next launch's
  # warm start, one binary plist per root instance, `<instance UUID>.plist` in `catalogue-cache-v1/` in the
  # Reader's Application Support directory (beside the scratch library index in the fixture lane; none in the
  # unit-test host or for other fixture roots). The directory is fixed when `ArchiveLibrary` is made and the name
  # is a UUID, so no scanned corpus URL can reach it. A disposable cache: replaced whole, never read as truth.
  "destructive${SEP}ArchiveReader/macOS/Sources/ArchiveReader/Search/ReaderCatalogueScan.swift${SEP}try encoder.encode(next).write(to: url, options: .atomic)"

  # AuditLedger (Safety §12, W40.audit-ledger): the Reader's append-only record of its own tag writes,
  # one JSON line per verified write. The file is `audit-ledger.jsonl` in the Reader's Application
  # Support directory (a per-process temp file under the unit-test host); its URL comes from
  # `FileManager.urls(for: .applicationSupportDirectory…)` and nothing else, so no scanned corpus URL
  # can reach it. It creates that one empty file and appends to it; it never truncates or rewrites.
  "destructive${SEP}ArchiveReader/macOS/Sources/ArchiveReader/Core/AuditLedger.swift${SEP}_ = fm.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])"
  # Appends go through `open(2)` with O_APPEND (W40.fix-reader-ledger-durability), which no rule here
  # matches; the URL is the same ledger URL.
  # W40.fix-reader-ledger-durability: a full live ledger is renamed to the next numbered segment
  # beside it (`audit-ledger.000001.jsonl`), so undo decodes only what its window needs. Both URLs are
  # derived from the ledger's own URL. Explicit pruning removes only eligible closed segments
  # after checking the undo window, scope and journals under the app-local ledger lock.
  "destructive${SEP}ArchiveReader/macOS/Sources/ArchiveReader/Core/AuditLedger.swift${SEP}try FileManager.default.moveItem(at: url, to: segment)"
  "destructive${SEP}ArchiveReader/macOS/Sources/ArchiveReader/Core/AuditLedger.swift${SEP}try FileManager.default.removeItem(at: segment)"

  # Selection ▸ Export to Zotero… (W47.ct-zotero f87bfab3; bound to the checked file by W50.rc2-reader-s146-verify,
  # S-146): writes ONE CSL-JSON file at the URL an NSSavePanel returned, the sandbox's user-selected file and nothing
  # derived from a scanned corpus URL. `ZoteroExportFile` opens that file through its folder's real path with
  # O_NOFOLLOW_ANY, refuses it when its real location (F_GETPATH) is in or under the granted root, its JPEG tree, a
  # sibling main/JPEG folder or a selected file's folder (path and device/inode), when the chosen name no longer
  # names it, or when it is a link or has a second name; it checks again before writing through the descriptor. The
  # unlink removes only a file this export created, through a link-free path and only while it is still that inode
  # (`ZoteroExportReaderTests`). The archive itself is only read to gather the items.
  "posixwrite${SEP}ArchiveReader/macOS/Sources/ArchiveReader/Core/ZoteroExportFile.swift${SEP}let flags = O_WRONLY | O_NOFOLLOW_ANY | O_NONBLOCK | O_CLOEXEC"
  "posixwrite${SEP}ArchiveReader/macOS/Sources/ArchiveReader/Core/ZoteroExportFile.swift${SEP}var fd = open(path, flags | O_CREAT | O_EXCL, 0o644)"
  "posixwrite${SEP}ArchiveReader/macOS/Sources/ArchiveReader/Core/ZoteroExportFile.swift${SEP}guard written, ftruncate(descriptor, off_t(data.count)) == 0, fsync(descriptor) == 0 else {"
  "posixwrite${SEP}ArchiveReader/macOS/Sources/ArchiveReader/Core/ZoteroExportFile.swift${SEP}unlinkat(AT_FDCWD, path, AT_SYMLINK_NOFOLLOW_ANY)"
  # W49.suite-tester-diagnostics: Help ▸ Export Logs… writes one plain-text diagnostics log ONLY to the
  # user-chosen NSSavePanel destination (never derived from any corpus or archive URL).
  "destructive${SEP}packages/ArchiveCore/Sources/ArchiveCoreUI/Support/AppDiagnostics.swift${SEP}try data.write(to: destination, options: .atomic)"

  # ── rule 4 (raw POSIX write) ────────────────────────────────────────────────────────────────────
  # MigrationSession's private state writer moved from the CLI in W52.proc-migration-wizard-core.
  # The mode-700 state is locked, descriptor-pinned and disjoint from the source and destination.
  # These calls create and publish temporary state files and retire verified working copies.
  "posixwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/Migration/MigrationSession.swift${SEP}guard unlinkat(self.descriptor, name, 0) == 0, fsync(self.descriptor) == 0 else {"
  "posixwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/Migration/MigrationSession.swift${SEP}for (temporary, _) in staged { _ = unlinkat(descriptor, temporary, 0) }"
  "posixwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/Migration/MigrationSession.swift${SEP}let file = openat(descriptor, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)"
  "posixwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/Migration/MigrationSession.swift${SEP}guard renameat(descriptor, temporary, descriptor, name) == 0 else {"
  # MigrationDestination creates only a disjoint derived root or a folder under its pinned descriptor.
  "posixwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/Migration/MigrationDestination.swift${SEP}if mkdirat(parent, name, 0o700) != 0, errno != EEXIST { throw io(\"create derived folder\") }"
  "posixwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/Migration/MigrationDestination.swift${SEP}locked = openat(opened, claim, O_RDWR | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK, 0o600)"
  # The source input is read-only. The Preservation publisher supplies the exclusive incoming descriptor.
  "posixwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/Migration/MigrationImport.swift${SEP}guard fcopyfile(input.descriptor, output, nil, copyfile_flags_t(COPYFILE_DATA)) == 0 else {"
  # Processor staging publishes from checked descriptors in the derived root only. Existing
  # page, metadata and group names are verified and never replaced.
  "posixwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/Migration/MigrationIntake.swift${SEP}renameatx_np(folder.descriptor, pending, folder.descriptor, name, UInt32(RENAME_EXCL)) == 0,"
  "posixwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/Migration/MigrationIntake.swift${SEP}let descriptor = openat(parent.descriptor, temporary, O_RDWR | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)"
  "posixwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/Migration/MigrationIntake.swift${SEP}if CatalogueReadDirectory.hasPath(descriptor, temporaryPath) { _ = unlinkat(parent.descriptor, temporary, 0) }"
  "posixwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/Migration/MigrationIntake.swift${SEP}renameatx_np(parent.descriptor, temporary, folder.descriptor, name, UInt32(RENAME_EXCL)) == 0,"
  # PreservationFiler borrows the catalogue pair lock and writes only its reserved originals
  # tree. Incoming files are exclusive and names are claimed without replacing existing data.
  "posixwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/Preservation/PreservationFiler.swift${SEP}if mkdirat(parent, pending, 0o700) != 0, errno != EEXIST { throw Self.ioError() }"
  "posixwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/Preservation/PreservationFiler.swift${SEP}renameatx_np(parent, pending, parent, final, UInt32(RENAME_EXCL)) == 0 else { throw Self.ioError() }"
  "posixwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/Preservation/PreservationFiler.swift${SEP}if sameEntry(fd, named: temporary, in: parent) { _ = unlinkat(parent, temporary, 0) }"
  "posixwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/Preservation/PreservationFiler.swift${SEP}renameatx_np(parent, temporary, folder, name, UInt32(RENAME_EXCL)) == 0,"
  "posixwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/Preservation/PreservationFiler.swift${SEP}if create, mkdirat(parent, name, 0o755) != 0, errno != EEXIST { throw ioError() }"
  "posixwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/Preservation/PreservationFiler.swift${SEP}let fd = openat(parent, name, O_RDWR | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o644)"
  # The audit ledger's append handle (already audited above as the ledger's own file).
  # Manual review checkpoints share one app-local directory descriptor for locking, staging and publication.
  "posixwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/ManualReview/ManualReviewStore.swift${SEP}let output = openat(descriptor, pending, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)"
  "posixwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/ManualReview/ManualReviewStore.swift${SEP}if !published { unlinkat(descriptor, pending, 0) }"
  "posixwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/ManualReview/ManualReviewStore.swift${SEP}guard renameatx_np(descriptor, pending, descriptor, target, flags) == 0 else {"

  "posixwrite${SEP}ArchiveReader/macOS/Sources/ArchiveReader/Core/AuditLedger.swift${SEP}let fd = open(url.path, O_WRONLY | O_APPEND | O_CLOEXEC | (creating ? O_CREAT | O_NOFOLLOW : 0), 0o600)"
  "posixwrite${SEP}ArchiveReader/macOS/Sources/ArchiveReader/Core/AuditLedger.swift${SEP}let fd = open(lockURL.path, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0o600)"
  # W44.reocr-processor: Improve OCR's flag generations, in the connected SHARED SUPPORT folder only (never an
  # archive: `checkSuitable` refuses a folder inside a root marker). Lock file, private folders, temporary-then-link
  # publication of intent/event files, removal of a finished intent and of the temporary.
  "posixwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/Links/ImproveOCRFlagStore.swift${SEP}let fd = open(lockPath, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)"
  "posixwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/Links/ImproveOCRFlagStore.swift${SEP}guard unlink(intentURL.path) == 0 || errno == ENOENT else { throw StoreError.io(\"intent: \\(String(cString: strerror(errno)))\") }"
  "posixwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/Links/ImproveOCRFlagStore.swift${SEP}if mkdir(url.path, 0o700) != 0 && errno != EEXIST { throw StoreError.io(\"\\(url.lastPathComponent): \\(String(cString: strerror(errno)))\") }"
  "posixwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/Links/ImproveOCRFlagStore.swift${SEP}let fd = open(temp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)"
  "posixwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/Links/ImproveOCRFlagStore.swift${SEP}defer { unlink(temp) }"
  "posixwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/Links/ImproveOCRFlagStore.swift${SEP}guard link(temp, url.path) == 0 else { throw StoreError.io(\"\\(url.lastPathComponent): \\(String(cString: strerror(errno)))\") }"
  # W51.agent-catalogue-write: Improve OCR requests only, in the verified shared support folder.
  # The temporary and exclusive publication stay within the same private Requests descriptor.
  "posixwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/Links/ImproveOCRManifestPublication.swift${SEP}if mkdirat(root, Self.folder, 0o700) != 0 && errno != EEXIST { throw PublicationFailure.unavailable }"
  "posixwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/Links/ImproveOCRManifestPublication.swift${SEP}let fd = openat(requests, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)"
  "posixwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/Links/ImproveOCRManifestPublication.swift${SEP}defer { if !published { unlinkat(requests, temporary, 0) } }"
  "posixwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/Links/ImproveOCRManifestPublication.swift${SEP}guard renameatx_np(requests, temporary, requests, name, UInt32(RENAME_EXCL)) == 0 else {"
  # W47.ct-spec (b62ac1e1, two Opus adversarial passes), audited for gate-fix 2026-11-18: the container file and level
  # map, the corpus write class `SPEC/containers.md` §File safety names — new files only, inside a directory's hidden
  # `.archivesuite` folder. `mkdirat` makes only that folder; every later step goes through its O_NOFOLLOW descriptor.
  # The temporary is created O_EXCL beside the document, removed only if the rename did not happen, and renamed over
  # the document (RENAME_EXCL for a first one); a document this build cannot keep is renamed aside, never deleted.
  # W47.ct-spec did not run this lint, and rule 4 did not yet spell `renameatx_np`; both renames are pinned here.
  "posixwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/Containers/ContainerFileStore.swift${SEP}if create, mkdirat(dfd, ContainerFile.folderName, 0o755) != 0 {"
  "posixwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/Containers/ContainerFileStore.swift${SEP}let fd = openat(sfd, temp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o644)"
  "posixwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/Containers/ContainerFileStore.swift${SEP}defer { if !renamed { unlinkat(sfd, temp, 0) } }"
  "posixwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/Containers/ContainerFileStore.swift${SEP}while renameatx_np(sfd, temp, sfd, name, flags) != 0 {"
  "posixwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/Containers/ContainerFileStore.swift${SEP}guard renameatx_np(sfd, name, sfd, aside, UInt32(RENAME_EXCL)) == 0 else {"
  # The rollback in `write` puts the set-aside document back exclusively when the new one could not take its place.
  # S-134: `putBackSetAside` checks the active stamp and works under the same `.archivesuite` descriptor and flock.
  # The fallback parks the inactive document, flushes an exclusive temporary copy of the active one and publishes
  # that copy under the set-aside name. The final rename atomically replaces the active record. Cleanup unlinks
  # only the temporary copy it created. The injected rename used by tests shares the production call boundaries.
  "posixwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/Containers/ContainerFileStore.swift${SEP}renameatx_np(sfd, asideName, sfd, name, UInt32(RENAME_EXCL))"
  "posixwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/Containers/ContainerFileStore.swift${SEP}renameatx_np(fd, from, fd, to, flags)"
  "posixwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/Containers/ContainerFileStore.swift${SEP}if try rename(sfd, aside, name, UInt32(RENAME_SWAP)) == 0 {"
  "posixwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/Containers/ContainerFileStore.swift${SEP}guard try rename(sfd, aside, parked, UInt32(RENAME_EXCL)) == 0 else {"
  "posixwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/Containers/ContainerFileStore.swift${SEP}guard try rename(sfd, parked, name, 0) == 0 else {"
  "posixwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/Containers/ContainerFileStore.swift${SEP}let fd = openat(sfd, stage, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)"
  "posixwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/Containers/ContainerFileStore.swift${SEP}unlinkat(sfd, stage, 0)"
  "posixwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/Containers/ContainerFileStore.swift${SEP}guard fcopyfile(source, fd, nil, copyfile_flags_t(COPYFILE_ALL)) == 0, fsync(fd) == 0 else {"
  "posixwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/Containers/ContainerFileStore.swift${SEP}guard try rename(sfd, stage, aside, UInt32(RENAME_EXCL)) == 0 else {"

  # W49.storage-writer / owner call 32: the adopted companion edit boundary (SPEC/catalogue.md).
  # An exclusive hidden sibling is created under the locked, guarded parent descriptor. Only that
  # sibling receives the existing companion's filesystem metadata. The atomic exchange uses the
  # exact companion and its one staged sibling, including guarded restoration on a raced change.
  # The displaced version stays in the recovery sibling. No PDF is written, moved or removed.
  "posixwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/Catalogue/CatalogueWriter.swift${SEP}let fd = openat(parent.descriptor, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)"
  "posixwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/Catalogue/CatalogueWriter.swift${SEP}guard fcopyfile(source.descriptor, fd, nil, copyfile_flags_t(COPYFILE_METADATA)) == 0 else {"
  "posixwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/Catalogue/CatalogueWriter.swift${SEP}guard renameatx_np(parent.descriptor, artifact, parent.descriptor, companion, UInt32(RENAME_SWAP)) == 0 else {"
  # W52.catalogue-cloud-sync-safe: lock and verify the single containers.json name and its hash-named
  # before-image in the already opened .archivesuite directory. No source PDFs or provider copies are written.
  "posixwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/Catalogue/CatalogueCloudContainerWriter.swift${SEP}let fd = openat(descriptor, edge.name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)"
  "posixwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/Catalogue/CatalogueCloudContainerWriter.swift${SEP}guard fcopyfile(old, fd, nil, copyfile_flags_t(COPYFILE_METADATA)) == 0, fsync(fd) == 0, fsync(descriptor) == 0 else {"
  "posixwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/Catalogue/CatalogueCloudContainerWriter.swift${SEP}guard renameatx_np(descriptor, artifact, descriptor, ContainerFile.fileName, UInt32(RENAME_SWAP)) == 0 else {"

  # Reassociate a verified companion, undo its reassociation, or claim the vacant name on first save.
  # The guarded catalogue writer uses the same exclusive rename between JSON names for all three.
  "posixwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/Catalogue/CatalogueReassociation.swift${SEP}guard renameatx_np(parent.descriptor, source, parent.descriptor, target, UInt32(RENAME_EXCL)) == 0 else {"

  # New Processor output pair only (SPEC/catalogue.md). File the exact staged siblings and then
  # the journal under the same guarded parent lock. Each rename exclusively claims an empty name.
  # The copy reads a stable working PDF descriptor and writes only a newly created exclusive sibling.
  # Both the copy identity and digest must match the staged name before a journal is created.
  "posixwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/Catalogue/CataloguePairFiler.swift${SEP}result = fcopyfile(input, output, state, copyfile_flags_t(COPYFILE_ALL))"
  "posixwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/Catalogue/CataloguePairFiler.swift${SEP}guard renameatx_np(parent, source, parent, target, UInt32(RENAME_EXCL)) == 0 else {"
  # W50.rc3-bound-write: `ApprovedDirectory`, the ONE approved-destination writer for ArchiveCore, the Reader and Notes.
  # It holds a user-approved folder open from its check to the last write; every mutation is relative to that
  # descriptor, one plain name (no `/`, `.`, `..`), exclusive (O_EXCL, mkdirat, RENAME_EXCL), never following a link.
  # Before each one it rechecks the held identity (device, inode, birth time), that the chosen path (or the parent's
  # entry) still names it, and the caller's location rule on its real path. Removal is only of what it just made
  # (matched by identity) or of a staged tree matched by identity, through descriptors, never following a link
  # (`ApprovedDirectoryTests`). S-262 additionally creates the new save-panel destination itself, without opening
  # its parent, then removes that held root on failure; the path-based mkdir/rmdir are exclusive and identity-checked.
  # Its users: the catalogue export (S-201/S-262), the Reader's combined segment and research
  # metadata exports (`SegmentExportDestination`, S-157) and Notes' Export (`ExportDirectory`, S-166).
  "posixwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/FileSafety/ApprovedDirectory.swift${SEP}guard mkdir(url.path, mode) == 0 else {"
  "posixwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/FileSafety/ApprovedDirectory.swift${SEP}_ = rmdir(url.path)"
  "posixwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/FileSafety/ApprovedDirectory.swift${SEP}unlinkat(descriptor, name, directory ? AT_REMOVEDIR : 0)"
  "posixwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/FileSafety/ApprovedDirectory.swift${SEP}let file = openat(descriptor, name, O_RDWR | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, mode)"
  "posixwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/FileSafety/ApprovedDirectory.swift${SEP}guard mkdirat(descriptor, name, mode) == 0 else {"
  "posixwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/FileSafety/ApprovedDirectory.swift${SEP}guard renameatx_np(descriptor, name, target.descriptor, destination, UInt32(RENAME_EXCL)) == 0 else {"
  "posixwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/FileSafety/ApprovedDirectory.swift${SEP}unlinkat(descriptor, name, AT_REMOVEDIR)"
  "posixwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/FileSafety/ApprovedDirectory.swift${SEP}unlinkat(parent, child, AT_REMOVEDIR)"
  "posixwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/FileSafety/ApprovedDirectory.swift${SEP}unlinkat(parent, child, 0)"
  # W50.rc3-bound-write — the destructive-write rule now reads the Notes trees and also catches createDirectory,
  # copyItem, linkItem, createSymbolicLink and setAttributes. Each site below is audited; none is a user-approved
  # destination outside the primitive except the two named exceptions (the New Library package, the Zotero file).
  #
  # APP-PRIVATE folders: the app's own container, Application Support, caches or a temporary directory, never a
  # path derived from an archive or a panel's choice. The Reader's indexes, page-turn store, catalogue scan cache,
  # pair memory and edit journal (beside the audit ledger); ArchiveCore's thumbnail cache, tag-vocabulary cache,
  # manual-review store and private PDF scratch; Notes' UITest index reset (only the `notes-index-uitest` triple),
  # the organization recovery record beside the index, the Unsaved Drafts vault in Application Support and the
  # editor's temporary scratch asset store (no production caller injects its root), and the Notes index's own folder.
  "destructive${SEP}ArchiveReader/macOS/Sources/ArchiveReader/Core/ReaderCataloguePairMemory.swift${SEP}try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),"
  "destructive${SEP}ArchiveReader/macOS/Sources/ArchiveReader/Core/CatalogueEditJournal.swift${SEP}try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)"
  "destructive${SEP}ArchiveReader/macOS/Sources/ArchiveReader/Core/AuditLedger.swift${SEP}try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)"
  "destructive${SEP}ArchiveReader/macOS/Sources/ArchiveReader/Search/ReaderCatalogueScan.swift${SEP}try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)"
  "destructive${SEP}ArchiveReader/macOS/Sources/ArchiveReader/Search/PageTurnStore.swift${SEP}try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)"
  "destructive${SEP}ArchiveReader/macOS/Sources/ArchiveReader/Search/LibraryIndex.swift${SEP}try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),"
  "destructive${SEP}ArchiveReader/macOS/Sources/ArchiveReader/Search/ContentIndex.swift${SEP}try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),"
  "destructive${SEP}packages/ArchiveCore/Sources/ArchiveCore/PDF/CataloguePDFCopy.swift${SEP}try fm.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])"
  "destructive${SEP}packages/ArchiveCore/Sources/ArchiveCore/Tags/TagVocabulary.swift${SEP}try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)"
  "destructive${SEP}packages/ArchiveCore/Sources/ArchiveCore/ManualReview/ManualReviewStore.swift${SEP}try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,"
  "destructive${SEP}packages/ArchiveCore/Sources/ArchiveCore/Thumbnails/PDFThumbnailer.swift${SEP}try FileManager.default.createDirectory("
  "destructive${SEP}ArchiveNotes/macOS/Sources/ArchiveNotes/Core/NotesModel.swift${SEP}try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)"
  "destructive${SEP}ArchiveNotes/macOS/Sources/ArchiveNotes/Core/NotesModel.swift${SEP}try? fm.removeItem(at: URL(fileURLWithPath: url.path + suffix))"
  "destructive${SEP}ArchiveNotes/macOS/Sources/ArchiveNotes/Core/NotesModel.swift${SEP}try? fm.removeItem(at: NotesIndex(url: url).organizationRecoveryURL)"
  "destructive${SEP}ArchiveNotes/macOS/Sources/ArchiveNotes/Index/OrganizationStore.swift${SEP}try (Data([isPending ? 1 : 0]) + revision).write(to: recoveryURL, options: .atomic)"
  "destructive${SEP}ArchiveNotes/macOS/Sources/ArchiveNotes/Editor/EditorFlushRegistry.swift${SEP}try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)"
  "destructive${SEP}ArchiveNotes/macOS/Sources/ArchiveNotes/Editor/EditorFlushRegistry.swift${SEP}try Data(draft.markdown.utf8).write(to: url, options: [.atomic])"
  "destructive${SEP}ArchiveNotes/macOS/Sources/ArchiveNotes/Editor/EditorFlushRegistry.swift${SEP}try? data.write(to: receiptURL(url), options: [.atomic])"
  "destructive${SEP}ArchiveNotes/macOS/Sources/ArchiveNotes/Editor/EditorFlushRegistry.swift${SEP}try? FileManager.default.removeItem(at: url)"
  "destructive${SEP}ArchiveNotes/macOS/Sources/ArchiveNotes/Editor/EditorFlushRegistry.swift${SEP}try? FileManager.default.removeItem(at: receiptURL(url))"
  "destructive${SEP}ArchiveNotes/macOS/Sources/ArchiveNotes/Editor/InlineImageAttachment.swift${SEP}try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)"
  "destructive${SEP}ArchiveNotes/macOS/Sources/ArchiveNotes/Editor/InlineImageAttachment.swift${SEP}try FileManager.default.createDirectory(at: assetsDir, withIntermediateDirectories: true)"
  "destructive${SEP}ArchiveNotes/macOS/Sources/ArchiveNotes/Editor/InlineImageAttachment.swift${SEP}try data.write(to: target, options: [.atomic])"
  "destructive${SEP}packages/ArchiveNotesCore/Sources/ArchiveNotesCore/Index/NotesIndex.swift${SEP}try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),"
  # NOTES-LIBRARY, descriptor-bound: `GuardedNotesDirectory` and its users (`NoteStore+GuardedWrites`,
  # `OrganizationFile`, `NoteStore+LibraryPinning`) are the Notes library's own held-descriptor writer (S-142,
  # S-168): every mutation is relative to a directory opened without following a link, matched by device, inode
  # and birth time, exclusive or an identity-checked RENAME_SWAP. It predates `ApprovedDirectory` and also reads,
  # compares bytes and swaps in place, which the primitive does not; it stays the library's writer.
  "destructive${SEP}packages/ArchiveNotesCore/Sources/ArchiveNotesCore/Store/NoteStore+LibraryPinning.swift${SEP}if create { try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true) }"
  "posixwrite${SEP}packages/ArchiveNotesCore/Sources/ArchiveNotesCore/Index/OrganizationFile.swift${SEP}let fd = openat(directory.fd, OrganizationFile.appWriterStateName, O_RDWR | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)"
  "posixwrite${SEP}packages/ArchiveNotesCore/Sources/ArchiveNotesCore/Index/OrganizationFile.swift${SEP}defer { if !preserveTemporary { unlinkat(directory.fd, name, 0) } }"
  "posixwrite${SEP}packages/ArchiveNotesCore/Sources/ArchiveNotesCore/Store/NoteStore+GuardedWrites.swift${SEP}guard mkdirat(items.fd, draftName, 0o700) == 0 else { throw items.ioError() }"
  "posixwrite${SEP}packages/ArchiveNotesCore/Sources/ArchiveNotesCore/Store/NoteStore+GuardedWrites.swift${SEP}unlinkat(draft.fd, filename, 0)"
  "posixwrite${SEP}packages/ArchiveNotesCore/Sources/ArchiveNotesCore/Store/NoteStore+GuardedWrites.swift${SEP}unlinkat(draft.fd, \"assets\", AT_REMOVEDIR)"
  "posixwrite${SEP}packages/ArchiveNotesCore/Sources/ArchiveNotesCore/Store/NoteStore+GuardedWrites.swift${SEP}unlinkat(items.fd, draftName, AT_REMOVEDIR)"
  "posixwrite${SEP}packages/ArchiveNotesCore/Sources/ArchiveNotesCore/Store/NoteStore+GuardedWrites.swift${SEP}defer { if !preserveTemporary { unlinkat(directory.fd, temporary, 0) } }"
  "posixwrite${SEP}packages/ArchiveNotesCore/Sources/ArchiveNotesCore/Store/NoteStore+GuardedWrites.swift${SEP}defer { if !moved, !hasTrash { unlinkat(root.fd, \"Trash\", AT_REMOVEDIR) } }"
  "posixwrite${SEP}packages/ArchiveNotesCore/Sources/ArchiveNotesCore/Store/NoteStore+GuardedWrites.swift${SEP}defer { if !moved { unlinkat(directory.fd, Self.trashRecordName, 0) } }"
  "posixwrite${SEP}packages/ArchiveNotesCore/Sources/ArchiveNotesCore/Store/GuardedNotesDirectory.swift${SEP}if let source, fcopyfile(source, file, nil, copyfile_flags_t(COPYFILE_METADATA)) != 0 {"
  "posixwrite${SEP}packages/ArchiveNotesCore/Sources/ArchiveNotesCore/Store/GuardedNotesDirectory.swift${SEP}unlinkat(fd, name, 0)"
  "posixwrite${SEP}packages/ArchiveNotesCore/Sources/ArchiveNotesCore/Store/GuardedNotesDirectory.swift${SEP}guard renameatx_np(fd, name, target.fd, destination, UInt32(RENAME_EXCL)) == 0 else {"
  "posixwrite${SEP}packages/ArchiveNotesCore/Sources/ArchiveNotesCore/Store/GuardedNotesDirectory.swift${SEP}guard renameatx_np(fd, staged, fd, destination, UInt32(RENAME_SWAP)) == 0 else { throw ioError() }"
  # W50.rc3-bound-write-notestore: the app's own saves in `NoteStore` (recovered drafts, the body save and
  # whole-note save that keep the note file's metadata, a new note, rename to title, the coordinated move to and
  # from the library Trash with its receipt, duplicated and recovered assets, asset imports) write through the
  # `LibraryFolder` that `pinToLibrary` holds open from the root, inside `NoteStore.write(in:)`, which rechecks
  # the chain before and after and undoes the change if a folder moved (LibraryFolderSwapTests).
  "posixwrite${SEP}packages/ArchiveNotesCore/Sources/ArchiveNotesCore/Store/NoteStore+LibraryPinning.swift${SEP}if create, mkdirat(parent.fd, name, 0o777) != 0, errno != EEXIST { throw Self.pinError(dir) }"
  "posixwrite${SEP}packages/ArchiveNotesCore/Sources/ArchiveNotesCore/Store/GuardedNotesDirectory.swift${SEP}if create, mkdirat(fd, name, mode) != 0, errno != EEXIST { throw ioError() }"
  "posixwrite${SEP}packages/ArchiveNotesCore/Sources/ArchiveNotesCore/Store/GuardedNotesDirectory.swift${SEP}let file = openat(fd, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, mode)"
  "posixwrite${SEP}packages/ArchiveNotesCore/Sources/ArchiveNotesCore/Store/GuardedNotesDirectory.swift${SEP}if renameatx_np(fd, temporary, fd, name, UInt32(RENAME_EXCL)) == 0 { return false }"
  "posixwrite${SEP}packages/ArchiveNotesCore/Sources/ArchiveNotesCore/Store/GuardedNotesDirectory.swift${SEP}guard renameatx_np(fd, temporary, fd, name, UInt32(RENAME_SWAP)) == 0 else { throw ioError() }"
  "posixwrite${SEP}packages/ArchiveNotesCore/Sources/ArchiveNotesCore/Store/GuardedNotesDirectory.swift${SEP}renameatx_np(fd, temporary, fd, name, UInt32(RENAME_SWAP))"
  "posixwrite${SEP}packages/ArchiveNotesCore/Sources/ArchiveNotesCore/Store/GuardedNotesDirectory.swift${SEP}renameatx_np(fd, name, fd, temporary, UInt32(RENAME_EXCL))"
  "posixwrite${SEP}packages/ArchiveNotesCore/Sources/ArchiveNotesCore/Store/GuardedNotesDirectory.swift${SEP}unlinkat(fd, name, AT_REMOVEDIR)"
  "posixwrite${SEP}packages/ArchiveNotesCore/Sources/ArchiveNotesCore/Store/GuardedNotesDirectory.swift${SEP}if info.st_mode & S_IFMT == S_IFDIR { removeTree(name, expected: info) } else { unlinkat(fd, name, 0) }"
  "posixwrite${SEP}packages/ArchiveNotesCore/Sources/ArchiveNotesCore/Store/NoteStore.swift${SEP}guard mkdirat(parent.directory.fd, name, 0o777) == 0 else { throw parent.directory.ioError() }"
  "posixwrite${SEP}packages/ArchiveNotesCore/Sources/ArchiveNotesCore/Store/NoteStore.swift${SEP}defer { if !keepStaged { unlinkat(directory.fd, staged, 0) } }"
  "posixwrite${SEP}packages/ArchiveNotesCore/Sources/ArchiveNotesCore/Store/NoteStore.swift${SEP}guard renameatx_np(directory.fd, staged, directory.fd, name, UInt32(RENAME_SWAP)) == 0 else {"
  "posixwrite${SEP}packages/ArchiveNotesCore/Sources/ArchiveNotesCore/Store/NoteStore.swift${SEP}let output = openat(parent.fd, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o666)"
  "posixwrite${SEP}packages/ArchiveNotesCore/Sources/ArchiveNotesCore/Store/NoteStore.swift${SEP}guard fcopyfile(input, output, nil, copyfile_flags_t(COPYFILE_ALL)) == 0 else {"
  "posixwrite${SEP}packages/ArchiveNotesCore/Sources/ArchiveNotesCore/Store/NoteStore.swift${SEP}unlinkat(parent.fd, name, 0)"
  "posixwrite${SEP}packages/ArchiveNotesCore/Sources/ArchiveNotesCore/Store/NoteStore.swift${SEP}unlinkat(home.fd, name, 0)"
  "posixwrite${SEP}packages/ArchiveNotesCore/Sources/ArchiveNotesCore/Store/NoteStore.swift${SEP}guard renameatx_np(home.fd, name, home.fd, recovery, UInt32(RENAME_EXCL)) == 0 else { throw home.ioError() }"
  "posixwrite${SEP}packages/ArchiveNotesCore/Sources/ArchiveNotesCore/Store/NoteStore.swift${SEP}} undo: { renameatx_np(home.fd, recovery, home.fd, name, UInt32(RENAME_EXCL)) }"
  "posixwrite${SEP}packages/ArchiveNotesCore/Sources/ArchiveNotesCore/Store/NoteStore.swift${SEP}guard renameatx_np(from.fd, name, to.fd, name, UInt32(RENAME_EXCL)) == 0 else {"
  "posixwrite${SEP}packages/ArchiveNotesCore/Sources/ArchiveNotesCore/Store/NoteStore.swift${SEP}if renameatx_np(to.fd, name, from.fd, name, UInt32(RENAME_EXCL)) == 0 { moved = false }"
  "posixwrite${SEP}packages/ArchiveNotesCore/Sources/ArchiveNotesCore/Store/NoteStore.swift${SEP}unlinkat(note.fd, staged, 0)"
  "posixwrite${SEP}packages/ArchiveNotesCore/Sources/ArchiveNotesCore/Store/NoteStore.swift${SEP}guard renameatx_np(directory.fd, from, directory.fd, to, UInt32(RENAME_EXCL)) == 0 else {"
  "posixwrite${SEP}packages/ArchiveNotesCore/Sources/ArchiveNotesCore/Store/NoteStore.swift${SEP}} undo: { renameatx_np(directory.fd, to, directory.fd, from, UInt32(RENAME_EXCL)) }"
  "posixwrite${SEP}packages/ArchiveNotesCore/Sources/ArchiveNotesCore/Store/GuardedNotesDirectory.swift${SEP}return renameatx_np(fd, temporary, fd, name, UInt32(RENAME_SWAP)) == 0"
  "posixwrite${SEP}packages/ArchiveNotesCore/Sources/ArchiveNotesCore/Store/GuardedNotesDirectory.swift${SEP}return renameatx_np(fd, name, fd, temporary, UInt32(RENAME_EXCL)) == 0"
  "posixwrite${SEP}packages/ArchiveNotesCore/Sources/ArchiveNotesCore/Store/NoteStore.swift${SEP}guard symlinkat(target, parent.fd, name) == 0 else { throw parent.ioError() }"
  "posixwrite${SEP}packages/ArchiveNotesCore/Sources/ArchiveNotesCore/Store/NoteStore.swift${SEP}if !keepStaged { unlinkat(note.fd, staged, 0) }"
  # NOTES-LIBRARY, Finder Trash: `deleteEntry` (Empty Trash, a template delete, a stray folder) sends a folder
  # on to the user's Trash with `trashItem`, coordinated `.forDeleting`. No descriptor-relative call moves an
  # item to the Finder's Trash, and the move takes the folder out of the library, never into it.
  "destructive${SEP}packages/ArchiveNotesCore/Sources/ArchiveNotesCore/Store/NoteStore.swift${SEP}try FileManager.default.trashItem(at: coordinatedURL, resultingItemURL: &resultURL)"
  # W50.rc3-tests-no-real-trash (#if DEBUG only): test-only scratch trash destination for `emptyFromTrash`
  # so unit/UI tests never pollute the owner's ~/.Trash. Compiled out of Release.
  "destructive${SEP}packages/ArchiveNotesCore/Sources/ArchiveNotesCore/Store/NoteStore.swift${SEP}try FileManager.default.createDirectory(at: finderTrashForTesting,"
  "destructive${SEP}packages/ArchiveNotesCore/Sources/ArchiveNotesCore/Store/NoteStore.swift${SEP}try FileManager.default.moveItem(at: coordinatedURL, to: destination)"
  # S-165, New Library…: the save panel grants the new package's path only, not its parent, so no parent can be
  # held open. The parent is pinned by stat (device, inode, canonical path) and checked again just before and after
  # `createDirectory`; a package made in a folder that moved is removed again, by `rmdir`, only while empty.
  "destructive${SEP}ArchiveNotes/macOS/Sources/ArchiveNotes/Store/StoreFolderChooser.swift${SEP}try FileManager.default.createDirectory(at: picked, withIntermediateDirectories: false)"
  "posixwrite${SEP}ArchiveNotes/macOS/Sources/ArchiveNotes/Store/StoreFolderChooser.swift${SEP}rmdir(picked.path)"
  "posixwrite${SEP}ArchiveNotes/macOS/Sources/ArchiveNotes/Store/StoreFolderChooser.swift${SEP}if outcome != .switching(picked) { rmdir(picked.path) }"
  # Not filesystem calls: a Swift closure and an enum case that are named `rename`.
  "posixwrite${SEP}ArchiveNotes/macOS/Sources/ArchiveNotes/Views/NotesBrowserView.swift${SEP}Task { @MainActor in completion(await rename(id, title)) }"
  "posixwrite${SEP}ArchiveNotes/macOS/Sources/ArchiveNotes/Views/NotesTagRenameSheets.swift${SEP}case rename(from: String?, to: String)"
  # ── rule 3 (errorHandler:-less enumerator) ──────────────────────────────────────────────────
  # `ArchiveLibrary.swift`'s Spotlight-era fixture loader used to be allowed here. `W26.walk2`
  # deleted the call (discovery is `ArchiveCore.CorpusWalker` now, which passes an `errorHandler:`),
  # so the allowance went with it in the same commit — which is exactly what the STALE-allowance
  # guard below exists to force. The Reader app target now has NO rule-3 allowance at all.
  #
  # PDFThumbnailer walks its OWN disposable cache directory to rebuild the LRU index. An entry it
  # cannot read costs an under-counted byte total in a cache that is rebuilt on demand — not a
  # corpus file, and not an absence anything reports to the user.
  "enumerator${SEP}packages/ArchiveCore/Sources/ArchiveCore/Thumbnails/PDFThumbnailer.swift${SEP}guard let enumerator = fm.enumerator("
  "tagwrite${SEP}packages/ArchiveCore/Sources/ArchiveCore/Tags/TagWrite.swift${SEP}(try? (target as NSURL).setResourceValue(beforeLabel ?? 0, forKey: .labelNumberKey)) != nil,"
)

is_allowed() {   # <rule> <path> <trimmed line>
  local want="$1${SEP}$2${SEP}$3" a
  for a in ${ALLOW[@]+"${ALLOW[@]}"}; do
    [ "$a" = "$want" ] && return 0
  done
  return 1
}

fail=0

# ── Two guards against a VACUOUS pass ────────────────────────────────────────────────────────
# The whole point of this lint is that "✓ clean" means something. Both of these failure modes
# would otherwise print "✓ clean" while checking less than the header claims.

# (a) A source root that has been renamed or moved would just be skipped by grep (stderr is
#     suppressed so a missing path doesn't drown the report), and the remaining tree would pass.
for src in "${SRCS[@]}"; do
  if [ ! -d "$src" ]; then
    echo "✗ linted source root is missing (renamed? moved?): $src"; fail=1; continue
  fi
  if [ -z "$(find "$src" -name '*.swift' -print -quit)" ]; then
    echo "✗ linted source root contains no Swift files: $src"; fail=1
  fi
done

# (a2) With per-rule source lists, guard (a) only protects what the UNION names. A tree added to one
#      rule but not to `SRCS` would go unchecked, so a later rename of it would silently narrow that
#      rule back to nothing — the same vacuous pass, one indirection further away.
for src in "${SRC_TAGWRITE[@]}" "${SRC_DESTRUCTIVE[@]}" "${SRC_ENUMERATOR[@]}" "${SRC_UI_FREE[@]}"; do
  in_union=0
  for u in "${SRCS[@]}"; do [ "$u" = "$src" ] && in_union=1; done
  if [ "$in_union" -eq 0 ]; then
    echo "✗ a rule reads a source root missing from the union SRCS, so it is never existence-checked: $src"
    fail=1
  fi
done

# (b) An allowance whose line no longer exists is an unreviewed hole waiting to be re-filled —
#     the write was moved, reworded or deleted and nobody re-audited it. Say so.
for a in ${ALLOW[@]+"${ALLOW[@]}"}; do
  a_path="${a#*"$SEP"}"; a_path="${a_path%%"$SEP"*}"
  a_line="${a##*"$SEP"}"
  if [ ! -f "$a_path" ] || ! grep -qF -- "$a_line" "$a_path" 2>/dev/null; then
    echo "✗ STALE allowance — this audited write no longer exists as written; re-audit and update"
    echo "    $a_path"
    echo "    $a_line"
    fail=1
  fi
done

# Consumes `path:lineno:content` hits on stdin, drops the allowed ones, reports the rest. Runs in
# the CURRENT shell (no pipeline subshell) so `fail=1` survives.
scan_stream() {   # <rule> <message>
  local rule="$1" message="$2"
  local hits="" line path rest content
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    path="${line%%:*}"          # path:lineno:content, as grep -rn emits it
    rest="${line#*:}"
    content="${rest#*:}"
    content="${content#"${content%%[![:space:]]*}"}"   # ltrim (bash 3.2-safe)
    content="${content%"${content##*[![:space:]]}"}"   # rtrim
    is_allowed "$rule" "$path" "$content" || hits="${hits}${line}"$'\n'
  done

  if [ -n "$hits" ]; then
    echo "✗ $message"
    printf '%s' "$hits"
    fail=1
  fi
}

scan() {   # <rule> <message> <extended regex> <source root…>
  local rule="$1" message="$2" re="$3"; shift 3
  scan_stream "$rule" "$message" < <(grep -rnE "$re" "$@" --include='*.swift' 2>/dev/null || true)
}

# Every `.enumerator(` call whose OWN argument list — balanced parens, however many lines it spans —
# does not mention `errorHandler:`. Emits the line the call starts on, so an allowance pins that line
# like every other rule here.
#
# A COMMENT is prose, not a call site (W26.vocab-fu1, 2026-08-06). Documenting *why* the banned
# overload is banned means writing `FileManager.enumerator(at:)` in a doc comment, and the rule read
# that as the violation it describes — so the honest way to explain the rule was to trip it. The
# comment check is applied to the line the match STARTS on, which is exactly the line the rule
# reports, and only to a line whose first non-space characters open a comment; a real call sharing a
# line with a trailing comment is still caught. The only thing this can now miss is commented-out
# code, which does not compile and cannot walk anything.
enumerators_without_error_handler() {   # <source root…>
  find "$@" -name '*.swift' -type f -print0 2>/dev/null \
    | xargs -0 /usr/bin/perl -0777 -ne '
        while (/\.enumerator\s*(\((?:[^()]++|(?1))*\))/gs) {
          next if $1 =~ /errorHandler\s*:/;
          my $lineno = 1 + (substr($_, 0, $-[0]) =~ tr/\n//);
          my @lines = split /\n/, $_, -1;
          my $line = $lines[$lineno-1];
          next if $line =~ m{^\s*(?://|\*)};
          print "$ARGV:$lineno:$line\n";
        }
      '
}

# 1) tag-write APIs — only the audited choke-point, only the exact allowed lines.
scan tagwrite \
  "tag-write API outside ArchiveCore's audited CoordinatedTagWriter (or an allowed line that changed):" \
  'setResourceValue|setResourceValues|setxattr' \
  "${SRC_TAGWRITE[@]}"

# 2) destructive / content-write APIs — nowhere, except the allowed lines above.
scan destructive \
  "destructive / content-write API in the linted trees (or an allowed line that changed):" \
  '\.(removeItem|moveItem|trashItem|replaceItem|replaceItemAt|copyItem|linkItem|createSymbolicLink|createDirectory|setAttributes)\(|\.createFile\(atPath|FileHandle[^)]*forWriting|PDFDocument[^)]*\.write\(|\.write\(to:' \
  "${SRC_DESTRUCTIVE[@]}"

# 4) raw POSIX writes (W44.reocr-processor): the Foundation spellings above have Darwin equivalents that rule 2 never
#    saw — opening for writing, creating, linking, renaming, removing, truncating, copying metadata. Same trees as
#    rule 2. A comment line and a Swift method declaration (`func rename(`) are not calls.
posix_write_hits() {   # <source root…>
  local re='(^|[^A-Za-z0-9_.]|Darwin\.|Glibc\.)(unlink|unlinkat|link|linkat|symlink|symlinkat|rmdir|mkdir|mkdirat|rename|renameat|renamex_np|renameatx_np|truncate|ftruncate|removexattr|fremovexattr|copyfile|fcopyfile|clonefile|exchangedata|chmod|chflags|utimes|utimensat|setattrlist)\(|O_CREAT|O_TRUNC|O_WRONLY|O_RDWR'
  grep -rnE "$re" "$@" --include='*.swift' 2>/dev/null \
    | LINT_RE="$re" /usr/bin/perl -ne 'next if /^[^:]+:\d+:\s*(?:\/\/|\/\*|\*)/; my $code = $_; $code =~ s/^[^:]+:\d+://; $code =~ s/\bfunc\s+\w+\s*\(//g; print if $code =~ /$ENV{LINT_RE}/' || true
}
scan_stream posixwrite \
  "raw POSIX write in the linted trees (or an allowed line that changed):" \
  < <(posix_write_hits "${SRC_DESTRUCTIVE[@]}")

# 3) FileManager.enumerator without an errorHandler: — a silent skip of what it cannot read.
scan_stream enumerator \
  "FileManager.enumerator without errorHandler: — it SILENTLY skips directories it cannot read:" \
  < <(enumerators_without_error_handler "${SRC_ENUMERATOR[@]}")

# 4) App frameworks belong in app targets. Anchor the import statement and accept leading import
# attributes such as `@preconcurrency` without matching a mention of an import in prose.
scan ui-import \
  "UI-framework import in a domain package (move the code behind an app boundary):" \
  '^[[:space:]]*(@[^[:space:]]+[[:space:]]+)*import[[:space:]]+(AppKit|SwiftUI)($|[[:space:]])' \
  "${SRC_UI_FREE[@]}"

# The scopes are not uniform, so neither is the claim: naming only the union would report the
# destructive-write rule as covering a tree it deliberately does not read.
if [ "$fail" -eq 0 ]; then
  echo "✓ write-surface lint clean (${SRCS[*]}; destructive-write rule covers ${SRC_DESTRUCTIVE[*]})"
fi
exit $fail
