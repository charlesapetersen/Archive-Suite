import Foundation
import Security

// Host tests for the iOS companion's shutter, queue, session and pairing code,
// compiled with swiftc against the app's sources by scripts/test-ios-capture-queue.sh.
// The iOS app has no test target and no simulator runtime to host one (W40.i-fix-ios-testable-core).
//
// Tests marked CURRENT pin today's behaviour where a queued fix will change it; that fix flips the assertion
// first, so it fails before the fix and passes after (rule 8).

var failures = 0, passes = 0
@MainActor func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { passes += 1 } else { failures += 1; print("  [FAIL] line \(line): \(what)") }
}
@MainActor func test(_ name: String, _ body: () throws -> Void) {
    let before = failures
    do { try body() } catch { failures += 1; print("  [FAIL] \(name): threw \(error)") }
    print(failures == before ? "  [PASS] \(name)" : "  [FAIL] \(name)")
}

/// Deterministic group ids: g1, g2, …
func makeQueue() -> CaptureQueue {
    var n = 0
    return CaptureQueue(newGroupId: { n += 1; return "g\(n)" })
}
func url(_ name: String) -> URL { URL(fileURLWithPath: "/scratch/\(name).jpg") }
let scratchJPEG = Data([0xff, 0xd8, 0xff, 0xd9])

test("a failed camera callback prompts a retake and leaves the shutter usable") {
    var queue = makeQueue()
    let first = try XCTUnwrap(queue.beginCapture(type: .document))
    check(queue.isCapturing, "accepted tap makes the shutter busy")
    check(queue.beginCapture(type: .document) == nil, "another tap cannot replace the pending request")
    if case .missed(let message) = queue.completeCapture(first, data: nil) {
        check(message.localizedCaseInsensitiveContains("retake"), "missing photo asks the operator to retake")
    } else {
        check(false, "missing photo must raise a retake prompt")
    }
    check(!queue.isCapturing && queue.items.isEmpty, "failed callback releases the shutter without adding a page")

    let empty = try XCTUnwrap(queue.beginCapture(type: .document))
    check(queue.completeCapture(empty, data: Data()) ==
          .missed("The camera didn't take a photo. Retake it before moving the document."), "empty JPEG also prompts a retake")
    let retake = try XCTUnwrap(queue.beginCapture(type: .document))
    check(queue.completeCapture(retake, data: scratchJPEG) == .photo(scratchJPEG), "retake returns its JPEG to save")
    check(!queue.isCapturing, "successful retake releases the shutter")
}

test("document pages share the current group with rising ids and seqs") {
    var q = makeQueue()
    let a = q.addDocument(fileURL: url("a")), b = q.addDocument(fileURL: url("b"))
    check(a.groupId == "g1" && b.groupId == "g1", "both in g1")
    check(a.id == 1 && b.id == 2 && a.seq == 1 && b.seq == 2, "ids and seqs 1,2")
    check(q.documentPageCount(group: "g1") == 2, "two pages")
    check(a.state == .pending, "new page is pending")
}

test("a marker gets its own group and shares the seq and id counters") {
    var q = makeQueue()
    _ = q.addDocument(fileURL: url("a"))
    let m = q.addMarker(fileURL: url("box"), type: .box)
    check(m.groupId == "g2" && m.type == .box, "own group")
    check(m.id == 2 && m.seq == 2, "counters continue")
    check(q.currentGroupId == "g1", "current document group unchanged")
    check(q.documentPageCount(group: "g1") == 1, "marker is not a document page")
}

test("toggleQ3 flips the override on and off") {
    var q = makeQueue()
    let a = q.addDocument(fileURL: url("a"))
    check(q.toggleQ3(a.id)?.quality == "Q3", "on")
    check(q.toggleQ3(a.id)?.quality == nil, "off")
    check(q.toggleQ3(99) == nil, "unknown id")
}

test("toggling Q3 on a delivered page while unpaired keeps it queued through End segment") {
    var q = makeQueue()
    let page = q.addDocument(fileURL: url("a"))
    q.setState(page.id, .uploaded)
    // With no client, the view model persists the toggle but cannot start an upload.
    let changed = q.toggleQ3(page.id)!
    check(changed.quality == "Q3", "the override is set")
    check(q.heartbeatCount == 1, "the heartbeat counts the undelivered override")
    check(CaptureQueue.requiresDeleteConfirmation(changed), "delete asks before losing the override")
    check(q.resumeCandidates.map(\.id) == [page.id], "reconnect will resend the page")
    check(q.autoRetryCandidates.map(\.id) == [page.id], "auto-retry will resend the page")

    q.pendingTagGroupId = page.groupId
    let end = q.endSegment(quality: "Q2", year: 1968, month: 3)!
    check(end.toUpload.map(\.quality) == ["Q3"], "End segment queues the per-page override")
    check(end.confirmed.isEmpty, "End segment cannot remove the page before the resend")
    check(q.readySegment(page.groupId) == nil, "completion must wait for the resend")

    var restored = makeQueue()
    let recovery = restored.restore(q.snapshot(), fileExists: { _ in true })
    check(recovery.dropped.isEmpty, "reopening retains the ended segment's page")
    check(restored.resumeCandidates.map(\.quality) == ["Q3"], "the override survives reopening")
    restored.setState(page.id, .uploaded)
    check(restored.readySegment(page.groupId) != nil, "completion is ready after the resend is confirmed")
}

test("reclassify builds the full replaces chain (SPEC A3) and resets the page to pending") {
    var q = makeQueue()
    let a = q.addDocument(fileURL: url("a"))
    q.setState(a.id, .uploaded)
    _ = q.toggleQ3(a.id)
    let r1 = q.reclassify(a.id, to: .box)!
    check(r1.groupId == "g2" && r1.replacesGroupId == "g1", "G→H carries G")
    check(r1.state == .pending && r1.quality == nil && r1.type == .box, "reset")
    let r2 = q.reclassify(a.id, to: .folder)!
    check(r2.groupId == "g3" && r2.replacesGroupId == "g1,g2", "G→H→I carries G,H")
}

test("needsResend flags report whether they changed") {
    var q = makeQueue()
    let a = q.addDocument(fileURL: url("a"))
    check(q.markNeedsResend(a.id), "first mark changes")
    check(!q.markNeedsResend(a.id), "second mark does not")
    check(q.clearNeedsResend(a.id), "clear changes")
    check(!q.clearNeedsResend(a.id), "second clear does not")
    check(!q.markNeedsResend(99), "unknown id")
}

test("in-flight guards refuse a second concurrent send") {
    var q = makeQueue()
    check(q.beginUpload(1) && !q.beginUpload(1) && q.isUploading(1), "upload guard")
    q.endUpload(1, pairing: q.pairing)
    check(!q.isUploading(1) && q.beginUpload(1), "released")
    check(q.beginSegmentSend("g1") && !q.beginSegmentSend("g1"), "segment guard")
    q.endSegmentSend("g1", pairing: q.pairing)
    check(q.beginSegmentSend("g1"), "segment released")
}

test("endSegment stamps tags, opens a new group, records seqs and splits uploaded from not") {
    var q = makeQueue()
    let a = q.addDocument(fileURL: url("a")), b = q.addDocument(fileURL: url("b"))
    _ = q.addMarker(fileURL: url("box"), type: .box)           // g2, not part of the segment
    let c = q.addDocument(fileURL: url("c"))
    q.setState(a.id, .uploaded)
    _ = q.toggleQ3(c.id)
    check(q.endSegment(quality: "Q1", year: 1968, month: 3) == nil, "no tag sheet open → nil")
    q.pendingTagGroupId = "g1"
    let end = q.endSegment(quality: "Q1", year: 1968, month: 3)!
    check(q.pendingTagGroupId == nil, "tag sheet consumed")
    check(end.group == "g1" && end.pages == 3, "three pages in g1")
    check(q.currentGroupId == "g3", "next segment opened")
    check(end.toUpload.map(\.id) == [b.id, c.id], "non-uploaded pages to send")
    check(end.confirmed.map(\.id) == [a.id], "uploaded page confirmed")
    check(q.item(b.id)?.quality == "Q1" && q.item(b.id)?.year == 1968 && q.item(b.id)?.month == 3, "stamped")
    check(q.item(c.id)?.quality == "Q3", "per-page Q3 kept")
    check(q.endedSegments["g1"] == .init(quality: "Q1", year: 1968, month: 3, seqs: "1,2,4"), "seqs snapshotted (A5)")
}

test("S-195: End segment waits for the delayed shutter before tagging and recording its roster") {
    var q = makeQueue()
    let first = q.addDocument(fileURL: url("first"))
    let request = try XCTUnwrap(q.beginCapture(type: .document))

    check(!q.beginEndSegment(), "End segment waits for the shutter")
    let prematureEnd = q.endSegment(quality: "Q2", year: 1971, month: 4)
    check(q.completeCapture(request, data: scratchJPEG) == .photo(scratchJPEG), "the shutter result is accepted")
    let delayed = q.addDocument(fileURL: url("delayed"))
    check(delayed.groupId == first.groupId, "delayed page belongs to the segment that took it")
    check(prematureEnd == nil, "Apply cannot finalize while a document photo is pending")

    check(q.beginEndSegment(), "End segment opens the tag sheet after the callback")
    check(q.beginCapture(type: .document) == nil, "a new shutter cannot race the open tag sheet")
    let end = q.endSegment(quality: "Q2", year: 1971, month: 4)
    check(end?.pages == 2, "both pages are in the ended segment")
    check(q.endedSegments[first.groupId] == .init(quality: "Q2", year: 1971, month: 4, seqs: "1,2"),
          "the roster includes both photos and the chosen tags")
    check(q.item(delayed.id)?.quality == "Q2", "the delayed page carries the chosen tags")
    let next = try XCTUnwrap(q.beginCapture(type: .document))
    check(q.completeCapture(next, data: scratchJPEG) == .photo(scratchJPEG), "the next document accepts a new shutter")
    check(q.addDocument(fileURL: url("next")).groupId == "g2", "the new page belongs to the next document")
}

test("S-195: Clear keeps a delayed shutter out of the fresh session") {
    var q = makeQueue()
    _ = q.addDocument(fileURL: url("old"))
    let old = try XCTUnwrap(q.beginCapture(type: .document))

    _ = q.clear()
    let next = try XCTUnwrap(q.beginCapture(type: .document))
    check(q.completeCapture(old, data: scratchJPEG) == .stale, "the old callback is rejected before it writes a JPEG")
    check(q.completeCapture(old, data: nil) == .stale, "a cleared request cannot trigger a missed-photo alert")
    check(q.isCapturing && !q.canEndDocumentSegment, "the fresh shutter still owns the capture")
    check(q.items.isEmpty, "the cleared session's callback cannot add a page")
    check(q.completeCapture(next, data: scratchJPEG) == .photo(scratchJPEG), "the fresh callback is accepted")
    let fresh = q.addDocument(fileURL: url("fresh"))
    check(fresh.groupId == "g2" && fresh.seq == 1, "only the new shutter starts the fresh session")
}

