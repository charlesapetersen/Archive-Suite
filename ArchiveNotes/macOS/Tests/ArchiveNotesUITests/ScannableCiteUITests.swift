import AppKit
import XCTest

final class ScannableCiteUITests: NotesFixtureUITestCase {
    func testInspectorCopiesScannableCite() throws {
        try withFixture {
            try requireCanonicalScratchFixtureForStoreWrites()
            _ = selectItem(uuid: Self.idZotero)
            let showAttach = mainWindow.descendants(matching: .any)["an.zotero.note.showAttach"].firstMatch
            XCTAssertTrue(showAttach.waitForExistence(timeout: 8))
            mainWindow.descendants(matching: .any)["an.inspector"].firstMatch.scroll(byDeltaX: 0, deltaY: -600)
            showAttach.click()
            let input = app.textFields["an.zotero.note.link"]
            XCTAssertTrue(input.waitForExistence(timeout: 8))
            input.click()
            input.typeText("zotero://select/library/items/ABCD1234")
            app.buttons["an.zotero.note.attach"].click()
            let chip = app.buttons["an.zotero.chip.ABCD1234"]
            XCTAssertTrue(chip.waitForExistence(timeout: 8))
            XCTAssertTrue(pollUntil(timeout: 8) { chip.label.contains("Citation for archive-notes-ui-test.") })
            let markdown = try XCTUnwrap(rawMarkdown(inItemDir: Self.idZotero))

            NSPasteboard.general.clearContents()
            chip.rightClick()
            let copy = app.menuItems["Copy Scannable Cite"].firstMatch
            XCTAssertTrue(copy.waitForExistence(timeout: 5))
            let screenshot = FileManager.default.temporaryDirectory.appendingPathComponent("scannable-cite-inspector-menu.png")
            try XCUIScreen.main.screenshot().pngRepresentation.write(to: screenshot)
            print("[shot] scannable-cite-inspector-menu: wrote \(screenshot.path)")
            copy.click()

            XCTAssertTrue(pollUntil(timeout: 8) {
                NSPasteboard.general.string(forType: .string) == "{ | Lovelace, 1843 | | |zu:12345:ABCD1234}"
            })
            XCTAssertEqual(rawMarkdown(inItemDir: Self.idZotero), markdown)
        }
    }
}
