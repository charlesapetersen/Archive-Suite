import XCTest
@testable import ArchiveReader
import ArchiveCore

/// `LibrarySort.sorted` is decorated with cached collation ranks (W40.fix-reader-list-recompute-at-size).
/// These pin it to the comparator it replaced: the same order for every field, direction and missing
/// facet, across repeated calls that grow, reuse and reset the rank cache.
final class LibrarySortDecoratedTests: XCTestCase {

    // Names chosen to collate equal in pairs (case, zero padding, width) and to need numeric order.
    private let names = ["file1.pdf", "file01.pdf", "File1.pdf", "file2.pdf", "file10.pdf", "file9.pdf",
                         "Émile.pdf", "emile.pdf", "zeta.pdf", "Alpha.pdf", "alpha.pdf", "beta 3.pdf",
                         "beta 20.pdf", "１file.pdf", "1file.pdf", "_x.pdf", "x.pdf"]
    private let tagPool = ["Correspondence", "Budget", "Treasury", "budget", "Memo 2", "Memo 10"]

    private func randomFiles(_ n: Int, seed: UInt64) -> [ArchiveFile] {
        var rng = SeededGenerator(seed: seed)
        return (0..<n).map { i in
            let name = names.randomElement(using: &rng)!
            var raw: [String] = []
            if Bool.random(using: &rng) { raw.append(["Read", "Unread"].randomElement(using: &rng)!) }
            if Int.random(in: 0..<3, using: &rng) > 0 { raw.append(String(Int.random(in: 1950...1953, using: &rng))) }
            if Bool.random(using: &rng) { raw.append("Q\(Int.random(in: 1...3, using: &rng))") }
            for t in tagPool where Int.random(in: 0..<4, using: &rng) == 0 { raw.append(t) }
            // A distinct folder per row keeps paths from collating equal, which the old comparator left
            // to an unstable sort and so has no reference order.
            return ArchiveFile(url: URL(fileURLWithPath: "/corpus/f\(i)/\(name)"), name: name,
                               fileType: ["PDF", "pdf", "JPEG"].randomElement(using: &rng)!,
                               tags: DocumentTags.parse(raw: raw, labelNumber: nil), contentModified: nil)
        }
    }

    func testMatchesTheComparatorItReplaced() {
        XCTAssertEqual(Set(SortField.allCases), [.date, .name, .quality, .readState, .fileType, .subjects,
                                                 .relevance, .flag, .attention, .container, .itemFields],
                       "a new field needs a reference case")
        let fields = SortField.allCases
        var rng = SeededGenerator(seed: 7)
        for round in 0..<60 {
            let files = randomFiles(Int.random(in: 0...300, using: &rng), seed: UInt64(round))
            // The ⚑ and ⚠︎ keys (W40.fix-reader-columns): about a third of the rows each.
            let marks = SortMarks(
                flagged: Set(files.map { UTF8Key($0.path) }.filter { _ in Int.random(in: 0..<3, using: &rng) == 0 }),
                needsAttention: Set(files.map { UTF8Key($0.path) }.filter { _ in Int.random(in: 0..<3, using: &rng) == 0 }),
                // The Container cells (W47.ct-reader-view): a few boxes, some files with none.
                containers: Dictionary(uniqueKeysWithValues: files.compactMap { f in
                    let n = Int.random(in: 0..<6, using: &rng)
                    return n == 0 ? nil : (UTF8Key(f.path), ["Box 2", "Box 10", "Box 2, Folder 1", "box 2", "Carton 3"][n - 1])
                }),
                // The Item fields cells (W49.reader-item-fields-follow): a few titles, some files with none.
                itemFields: Dictionary(uniqueKeysWithValues: files.compactMap { f in
                    let n = Int.random(in: 0..<5, using: &rng)
                    return n == 0 ? nil : (UTF8Key(f.path), ["Annual Report", "annual report · Mary Jones", "Ledger 2",
                                                    "Ledger 10"][n - 1])
                }))
            let depth = Int.random(in: 1...3, using: &rng)
            let descriptors = (0..<depth).map { _ in
                ARSortDescriptor(field: fields.randomElement(using: &rng)!, ascending: Bool.random(using: &rng))
            }
            XCTAssertEqual(LibrarySort.sorted(files, by: descriptors, marks: marks).map(\.url.path),
                           Self.reference(files, by: descriptors, marks: marks).map(\.url.path),
                           "round \(round): \(descriptors)")
        }
    }