test("S-195: End waits for the first document page, but a marker does not block it") {
    var q = makeQueue()
    let request = try XCTUnwrap(q.beginCapture(type: .document))
    check(!q.beginEndSegment() && q.currentGroupId == "g1", "End waits even for the first page")
    _ = q.completeCapture(request, data: nil)
    check(q.items.isEmpty && q.canEndDocumentSegment, "a failed photo leaves the segment available")

    _ = q.addDocument(fileURL: url("page"))
    let marker = try XCTUnwrap(q.beginCapture(type: .box))
    check(q.beginEndSegment(), "a pending marker has its own group")
    check(q.endSegment(quality: nil, year: nil, month: nil)?.pages == 1, "Skip ends the document")
    check(q.completeCapture(marker, data: scratchJPEG) == .photo(scratchJPEG), "ending a document keeps its concurrent marker request")
    check(q.addMarker(fileURL: url("box"), type: marker.type).groupId != q.currentGroupId, "the marker has its own group")
}

test("S-195: recovered review waits if the held group is also the active group") {
    var q = makeQueue()
    let held = CapturedItem(id: 1, fileURL: url("held"), groupId: "g1", seq: 1, type: .document, needsReview: true)
    _ = q.restore(.init(items: [held], seq: 1, nextId: 2, groupId: "g1", pendingTagGroupId: nil),
                  fileExists: { _ in true })
    let request = try XCTUnwrap(q.beginCapture(type: .document))
    check(!q.canReviewRecoveredPhotos && !q.beginReview(), "review waits for the active group's shutter")
    check(q.endSegment(quality: "Q2", year: nil, month: nil) == nil, "Apply cannot finalize that group yet")
    check(q.completeCapture(request, data: scratchJPEG) == .photo(scratchJPEG), "the delayed photo is kept")
    _ = q.addDocument(fileURL: url("delayed"))
    check(q.beginReview(), "review opens after the delayed page is added")
    check(q.endSegment(quality: "Q2", year: nil, month: nil)?.pages == 2, "review applies tags to both pages")
    check(q.endedSegments["g1"]?.seqs == "1,2", "review keeps the complete roster")
}

test("a segment is ready only once every page is uploaded, and leaves on ack") {
    var q = makeQueue()
    let a = q.addDocument(fileURL: url("a")), b = q.addDocument(fileURL: url("b"))
    check(q.readySegment("g1") == nil, "not ended")
    q.pendingTagGroupId = "g1"
    _ = q.endSegment(quality: nil, year: nil, month: nil)
    q.setState(a.id, .uploaded); q.setState(b.id, .failed)
    check(q.readySegment("g1") == nil, "a failed page blocks it")
    q.setState(b.id, .uploading)
    check(q.readySegment("g1") == nil, "an uploading page blocks it")
    q.setState(b.id, .uploaded)
    check(q.readySegment("g1")?.seqs == "1,2", "ready")
    q.acknowledgeSegment("g1")
    check(q.readySegment("g1") == nil && q.endedSegments.isEmpty, "acked")
    check(q.reportableHeartbeatCount == 0, "ordinary completion reports drained")
}

for reclassify in [false, true] {
    let action = reclassify ? "reclassify" : "delete"
    test("S-190: \(action) an undelivered page from an ended segment") {
        var queue = makeQueue()
        let retained = queue.addDocument(fileURL: url("retained"))
        let pending = queue.addDocument(fileURL: url("pending"))
        let group = retained.groupId
        queue.setState(retained.id, .uploaded)
        queue.pendingTagGroupId = group
        _ = queue.endSegment(quality: "Q2", year: 1968, month: 3)
        _ = queue.removeConfirmed(retained)
        check(queue.readySegment(group) == nil, "the never-received page still holds the segment")
        if reclassify {
            _ = queue.reclassify(pending.id, to: .box)
        } else {
            _ = queue.removeDeleted(pending)
        }

        var restored = makeQueue()
        try withScratchStore { store, _ in
            check(store.save(queue.snapshot()), "the edited roster is saved")
            _ = restored.restore(try XCTUnwrap(store.load()), fileExists: { _ in true })
        }
        if reclassify {
            check(restored.readySegment(group) == nil, "an old copy may still be on the Mac until the replacement receipt")
            check(restored.reportableHeartbeatCount == 1, "the moved page still counts until the replacement is received")
            restored.setState(pending.id, .uploaded)
        }
        let tags = try XCTUnwrap(restored.readySegment(group))
        // Feed the phone's actual post-restore deletion marker to the Processor's offline receiver test.
        if !reclassify, let path = ProcessInfo.processInfo.environment["FILERELAY_S190_FIXTURES"] {
            let folder = URL(fileURLWithPath: path).appendingPathComponent(action)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try RelayObjectFormat.encodeSegment(
                token: "S190", epoch: "EP1", group: group, quality: tags.quality,
                year: tags.year.map(String.init), month: tags.month.map(String.init), seqs: tags.seqs
            ).write(to: folder.appendingPathComponent(RelayObjectFormat.segmentName(group: group)))
        }
        check(tags == .init(quality: "Q2", year: 1968, month: 3, seqs: "1"),
              "only the explicitly removed page leaves the persisted roster, even after the received page is pruned")
        check(restored.reportableHeartbeatCount > 0, "withhold zero until the completion marker is published")
        restored.acknowledgeSegment(group)
        check(restored.reportableHeartbeatCount == 0, "report zero after publication")
    }
}

test("S-190: withdrawal keeps other expected pages and discards a fully withdrawn segment") {
    var queue = makeQueue()
    let removed = queue.addDocument(fileURL: url("removed"))
    let expected = queue.addDocument(fileURL: url("expected"))
    queue.pendingTagGroupId = removed.groupId
    _ = queue.endSegment(quality: "Q2", year: nil, month: nil)
    _ = queue.removeDeleted(removed)
    check(queue.endedSegments[removed.groupId]?.seqs == "\(expected.seq)", "the expected page stays in the roster")
    check(queue.readySegment(removed.groupId) == nil, "the expected page still holds the segment")
    _ = queue.removeDeleted(expected)
    check(queue.endedSegments.isEmpty, "a fully withdrawn segment has no completion marker")
    check(queue.reportableHeartbeatCount == 0, "a fully withdrawn segment releases the hold")
}

test("S-226: a page whose photo is gone at relaunch leaves the saved roster") {
    var queue = makeQueue()
    let received = queue.addDocument(fileURL: url("received"))
    let lost = queue.addDocument(fileURL: url("lost"))
    let group = received.groupId
    queue.setState(received.id, .uploaded)
    queue.pendingTagGroupId = group
    _ = queue.endSegment(quality: "Q2", year: 1968, month: 3)
    _ = queue.removeConfirmed(received)
    check(queue.endedSegments[group]?.seqs == "1,2", "the roster names both pages before the relaunch")

    var restored = makeQueue()
    var missing: [CapturedItem] = []
    try withScratchStore { store, _ in
        check(store.save(queue.snapshot()), "the roster is saved")
        missing = restored.restore(try XCTUnwrap(store.load()), fileExists: { $0.id != lost.id }).missing
    }
    check(missing.map(\.id) == [lost.id], "the lost page is reported")
    let tags = try XCTUnwrap(restored.readySegment(group))
    // Feed the phone's post-restore marker to the Processor's offline receiver test.
    if let path = ProcessInfo.processInfo.environment["FILERELAY_S190_FIXTURES"] {
        let folder = URL(fileURLWithPath: path).appendingPathComponent("s226-missing")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try RelayObjectFormat.encodeSegment(
            token: "S190", epoch: "EP1", group: group, quality: tags.quality,
            year: tags.year.map(String.init), month: tags.month.map(String.init), seqs: tags.seqs
        ).write(to: folder.appendingPathComponent(RelayObjectFormat.segmentName(group: group)))
    }
    check(tags == .init(quality: "Q2", year: 1968, month: 3, seqs: "1"),
          "the Mac is not asked to wait for a page that can never arrive: \(tags)")
    check(restored.snapshot().endedSegments?.first?.seqs == "1", "the amended roster is what the next save writes")
}

test("S-226: a lost page the Mac already received, or a lost last page, keeps the rules of delete") {
    var queue = makeQueue()
    let received = queue.addDocument(fileURL: url("received"))
    let stale = queue.addDocument(fileURL: url("stale"))
    queue.setState(received.id, .uploaded)
    queue.setState(stale.id, .uploaded)
    queue.pendingTagGroupId = received.groupId
    _ = queue.endSegment(quality: nil, year: 1970, month: nil)
    var snap = queue.snapshot()
    // A resend pending on a received page: the Mac holds it, so it stays in the roster.
    snap.items = snap.items.map { var item = $0; if item.id == stale.id { item.needsResend = true }; return item }
    var restored = makeQueue()
    _ = restored.restore(snap, fileExists: { $0.id != stale.id })
    check(restored.endedSegments[received.groupId]?.seqs == "1,2", "a received page stays: \(String(describing: restored.endedSegments[received.groupId]))")

    var only = makeQueue()
    let page = only.addDocument(fileURL: url("only"))
    only.pendingTagGroupId = page.groupId
    _ = only.endSegment(quality: "Q1", year: nil, month: nil)
    var emptied = makeQueue()
    _ = emptied.restore(only.snapshot(), fileExists: { _ in false })
    check(emptied.endedSegments.isEmpty, "a segment whose every page is lost has no completion marker")
    check(emptied.reportableHeartbeatCount == 0, "and holds nothing")
}

test("S-286: restoreMissingWarning distinguishes confirmed metadata resends, unconfirmed transfers, and never-sent pages") {
    func item(_ id: Int64, state: UploadState, needsResend: Bool? = nil) -> CapturedItem {
        CapturedItem(id: id, fileURL: url("m\(id)"), groupId: "gdoc", seq: Int(id), type: .document,
                     state: state, needsResend: needsResend)
    }
    check(CaptureQueue.restoreMissingWarning(for: []) == nil, "empty list raises no warning")
    check(CaptureQueue.restoreMissingWarning(for: [item(1, state: .uploaded)]) == nil,
          "already-uploaded photo without resend raises no warning")

    let metadataPlural = CaptureQueue.restoreMissingWarning(for: [
        item(1, state: .uploaded, needsResend: true),
        item(2, state: .uploaded, needsResend: true)
    ])
    check(metadataPlural == "2 photos from the last session already reached the Mac, but their local files are gone so their updated metadata could not be resent. Review their tags on the Mac; no retake is needed.",
          "plural confirmed metadata-only warning: \(String(describing: metadataPlural))")

    let unconfirmedSingle = CaptureQueue.restoreMissingWarning(for: [item(3, state: .uploading)])
    check(unconfirmedSingle == "1 photo from the last session is no longer on this phone, and receipt on the Mac could not be confirmed. Check the Mac before retaking it.",
          "singular unconfirmed warning: \(String(describing: unconfirmedSingle))")

    let neverSentPlural = CaptureQueue.restoreMissingWarning(for: [
        item(4, state: .pending),
        item(5, state: .pending)
    ])
    check(neverSentPlural == "2 photos from the last session are no longer on this phone and never reached the Mac. Retake them if the document is still at hand.",
          "plural never-sent warning: \(String(describing: neverSentPlural))")
}

