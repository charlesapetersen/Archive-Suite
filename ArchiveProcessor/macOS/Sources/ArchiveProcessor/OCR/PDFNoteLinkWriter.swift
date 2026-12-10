import ArchiveCore
import CoreGraphics
import Foundation
import ProcessorCore
import PDFKit
import VisionOCRKit

/// Adds only verified, borderless intra-document links to a private PDF/A candidate.
enum PDFNoteLinkWriter {
    private struct PendingLink {
        let source: Int
        let rect: CGRect
        let target: Int
        /// A note has a precise position. A navigation link opens the top of the destination page.
        let note: CGRect?
    }

    /// Scan policy at a zero-based physical PDF page index. An absent entry gets a fresh read.
    enum Scan: Equatable, Sendable {
        case skip
        case cached([PrintedNoteLinks.Line])
    }
    private struct ObjectGraph {
        let pages: [String]
        let objects: [String: [String: Any]]
        let maxID: Int

        init(_ data: Data) throws {
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let records = json["pages"] as? [[String: Any]],
                  let parts = json["qpdf"] as? [[String: Any]], parts.count == 2,
                  let last = parts[0]["maxobjectid"] as? Int,
                  let objects = parts[1] as? [String: [String: Any]] else { throw Failure.unreadable }
            let pages = records.compactMap { $0["object"] as? String }
            guard pages.count == records.count else { throw Failure.unreadable }
            self.pages = pages
            self.objects = objects
            maxID = last
        }

        var catalogRef: String? { (objects["trailer"]?["value"] as? [String: Any])?["/Root"] as? String }

        func value(_ ref: String) -> Any? { objects["obj:" + ref]?["value"] }

        func annotations(on index: Int) throws -> [Any] {
            guard let page = value(pages[index]) as? [String: Any] else { throw Failure.unreadable }
            guard let stored = page["/Annots"] else { return [] }
            guard let entries = (stored as? String).flatMap(value) as? [Any] ?? stored as? [Any] else {
                throw Failure.unreadable
            }
            return entries
        }

        func dictionary(_ entry: Any) -> [String: Any]? {
            (entry as? String).flatMap(value) as? [String: Any] ?? entry as? [String: Any]
        }
    }

    private enum Failure: LocalizedError {
        case unreadable
        case verification(String)

        var errorDescription: String? {
            switch self {
            case .unreadable: return "The PDF objects could not be read."
            case .verification(let why): return "Printed links did not read back: " + why
            }
        }
    }