    func testFlagAndAttentionSortTheMarkedRowsFirstAndReverse() {
        let files = randomFiles(40, seed: 3)
        let flagged = Set(files.enumerated().filter { $0.offset % 4 == 0 }.map(\.element.path))
        let marks = SortMarks(flagged: Set(flagged.map(UTF8Key.init)), needsAttention: Set(flagged.map(UTF8Key.init)))
        for field in [SortField.flag, .attention] {
            let up = LibrarySort.sorted(files, by: [ARSortDescriptor(field: field, ascending: true)], marks: marks)
            XCTAssertEqual(Set(up.prefix(flagged.count).map(\.path)), flagged, "\(field) ascending: marked rows first")
            let down = LibrarySort.sorted(files, by: [ARSortDescriptor(field: field, ascending: false)], marks: marks)
            XCTAssertEqual(Set(down.suffix(flagged.count).map(\.path)), flagged, "\(field) descending: marked rows last")
        }
        XCTAssertEqual(LibrarySort.sorted(files, by: [ARSortDescriptor(field: .flag)]).map(\.path),
                       files.map(\.path).sorted { $0.localizedStandardCompare($1) == .orderedAscending },
                       "no marks: every row ties and the path decides")
    }

    /// The File tags key is stored per row (W50.rc2-reader-s215-verify); it must stay the column's text.
    func testStoredFileTagsKeyIsTheColumnText() {
        func row(_ raw: [String], catalogue: Bool = false) -> ArchiveFile {
            ArchiveFile(url: URL(fileURLWithPath: "/corpus/a.pdf"), name: "a.pdf", fileType: "PDF",
                        tags: DocumentTags.parse(raw: raw, labelNumber: nil), contentModified: nil,
                        isCatalogue: catalogue)
        }
        let rows = [row(["Unread", "1950", "Budget", "Treasury"]), row(["Q2", "Budget"]), row(["Read", "1951"]),
                    row([]), row(["Budget", " ", "Date Uncertain", "Memo 10"]),
                    row(["Budget", "1952"], catalogue: true)]
        for f in rows {
            let text = f.subjects.joined(separator: ", ")
            XCTAssertEqual(f.subjectsSortKey, text.isEmpty ? nil : text, "\(f.tags.raw)")
        }
        XCTAssertEqual(rows[0].subjectsSortKey, "Budget, Treasury")
        XCTAssertNil(rows[2].subjectsSortKey, "no topical tags: sorts last")
    }