test("removeConfirmed keeps the open segment's pages and checks identity and state") {
    var q = makeQueue()
    let a = q.addDocument(fileURL: url("a"))
    let m = q.addMarker(fileURL: url("box"), type: .box)
    check(q.removeConfirmed(m) == nil, "marker not yet uploaded stays")
    q.setState(m.id, .uploaded); q.setState(a.id, .uploaded)
    check(q.removeConfirmed(a) == nil, "uploaded page of the open segment stays")
    let stale = CapturedItem(id: m.id, fileURL: url("other"), groupId: m.groupId, seq: m.seq, type: .box)
    check(q.removeConfirmed(stale) == nil, "same id, different file → not removed")
    check(q.removeConfirmed(m)?.id == m.id, "confirmed marker leaves")
    check(q.beginEndSegment(), "the group can end")
    _ = q.endSegment(quality: nil, year: nil, month: nil)
    check(q.removeConfirmed(a)?.id == a.id, "page leaves once its segment is no longer current")
    check(q.items.isEmpty, "empty")
}

test("counts and filters by state") {
    var q = makeQueue()
    let ids = (0..<4).map { q.addDocument(fileURL: url("p\($0)")).id }
    q.setState(ids[1], .uploading); q.setState(ids[2], .uploaded); q.setState(ids[3], .failed)
    check(q.resumeCandidates.map(\.id) == [ids[0], ids[1], ids[3]], "resume = not uploaded")
    check(q.autoRetryCandidates.map(\.id) == [ids[0], ids[3]], "auto-retry = pending + failed")
    check(q.failedItems.map(\.id) == [ids[3]], "failed")
    check(q.uploadSummary == "2 queued · 1 failed", "summary")
    check(q.heartbeatCount == 3, "heartbeat = every page not confirmed, failed included")
}

test("a failed page keeps the Mac waiting: the heartbeat reaches 0 only when all are confirmed") {
    var q = makeQueue()
    let a = q.addDocument(fileURL: url("a")), b = q.addDocument(fileURL: url("b"))
    q.setState(a.id, .uploaded); q.setState(b.id, .failed)
    check(q.heartbeatCount == 1, "the failed page still counts, since auto-retry will send it")
    check(q.autoRetryCandidates.map(\.id) == [b.id], "and auto-retry does send it")
    q.setState(b.id, .uploaded)
    check(q.heartbeatCount == 0, "drained")
}

for (route, usesCloud) in [("Wi-Fi", false), ("Cable", false), ("Cloud", true)] {
    test("S-189: \(route) keeps Finish waiting for the delayed End segment handoff") {
        var queue = makeQueue()
        let page = queue.addDocument(fileURL: url("last-page"))
        let group = page.groupId
        queue.setState(page.id, .uploading)
        // The Mac receives a positive report and the operator presses Finish.
        var macPending: Int? = queue.reportableHeartbeatCount
        var lastReportAt = 0
        check(macPending == 1, "Finish starts with one outstanding photo")

        queue.pendingTagGroupId = group
        _ = queue.endSegment(quality: "Q2", year: 1968, month: 3)
        check(queue.readySegment(group) == nil, "the last photo must arrive first")
        queue.setState(page.id, .uploaded)
        _ = queue.removeConfirmed(page)
        let tags = try XCTUnwrap(queue.readySegment(group))
        check(queue.heartbeatCount == 0, "the last photo receipt drained the photo queue")

        // Hold the completion request while status calls still work. Drive holds persist,
        // but the Mac expires a direct positive report after 20 seconds without a refresh.
        let generation = queue.generation, pairing = queue.pairing
        check(queue.beginSegmentSend(group), "start End segment")
        for elapsed in [1, 8, 16, 24] {
            let report: Int? = queue.reportableHeartbeatCount
            if let report {
                macPending = report
                lastReportAt = elapsed
            }
        }
        let finishStillWaiting = (macPending ?? 0) > 0 && (usesCloud || 24 - lastReportAt < 20)
        check(finishStillWaiting, "Finish must not force-complete an untagged group after the last photo receipt")

        check(queue.ackForReply(ok: false, generation: generation, pairing: pairing) == .retry,
              "a failed handoff leaves the segment queued for retry")
        _ = queue.finishSegmentSend(group, generation: generation, pairing: pairing)
        check(queue.reportableHeartbeatCount != 0, "a failure must not release Finish")
        check(queue.beginSegmentSend(group), "retry End segment")
        if usesCloud {
            // Cloud hands off by publishing the marker. Direct routes wait for the Mac's reply.
            let marker = RelayObjectFormat.encodeSegment(
                token: "S189", epoch: "EP1", group: group, quality: tags.quality,
                year: tags.year.map(String.init), month: tags.month.map(String.init), seqs: tags.seqs
            )
            let fields = try XCTUnwrap(RelayObjectFormat.parse(marker))
            check(fields["quality"] == "Q2" && fields["year"] == "1968" && fields["month"] == "3",
                  "the published marker carries the tag card's quality and date")
        } else {
            check(tags.quality == "Q2" && tags.year == 1968 && tags.month == 3,
                  "the acknowledged request carries the tag card's quality and date")
        }
        check(queue.ackForReply(ok: true, generation: generation, pairing: pairing) == .confirm,
              "the segment handoff succeeded")
        queue.acknowledgeSegment(group)
        check(queue.reportableHeartbeatCount == 0, "Finish can advance after the final tags are handed off")
    }
}

test("a page with a resend pending counts, and is resent by auto-retry and resume") {
    var q = makeQueue()
    let a = q.addDocument(fileURL: url("a")), b = q.addDocument(fileURL: url("b"))
    q.setState(a.id, .uploaded); q.setState(b.id, .uploaded)
    _ = q.markNeedsResend(a.id)                  // the Mac holds a's stale fields
    check(q.heartbeatCount == 1, "the Mac must still receive a's current fields")
    check(q.autoRetryCandidates.map(\.id) == [a.id], "auto-retry resends it")
    check(q.resumeCandidates.map(\.id) == [a.id], "a reconnect resends it")
}

test("a confirmed send with a resend pending goes straight back to pending") {
    var q = makeQueue()
    let a = q.addDocument(fileURL: url("a"))
    q.setState(a.id, .uploading)
    _ = q.markNeedsResend(a.id)                  // a Q3 toggle while the upload ran
    let next = q.prepareDeferredResend(a.id)
    check(next?.state == .pending && next?.needsResend == nil, "pending, marker folded in")
    check(q.heartbeatCount == 1, "never counted as delivered in between")
    check(q.prepareDeferredResend(99) == nil, "unknown id")
}

test("a crash between the confirmed send and the resend keeps the change (W40.i-fix-ios-resend-window)") {
    var q = makeQueue()
    let a = q.addMarker(fileURL: url("a"), type: .box)   // a marker: an uploaded one is pruned on restore
    q.setState(a.id, .uploading)
    _ = q.markNeedsResend(a.id)                          // reclassified while the upload ran
    _ = q.prepareDeferredResend(a.id)                    // the Mac confirmed the stale bytes
    let saved = q.snapshot()                             // persisted; the app dies before the re-enqueue
    check(saved.items.first { $0.id == a.id }?.state == .pending, "saved as pending, never as uploaded")
    var r = makeQueue()
    let res = r.restore(saved, fileExists: { _ in true })
    check(res.dropped.isEmpty, "not dropped as confirmed")
    check(r.resumeCandidates.map(\.id) == [a.id], "the next launch sends the current fields")
}

test("the heartbeat mailbox runs one writer and sends only the newest waiting report") {
    var m = HeartbeatMailbox<Int>()
    check(m.offer(3), "first offer starts the writer")
    check(!m.offer(2) && !m.offer(0), "later offers join the running writer")
    check(m.take() == 0, "the writer sends only the newest, so the older 3 and 2 never land after it")
    check(!m.offer(1), "an offer while the 0 is on the wire waits for the same writer")
    check(m.take() == 1, "and goes out after it, in order")
    check(m.take() == nil && !m.writerRunning, "nothing waiting ends the writer")
    check(m.offer(4) && m.take() == 4, "the next offer starts a new writer")
}

test("clear empties the session, restarts seqs and never reuses an id") {
    var q = makeQueue()
    let a = q.addDocument(fileURL: url("a")), b = q.addDocument(fileURL: url("b"))
    _ = q.beginUpload(a.id)
    q.pendingTagGroupId = "g1"
    _ = q.endSegment(quality: nil, year: nil, month: nil)
    _ = q.beginSegmentSend("g1")
    let removed = q.clear()
    check(removed.map(\.id) == [a.id, b.id], "every item returned for file deletion")
    check(q.items.isEmpty && q.endedSegments.isEmpty && q.inFlightUploads.isEmpty && q.inFlightSegments.isEmpty, "empty")
    check(q.pendingTagGroupId == nil && q.currentGroupId == "g3", "fresh group")
    let c = q.addDocument(fileURL: url("c"))
    check(c.id == 3, "ids carry on after Clear: an old upload's id can never name a new photo")
    check(c.seq == 1, "seqs restart: the new session's groups are fresh, so (group, seq) stays unique")
}

test("a reply to an upload Clear outlived does not touch the new session") {
    var q = makeQueue()
    let old = q.addDocument(fileURL: url("old"))
    let started = q.generation               // what enqueueUpload captures before the network call
    check(q.beginUpload(old.id), "upload begins")
    _ = q.clear()
    check(!q.isCurrent(started), "Clear moves the generation on")
    let fresh = q.addDocument(fileURL: url("fresh"))
    check(fresh.id != old.id, "the new photo has a new id")
    // The late reply: the view model records nothing when ackForReply is nil.
    check(q.ackForReply(ok: true, generation: started, pairing: q.pairing) == nil, "Clear outlived it: record nothing")
    check(q.item(fresh.id)?.state == .pending, "the new photo is still pending, so it is still sent")
    // Even without the generation check, the old id names nothing now.
    check(!q.setState(old.id, .uploaded), "the old id matches no item")
    check(q.item(fresh.id)?.state == .pending, "still pending")
    check(q.finishUpload(old.id, generation: started, pairing: q.pairing) == .init(released: false, requeued: false),
          "the old task's defer touches nothing")
    check(q.beginUpload(fresh.id), "the new photo can upload")
    check(q.isCurrent(q.generation), "a send started now is current")
}

