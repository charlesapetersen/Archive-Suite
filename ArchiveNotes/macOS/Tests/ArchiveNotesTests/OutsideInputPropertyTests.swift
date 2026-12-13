import AppKit
import ArchiveCore
import ArchiveNotesCore
import Testing
@testable import ArchiveNotes

@MainActor
struct OutsideInputPropertyTests {
    nonisolated static let iterations = ProcessInfo.processInfo.environment["ARCHIVE_INPUT_FUZZ_LONG"] == "1" ? 2_048 : 64

    @Test func generatedHebrewDatesRoundTripThroughStoredDays() throws {
        let seed: UInt64 = 0x50C3_DA7E
        var rng = NoteFuzzRNG(seed: seed)
        for index in 0..<Self.iterations {
            let stored = "\(rng.int(1900...2099))-\(rng.int(1...12))-\(rng.int(1...28))"
            let context = "seed \(seed), case \(index), stored day \(stored)"
            let fields = try #require(DateFieldEntry.fields(storedDate: stored, calendar: .hebrew), "\(context)")
            let date = "\(fields.yearText)-\(fields.month)-\(fields.dayText)"
            let resolved = DateFieldEntry.resolve(date, calendar: .hebrew)
            #expect(resolved.calendar == .hebrew && resolved.typed == .date(fields, .day), "\(context), \(date)")
            #expect(DateFieldEntry.commit(typed: resolved.typed, calendar: resolved.calendar, storedDate: nil).0 ==
                    .write(stored), "\(context), \(date)")
            let invalid = DateFieldEntry.commit(yearText: fields.yearText, month: fields.month,
                                                dayText: rng.pick(["0", "32", "\(Int.max)0", "x", ""]),
                                                precision: .day, calendar: .hebrew, storedDate: stored)
            #expect(invalid == .keep, "\(context)")
            let largeYear = String(Int.max - index)
            #expect(DateFieldEntry.monthChoices(yearText: largeYear, calendar: .hebrew).isEmpty, "\(context)")
            let oversized = DateFieldEntry.resolve("\(largeYear)-\(fields.month)-\(fields.dayText)", calendar: .hebrew)
            guard case .unreadable = oversized.typed else {
                Issue.record("Expected a date validation error for \(largeYear), \(context)")
                continue
            }
            #expect(DateFieldEntry.commit(typed: oversized.typed, calendar: oversized.calendar, storedDate: stored).0 ==
                    .keep, "\(context)")
        }
    }

    @Test func generatedExportNamesFitAndOutOfRangeRatingsHaveNoStars() {
        let seed: UInt64 = 0x50C3_0208
        var rng = NoteFuzzRNG(seed: seed)
        let id = UUID()
        let characters = ["史", "ש", "ا", "e\u{0301}", "👩🏽‍💻"]
        for index in 0..<Self.iterations {
            let title = (0..<rng.int(60...140)).map { _ in rng.pick(characters) }.joined()
            let stem = NoteExportComposer.fileName(for: "\0" + title + "\0")
            let context = "seed \(seed), case \(index), \(title.debugDescription)"
            #expect(!stem.isEmpty && (stem + " 99.html").utf8.count <= 255, "\(context)")
            #expect(Array(stem.utf8) == Array(title.prefix(stem.count).utf8), "\(context)")
            let quality = rng.pick([nil, Int.min + index, Int.max - index, 0, 4, 1, 2, 3] as [Int?])
            let display = QualityInlineMenu(itemID: id, quality: quality, onSet: { _ in }).ratingDisplay
            let stars = quality.flatMap { (1...3).contains($0) ? $0 : nil }
            #expect(display.isRated == (stars != nil), "case \(index), rating \(String(describing: quality))")
            #expect(display.label == (stars.map { String(repeating: "★", count: $0) } ?? "—"), "\(context)")
            #expect(display.accessibilityValue == (stars.map { "Quality \($0)" } ?? "None"), "\(context)")
        }
    }

    @Test func generatedPreviewPagesClampBeforeIndexArithmetic() {
        let seed: UInt64 = 0x50C3_0129
        var rng = NoteFuzzRNG(seed: seed)
        print("Notes outside-input iterations: \(Self.iterations)")
        for index in 0..<Self.iterations {
            let pages = rng.int(1...1_000)
            let inRange = rng.int(1...pages)
            let inputs: [(Int?, Int)] = [(inRange, inRange - 1), (Int.max, pages - 1),
                                         (Int.min, 0), (0, 0), (nil, 0)]
            for (page, expected) in inputs {
                #expect(NotesPDFPaneController.clampedPageIndex(oneBased: page, pageCount: pages) == expected,
                        "seed \(seed), case \(index), page \(String(describing: page)), count \(pages)")
                #expect(NotesPDFPaneController.clampedPageIndex(oneBased: page, pageCount: 0) == 0)
            }
        }
    }

    @Test func generatedZoteroLinksKeepTheirItemAndPage() {
        let seed: UInt64 = 0x50C3_0174
        var rng = NoteFuzzRNG(seed: seed)
        let alphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        for index in 0..<Self.iterations {
            let key = String((0..<8).map { _ in rng.pick(alphabet) })
            let group = rng.int(2...100_000)
            let page = rng.pick([rng.int(1...2_000), Int.max])
            let path = index.isMultiple(of: 2) ? "library/items/\(key)" : "groups/\(group)/items/\(key)"
            let library: ZoteroLibrary = index.isMultiple(of: 2) ? .user : .group(group)
            let select = "zotero://select/\(path)"
            let context = "seed \(seed), case \(index), \(select), page \(page)"
            let link = ZoteroSelectLink.parse(" \(select)\n")
            #expect(link?.itemKey == key && link?.library == library && link?.selectLink == select, "\(context)")
            let pdf = ZoteroSelectLink.parse("zotero://open-pdf/\(path)?page=\(page)")
            #expect(pdf?.kind == .attachment && pdf?.page == page && pdf?.selectLink == select, "\(context)")
            let damaged = ZoteroSelectLink.parse("zotero://open-pdf/\(path)?page=\(Int.max)\(index)")
            #expect(damaged?.itemKey == key && damaged?.page == nil, "\(context)")
            #expect(ZoteroSelectLink.parse(select + "X") == nil, "\(context)")
        }
    }

    @Test func generatedRichPasteKeepsProvenanceAndFallsBackOnBrokenJSON() throws {
        let seed: UInt64 = 0x50C3_0175
        var rng = NoteFuzzRNG(seed: seed)
        let id = try #require(UUID(uuidString: "7f3a9c21-4b5e-4a8c-9d3f-1e2a6b7c8d9e"))
        let board = NSPasteboard(name: .init("outside-input-\(UUID())"))
        defer { board.releaseGlobally() }
        let type = NSPasteboard.PasteboardType(ArchiveLinkUTI.type)
        let thumbnail = Data([1, 2, 3])
        for index in 0..<Self.iterations {
            let page = rng.pick([nil, 1, rng.int(2...1_024), Int.max] as [Int?])
            let rel = "Box \(index)/\(rng.pick(["Café", "Cafe\u{0301}", "史料", "a & b"])).pdf"
            let link = DurableLink.readerReveal(rootGUID: id, relativePath: rel, page: page).url.absoluteString
            let agrees = index.isMultiple(of: 2)
            let validThumb = !index.isMultiple(of: 3)
            let payload = ArchiveLinkPayload(entries: [
                .init(link: link, display: "Rich entry", page: agrees ? page : Int.min,
                      thumbPNGBase64: validThumb ? thumbnail.base64EncodedString() : "%"),
                .init(link: "https://example.invalid/\(index)", display: "Unrelated"),
            ])
            let data = try JSONEncoder().encode(payload)
            let broken = index.isMultiple(of: 5)
            let item = NSPasteboardItem()
            #expect(item.setData(broken ? Data(data.dropLast()) : data, forType: type))
            #expect(item.setString(link, forType: .string))
            board.clearContents()
            try #require(board.writeObjects([item]))
            let entries = SourceBlockPaster.readPasteboard(from: board)
            let context = "seed \(seed), case \(index), \(link), broken JSON \(broken)"
            #expect(entries.count == 1, "\(context)")
            let entry = try #require(entries.first, "\(context)")
            #expect(entry.anchor.link == link && entry.anchor.page == page, "\(context)")
            #expect(entry.kind == (page == nil ? .readerDoc : .readerPage), "\(context)")
            #expect((entry.anchor.display == "Rich entry") == (agrees && !broken), "\(context)")
            #expect(entry.thumbnailData == (agrees && !broken && validThumb ? thumbnail : nil), "\(context)")
        }
    }
}
