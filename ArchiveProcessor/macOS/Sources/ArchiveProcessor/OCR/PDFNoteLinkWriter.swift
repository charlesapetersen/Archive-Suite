import ArchiveCore
import CoreGraphics
import Foundation
import ProcessorCore
import PDFKit
import VisionOCRKit

/// The optional printed-note pass can leave a usable PDF even when it could not finish.
struct NoteLinkReport: Equatable, Sendable {
    enum Failure: String, Codable, Sendable {
        case missingQPDF, unreadablePDF, scanTimedOut, patchFailed, mergeUnavailable

        var message: String {
            switch self {
            case .missingQPDF: return "qpdf, the tool needed to add links, was unavailable"
            case .unreadablePDF: return "the PDF could not be opened for note linking"
            case .scanTimedOut: return "the scan for printed notes ran out of time"
            case .patchFailed: return "the new links could not be saved and verified"
            case .mergeUnavailable: return "the pages could not be assembled for note linking"
            }
        }
    }

    /// One-based PDF page numbers. Text-only pages are excluded.
    var unreadPages: [Int] = []
    var failure: Failure? = nil

    var hasWarning: Bool { failure != nil || !unreadPages.isEmpty }

    func details(pageLimit: Int = .max) -> String? {
        guard !unreadPages.isEmpty else { return failure?.message }
        let pages = unreadPages.prefix(pageLimit).map(String.init).joined(separator: ", ")
        let more = unreadPages.count > pageLimit ? " +\(unreadPages.count - pageLimit) more" : ""
        let unread = "PDF page\(unreadPages.count == 1 ? "" : "s") \(pages)\(more) could not be read"
        return failure.map { "\(unread) and \($0.message)" } ?? unread
    }
}