test("ids stay unique across Clear and a restored session") {
    var q = makeQueue()
    _ = q.addDocument(fileURL: url("a")); _ = q.addDocument(fileURL: url("b"))
    _ = q.clear()
    let c = q.addDocument(fileURL: url("c"))
    var r = makeQueue()
    _ = r.restore(q.snapshot()) { _ in true }
    check(c.id == 3, "Clear kept the counter running")
    check(r.addDocument(fileURL: url("d")).id == 4, "the snapshot carries the id counter past Clear")
}

test("snapshot round-trips through SessionStore and restore drops confirmed items except the open segment's") {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cq-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = SessionStore(url: dir.appendingPathComponent("capture-session.json"), photoDirectory: url("x").deletingLastPathComponent())

    var q = makeQueue()
    let old = q.addDocument(fileURL: url("old"))                // g1, ended + uploaded → dropped
    q.setState(old.id, .uploaded)
    q.pendingTagGroupId = "g1"
    _ = q.endSegment(quality: "Q2", year: 1970, month: nil)    // current → g2
    let m = q.addMarker(fileURL: url("box"), type: .box)       // g3, uploaded → dropped
    q.setState(m.id, .uploaded)
    let f = q.addMarker(fileURL: url("folder"), type: .folder) // g4, failed → kept
    q.setState(f.id, .failed)
    let open = q.addDocument(fileURL: url("open"))             // g2, uploaded but open segment → kept
    q.setState(open.id, .uploaded)
    let pend = q.addDocument(fileURL: url("pend"))             // g2, pending → kept
    check(store.save(q.snapshot()), "saved")

    var r = makeQueue()
    let dropped = r.restore(try XCTUnwrap(store.load()), fileExists: { _ in true }).dropped
    check(Set(dropped.map(\.id)) == [old.id, m.id], "confirmed items outside the open segment dropped")
    check(r.items.map(\.id) == [f.id, open.id, pend.id], "kept in order")
    check(r.currentGroupId == "g2" && r.pendingTagGroupId == nil, "open segment restored, no tag sheet")
    check(r.nextId == q.nextId && r.seqCounter == q.seqCounter, "counters restored")
    check(r.endedSegments["g1"] == .init(quality: "Q2", year: 1970, month: nil, seqs: "1"), "ended segment restored")
    check(r.addDocument(fileURL: url("next")).id == pend.id + 1, "ids continue")
}

test("restore re-opens the tag sheet only for a group that still has document pages") {
    var q = makeQueue()
    let a = q.addDocument(fileURL: url("a"))
    q.setState(a.id, .uploaded)
    q.pendingTagGroupId = "g1"
    var r = makeQueue()
    _ = r.restore(q.snapshot(), fileExists: { _ in true })
    check(r.pendingTagGroupId == "g1" && r.currentGroupId == "g1", "mid-tagging → sheet re-opens")

    var s = q.snapshot()
    s.pendingTagGroupId = "gone"
    var r2 = makeQueue()
    _ = r2.restore(s, fileExists: { _ in true })
    check(r2.pendingTagGroupId == nil && r2.currentGroupId == "g1", "no pages in that group → no sheet")
}

// W40.i-fix-ios-photo-storage: photos are restored by file NAME against the photo directory, a missing file is
// skipped and reported, and a pending resend survives an uploaded state.

/// A scratch session store with its own photo directory, removed when `body` returns.
func withScratchStore(_ body: (SessionStore, URL) throws -> Void) throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("cq-\(UUID().uuidString)")
    let photos = root.appendingPathComponent("capture", isDirectory: true)
    try FileManager.default.createDirectory(at: photos, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    try body(SessionStore(url: root.appendingPathComponent("capture-session.json"), photoDirectory: photos), photos)
}

test("the session file stores file names only, never an absolute path") {
    try withScratchStore { store, photos in
        var q = makeQueue()
        _ = q.addDocument(fileURL: photos.appendingPathComponent("img_A.jpg"))
        check(store.save(q.snapshot()), "saved")
        let json = try String(contentsOf: photos.deletingLastPathComponent().appendingPathComponent("capture-session.json"), encoding: .utf8)
        check(json.contains("\"fileName\":\"img_A.jpg\""), "name stored")
        check(!json.contains(photos.path.replacingOccurrences(of: "/", with: "\\/")) && !json.contains(photos.path),
              "no directory in the file")
    }
}

test("S-224: a clear the folder refuses says so and keeps the stale flag with the old file") {
    try withScratchStore { store, photos in
        var q = makeQueue()
        _ = q.addDocument(fileURL: photos.appendingPathComponent("img_A.jpg"))
        let root = photos.deletingLastPathComponent()
        let file = root.appendingPathComponent("capture-session.json")
        let marker = root.appendingPathComponent("capture-session.stale")
        check(store.save(q.snapshot()), "saved")
        FileManager.default.createFile(atPath: marker.path, contents: nil)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: root.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path) }
        check(!store.clear(), "a file that is still there was not cleared")
        check(FileManager.default.fileExists(atPath: file.path), "the old file is still there")
        check(store.manifestIsStale(), "the stale flag stays with it")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path)
        check(store.clear(), "a writable folder clears")
        check(!FileManager.default.fileExists(atPath: file.path) && !store.manifestIsStale(), "file and flag gone")
    }
}

