import Testing
import AppKit
@testable import ArchiveNotes

/// S-221 (`W50.rc2-notes-s221-verify`): the note list's default columns fit the list without a horizontal scroll.
/// The widths and minimums are the note window's default columns (Kind, Title, Date, Quality, Tags) and the Extracts
/// window's (the same with Sources), as `NotesTableView.makeNSView` declares them.
struct NotesColumnFitTests {
    private static let spacing: CGFloat = 8
    private static let noteColumns: [NotesColumnFit.Column] = [
        .init(preferred: 28, min: 26, max: 34), .init(preferred: 300, min: 140, max: 800),
        .init(preferred: 140, min: 90, max: 220), .init(preferred: 90, min: 64, max: 120),
        .init(preferred: 280, min: 80, max: 600),
    ]
    private static var extractColumns: [NotesColumnFit.Column] {
        var columns = noteColumns
        columns.insert(.init(preferred: 70, min: 50, max: 120), at: 4)
        return columns
    }
    private static func available(clip: CGFloat, _ columns: [NotesColumnFit.Column]) -> CGFloat {
        clip - CGFloat(columns.count) * spacing
    }

    @Test func tooWideColumnsShrinkToTheListAtItsFloor() {
        // 540 pt list floor less a legacy vertical scroller: the 523 pt clip the VM shows.
        for columns in [Self.noteColumns, Self.extractColumns] {
            let available = Self.available(clip: 523, columns)
            let widths = NotesColumnFit.widths(columns, available: available)
            #expect(widths.reduce(0, +) <= available)
            #expect(widths.reduce(0, +) >= available - 1, "the fitted columns should fill the list")
            for (width, column) in zip(widths, columns) {
                #expect(width >= column.min && width <= column.max)
                #expect(width == width.rounded(), "whole points, so the table never comes out a point too wide")
            }
        }
    }

    @Test func theTitleAndTagsGiveMostOfTheWidth() {
        let widths = NotesColumnFit.widths(Self.noteColumns, available: Self.available(clip: 523, Self.noteColumns))
        #expect(widths[0] >= 26, "the icon column keeps its width")
        #expect(widths[1] > widths[4], "the title keeps the most room")
        #expect(widths[1] >= 160 && widths[3] >= 64)
    }

    @Test func aWideListKeepsThePreferredWidthsAndTheLastColumnTakesTheRest() {
        let available = Self.available(clip: 1000, Self.noteColumns)
        let widths = NotesColumnFit.widths(Self.noteColumns, available: available)
        #expect(Array(widths.dropLast()) == [28, 300, 140, 90])
        #expect(widths.last == 280 + (available - 838))
        // Wider than the last column's maximum: the table is narrower than the list, which needs no scroll either.
        let huge = NotesColumnFit.widths(Self.noteColumns, available: 3000)
        #expect(huge.last == 600)
    }

    @Test func minimumsThatCannotFitAreKept() {
        let widths = NotesColumnFit.widths(Self.noteColumns, available: 100)
        #expect(widths == Self.noteColumns.map(\.min))
        #expect(NotesColumnFit.widths([], available: 100).isEmpty)
    }

    /// The fit's arithmetic: a plain-style table is as wide as its shown columns plus one cell spacing each.
    @MainActor @Test func aPlainTableIsItsColumnsPlusTheirSpacing() {
        let table = NSTableView()
        table.style = .plain
        table.intercellSpacing = NSSize(width: Self.spacing, height: 2)
        for (index, width) in [28.0, 170, 99, 68, 118].enumerated() {
            let column = NSTableColumn(identifier: .init("c\(index)"))
            column.minWidth = 10
            column.width = width
            table.addTableColumn(column)
        }
        let hidden = NSTableColumn(identifier: .init("hidden"))
        hidden.width = 70
        hidden.isHidden = true
        table.addTableColumn(hidden)
        let shown = table.tableColumns.filter { !$0.isHidden }
        let expected = shown.reduce(0) { $0 + $1.width } + CGFloat(shown.count) * Self.spacing
        #expect(table.rect(ofColumn: shown.count - 1).maxX == expected)
    }
}