/// Adds only verified, borderless intra-document links to a private PDF/A candidate.
enum PDFNoteLinkWriter {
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
            case .verification(let why): return "Note links did not read back: " + why
            }
        }
    }

    /// Keep the original staged PDF if the optional link pass fails. Cancellation stops publication.
    static func linkedCandidate(_ base: URL, budget: PDFChildBudget,
                                scans: [Int: Scan] = [:],
                                qpdf: URL? = CompressedPage.qpdf,
                                read: ((CGPDFPage, Int) throws -> PrintedNoteLinks.Page?)? = nil)
        throws -> (url: URL, report: NoteLinkReport) {
        try Task.checkCancellation()
        guard let doc = PDFDocument(url: base), let ref = doc.documentRef else {
            return (base, NoteLinkReport(failure: .unreadablePDF))
        }
        let reader: (CGPDFPage, Int) throws -> PrintedNoteLinks.Page? = read ?? { scan, index in
            let lines: [PrintedNoteLinks.Line]?
            if case .cached(let cached)? = scans[index] { lines = cached } else { lines = nil }
            return try PrintedNoteLinks.read(scan, index: index, cachedLines: lines)
        }
        let roles = PDFPageRole.roles(of: doc)
        let scanIndices = roles.indices.filter { roles[$0] != .text }
        let eligible = scanIndices.filter { scans[$0] != .skip }
        guard !eligible.isEmpty else { return (base, .init()) }
        guard let qpdf else { return (base, NoteLinkReport(failure: .missingQPDF)) }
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
                    let page = try autoreleasepool { try reader(scan, index) }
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
            return (base, NoteLinkReport(unreadPages: unread.sorted().map { $0 + 1 }, failure: .scanTimedOut))
        }

        let links = PrintedNoteLinks.find(in: evidence, unread: unread) +
            BibliographyCitationLinks.find(in: evidence, unread: unread)
        try Task.checkCancellation()
        var report = NoteLinkReport(unreadPages: unread.sorted().map { $0 + 1 })
        do {
            return (try append(links, to: base, budget: budget, qpdf: qpdf), report)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            try Task.checkCancellation()
            NSLog("ArchiveProcessor: kept the PDF without new note links (%@)", error.localizedDescription)
            report.failure = .patchFailed
            return (base, report)
        }
    }

    /// Caller owns the staging directory. A second pass over the same file skips occupied hit rectangles.
    static func append(_ links: [PrintedNoteLinks.Link], to base: URL, budget: PDFChildBudget,
                       qpdf: URL) throws -> URL {
        guard !links.isEmpty else { return base }
        guard let original = CGPDFDocument(base as CFURL) else { throw Failure.unreadable }
        let dir = base.deletingLastPathComponent()
        let patch = dir.appendingPathComponent("note-links.json")
        let out = dir.appendingPathComponent("with-note-links.pdf")

        // Drain the full pre-edit graph and temporary Foundation objects before rewriting or reading back.
        let verification = try autoreleasepool {
            try writePatch(links, original: original, base: base, to: patch, budget: budget, qpdf: qpdf)
        }
        guard let verification else { return base }
        try SearchableArchival.run(qpdf, [base.path, "--update-from-json=" + patch.path, "--stream-data=preserve",
                                         "--newline-before-endstream", out.path], budget: budget, allowWarnings: false)

        try budget.check()
        guard let made = CGPDFDocument(out as CFURL) else { throw Failure.unreadable }
        let additions = verification.expected.mapValues(\.count)
        if let diff = ReOCRPreservationCheck.appendedNoteLinkProblems(original: original, candidate: made,
                                                                     additions: additions) {
            throw Failure.verification(diff)
        }
        try autoreleasepool {
            let after = try read(qpdf, out, budget)
            try verify(verification.expected, before: verification.before, after: after)
        }
        return out
    }

    private struct VerificationSnapshot {
        let pages: [String]
        let annotationCounts: [Int: Int]
    }

    private struct PatchVerification {
        let before: VerificationSnapshot
        let expected: [Int: [[String: Any]]]
    }

    private static func writePatch(_ links: [PrintedNoteLinks.Link], original: CGPDFDocument, base: URL,
                                   to patch: URL, budget: PDFChildBudget, qpdf: URL) throws -> PatchVerification? {
        let before = try read(qpdf, base, budget)
        guard original.numberOfPages == before.pages.count else { throw Failure.unreadable }
        var next = before.maxID + 1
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
            let hits = matches.map { match in clickable(match.marker, within: area) }
            var added: [String] = []
            for (offset, match) in matches.enumerated() {
                let hit = hits[offset]
                guard !hit.isEmpty, !taken.contains(where: { $0.intersects(hit) }),
                      hits.indices.allSatisfy({ $0 == offset || !hits[$0].intersects(hit) }),
                      before.pages.indices.contains(match.target), let target = original.page(at: match.target + 1) else {
                    continue
                }
                let noteArea = target.getBoxRect(.cropBox).intersection(target.getBoxRect(.mediaBox))
                guard !match.note.isEmpty, noteArea.intersects(match.note) else { continue }
                let position = notePosition(match.note, bounds: noteArea, rotation: target.rotationAngle)
                let object: [String: Any] = [
                    "/Type": "/Annot", "/Subtype": "/Link", "/F": 4,
                    "/Rect": [hit.minX, hit.minY, hit.maxX, hit.maxY].map(Double.init), "/Border": [0, 0, 0],
                    "/P": before.pages[index], "/NM": "u:archivesuite-note-" + UUID().uuidString.lowercased(),
                    "/Dest": [before.pages[match.target], "/XYZ", Double(position.x), Double(position.y), NSNull()],
                ]
                let ref = "\(next) 0 R"
                next += 1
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
        guard !expected.isEmpty else { return nil }

        let update: [String: Any] = ["qpdf": [
            ["jsonversion": 2, "pushedinheritedpageresources": false, "calledgetallpages": false, "maxobjectid": next - 1],
            patchObjects,
        ]]
        try JSONSerialization.data(withJSONObject: update, options: .withoutEscapingSlashes)
            .write(to: patch, options: .withoutOverwriting)
        let snapshot = VerificationSnapshot(pages: before.pages, annotationCounts: annotationCounts)
        return PatchVerification(before: snapshot, expected: expected)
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