test("a photo saved under one container path restores under the new one (reinstall)") {
    try withScratchStore { oldStore, oldPhotos in
        var q = makeQueue()
        _ = q.addDocument(fileURL: oldPhotos.appendingPathComponent("img_A.jpg"))
        check(oldStore.save(q.snapshot()), "saved")
        // Same session file, but the container moved: the photo directory is now somewhere else.
        let moved = FileManager.default.temporaryDirectory.appendingPathComponent("cq-moved-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: moved, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: moved) }
        try Data([0xFF, 0xD8]).write(to: moved.appendingPathComponent("img_A.jpg"))
        let newStore = SessionStore(url: oldPhotos.deletingLastPathComponent().appendingPathComponent("capture-session.json"),
                                    photoDirectory: moved)
        let snap = try XCTUnwrap(newStore.load())
        check(snap.items.first?.fileURL.standardizedFileURL == moved.appendingPathComponent("img_A.jpg").standardizedFileURL,
              "resolved against the new directory")
        var r = makeQueue()
        let res = r.restore(snap) { FileManager.default.fileExists(atPath: $0.fileURL.path) }
        check(r.items.count == 1 && res.missing.isEmpty, "found and kept")
    }
}

test("restore skips and reports a photo whose file is gone") {
    try withScratchStore { store, photos in
        var q = makeQueue()
        let here = q.addDocument(fileURL: photos.appendingPathComponent("img_here.jpg"))
        let gone = q.addMarker(fileURL: photos.appendingPathComponent("img_gone.jpg"), type: .box)
        try Data([0xFF, 0xD8]).write(to: here.fileURL)
        check(store.save(q.snapshot()), "saved")
        var r = makeQueue()
        let res = r.restore(try XCTUnwrap(store.load())) { FileManager.default.fileExists(atPath: $0.fileURL.path) }
        check(r.items.map(\.id) == [here.id], "only the photo on disk is restored")
        check(res.missing.map(\.id) == [gone.id], "the missing one is reported")
        check(res.dropped.isEmpty, "a missing photo is not reported as confirmed")
        check(r.nextId == q.nextId && r.seqCounter == q.seqCounter, "counters still restored, so no id or seq is reused")
    }
}

test("a page whose resend is pending is kept as pending, not pruned as uploaded") {
    var q = makeQueue()
    let a = q.addMarker(fileURL: url("a"), type: .box)   // a marker: an uploaded one is normally pruned
    q.setState(a.id, .uploaded)
    _ = q.markNeedsResend(a.id)                          // the app stopped between "uploaded" and the resend
    let b = q.addMarker(fileURL: url("b"), type: .folder)
    q.setState(b.id, .uploaded)
    var r = makeQueue()
    let res = r.restore(q.snapshot(), fileExists: { _ in true })
    check(r.item(a.id)?.state == .pending, "resend page restored as pending")
    check(r.item(a.id)?.needsResend != true, "the marker is consumed: the pending send carries the current fields")
    check(r.resumeCandidates.map(\.id) == [a.id], "resume re-sends it")
    check(res.dropped.map(\.id) == [b.id], "a plain uploaded marker is still pruned")
}

test("a session file naming a path rather than a file name is rejected") {
    try withScratchStore { store, photos in
        let file = photos.deletingLastPathComponent().appendingPathComponent("capture-session.json")
        for bad in ["../escape.jpg", "/abs/img.jpg", "", ".."] {
            let json = #"{"items":[{"id":1,"fileName":"\#(bad)","groupId":"g1","seq":1,"type":"document","state":"pending"}],"seq":1,"nextId":2}"#
            try json.write(to: file, atomically: true, encoding: .utf8)
            check(store.load() == nil, "rejected: \(bad)")
        }
        let good = #"{"items":[{"id":1,"fileName":"img_A.jpg","groupId":"g1","seq":1,"type":"document","state":"pending"}],"seq":1,"nextId":2}"#
        try good.write(to: file, atomically: true, encoding: .utf8)
        check(store.load()?.items.first?.fileURL.lastPathComponent == "img_A.jpg", "a bare name loads")
    }
}

struct Missing: Error {}
func XCTUnwrap<T>(_ v: T?) throws -> T { guard let v else { throw Missing() }; return v }


// W40.i-fix-ios-pairing-generation: Android's W23.m1 (CapturePairingGenerationTest), ported.

test("a success reported by a Mac the phone has unpaired from is never a confirmation") {
    check(CaptureQueue.sendAck(ok: true, pairingIsCurrent: true) == .confirm, "current, ok → confirm")
    check(CaptureQueue.sendAck(ok: false, pairingIsCurrent: true) == .retry, "current, failed → retry")
    check(CaptureQueue.sendAck(ok: true, pairingIsCurrent: false) == .requeueStale, "the misroute → requeue")
    check(CaptureQueue.sendAck(ok: false, pairingIsCurrent: false) == .requeueStale, "stale, failed → requeue")
}

test("rotating the pairing invalidates every send stamped before it") {
    var q = makeQueue()
    let before = q.pairing
    check(q.isCurrentPairing(before), "current at first")
    q.rotatePairing()
    let after = q.pairing
    check(!q.isCurrentPairing(before) && q.isCurrentPairing(after), "re-pair retires the old stamp")
    q.rotatePairing()                        // unpair, then pair again
    check(!q.isCurrentPairing(before) && !q.isCurrentPairing(after), "both stale")
    check(q.isCurrent(q.generation), "a re-pair is not a Clear")
}

test("only one send per page is outstanding across a re-pair, and a retired one frees only its own claim") {
    var q = makeQueue()
    let old = q.pairing
    check(q.beginUpload(1), "the old Mac's send claims page 1")
    q.rotatePairing()
    check(!q.beginUpload(1), "the new Mac can't send it while the old send still holds the photo")
    check(q.endUpload(1, pairing: old), "the retired send releases its own claim as it unwinds")
    check(q.beginUpload(1), "now the new Mac's send claims it")
    check(!q.endUpload(1, pairing: old), "a second release from the retired send frees nothing")
    check(q.isUploading(1), "the current send keeps its guard")
    check(q.endUpload(1, pairing: q.pairing) && !q.isUploading(1), "the current send releases it")
    let seg = q.pairing
    check(q.beginSegmentSend("g1"), "segment claim")
    q.rotatePairing()
    check(!q.beginSegmentSend("g1"), "segment refused while the retired send runs")
    check(!q.endSegmentSend("g1", pairing: q.pairing), "the current pairing did not make that claim")
    check(q.endSegmentSend("g1", pairing: seg) && q.beginSegmentSend("g1"), "released by its owner, then reclaimed")
}

test("the old Mac's reply cannot mark a page delivered, and the page goes back in the queue") {
    var q = makeQueue()
    let page = q.addDocument(fileURL: url("p"))
    _ = q.addDocument(fileURL: url("next"))
    // enqueueUpload under the old pairing:
    let gen = q.generation, stamp = q.pairing
    check(q.beginUpload(page.id), "send begins")
    q.setState(page.id, .uploading)
    q.rotatePairing()                        // the operator re-pairs while it is on the wire
    // The old Mac answers ok; the view model returns at once on requeueStale, before any state change.
    check(q.ackForReply(ok: true, generation: gen, pairing: stamp) == .requeueStale, "the misroute is not a confirm")
    check(q.ackForReply(ok: false, generation: gen, pairing: stamp) == .requeueStale, "nor is a stale failure a retry")
    check(!q.beginUpload(page.id), "the new Mac's resume is refused while the old send holds the photo")
    // The task's defer:
    check(q.finishUpload(page.id, generation: gen, pairing: stamp) == .init(released: true, requeued: true),
          "it releases its claim and requeues the page")
    check(q.item(page.id)?.state == .pending, "pending again, never uploaded")
    check(q.autoRetryCandidates.contains { $0.id == page.id }, "auto-retry sends it to the new Mac")
    check(q.heartbeatCount == 2, "the new Mac counts it")
    // The new pairing now delivers it for real.
    let now = q.pairing
    check(q.beginUpload(page.id), "new send begins")
    check(q.ackForReply(ok: true, generation: gen, pairing: now) == .confirm, "only the current Mac's reply confirms")
    check(q.ackForReply(ok: false, generation: gen, pairing: now) == .retry, "a current failure is a retry")
    check(q.finishUpload(page.id, generation: gen, pairing: stamp) == .init(released: false, requeued: false),
          "a second unwind from the old pairing frees nothing")
    check(q.isUploading(page.id), "the current send keeps its guard")
    check(q.finishUpload(page.id, generation: gen, pairing: now) == .init(released: true, requeued: false),
          "the current send's end releases and does not requeue")
}

test("unpair without re-pair: the page waits as pending for the next pairing") {
    var q = makeQueue()
    let page = q.addDocument(fileURL: url("p"))
    let gen = q.generation, stamp = q.pairing
    _ = q.beginUpload(page.id); q.setState(page.id, .uploading)
    q.rotatePairing()                        // disconnect(): cancelled, the send fails
    check(q.ackForReply(ok: false, generation: gen, pairing: stamp) == .requeueStale, "stale")
    check(q.finishUpload(page.id, generation: gen, pairing: stamp).requeued, "requeued")
    check(q.resumeCandidates.map(\.id) == [page.id] && !q.isUploading(page.id), "the next pairing's resume sends it")
}

test("Clear during a stale send: the defer touches nothing in the new session") {
    var q = makeQueue()
    let page = q.addDocument(fileURL: url("p"))
    let gen = q.generation, stamp = q.pairing
    _ = q.beginUpload(page.id)
    q.rotatePairing()
    _ = q.clear()
    let fresh = q.addDocument(fileURL: url("fresh"))
    check(q.ackForReply(ok: true, generation: gen, pairing: stamp) == nil, "Clear outranks the pairing")
    check(q.finishUpload(page.id, generation: gen, pairing: stamp) == .init(released: false, requeued: false), "no-op")
    check(q.item(fresh.id)?.state == .pending && q.beginUpload(fresh.id), "the new photo is untouched and can send")
}

test("a stale send folds a deferred resend into the requeue") {
    var q = makeQueue()
    let page = q.addDocument(fileURL: url("p"))
    q.setState(page.id, .uploading)
    _ = q.markNeedsResend(page.id)           // a Q3 toggle while the old send ran
    check(q.requeueAfterStaleSend(page.id), "changed")
    check(q.item(page.id)?.state == .pending && q.item(page.id)?.needsResend == nil, "pending, marker folded in")
    check(!q.requeueAfterStaleSend(page.id), "already pending → no change")
    check(!q.requeueAfterStaleSend(99), "unknown id")
}

test("a segment acked by the old Mac stays ended for the new one") {
    var q = makeQueue()
    let a = q.addDocument(fileURL: url("a"))
    q.pendingTagGroupId = "g1"
    _ = q.endSegment(quality: "Q1", year: nil, month: nil)
    q.setState(a.id, .uploaded)
    let gen = q.generation, stamp = q.pairing
    check(q.readySegment("g1") != nil && q.beginSegmentSend("g1"), "signal sent")
    q.rotatePairing()
    check(q.ackForReply(ok: true, generation: gen, pairing: stamp) != .confirm, "the old Mac's ack does not confirm")
    check(q.endedSegments["g1"] != nil, "the new Mac never heard of it: still ended")
    check(!q.beginSegmentSend("g1"), "no second send while the retired one runs")
    check(q.finishSegmentSend("g1", generation: gen, pairing: stamp) == .init(released: true, requeued: true),
          "the retired send releases its claim and asks for a resend")
    let now = q.pairing
    check(q.readySegment("g1") != nil && q.beginSegmentSend("g1"), "it can be sent to the new Mac")
    check(q.ackForReply(ok: true, generation: gen, pairing: now) == .confirm, "the new Mac's ack confirms")
    check(q.finishSegmentSend("g1", generation: gen, pairing: now) == .init(released: true, requeued: false), "done")
}

// W40.i-fix-ios-session-durability: Android's W23.m8 (SessionStoreTest, CaptureOrphanAdoptionTest,
// CaptureRecoverySequenceTest), ported.

/// A scratch store whose writes go through `publish`, so a test can fail one the way a full volume does.
func withScratchStore(publish: @escaping (Data, URL) -> Bool, _ body: (SessionStore, URL, URL) throws -> Void) throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("cq-\(UUID().uuidString)")
    let photos = root.appendingPathComponent("capture", isDirectory: true)
    try FileManager.default.createDirectory(at: photos, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let file = root.appendingPathComponent("capture-session.json")
    try body(SessionStore(url: file, photoDirectory: photos, publish: publish), photos, root)
}

test("save reports a failed write, and the stale flag outlives the process that raised it") {
    var fail = false
    try withScratchStore(publish: { fail ? false : SessionStore.replaceDurably($0, $1) }) { store, photos, root in
        var q = makeQueue()
        _ = q.addDocument(fileURL: photos.appendingPathComponent("img_A.jpg"))
        check(store.save(q.snapshot()), "a write that lands reports true")
        check(!store.manifestIsStale(), "and leaves no stale flag")
        fail = true
        _ = q.addMarker(fileURL: photos.appendingPathComponent("img_B.jpg"), type: .box)
        check(!store.save(q.snapshot()), "a write that fails reports false")
        check(store.manifestIsStale(), "and leaves the flag")
        let restarted = SessionStore(url: root.appendingPathComponent("capture-session.json"), photoDirectory: photos)
        check(restarted.manifestIsStale(), "a new process sees the flag")
        check(restarted.load()?.items.count == 1, "the file still holds the older snapshot")
        check(restarted.save(q.snapshot()) && !restarted.manifestIsStale(), "the next write that lands clears it")
        check(restarted.load()?.items.count == 2, "and holds the new snapshot")
        _ = store.save(q.snapshot())                                 // fails again: flag raised
        store.clear()
        check(!store.manifestIsStale() && store.load() == nil, "clear removes the file and the flag")
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: root.path).filter { $0.hasSuffix(".tmp") }
        check(leftovers.isEmpty, "no temporary files left behind")
    }
}

test("a session file that can't be read is set aside, never overwritten") {
    try withScratchStore { store, photos in
        let file = photos.deletingLastPathComponent().appendingPathComponent("capture-session.json")
        let garbage = Data("{\"items\":[{\"id\":1,".utf8)          // a truncated write
        try garbage.write(to: file)
        let loaded = store.loadSession()
        check(loaded.snapshot == nil && loaded.unreadable, "reported unreadable, not as no session")
        let aside = try XCTUnwrap(loaded.setAside)
        check((try? Data(contentsOf: aside)) == garbage, "the bytes survive under a new name")
        check(aside.lastPathComponent.hasPrefix("capture-session.unreadable-"), "named for what it is")
        var q = makeQueue()
        _ = q.addDocument(fileURL: photos.appendingPathComponent("img_A.jpg"))
        check(store.save(q.snapshot()), "the next save writes a fresh file")
        check((try? Data(contentsOf: aside)) == garbage, "and leaves the set-aside one alone")
        let fresh = store.loadSession()
        check(fresh.snapshot != nil && !fresh.unreadable, "the fresh file reads")
    }
    try withScratchStore { store, _ in
        let none = store.loadSession()
        check(none.snapshot == nil && !none.unreadable && none.setAside == nil, "no file is simply no session")
    }
}

test("an unlisted photo is adopted into a recovery segment that sends, against a trustworthy session") {
    var q = makeQueue()
    let a = q.addDocument(fileURL: url("img_a"))                 // g1, listed
    let adopted = q.adoptOrphans([url("img_c"), url("img_a"), url("img_b"), url("img_dropped")],
                                 known: ["img_dropped.jpg"], manifestStale: false)
    check(adopted.map { $0.fileURL.lastPathComponent } == ["img_b.jpg", "img_c.jpg"], "unlisted only, in name order")
    check(adopted.allSatisfy { $0.groupId == "g2" && $0.type == .document }, "one new document group")
    check(adopted.map(\.id) == [a.id + 1, a.id + 2] && adopted.map(\.seq) == [2, 3], "ids and seqs continue")
    check(q.currentGroupId == "g1", "the open segment stays open")
    check(adopted.allSatisfy(CaptureQueue.isSendable), "sendable")
    check(Set(q.resumeCandidates.map(\.id)) == Set([a.id] + adopted.map(\.id)), "resume sends them")
    check(q.heldForReviewCount == 0 && !q.uploadSummary.contains("held"), "nothing held")
    check(q.adoptOrphans([url("img_a"), url("img_b")], manifestStale: false).isEmpty, "adopting twice adopts nothing")
}

