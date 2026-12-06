import XCTest
@testable import ArchiveNotes
@testable import ArchiveNotesCore

/// W40.fix-notes-tag-entry: the tags Notes' tag field suggests.
@MainActor
final class NoteTagSuggestionsTests: XCTestCase {
    private func summary(_ tags: [String]) -> ItemSummary {
        ItemSummary(id: UUID(), title: "T", kind: .note, date: nil, datePrecision: nil, dateUncertain: false,
                    sortDate: nil, quality: nil, created: Date(), modified: Date(), mtime: 0,
                    managedTags: tags)
    }

    func testSuggestsOtherNotesTagsMostUsedFirstInTheirSavedForm() {
        let note = summary(["Intel"])
        let others = [summary(["intel", "silicon valley"]), summary(["Silicon Valley", "corporate culture"]),
                      summary(["computing history", "silicon valley"])]
        XCTAssertEqual(NoteTagBar.suggestions(for: note, in: [note] + others),
                       ["Silicon Valley", "Computing History", "Corporate Culture"],
                       "own tags left out (any case), variants merged in the form a save writes, most used first")
    }

    func testANoteAloneHasNoSuggestions() {
        let note = summary(["Intel"])
        XCTAssertEqual(NoteTagBar.suggestions(for: note, in: [note]), [])
    }

    func testSeedAddsUnusedSuggestionsAfterUsedTags() {
        let note = summary(["On This Note"])
        let other = summary(["biology", "On This Note"])
        let seed = ["Biology", "10 Letters", "On This Note"]
        XCTAssertEqual(NoteTagBar.suggestions(for: note, in: [note, other], seed: seed),
                       ["Biology", "10 Letters"])
        XCTAssertEqual(NoteTagChipsField.suggestions(in: [other], seed: seed),
                       ["On This Note", "biology", "10 Letters"])
    }

    /// W40.fix-notes-tag-fields: the filter bar's and Advanced Search's tag field suggest every tag on a note, in
    /// each spelling a note has, since the filter bar matches a tag's spelling exactly.
    func testSearchFieldsSuggestEveryTagInEachSpellingMostUsedFirst() {
        let items = [summary(["Intel", "Silicon Valley"]), summary(["intel", "Silicon Valley", "Silicon Valley"]),
                     summary(["Computing History", " "]), summary([])]
        XCTAssertEqual(NoteTagChipsField.suggestions(in: items),
                       ["Silicon Valley", "Computing History", "Intel", "intel"],
                       "counted once per note, blank tags dropped, ties by name")
        XCTAssertEqual(NoteTagChipsField.suggestions(in: []), [])
    }
}