    /// Keep the original staged PDF if the optional link pass fails. Cancellation stops publication.
    static func linkedCandidate(_ base: URL, budget: PDFChildBudget,
                                scans: [Int: Scan] = [:],
                                notes: Bool = true, navigation: Bool = false,
                                qpdf: URL? = CompressedPage.qpdf,
                                read: ((CGPDFPage, Int) throws -> PrintedNoteLinks.Page?)? = nil)
        throws -> (url: URL, report: NoteLinkReport) {
        try Task.checkCancellation()
        guard notes || navigation else { return (base, .init()) }
        guard let doc = PDFDocument(url: base), let ref = doc.documentRef else {
            return (base, NoteLinkReport(failure: .unreadablePDF, includesNavigation: navigation))
        }
        let reader: (CGPDFPage, Int) throws -> PrintedNoteLinks.Page? = read ?? { scan, index in
            let lines: [PrintedNoteLinks.Line]?
            if case .cached(let cached)? = scans[index] { lines = cached } else { lines = nil }
            return try PrintedNoteLinks.read(scan, index: index, cachedLines: lines, findNotes: notes)
        }
        let roles = PDFPageRole.roles(of: doc)
        let scanIndices = roles.indices.filter { roles[$0] != .text }
        let eligible = scanIndices.filter { scans[$0] != .skip }
        // Navigation needs the heading page and at least two corroborating folios elsewhere.
        let findNavigation = navigation && scanIndices.count >= 3
        guard !eligible.isEmpty, notes || findNavigation else { return (base, .init()) }
        guard let qpdf else { return (base, NoteLinkReport(failure: .missingQPDF, includesNavigation: findNavigation)) }
        var remaining = eligible[...]
        // Skipped scans still occupy their physical positions in this book's notes and bibliography search.
        var evidence = scanIndices.filter { scans[$0] == .skip }.map {
            PrintedNoteLinks.Page(index: $0, lines: [], markers: [], raisedLabels: [], toPDF: .identity)
        }
        var unread: Set<Int> = []
        do {
            while let index = remaining.first {
                try budget.check()
                remaining.removeFirst()
                guard let scan = ref.page(at: index + 1) else { unread.insert(index); continue }
                do {
                    let page: PrintedNoteLinks.Page?
                    do {
                        page = try autoreleasepool { try reader(scan, index) }
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch {
                        // S-240: a Vision request can fail once under load; one more read before naming the page unread.
                        try Task.checkCancellation()
                        page = try autoreleasepool { try reader(scan, index) }
                    }
                    if let page { evidence.append(page) } else { unread.insert(index) }
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    try Task.checkCancellation()
                    unread.insert(index)
                }
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            try Task.checkCancellation()
            unread.formUnion(remaining)
            return (base, NoteLinkReport(unreadPages: unread.sorted().map { $0 + 1 }, failure: .scanTimedOut,
                                         includesNavigation: findNavigation))
        }

        let links = notes ? PrintedNoteLinks.find(in: evidence, unread: unread)
            + BibliographyCitationLinks.find(in: evidence, unread: unread) : []
        var printed = PrintedNavigationPDF()
        if findNavigation {
            var frames: [Int: CGRect] = [:]
            for scan in evidence where !scan.lines.isEmpty {
                try Task.checkCancellation()
                guard let page = doc.page(at: scan.index), let box = CompressedPage.singleScanBounds(in: page) else { continue }
                let frame = box.applying(scan.toPDF.inverted())
                    .intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
                if !frame.isEmpty { frames[scan.index] = frame }
            }
            printed = try PrintedNavigationPDF.find(in: evidence, scanIndices: scanIndices, scanFrames: frames) {
                index, spans, lineToPage in
                try budget.check()
                guard let page = ref.page(at: index + 1) else { return [] }
                return try autoreleasepool {
                    try PrintedNoteLinks.locatorBoxes(on: page, for: spans, lineToPage: lineToPage)
                }
            }
        }
        try Task.checkCancellation()
        var report = NoteLinkReport(unreadPages: unread.union(printed.unread).sorted().map { $0 + 1 },
                                    includesNavigation: findNavigation)
        do {
            return (try append(links, navigation: printed, to: base, budget: budget, qpdf: qpdf), report)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            try Task.checkCancellation()
            NSLog("ArchiveProcessor: kept the PDF without new printed links (%@)", error.localizedDescription)
            report.failure = .patchFailed
            if findNavigation, !links.isEmpty {
                // A failure specific to the optional navigation must not cost the existing note pass.
                let fallbackBudget = PDFChildBudget(seconds: PDFChildBudget.secondsPerPage * Double(doc.pageCount))
                do {
                    let noteOnly = try append(links, to: base, budget: fallbackBudget, qpdf: qpdf, stem: "fallback-note-links")
                    return (noteOnly, report)
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    try Task.checkCancellation()
                }
            }
            return (base, report)
        }
    }

    /// Caller owns the staging directory. A second pass skips occupied hit rectangles and existing outlines.
    static func append(_ links: [PrintedNoteLinks.Link], navigation: PrintedNavigationPDF = .init(),
                       to base: URL, budget: PDFChildBudget, qpdf: URL, stem: String = "note-links") throws -> URL {
        let matches = links.map { PendingLink(source: $0.source, rect: $0.marker, target: $0.target, note: $0.note) }
            + navigation.links.map { PendingLink(source: $0.source, rect: $0.rect, target: $0.target, note: nil) }
        guard !matches.isEmpty || !navigation.bookmarks.isEmpty else { return base }
        guard let original = CGPDFDocument(base as CFURL) else { throw Failure.unreadable }
        let dir = base.deletingLastPathComponent()
        let patch = dir.appendingPathComponent(stem + ".json")
        let out = dir.appendingPathComponent("with-" + stem + ".pdf")

        // Drain the full pre-edit graph and temporary Foundation objects before rewriting or reading back.
        let verification = try autoreleasepool {
            try writePatch(matches, bookmarks: navigation.bookmarks, original: original, base: base,
                           to: patch, budget: budget, qpdf: qpdf)
        }
        guard let verification else { return base }
        try SearchableArchival.run(qpdf, [base.path, "--update-from-json=" + patch.path, "--stream-data=preserve",
                                         "--newline-before-endstream", out.path], budget: budget, allowWarnings: false)

        try budget.check()
        guard let made = CGPDFDocument(out as CFURL) else { throw Failure.unreadable }
        let additions = verification.expected.mapValues(\.count)
        if let diff = ReOCRPreservationCheck.appendedNoteLinkProblems(original: original, candidate: made,
                                                                     additions: additions,
                                                                     addsOutline: !verification.bookmarks.isEmpty) {
            throw Failure.verification(diff)
        }
        try autoreleasepool {
            let after = try read(qpdf, out, budget)
            try verify(verification.expected, before: verification.before, after: after)
            if !verification.bookmarks.isEmpty {
                guard let document = PDFDocument(url: out), let outline = document.outlineRoot,
                      sameBookmarks(verification.bookmarks, as: outline, in: document) else {
                    throw Failure.verification("the bookmark tree differs")
                }
            }
        }
        try budget.check()
        return out
    }

    private struct VerificationSnapshot {
        let pages: [String]
        let annotationCounts: [Int: Int]
    }

    private struct PatchVerification {
        let before: VerificationSnapshot
        let expected: [Int: [[String: Any]]]
        let bookmarks: [PrintedNavigationPDF.Bookmark]
    }

    private static func writePatch(_ links: [PendingLink], bookmarks: [PrintedNavigationPDF.Bookmark],
                                   original: CGPDFDocument, base: URL, to patch: URL,
                                   budget: PDFChildBudget, qpdf: URL) throws -> PatchVerification? {
        let before = try read(qpdf, base, budget)
        guard original.numberOfPages == before.pages.count else { throw Failure.unreadable }
        var next = before.maxID + 1
        func allocate() -> String {
            defer { next += 1 }
            return "\(next) 0 R"
        }
        var patchObjects: [String: Any] = [:]
        var expected: [Int: [[String: Any]]] = [:]
        var annotationCounts: [Int: Int] = [:]
        for (index, matches) in Dictionary(grouping: links, by: \.source) {
            guard before.pages.indices.contains(index), let page = original.page(at: index + 1),
                  let old = before.value(before.pages[index]) as? [String: Any] else { throw Failure.unreadable }
            let entries = try before.annotations(on: index)
            let taken = try entries.map { entry -> CGRect in
                guard let raw = before.dictionary(entry)?["/Rect"] as? [Double], raw.count == 4 else {
                    throw Failure.unreadable
                }
                return CGRect(x: min(raw[0], raw[2]), y: min(raw[1], raw[3]),
                              width: abs(raw[2] - raw[0]), height: abs(raw[3] - raw[1]))
            }
            let area = page.getBoxRect(.cropBox).intersection(page.getBoxRect(.mediaBox))
            let hits = matches.map { match in
                match.note != nil ? clickable(match.rect, within: area) : navigationHit(match.rect, within: area)
            }
            var added: [String] = []
            for (offset, match) in matches.enumerated() {
                let hit = hits[offset]
                guard !hit.isEmpty, !taken.contains(where: { $0.intersects(hit) }),
                      hits.indices.allSatisfy({ other in
                          other == offset || (match.note != nil && matches[other].note == nil)
                              || !hits[other].intersects(hit)
                      }),
                      before.pages.indices.contains(match.target), let target = original.page(at: match.target + 1) else {
                    continue
                }
                let noteArea = target.getBoxRect(.cropBox).intersection(target.getBoxRect(.mediaBox))
                let focus = match.note ?? noteArea
                guard !focus.isEmpty, noteArea.intersects(focus) else { continue }
                let position = notePosition(focus, bounds: noteArea, rotation: target.rotationAngle)
                let prefix = match.note == nil ? "archivesuite-navigation-" : "archivesuite-note-"
                let object: [String: Any] = [
                    "/Type": "/Annot", "/Subtype": "/Link", "/F": 4,
                    "/Rect": [hit.minX, hit.minY, hit.maxX, hit.maxY].map(Double.init), "/Border": [0, 0, 0],
                    "/P": before.pages[index], "/NM": "u:" + prefix + UUID().uuidString.lowercased(),
                    "/Dest": [before.pages[match.target], "/XYZ", Double(position.x), Double(position.y), NSNull()],
                ]
                let ref = allocate()
                patchObjects["obj:" + ref] = ["value": object]
                expected[index, default: []].append(object)
                added.append(ref)
            }
            if !added.isEmpty {
                annotationCounts[index] = entries.count
                var updated = old
                updated["/Annots"] = entries + added
                patchObjects["obj:" + before.pages[index]] = ["value": updated]
            }
        }
        var addedBookmarks: [PrintedNavigationPDF.Bookmark] = []
        if !bookmarks.isEmpty {
            guard let ref = before.catalogRef, var catalog = before.value(ref) as? [String: Any] else {
                throw Failure.unreadable
            }
            if catalog["/Outlines"] == nil {
                func writeLevel(_ entries: [PrintedNavigationPDF.Bookmark], parent: String) throws -> [String: Any] {
                    guard !entries.isEmpty else { return [:] }
                    let refs = entries.map { _ in allocate() }
                    var descendants = entries.count
                    for (index, entry) in entries.enumerated() {
                        guard before.pages.indices.contains(entry.page),
                              let page = original.page(at: entry.page + 1) else { throw Failure.unreadable }
                        let area = page.getBoxRect(.cropBox).intersection(page.getBoxRect(.mediaBox))
                        guard !area.isEmpty else { throw Failure.unreadable }
                        let position = notePosition(area, bounds: area, rotation: page.rotationAngle)
                        var item = try writeLevel(entry.children, parent: refs[index])
                        descendants += item["/Count"] as? Int ?? 0
                        item["/Title"] = "u:" + entry.title
                        item["/Parent"] = parent
                        item["/Dest"] = [before.pages[entry.page], "/XYZ", Double(position.x), Double(position.y), NSNull()]
                        if index > 0 { item["/Prev"] = refs[index - 1] }
                        if index + 1 < refs.count { item["/Next"] = refs[index + 1] }
                        patchObjects["obj:" + refs[index]] = ["value": item]
                    }
                    return ["/First": refs[0], "/Last": refs[refs.count - 1], "/Count": descendants]
                }

                let root = allocate()
                var outline = try writeLevel(bookmarks, parent: root)
                outline["/Type"] = "/Outlines"
                patchObjects["obj:" + root] = ["value": outline]
                catalog["/Outlines"] = root
                patchObjects["obj:" + ref] = ["value": catalog]
                addedBookmarks = bookmarks
            }
        }
        guard !expected.isEmpty || !addedBookmarks.isEmpty else { return nil }

        let update: [String: Any] = ["qpdf": [
            ["jsonversion": 2, "pushedinheritedpageresources": false, "calledgetallpages": false, "maxobjectid": next - 1],
            patchObjects,
        ]]
        try JSONSerialization.data(withJSONObject: update, options: .withoutEscapingSlashes)
            .write(to: patch, options: .withoutOverwriting)
        let snapshot = VerificationSnapshot(pages: before.pages, annotationCounts: annotationCounts)
        return PatchVerification(before: snapshot, expected: expected, bookmarks: addedBookmarks)
    }

    private static func read(_ qpdf: URL, _ pdf: URL, _ budget: PDFChildBudget) throws -> ObjectGraph {
        try ObjectGraph(SearchableArchival.run(qpdf, ["--json=2", "--json-key=pages", "--json-key=qpdf", pdf.path],
                                               budget: budget, allowWarnings: false))
    }

    private static func clickable(_ marker: CGRect, within bounds: CGRect) -> CGRect {
        guard marker.minX.isFinite, marker.minY.isFinite, marker.width.isFinite, marker.height.isFinite,
              !marker.isEmpty, bounds.contains(marker) else { return .null }
        return marker.insetBy(dx: -max(1, (10 - marker.width) / 2), dy: -max(1, (10 - marker.height) / 2))
            .intersection(bounds)
    }

    private static func navigationHit(_ rect: CGRect, within bounds: CGRect) -> CGRect {
        guard rect.minX.isFinite, rect.minY.isFinite, rect.width.isFinite, rect.height.isFinite,
              !rect.isEmpty, bounds.contains(rect) else { return .null }
        return rect
    }

    private static func sameBookmarks(_ expected: [PrintedNavigationPDF.Bookmark], as outline: PDFOutline,
                                      in document: PDFDocument) -> Bool {
        guard outline.numberOfChildren == expected.count else { return false }
        return expected.enumerated().allSatisfy { index, entry in
            guard let child = outline.child(at: index), let page = child.destination?.page else { return false }
            return child.label == entry.title && document.index(for: page) == entry.page
                && sameBookmarks(entry.children, as: child, in: document)
        }
    }

    private static func notePosition(_ note: CGRect, bounds: CGRect, rotation: Int32) -> CGPoint {
        let leading: CGPoint
        switch rotation {
        case 90: leading = CGPoint(x: note.minX - 12, y: note.minY - 3)
        case 180: leading = CGPoint(x: note.maxX + 3, y: note.minY - 12)
        case 270: leading = CGPoint(x: note.maxX + 12, y: note.maxY + 3)
        default: leading = CGPoint(x: note.minX - 3, y: note.maxY + 12)
        }
        return CGPoint(x: min(max(leading.x, bounds.minX), bounds.maxX),
                       y: min(max(leading.y, bounds.minY), bounds.maxY))
    }

    private static func verify(_ expected: [Int: [[String: Any]]], before: VerificationSnapshot,
                               after: ObjectGraph) throws {
        guard before.pages.count == after.pages.count else { throw Failure.unreadable }
        let destinations = Dictionary(uniqueKeysWithValues: zip(before.pages, after.pages))
        for (index, want) in expected {
            let all = try after.annotations(on: index)
            guard let oldCount = before.annotationCounts[index], all.count == oldCount + want.count else {
                throw Failure.unreadable
            }
            for (entry, old) in zip(all.suffix(want.count), want) {
                guard var actual = after.dictionary(entry), let wantedDest = old["/Dest"] as? [Any],
                      let oldTarget = wantedDest[0] as? String, let target = destinations[oldTarget],
                      let actualRect = actual.removeValue(forKey: "/Rect") as? [Double],
                      let desiredRect = old["/Rect"] as? [Double], sameNumbers(actualRect, desiredRect),
                      let actualDest = actual.removeValue(forKey: "/Dest") as? [Any], actualDest.count == 5,
                      actualDest[0] as? String == target, actualDest[1] as? String == "/XYZ", actualDest[4] is NSNull,
                      let x = actualDest[2] as? Double, let y = actualDest[3] as? Double,
                      sameNumbers([x, y], wantedDest[2...3].compactMap { $0 as? Double }) else {
                    throw Failure.verification("a link's rectangle or target differs")
                }
                var wanted = old
                wanted.removeValue(forKey: "/Rect")
                wanted.removeValue(forKey: "/Dest")
                wanted["/P"] = after.pages[index]
                guard NSDictionary(dictionary: actual).isEqual(to: wanted) else {
                    throw Failure.verification("a link's annotation properties differ")
                }
            }
        }
    }

    private static func sameNumbers(_ actual: [Double], _ expected: [Double]) -> Bool {
        actual.count == expected.count && zip(actual, expected).allSatisfy { abs($0 - $1) < 0.001 }
    }
}