test("against a stale session the adopted pages are held: counted, kept, never sent") {
    var q = makeQueue()
    let a = q.addDocument(fileURL: url("img_a"))
    let held = q.adoptOrphans([url("img_x"), url("img_y")], manifestStale: true)
    check(held.allSatisfy { $0.needsReview == true && !CaptureQueue.isSendable($0) }, "held")
    check(q.resumeCandidates.map(\.id) == [a.id], "resume skips them")
    check(q.autoRetryCandidates.map(\.id) == [a.id], "auto-retry skips them")
    check(q.heartbeatCount == 3, "the heartbeat still counts them, so the Mac can't finish without them")
    check(q.heldForReviewCount == 2 && q.heldReviewGroupId == "g2", "two held in g2")
    check(q.uploadSummary == "1 queued · 2 held", "the summary says held, not queued: \(q.uploadSummary)")
}

test("the hold survives a further kill") {
    try withScratchStore { store, photos in
        var q = makeQueue()
        _ = q.adoptOrphans([photos.appendingPathComponent("img_x.jpg")], manifestStale: true)
        check(store.save(q.snapshot()), "saved")
        var r = makeQueue()
        _ = r.restore(try XCTUnwrap(store.load()), fileExists: { _ in true })
        check(r.heldForReviewCount == 1 && r.resumeCandidates.isEmpty, "still held after restore")
    }
}

test("Review puts the tag sheet up on the held group; ending it releases the pages and keeps the open segment") {
    var q = makeQueue()
    let open = q.addDocument(fileURL: url("img_open"))              // g1, the operator's segment
    let held = q.adoptOrphans([url("img_x"), url("img_y")], manifestStale: true)   // g2
    check(q.beginReview() && q.pendingTagGroupId == "g2", "sheet on the held group")
    let end = try XCTUnwrap(q.endSegment(quality: "Q2", year: 1971, month: 4))
    check(end.group == "g2" && end.pages == 2, "the held group ended")
    check(Set(end.toUpload.map(\.id)) == Set(held.map(\.id)), "its pages are sent now")
    check(end.toUpload.allSatisfy { $0.needsReview == nil && $0.year == 1971 && $0.quality == "Q2" }, "released with the tags")
    check(q.currentGroupId == "g1", "the open segment was not rotated away")
    check(q.item(open.id)?.groupId == "g1" && q.heldForReviewCount == 0 && !q.beginReview(), "nothing left to review")
    check(q.endedSegments["g2"]?.seqs == "2,3", "recorded ended with its seqs")

    var s = makeQueue()
    _ = s.adoptOrphans([url("img_z")], manifestStale: true)
    check(s.beginReview(), "review")
    s.pendingTagGroupId = nil                                       // Cancel
    check(s.heldForReviewCount == 1, "Cancel leaves them held")
}

test("reclassifying a held page as a box or folder is its classification") {
    var q = makeQueue()
    let held = q.adoptOrphans([url("img_x")], manifestStale: true)[0]
    let box = try XCTUnwrap(q.reclassify(held.id, to: .box))
    check(box.needsReview == nil && CaptureQueue.isSendable(box), "the hold lifts")
}

test("restore brings back a review in progress without making the held group the open segment") {
    var q = makeQueue()
    _ = q.addDocument(fileURL: url("img_open"))                     // g1
    _ = q.adoptOrphans([url("img_x")], manifestStale: true)         // g2
    check(q.beginReview(), "review")
    var r = makeQueue()
    _ = r.restore(q.snapshot(), fileExists: { _ in true })
    check(r.pendingTagGroupId == "g2", "the review sheet comes back")
    check(r.currentGroupId == "g1", "the operator's segment stays current")
}

test("after a stale restore a new page never reuses a seq the open group already sent") {
    var q = makeQueue()
    _ = q.addDocument(fileURL: url("img_a"))                         // (g1, 1): the last snapshot that landed
    let stale = q.snapshot()
    let lost = q.addDocument(fileURL: url("img_b"))                  // (g1, 2): sent, but its save failed
    var r = makeQueue()
    _ = r.restore(stale, fileExists: { _ in true })
    r.skipSeqsAfterStaleRestore()
    _ = r.adoptOrphans([url("img_a"), url("img_b")], manifestStale: true)
    let next = r.addDocument(fileURL: url("img_c"))
    check(next.groupId == "g1" && next.seq > lost.seq, "(g1, \(next.seq)) can't replace (g1, \(lost.seq)) on the Mac")
}

test("an interrupted snapshot cannot let a fresh photo replace an acknowledged Wi-Fi page") {
    try withScratchStore(publish: SessionStore.replaceDurably) { store, photos, _ in
        var q = makeQueue()
        let open = q.snapshot()
        check(store.save(open), "the open group is already on disk")
        var saved = SavedCaptureSession(open)
        var writer = SessionWriteMailbox<SessionStore.Snapshot>()
        @MainActor func publishWaitingSnapshot() throws {
            guard case .save(let pending)? = writer.take() else {
                check(false, "a snapshot is waiting")
                return
            }
            check(store.save(pending), "the snapshot reaches disk")
            saved = SavedCaptureSession(try XCTUnwrap(store.load()))
        }
        // Two distinct 1×1 JPEGs, with a different comment in the second one.
        let original = try XCTUnwrap(Data(base64Encoded:
            "/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAgGBgcGBQgHBwcJCQgKDBQNDAsLDBwUFRofHh0aHBwg"
            + "JC4nICIsIxwcKDcpLDAxNDQ0Hyc5PTgyPC4zNDL/wAALCAABAAEBAREA/8QAFAABAAAAAAAAAAAAAAAA"
            + "AAAAAP/EABQQAQAAAAAAAAAAAAAAAAAAAAD/2gAIAQEAAD8AP//Z"))
        let fresh = original.prefix(2) + Data([0xff, 0xfe, 0, 3, 1]) + original.dropFirst(2)
        let firstURL = photos.appendingPathComponent("img_original.jpg")
        try original.write(to: firstURL)
        let page = q.addDocument(fileURL: firstURL)
        _ = writer.offerSave(q.snapshot())
        check(!store.manifestIsStale(), "the writer is held before entering save")
        check(!saved.containsPhoto(page), "the first send waits for the page's identity and grouping")
        try publishWaitingSnapshot()
        check(saved.containsPhoto(page), "the durable page can send")

        // Model the Mac's active Wi-Fi roster (CaptureSession.ingest keys the file and row by group + seq).
        var received: [String: Data] = [:]
        func receive(_ item: CapturedItem) throws {
            received["\(item.groupId)/\(item.seq)"] = try Data(contentsOf: item.fileURL)
        }
        try receive(page)
        // A process interruption before recording the receipt restores and replays the original page.
        var replay = makeQueue()
        _ = replay.restore(try XCTUnwrap(store.load())) {
            FileManager.default.fileExists(atPath: $0.fileURL.path)
        }
        try receive(try XCTUnwrap(replay.resumeCandidates.first))
        check(received.count == 1, "same-photo replay replaces the same row")

        _ = q.setState(page.id, .uploaded)
        q.pendingTagGroupId = q.currentGroupId
        let end = try XCTUnwrap(q.endSegment(quality: "Q2", year: 1968, month: 3))
        let confirmed = try XCTUnwrap(end.confirmed.first)
        let tags = try XCTUnwrap(q.readySegment(end.group))
        _ = writer.offerSave(q.snapshot())
        check(!saved.allowsRetirement(confirmed), "an acknowledged JPEG stays on the phone while End waits")
        check(!saved.containsSegment(end.group, tags: tags), "the segment signal waits for its saved roster")
        check(!store.manifestIsStale(), "a paused writer has not set the stale flag")
        var interrupted = makeQueue()
        _ = interrupted.restore(try XCTUnwrap(store.load())) {
            FileManager.default.fileExists(atPath: $0.fileURL.path)
        }
        let early = interrupted.addDocument(fileURL: photos.appendingPathComponent("img_early.jpg"))
        check(early.seq > page.seq, "even before End commits, the recoverable counter covers the acknowledged page")
        check(FileManager.default.fileExists(atPath: firstURL.path), "the original still exists for replay")

        try publishWaitingSnapshot()
        check(saved.allowsRetirement(confirmed), "the saved receipt and group rotation release the JPEG")
        check(saved.containsSegment(end.group, tags: tags), "the published roster and tags can be sent")
        let removed = try XCTUnwrap(q.removeConfirmed(confirmed))
        try FileManager.default.removeItem(at: removed.fileURL)
        q.acknowledgeSegment(end.group)
        _ = writer.offerSave(q.snapshot())

        // Interrupt after retirement but before the cleanup save can create the stale flag.
        check(!store.manifestIsStale(), "no stale flag can warn the next process")
        var reopened = makeQueue()
        let restored = reopened.restore(try XCTUnwrap(store.load())) {
            FileManager.default.fileExists(atPath: $0.fileURL.path)
        }
        check(restored.missing.isEmpty, "a retired, acknowledged page needs no retake warning")
        check(reopened.readySegment(end.group) == tags, "End remains replayable until its acknowledgement is saved")
        let nextURL = photos.appendingPathComponent("img_fresh.jpg")
        try fresh.write(to: nextURL)
        let next = reopened.addDocument(fileURL: nextURL)
        try receive(next)
        check(next.groupId != page.groupId, "the ended group does not reopen")
        check(received["\(page.groupId)/\(page.seq)"] == original, "the original acknowledged JPEG survives")
        check(received["\(next.groupId)/\(next.seq)"] == fresh && received.count == 2,
              "a distinct identity carries the fresh JPEG")
    }
}

test("the session writer keeps only the newest snapshot and orders a Clear") {
    var m = SessionWriteMailbox<Int>()
    check(m.offerSave(1), "the first offer starts a writer")
    check(!m.offerSave(2) && !m.offerSave(3), "later offers join it")
    if case .save(let n)? = m.take() { check(n == 3, "only the newest is written") } else { check(false, "a save") }
    check(m.take() == nil && !m.writerRunning, "drained: the writer ends")

    check(m.offerSave(4), "new writer")
    if case .save(let n)? = m.take() { check(n == 4, "writing 4") } else { check(false, "a save") }
    check(!m.offerSave(5), "5 waits while 4 is written")
    check(!m.offerClear(), "a Clear waits too")
    check(m.waitingSave == nil, "and drops the cleared session's snapshot")
    check(!m.offerSave(6), "the new session's first snapshot")
    if case .clear? = m.take() {} else { check(false, "Clear runs first") }
    if case .save(let n)? = m.take() { check(n == 6, "then the new session") } else { check(false, "a save") }
    check(m.take() == nil, "drained")
}