    /// S-241: the File tags sort reads the chips the cell shows (`file.subjects`), so a row showing
    /// "Add tags…" sorts last. Rows are the GUI fixture's tags (`scripts/make-gui-fixture.sh`).
    func testFileTagsKeyIsTheChipsTheCellShows() {
        func row(_ name: String, _ raw: [String], label: Int? = nil) -> ArchiveFile {
            ArchiveFile(url: URL(fileURLWithPath: "/corpus/\(name).pdf"), name: "\(name).pdf", fileType: "PDF",
                        tags: DocumentTags.parse(raw: raw, labelNumber: label), contentModified: nil)
        }
        let rows = [
            row("00001", ["1980", "03 March", "Jerry Brown", "P9", "Read"]),
            row("00002", ["1975", "Economics", "P8", "Unread"]),
            row("00003", ["842", "Medieval Records", "P7", "Read"]),
            row("00004", ["1970s", "DP chapters", "P10", "Unread"]),
            row("00005", ["1981", "06 June", "Day 15", "Jerry Brown", "Economics", "Read"]),
            row("00006", ["1983", "1984", "Orwell Reference", "Unread"]),
            row("00007", ["Box", "Red", "Read"], label: 6),
            row("00008", ["Folder", "Purple", "Read"], label: 3),
            row("00009", ["1979", "Budget Policy"]),
            row("00010", ["1975", "Education Policy", "P8", "Unread"]),
            row("IMG_NOTEXT", ["1990", "OCR Failed", "Unread"]),
            row("IMG_PHOTO", ["Folder", "Purple", "Read"], label: 3),
            row("demoted", ["1950", "Budget", "1951", "Q2", "Q1"]),
        ]
        for f in rows {
            let chips = f.subjects.joined(separator: ", ")
            XCTAssertEqual(f.subjectsSortKey, chips.isEmpty ? nil : chips, "\(f.name) \(f.tags.raw)")
        }
        let up = LibrarySort.sorted(rows, by: [ARSortDescriptor(field: .subjects, ascending: true)])
        XCTAssertEqual(Set(up.suffix(3).map(\.name)), ["00007.pdf", "00008.pdf", "IMG_PHOTO.pdf"],
                       "rows with no chips sort last")
        XCTAssertEqual(up.first?.name, "00006.pdf", "the demoted 1983 is a chip")
        let down = LibrarySort.sorted(rows, by: [ARSortDescriptor(field: .subjects, ascending: false)])
        XCTAssertEqual(Set(down.suffix(3).map(\.name)), ["00007.pdf", "00008.pdf", "IMG_PHOTO.pdf"])
    }

    func testDefaultSortAfterASingleTagEditAndARename() {
        var files = randomFiles(500, seed: 99)
        XCTAssertEqual(LibrarySort.sorted(files, by: LibrarySort.default).map(\.url.path),
                       Self.reference(files, by: LibrarySort.default).map(\.url.path))
        let f = files[17]
        files[17] = ArchiveFile(url: f.url, name: f.name, fileType: f.fileType,
                                tags: DocumentTags.parse(raw: ["1949", "Read"], labelNumber: nil), contentModified: nil)
        files[18] = ArchiveFile(url: URL(fileURLWithPath: "/corpus/renamed/a brand new name.pdf"),
                                name: "a brand new name.pdf", fileType: "PDF", tags: files[18].tags, contentModified: nil)
        for d in [LibrarySort.default, [ARSortDescriptor(field: .name, ascending: false)]] {
            XCTAssertEqual(LibrarySort.sorted(files, by: d).map(\.url.path), Self.reference(files, by: d).map(\.url.path))
        }
    }

    func testRanksFollowLocalizedStandardCompareAcrossCallsAndAReset() {
        let ranks = CollationRanks(limit: 40)
        var seen: [String] = []
        var rng = SeededGenerator(seed: 3)
        // Small batches take the binary-search path, the large one the merge; the limit forces a reset.
        for batch in [3, 1, 2, 80, 1, 5, 30, 2] {
            let strings = (0..<batch).map { _ in names.randomElement(using: &rng)! + String(Int.random(in: 0..<30, using: &rng)) }
            seen += strings
            let all = Array(Set(seen))
            let r = ranks.ranks(for: [all])[0]
            for a in all.indices { for b in all.indices {
                let expected = all[a].localizedStandardCompare(all[b])
                let got: ComparisonResult = r[a] < r[b] ? .orderedAscending : (r[a] > r[b] ? .orderedDescending : .orderedSame)
                XCTAssertEqual(got, expected, "\(all[a]) vs \(all[b]) after a batch of \(batch)")
            } }
            XCTAssertLessThanOrEqual(ranks.count, max(40, all.count))
        }
        XCTAssertEqual(ranks.ranks(for: [[nil, "a"]])[0][0], Int.max, "a missing value ranks last")
    }

