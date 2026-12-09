import XCTest

/// S-221 (`W50.rc2-notes-s221-verify`): the note list's default columns fit beside the sidebar without a horizontal
/// scroll, as the surface budget asks for a 13–14" laptop (root CLAUDE.md, "Progressive disclosure", rule 5). Two
/// sizes, each with the fresh-launch panes (sidebar shown, inspector closed, default pane widths): the window's
/// minimum, which is also where it opens with no saved size, and a 13" MacBook Pro's whole screen (1440 × 900).
/// A window size is always given, because the VM restores the last test's frame. Before the fix the Tags column ran
/// 294 pt past the list at 1440 × 900. XCUITest reports only the visible part of the table's frame, so the check is
/// on the cells' edges. Read-only.
final class ListColumnsFitUITests: NotesFixtureUITestCase {

    private var windowArguments: [String] = []
    override var layoutLaunchArguments: [String] {
        ["-an.layoutMode", Layout.sideBySide.rawValue, "-an.showInspector", "NO", "-an.showTree", "YES",
         "-an.treeWidth", "220", "-an.detailWidth", "360"]
    }
    override var extraLaunchArguments: [String] { windowArguments }

    func testDefaultColumnsFitAtTheMinimumWindow() throws {
        // Below the window's minimum: the restore clamps it up to the minimum (`NotesBrowserView.configureWindow`).
        windowArguments = ["-an.windowWidth", "800", "-an.windowHeight", "700"]
        try withFixture { assertDefaultColumnsFit("minimum") }
    }

    func testDefaultColumnsFitAt13InchScreenWidth() throws {
        windowArguments = ["-an.windowWidth", "1440", "-an.windowHeight", "900"]
        try withFixture { assertDefaultColumnsFit("1440x900") }
    }

    private func assertDefaultColumnsFit(_ size: String) {
        let window = mainWindow
        let table = self.table
        XCTAssertTrue(table.waitForExistence(timeout: 15), "the note list should be shown")
        let id = Self.idPlain
        let quality = window.descendants(matching: .any)["an.cell.quality.\(id)"]
        let date = window.descendants(matching: .any)["an.cell.date.\(id)"]
        XCTAssertTrue(quality.waitForExistence(timeout: 10), "the Quality cell should exist")
        // The list's frame settles after the window restores its size.
        _ = pollUntil(timeout: 5) { !table.frame.isEmpty && !quality.frame.isEmpty }
        // The list's scroll view: the one whose frame holds the table's top-left corner.
        let corner = CGPoint(x: table.frame.minX + 1, y: table.frame.minY + 1)
        let scrolls = window.scrollViews.allElementsBoundByIndex
        guard let scroll = scrolls.filter({ $0.frame.contains(corner) }).min(by: { $0.frame.width < $1.frame.width })
        else {
            XCTFail("the note list's scroll view should be found: table \(table.frame), "
                    + "scroll views \(scrolls.map(\.frame))")
            return
        }
        // The clip: the scroll view less a legacy vertical scroller, which is always shown (an overlay one is not).
        let vertical = scroll.scrollBars.allElementsBoundByIndex.first { $0.frame.height > $0.frame.width }
        var visible = scroll.frame
        if let vertical, vertical.frame.minX > visible.midX { visible.size.width = vertical.frame.minX - visible.minX }
        let tags = window.descendants(matching: .any)["an.cell.tags.\(id)"]
        print("[fit] \(size): window \(window.frame.size), list \(visible), table \(table.frame), "
              + "date \(date.frame), quality \(quality.frame), tags \(tags.exists ? tags.frame : .zero)")
        shot("S221-columns-\(size)")
        // The last default column ends inside the list, so nothing needs a horizontal scroll.
        XCTAssertTrue(tags.exists && !tags.frame.isEmpty, "the plain note's Tags cell should be laid out (\(size))")
        for (name, cell) in [("Date", date), ("Quality", quality), ("Tags", tags)] {
            XCTAssertFalse(cell.frame.isEmpty, "the \(name) cell should be laid out (\(size))")
            XCTAssertLessThanOrEqual(cell.frame.maxX, visible.maxX + 1,
                                     "the \(name) column should end inside the list (\(size)): cell \(cell.frame), "
                                     + "list \(visible)")
        }
    }

    private func shot(_ name: String) {
        let screenshot = mainWindow.screenshot()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(name).png")
        try? screenshot.pngRepresentation.write(to: url)
        print("[shot] \(name): wrote \(url.path)")
    }
}