// W40.i-fix-ios-drive-oauth-client: the client id comes from the build, and a build without one is "not configured".
test("an unconfigured build has no Drive OAuth client") {
    for raw in [nil, "", "   ", "$(DRIVE_OAUTH_CLIENT_ID)", "YOUR_IOS_CLIENT_ID.apps.googleusercontent.com",
                ".apps.googleusercontent.com", "1234-abc", "1234 abc.apps.googleusercontent.com",
                "https://x.apps.googleusercontent.com"] as [String?] {
        check(DriveOAuthConfig(rawClientID: raw) == nil, "refused: \(raw ?? "nil")")
    }
    check(DriveOAuthConfig.current == nil, "the host binary's Info.plist carries none")
}
test("a configured client id yields its reversed-client-id redirect") {
    let c = DriveOAuthConfig(rawClientID: " 1234-abcdef.apps.googleusercontent.com\n")
    check(c?.clientID == "1234-abcdef.apps.googleusercontent.com", "trimmed")
    check(c?.redirectScheme == "com.googleusercontent.apps.1234-abcdef", "scheme")
    check(c?.redirectURI == "com.googleusercontent.apps.1234-abcdef:/oauth2redirect", "redirect URI")
}

// MARK: - Drive token storage (W40.i-fix-ios-drive-token-keychain)

/// Stands in for the Keychain: the host binary is unsigned, and an unattended Keychain prompt would hang.
final class MemoryVault: DriveTokenVault, @unchecked Sendable {
    var data: Data?
    var failWrites = false, failDeletes = false
    func read() -> Data? { data }
    func write(_ d: Data) -> Bool { if failWrites { return false }; data = d; return true }
    func delete() -> Bool { if failDeletes { return false }; data = nil; return true }
}
func scratchDefaults() -> (UserDefaults, String) {
    let name = "archive-capture-hosttest-\(UUID().uuidString)"
    return (UserDefaults(suiteName: name)!, name)
}

test("Drive tokens are kept in the vault, not in UserDefaults, and survive a relaunch") {
    let vault = MemoryVault(); let (ud, name) = scratchDefaults(); defer { ud.removePersistentDomain(forName: name) }
    let exp = Date(timeIntervalSince1970: 2_000_000_000)
    let a = TokenStore(vault: vault, defaults: ud); a.load()
    a.update(accessToken: "AT1", refreshToken: "RT1", expiry: exp)
    check(a.persist(), "persist succeeds")
    for key in TokenStore.legacyDefaultsKeys { check(ud.object(forKey: key) == nil, "\(key) not in UserDefaults") }
    check(Array((ud.persistentDomain(forName: name) ?? [:]).keys) == [TokenStore.installMarkerKey],
          "UserDefaults holds only the install marker")
    let b = TokenStore(vault: vault, defaults: ud); b.load()
    check(b.accessToken == "AT1" && b.refreshToken == "RT1" && b.expiry == exp, "relaunch reads them back")
}
test("a refresh without a new refresh token keeps the old one in the vault") {
    let vault = MemoryVault(); let (ud, name) = scratchDefaults(); defer { ud.removePersistentDomain(forName: name) }
    let s = TokenStore(vault: vault, defaults: ud); s.load()
    s.update(accessToken: "AT1", refreshToken: "RT1", expiry: Date())
    s.persist()
    s.update(accessToken: "AT2", refreshToken: nil, expiry: Date())
    s.persist()
    let r = TokenStore(vault: vault, defaults: ud); r.load()
    check(r.accessToken == "AT2" && r.refreshToken == "RT1", "AT2 with RT1 kept")
}
test("sign-out deletes the vault item, so the next launch is signed out") {
    let vault = MemoryVault(); let (ud, name) = scratchDefaults(); defer { ud.removePersistentDomain(forName: name) }
    let s = TokenStore(vault: vault, defaults: ud); s.load()
    s.update(accessToken: "AT1", refreshToken: "RT1", expiry: Date())
    s.persist()
    s.clear()
    check(s.persist(), "delete succeeds")
    check(vault.data == nil, "item gone")
    let r = TokenStore(vault: vault, defaults: ud); r.load()
    check(r.refreshToken == nil && r.accessToken == nil, "signed out after relaunch")
}
test("a vault failure is reported, not swallowed") {
    let vault = MemoryVault(); let (ud, name) = scratchDefaults(); defer { ud.removePersistentDomain(forName: name) }
    let s = TokenStore(vault: vault, defaults: ud); s.load()
    vault.failWrites = true
    s.update(accessToken: "AT1", refreshToken: "RT1", expiry: Date())
    check(!s.persist(), "failed write returns false")
    check(s.refreshToken == "RT1", "tokens still usable this launch")
    vault.failWrites = false; s.persist(); vault.failDeletes = true; s.clear()
    check(!s.persist(), "failed delete returns false")
}
test("S-270: iOS commitSignIn/commitSignOut never announce success when the vault refuses") {
    let vault = MemoryVault(); let (ud, name) = scratchDefaults(); defer { ud.removePersistentDomain(forName: name) }
    let s = TokenStore(vault: vault, defaults: ud); s.load()
    let exp = Date(timeIntervalSinceNow: 3600)

    // Missing refresh token fails closed without altering vault.
    let noRT = s.commitSignIn(accessToken: "AT0", refreshToken: nil, expiry: exp)
    check(!noRT.success && noRT.error != nil && !noRT.isSignedIn, "missing refresh token rejected")
    check(vault.data == nil, "vault untouched on missing refresh token")

    // Refused vault write fails closed without announcing sign-in.
    vault.failWrites = true
    let writeFail = s.commitSignIn(accessToken: "AT1", refreshToken: "RT1", expiry: exp)
    check(!writeFail.success && writeFail.error != nil && !writeFail.isSignedIn, "refused write rejected")
    let afterWriteFail = TokenStore(vault: vault, defaults: ud); afterWriteFail.load()
    check(afterWriteFail.refreshToken == nil, "fresh instance sees no token after refused write")

    // Successful save control.
    vault.failWrites = false
    let saveOK = s.commitSignIn(accessToken: "AT1", refreshToken: "RT1", expiry: exp)
    check(saveOK.success && saveOK.error == nil && saveOK.isSignedIn, "successful save reports signed in")
    let afterSave = TokenStore(vault: vault, defaults: ud); afterSave.load()
    check(afterSave.refreshToken == "RT1", "fresh instance reads saved refresh token")

    // Refused vault delete fails closed and keeps signed-in state truthful.
    vault.failDeletes = true
    let deleteFail = s.commitSignOut()
    check(!deleteFail.success && deleteFail.error != nil && deleteFail.isSignedIn, "refused delete keeps isSignedIn true")
    check(s.refreshToken == "RT1", "in-memory token preserved when delete fails")
    let afterDeleteFail = TokenStore(vault: vault, defaults: ud); afterDeleteFail.load()
    check(afterDeleteFail.refreshToken == "RT1", "fresh instance still reads token after refused delete")

    // Successful delete control.
    vault.failDeletes = false
    let deleteOK = s.commitSignOut()
    check(deleteOK.success && deleteOK.error == nil && !deleteOK.isSignedIn, "successful delete reports signed out")
    check(s.refreshToken == nil && vault.data == nil, "tokens cleared and vault deleted")
    let afterDelete = TokenStore(vault: vault, defaults: ud); afterDelete.load()
    check(afterDelete.refreshToken == nil, "fresh instance is signed out after successful delete")

    // Already-signed-out control succeeds cleanly.
    let alreadyOut = s.commitSignOut()
    check(alreadyOut.success && alreadyOut.error == nil && !alreadyOut.isSignedIn, "already-signed-out control succeeds")
}
test("tokens left in UserDefaults by an older build are removed at load, never read") {
    let vault = MemoryVault(); let (ud, name) = scratchDefaults(); defer { ud.removePersistentDomain(forName: name) }
    ud.set("OLD-AT", forKey: "driveAccessToken"); ud.set("OLD-RT", forKey: "driveRefreshToken")
    ud.set(1_900_000_000.0, forKey: "driveTokenExpiry")
    let s = TokenStore(vault: vault, defaults: ud); s.load()
    for key in TokenStore.legacyDefaultsKeys { check(ud.object(forKey: key) == nil, "\(key) removed") }
    check(s.refreshToken == nil, "not carried over (no migration: no production material)")
}
test("a reinstall drops the item a deleted copy of the app left in the Keychain") {
    let vault = MemoryVault(); let (ud, name) = scratchDefaults(); defer { ud.removePersistentDomain(forName: name) }
    let s = TokenStore(vault: vault, defaults: ud); s.load()
    s.update(accessToken: "AT1", refreshToken: "RT1", expiry: Date()); s.persist()
    ud.removePersistentDomain(forName: name)   // the app is deleted: UserDefaults goes, the Keychain item stays
    let r = TokenStore(vault: vault, defaults: ud); r.load()
    check(r.refreshToken == nil && vault.data == nil, "signed out and the item deleted")
    let again = TokenStore(vault: vault, defaults: ud); again.load()
    again.update(accessToken: "AT2", refreshToken: "RT2", expiry: Date()); again.persist()
    let next = TokenStore(vault: vault, defaults: ud); next.load()
    check(next.refreshToken == "RT2", "later launches of the same install keep their sign-in")
}
test("an unreadable vault record loads as signed out") {
    let vault = MemoryVault(); let (ud, name) = scratchDefaults(); defer { ud.removePersistentDomain(forName: name) }
    ud.set(true, forKey: TokenStore.installMarkerKey); vault.data = Data("not json".utf8)
    let s = TokenStore(vault: vault, defaults: ud); s.load()
    check(s.refreshToken == nil && s.accessToken == nil && s.expiry == nil, "signed out")
}
test("the Keychain item is this-device-only, readable after first unlock") {
    let attrs = KeychainTokenVault.writeAttributes(Data("x".utf8))
    check((attrs[kSecAttrAccessible as String] as? String) == (kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String),
          "kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly")
    check((attrs[kSecValueData as String] as? Data) == Data("x".utf8), "data set")
}

// MARK: - Cloud pairing (W40.i-fix-ios-cloud-pairing)