    func testCanonicallyEqualSpellingsAreTwoKeysRankedAsTheComparatorOrdersThem() {
        let composed = "Caf\u{E9}.pdf", decomposed = "Cafe\u{301}.pdf"
        XCTAssertEqual(composed, decomposed, "String equality is canonical")
        XCTAssertNotEqual(UTF8Key(composed), UTF8Key(decomposed), "the byte key is not")
        XCTAssertEqual(UTF8Key(composed), UTF8Key(String(decoding: Array(composed.utf8), as: UTF8.self)))
        let strings = [composed, decomposed, "Cafe.pdf", "Cafz.pdf"]
        let r = CollationRanks().ranks(for: [strings])[0]
        for a in strings.indices { for b in strings.indices {
            let got: ComparisonResult = r[a] < r[b] ? .orderedAscending : (r[a] > r[b] ? .orderedDescending : .orderedSame)
            XCTAssertEqual(got, strings[a].localizedStandardCompare(strings[b]), "\(a) vs \(b)")
        } }
    }

    // MARK: - The comparator `sorted` used before the decoration, kept as the reference

    private static func reference(_ files: [ArchiveFile], by descriptors: [ARSortDescriptor],
                                  marks: SortMarks = SortMarks()) -> [ArchiveFile] {
        guard !descriptors.isEmpty else { return files }
        func nilLast<T>(_ x: T?, _ y: T?, _ c: (T, T) -> ComparisonResult) -> ComparisonResult {
            switch (x, y) {
            case let (xv?, yv?): return c(xv, yv)
            case (nil, nil): return .orderedSame
            case (nil, _): return .orderedDescending
            case (_, nil): return .orderedAscending
            }
        }
        func cmp<T: Comparable>(_ x: T, _ y: T) -> ComparisonResult {
            x < y ? .orderedAscending : (x > y ? .orderedDescending : .orderedSame)
        }
        func dir(_ r: ComparisonResult, _ asc: Bool) -> ComparisonResult {
            if asc || r == .orderedSame { return r }
            return r == .orderedAscending ? .orderedDescending : .orderedAscending
        }
        func subjects(_ f: ArchiveFile) -> String? {
            let s = f.subjects.joined(separator: ", "); return s.isEmpty ? nil : s
        }
        return files.sorted { a, b in
            for d in descriptors {
                let r: ComparisonResult
                switch d.field {
                case .date: r = nilLast(a.sortDate, b.sortDate) { dir(cmp($0, $1), d.ascending) }
                case .quality: r = nilLast(a.quality, b.quality) { dir(cmp($0, $1), d.ascending) }
                case .name: r = dir(a.name.localizedStandardCompare(b.name), d.ascending)
                case .fileType: r = dir(a.fileType.localizedStandardCompare(b.fileType), d.ascending)
                case .readState: r = nilLast(a.readState?.rawValue, b.readState?.rawValue) { dir($0.localizedStandardCompare($1), d.ascending) }
                case .subjects: r = nilLast(subjects(a), subjects(b)) { dir($0.localizedStandardCompare($1), d.ascending) }
                case .flag: r = dir(cmp(marks.flagged.contains(UTF8Key(a.path)) ? 0 : 1, marks.flagged.contains(UTF8Key(b.path)) ? 0 : 1), d.ascending)
                case .attention:
                    r = dir(cmp(marks.needsAttention.contains(UTF8Key(a.path)) ? 0 : 1, marks.needsAttention.contains(UTF8Key(b.path)) ? 0 : 1), d.ascending)
                case .container:
                    r = nilLast(marks.containers[UTF8Key(a.path)], marks.containers[UTF8Key(b.path)]) { dir($0.localizedStandardCompare($1), d.ascending) }
                case .itemFields:
                    r = nilLast(marks.itemFields[UTF8Key(a.path)], marks.itemFields[UTF8Key(b.path)]) { dir($0.localizedStandardCompare($1), d.ascending) }
                case .relevance: r = .orderedSame
                }
                if r != .orderedSame { return r == .orderedAscending }
            }
            return a.url.path.localizedStandardCompare(b.url.path) == .orderedAscending
        }
    }
}

/// SplitMix64, so a failing round reproduces.
private struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed &+ 0x9E37_79B9_7F4A_7C15 }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