test("a combined LAN QR keeps its relay code for Cloud") {
    let ep = try XCTUnwrap(MacEndpoint.fromQRPayload(#"{"host":"10.0.0.5","port":8765,"token":"T","name":"Studio","relay":"R"}"#))
    check(!ep.isCloud && ep.host == "10.0.0.5" && ep.port == 8765 && ep.token == "T", "Wi-Fi fields")
    check(ep.relayToken == "R", "relay code offered to Cloud")
}
test("a LAN-only QR offers nothing to Cloud") {
    let ep = try XCTUnwrap(MacEndpoint.fromQRPayload(#"{"host":"10.0.0.5","port":"8765","token":"T"}"#))
    check(ep.relayToken == nil && ep.name == "Mac" && ep.port == 8765, "no relay; string port; default name")
    check(MacEndpoint.fromQRPayload(#"{"host":"10.0.0.5","port":8765,"token":"T","relay":""}"#)?.relayToken == nil,
          "an empty relay counts as absent")
}
test("a cloud QR is accepted, with its account as the hint") {
    let ep = try XCTUnwrap(MacEndpoint.fromQRPayload(#"{"mode":"cloud","token":"RT","name":"Studio","account":"me@example.org"}"#))
    check(ep.isCloud && ep.host.isEmpty && ep.port == 0, "cloud, no host to dial")
    check(ep.relayToken == "RT" && ep.account == "me@example.org" && ep.name == "Studio", "relay token, account, name")
    let bare = try XCTUnwrap(MacEndpoint.fromQRPayload(#"{"mode":"cloud","token":"RT","account":""}"#))
    check(bare.account == nil && bare.relayToken == "RT", "an empty account is no hint")
}
test("QRs without a token, or a LAN QR without a host or port, are refused") {
    check(MacEndpoint.fromQRPayload(#"{"mode":"cloud","token":""}"#) == nil, "cloud, empty token")
    check(MacEndpoint.fromQRPayload(#"{"host":"h","port":0,"token":"T"}"#) == nil, "port 0")
    check(MacEndpoint.fromQRPayload(#"{"port":8765,"token":"T"}"#) == nil, "no host")
    check(MacEndpoint.fromQRPayload("not json") == nil, "not JSON")
}
test("a cloud pairing survives being saved and loaded") {
    let ep = MacEndpoint.cloud(relayToken: "RT", name: "Studio", account: "me@example.org")
    let back = try JSONDecoder().decode(MacEndpoint.self, from: try JSONEncoder().encode(ep))
    check(back == ep && back.isCloud && back.relayToken == "RT", "round trip")
    let typed = MacEndpoint.cloud(relayToken: "RT")
    check(typed.isCloud && typed.name == "Mac" && typed.account == nil, "a typed relay token pairs to Cloud")
}
test("sign-in carries the QR's account as login_hint, and only then") {
    let cfg = try XCTUnwrap(DriveOAuthConfig(rawClientID: "123-abc.apps.googleusercontent.com"))
    func items(_ hint: String?) throws -> [String: String] {
        let url = try XCTUnwrap(cfg.authorizationURL(codeChallenge: "CH", loginHint: hint))
        let q = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        return Dictionary(q.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
    }
    let h = try items("me+x@example.org")
    check(h["login_hint"] == "me+x@example.org", "hint present, decoded intact")
    check(h["code_challenge"] == "CH" && h["code_challenge_method"] == "S256" && h["client_id"] == cfg.clientID
          && h["redirect_uri"] == cfg.redirectURI, "PKCE and client fields unchanged")
    check(try items(nil)["login_hint"] == nil && (try items("  "))["login_hint"] == nil, "no hint when none or blank")
}

// MARK: - Delete (W40.i-fix-ios-delete-confirm)

test("delete asks for every page the Mac doesn't have, a pending resend included") {
    var q = makeQueue()
    let a = q.addDocument(fileURL: url("a")), b = q.addDocument(fileURL: url("b")), c = q.addDocument(fileURL: url("c"))
    let d = q.addDocument(fileURL: url("d")), e = q.addDocument(fileURL: url("e"))
    q.setState(b.id, .uploading); q.setState(c.id, .failed); q.setState(d.id, .uploaded)
    q.setState(e.id, .uploaded); _ = q.markNeedsResend(e.id)
    let ask = { (id: Int64) in CaptureQueue.requiresDeleteConfirmation(q.item(id)!) }
    check(ask(a.id) && ask(b.id) && ask(c.id), "pending, uploading and failed ask")
    check(!ask(d.id), "confirmed and current goes at once")
    // The old predicate (state != .uploaded) let this one go unasked.
    check(ask(e.id), "confirmed with a resend pending asks")
    check(q.items.filter { CaptureQueue.requiresDeleteConfirmation($0) }.count == q.heartbeatCount,
          "same condition as the heartbeat")
}

test("one delete per page at a time; Clear drops the claims") {
    var q = makeQueue()
    let a = q.addDocument(fileURL: url("a"))
    check(q.beginDelete(a.id) && q.isDeleting(a.id), "first claim")
    check(!q.beginDelete(a.id), "a re-tap can't start a second delete")
    check(!q.beginDelete(999), "no claim on an unknown id")
    q.endDelete(a.id)
    check(!q.isDeleting(a.id) && q.beginDelete(a.id), "released, then claimable again")
    _ = q.clear()
    check(!q.isDeleting(a.id), "Clear empties the claims")
}

test("a page being deleted is not removed by its upload's confirmation") {
    var q = makeQueue()
    let m = q.addMarker(fileURL: url("box"), type: .box)
    q.setState(m.id, .uploaded)
    _ = q.beginDelete(m.id)
    check(q.removeConfirmed(q.item(m.id)!) == nil, "kept while its copy to Photos may be running")
    q.endDelete(m.id)
    check(q.removeConfirmed(q.item(m.id)!) != nil, "removed as usual once the delete is done")
}

test("removeDeleted matches id and file") {
    var q = makeQueue()
    let a = q.addDocument(fileURL: url("a"))
    let other = CapturedItem(id: a.id, fileURL: url("not-a"), groupId: a.groupId, seq: a.seq, type: .document)
    check(q.removeDeleted(other) == nil && q.item(a.id) != nil, "a different file under the same id is left alone")
    check(q.removeDeleted(a)?.id == a.id && q.item(a.id) == nil, "the page itself goes")
}

test("a kept delete puts the page back in the queue only if the Mac still needs it") {
    var q = makeQueue()
    let a = q.addDocument(fileURL: url("a")), b = q.addDocument(fileURL: url("b")), c = q.addDocument(fileURL: url("c"))
    q.setState(a.id, .failed)                                   // the cancelled upload's end
    q.setState(b.id, .uploaded)                                 // the upload landed before the cancel
    q.setState(c.id, .uploaded); _ = q.markNeedsResend(c.id)    // landed, but with stale fields
    let ra = q.requeueAfterKeptDelete(a.id)
    check(ra?.state == .pending && q.item(a.id)?.state == .pending, "failed → pending, to send")
    check(q.requeueAfterKeptDelete(b.id) == nil && q.item(b.id)?.state == .uploaded, "the Mac has it: nothing to send")
    let rc = q.requeueAfterKeptDelete(c.id)
    check(rc?.state == .pending && rc?.needsResend == nil, "stale bytes → pending, resend folded in")
    check(q.requeueAfterKeptDelete(999) == nil, "nothing for a gone page")
}

/// Async: runs `body` to completion before the next test.
@MainActor func asyncTest(_ name: String, _ body: () async -> Void) async {
    let before = failures
    await body()
    print(failures == before ? "  [PASS] \(name)" : "  [FAIL] \(name)")
}

/// Records events across tasks.
actor Log { var events: [String] = []; func add(_ e: String) { events.append(e) } }

await asyncTest("the upload is stopped and awaited before the copy, and only a written copy lets the photo go") {
    let log = Log()
    let upload = Task<Void, Never> {
        while !Task.isCancelled { try? await Task.sleep(nanoseconds: 1_000_000) }
        // Unwinding after the cancel takes a while; the sleep returns at once once cancelled, so spin instead.
        let until = Date().addingTimeInterval(0.02); while Date() < until {}
        await log.add("upload ended")
    }
    let saved = await stopUploadThenRetire(upload, copy: { await log.add("copy"); return true })
    check(saved == .savedToPhotos, "written copy → saved")
    let order = await log.events
    check(order == ["upload ended", "copy"], "the copy waited for the upload to end: \(order)")
    check(await stopUploadThenRetire(nil, copy: { false }) == .keptCopyFailed, "failed copy → kept")
    check(await stopUploadThenRetire(nil, copy: nil) == .deleted, "Delete permanently → deleted")
    let other = Task<Void, Never> {
        while !Task.isCancelled { try? await Task.sleep(nanoseconds: 1_000_000) }
        await log.add("other ended")
    }
    let outcome = await stopUploadThenRetire(other, copy: nil)
    let last = await log.events.last
    check(outcome == .deleted && last == "other ended", "Delete permanently also waits for the upload")
}

// W40.i-fix-ios-polish: ended segments keep the order they were ended in, group ids are lowercase like Android's,
// and the Save-to-phone mark is display only and persisted.

test("ended segments keep their order through acks, re-ending, snapshot and restore") {
    var q = makeQueue()
    // Ten segments: a Dictionary's hash order would almost surely scramble at least one pair.
    for _ in 1...10 {
        _ = q.addDocument(fileURL: url("p"))
        q.pendingTagGroupId = q.currentGroupId
        _ = q.endSegment(quality: nil, year: nil, month: nil)
    }
    let all = (1...10).map { "g\($0)" }
    check(q.endedSegments.keys == all, "in the order ended: \(q.endedSegments.keys)")
    q.acknowledgeSegment("g4")
    check(q.endedSegments.keys == all.filter { $0 != "g4" }, "an ack removes only its own")
    // A recovery review can end a group again; it keeps its place with the new tags (LinkedHashMap put).
    q.pendingTagGroupId = "g2"
    _ = q.endSegment(quality: "Q2", year: nil, month: nil)
    check(q.endedSegments.keys.first(where: { $0 == "g2" }) != nil && q.endedSegments.keys[1] == "g2",
          "re-ended group stays in place")
    check(q.endedSegments["g2"]?.quality == "Q2", "with its new tags")
    check(q.snapshot().endedSegments?.map(\.group) == q.endedSegments.keys, "snapshot keeps the order")
    var r = makeQueue()
    _ = r.restore(q.snapshot(), fileExists: { _ in true })
    check(r.endedSegments == q.endedSegments, "restore keeps the order and tags")
}

test("random group ids are g + 8 lowercase hex") {
    for _ in 0..<50 {
        let g = CaptureQueue.randomGroupId()
        check(g.count == 9 && g.first == "g" && g.dropFirst().allSatisfy { "0123456789abcdef".contains($0) }, "\(g)")
    }
}

test("Save to phone marks only what was saved, changes no upload state, and persists") {
    try withScratchStore { store, photos in
        var q = makeQueue()
        let a = q.addDocument(fileURL: photos.appendingPathComponent("img_A.jpg"))
        let b = q.addDocument(fileURL: photos.appendingPathComponent("img_B.jpg"))
        q.setState(a.id, .failed)
        check(q.markSavedToPhone([a.id, 999]), "a change")
        check(!q.markSavedToPhone([a.id]), "already marked: nothing to persist")
        check(q.item(a.id)?.savedToPhone == true && q.item(b.id)?.savedToPhone == nil, "only the saved one")
        check(q.item(a.id)?.state == .failed && q.failedItems.map(\.id) == [a.id], "still failed, still retried")
        try Data().write(to: a.fileURL); try Data().write(to: b.fileURL)
        check(store.save(q.snapshot()), "saved")
        var r = makeQueue()
        _ = r.restore(try XCTUnwrap(store.load()), fileExists: { _ in true })
        check(r.item(a.id)?.savedToPhone == true && r.item(b.id)?.savedToPhone == nil, "the mark survives a restart")
    }
}

print("")
print("\(passes) checks passed, \(failures) failed")
exit(failures == 0 ? 0 : 1)
