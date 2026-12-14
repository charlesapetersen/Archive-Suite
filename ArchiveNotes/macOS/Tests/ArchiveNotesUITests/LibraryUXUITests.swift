import XCTest
import AppKit

/// W49.notes-library-ux — which library is open, File ▸ Open Recent and Reveal Library in Finder, in the VM on the
/// scratch fixture (`AN-GUI-Fixture`). The fixture is never put on the app's own Open Recent list
/// (`RootFolderStore`), so its list is empty here; `RecentLibrariesTests.testLaunchRecordsTheLibraryItOpens`
/// checks that a library a launch opens is listed. (Checking the list after `ChooseStoreFolderUITests`' relaunch
/// made that test's relaunch come up without the harness arguments in 7 of 8 VM runs, for a reason not found, so
/// that test is left as it was.)
final class LibraryVisibilityUITests: NotesFixtureUITestCase {

    func testTheOpenLibraryIsNamedAndTheLibraryCommandsAreThere() throws {
        try withFixture {
            XCTAssertTrue(mainWindow.waitForExistence(timeout: 10))
            let library = mainWindow.descendants(matching: .any)["an.sidebar.library"].firstMatch
            XCTAssertTrue(library.waitForExistence(timeout: 10), "the sidebar should name the open library")
            XCTAssertTrue(libraryText(library).contains("AN-GUI-Fixture"), "the sidebar reads \(libraryText(library))")
            libraryShot("visible", mainWindow)

            app.activate()
            let fileMenu = app.menuBars.menuBarItems["File"]
            fileMenu.click()
            let reveal = fileMenu.menuItems["Reveal Library in Finder"]
            XCTAssertTrue(reveal.waitForExistence(timeout: 5), "File ▸ Reveal Library in Finder should exist")
            XCTAssertTrue(reveal.isEnabled, "with a library open, Reveal Library in Finder should be on")
            XCTAssertTrue(fileMenu.menuItems["New Note"].isEnabled, "with a library open, New Note should be on")
            let recent = fileMenu.menuItems["Open Recent"]
            XCTAssertTrue(recent.exists, "File ▸ Open Recent should exist")
            recent.hover()
            let clear = recent.menuItems["Clear Menu"]
            XCTAssertTrue(clear.waitForExistence(timeout: 5), "Open Recent should end in Clear Menu")
            XCTAssertFalse(clear.isEnabled, "with nothing listed, Clear Menu is greyed")
            app.typeKey(.escape, modifierFlags: [])
            app.typeKey(.escape, modifierFlags: [])
        }
    }
}

/// A launch with no library (`-ANUITestNoLibrary`) starts at the welcome state. The pick stand-ins
/// and bookmark suite keep creation and switching on scratch, as in `ChooseStoreFolderUITests`.
final class NoLibraryOpenUITests: NotesFixtureUITestCase {

    private static let bookmarkSuite = "com.archivelabapp.notebook.uitest-no-library.\(UUID().uuidString)"
    private static var adoptedStorePath: String { canonicalFixturePath + " Adopted Store.archivenotes" }

    override var waitsForSeededList: Bool { false }

    override var extraLaunchArguments: [String] {
        ["-ANUITestNoLibrary", "YES", "-ANUITestStorePickPath", Self.adoptedStorePath,
         "-ANUITestStoreBookmarkSuite", Self.bookmarkSuite]
    }

    func testWelcomeShowsLocalStorageAdviceAndSavePanelCanBeCancelled() {
        continueAfterFailure = false
        let coldApp = XCUIApplication.archiveUITestApp()
        coldApp.launchArguments += ["-ANUITestStorePath", Self.canonicalFixturePath] + extraLaunchArguments
        coldApp.launch()
        defer { coldApp.terminate() }
        let newLibrary = coldApp.buttons["an.list.noLibrary.new"].firstMatch
        XCTAssertTrue(newLibrary.waitForExistence(timeout: 15))
        let advice = "Keep your notes library on this Mac."
        let message = coldApp.staticTexts.containing(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@",
                                                                 advice, advice)).firstMatch
        XCTAssertTrue(message.exists)
        libraryShot("first-launch-welcome", coldApp)
        let catalogue = "Catalogue Mode"
        let catalogueAdvice = coldApp.staticTexts.containing(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@",
                                                                         catalogue, catalogue)).firstMatch
        XCTAssertTrue(catalogueAdvice.exists, coldApp.debugDescription)
        newLibrary.click()
        let make = coldApp.buttons["Make Library"].firstMatch
        XCTAssertTrue(make.waitForExistence(timeout: 10))
        coldApp.buttons["Cancel"].firstMatch.click()
        XCTAssertTrue(make.waitForNonExistence(timeout: 10))
        XCTAssertTrue(newLibrary.exists)
        XCTAssertTrue(coldApp.buttons["an.list.noLibrary.open"].exists)
    }

    func testCreatingFirstLibraryKeepsTheProcessAndEnablesNewNotes() throws {
        continueAfterFailure = false
        let libraryURL = URL(fileURLWithPath: Self.canonicalFixturePath + " First Library \(UUID()).archivenotes")
        defer { try? FileManager.default.removeItem(at: libraryURL) }
        let coldApp = XCUIApplication.archiveUITestApp()
        coldApp.launchArguments += ["-ANUITestStorePath", Self.canonicalFixturePath] + extraLaunchArguments
            + ["-ANUITestNewLibraryPath", libraryURL.path]
        coldApp.launch()
        defer { coldApp.terminate() }

        let newLibrary = coldApp.buttons["an.list.noLibrary.new"].firstMatch
        XCTAssertTrue(newLibrary.waitForExistence(timeout: 15))
        let pid = try XCTUnwrap(NSRunningApplication.runningApplications(withBundleIdentifier: "com.archivelabapp.notebook")
            .first?.processIdentifier)
        newLibrary.click()
        let library = coldApp.descendants(matching: .any)["an.sidebar.library"].firstMatch
        XCTAssertTrue(library.waitForExistence(timeout: 15))
        XCTAssertTrue(libraryText(library).contains(libraryURL.deletingPathExtension().lastPathComponent))
        let empty = coldApp.descendants(matching: .any)["an.list.empty.library"].firstMatch
        XCTAssertTrue(empty.waitForExistence(timeout: 10), "the new library's index should settle")
        XCTAssertFalse(coldApp.buttons["Restart and Switch"].firstMatch.exists)
        XCTAssertEqual(NSRunningApplication.runningApplications(withBundleIdentifier: "com.archivelabapp.notebook")
            .first?.processIdentifier, pid)
        XCTAssertTrue(FileManager.default.fileExists(atPath: libraryURL.appendingPathComponent(".archive-suite-root.json").path))
        let toolbarNew = coldApp.descendants(matching: .any)["an.toolbar.new"].firstMatch
        XCTAssertTrue(toolbarNew.isEnabled)
        libraryShot("first-library-opened-in-process", coldApp)
        let fileMenu = coldApp.menuBars.menuBarItems["File"]
        fileMenu.click()
        let newNote = fileMenu.menuItems["New Note"]
        XCTAssertTrue(newNote.waitForExistence(timeout: 5))
        XCTAssertTrue(newNote.isEnabled)
        coldApp.typeKey(.escape, modifierFlags: [])
    }

    func testNoLibraryOpenOffersNewAndOpenAndTurnsNewOff() throws {
        terminateStrayNotesInstances()
        try withFixture {
            XCTAssertTrue(mainWindow.waitForExistence(timeout: 10))
            let open = mainWindow.descendants(matching: .any)["an.list.noLibrary.open"].firstMatch
            XCTAssertTrue(open.waitForExistence(timeout: 15), "with no library, the list should offer Open Library…")
            XCTAssertTrue(mainWindow.descendants(matching: .any)["an.list.noLibrary.new"].firstMatch.exists,
                          "and New Library…")
            XCTAssertTrue(mainWindow.staticTexts["No Library Open"].firstMatch.exists, "the state should say so")
            XCTAssertFalse(mainWindow.descendants(matching: .any)["an.list.empty.library"].exists,
                           "the empty-library state, with its ⌘N hint, should not show")
            XCTAssertFalse(mainWindow.descendants(matching: .any)["an.sidebar.library"].exists,
                           "no library is named")
            let toolbarNew = mainWindow.descendants(matching: .any)["an.toolbar.new"].firstMatch
            XCTAssertTrue(toolbarNew.waitForExistence(timeout: 5))
            XCTAssertFalse(toolbarNew.isEnabled, "the toolbar's New should be off with no library")
            libraryShot("no-library", mainWindow)

            app.activate()
            let fileMenu = app.menuBars.menuBarItems["File"]
            fileMenu.click()
            XCTAssertTrue(fileMenu.menuItems["New Note"].waitForExistence(timeout: 5))
            XCTAssertFalse(fileMenu.menuItems["New Note"].isEnabled, "File ▸ New Note should be off")
            XCTAssertFalse(fileMenu.menuItems["New Extract"].isEnabled, "File ▸ New Extract should be off")
            XCTAssertFalse(fileMenu.menuItems["Reveal Library in Finder"].isEnabled,
                           "there is no library to reveal")
            XCTAssertTrue(fileMenu.menuItems["Open Library\u{2026}"].isEnabled)
            app.typeKey(.escape, modifierFlags: [])

            // The state's Open Library… is the menu's: the same check and confirmation. Cancel switches nothing.
            let pid = NSRunningApplication.runningApplications(withBundleIdentifier: "com.archivelabapp.notebook")
                .first?.processIdentifier
            open.click()
            let cancel = app.buttons["Cancel"].firstMatch
            XCTAssertTrue(app.buttons["Restart and Switch"].firstMatch.waitForExistence(timeout: 10),
                          "Open Library… from the state should ask before switching")
            cancel.click()
            XCTAssertTrue(open.waitForExistence(timeout: 10), "after Cancel the state is still there")
            XCTAssertEqual(NSRunningApplication.runningApplications(withBundleIdentifier: "com.archivelabapp.notebook")
                .first?.processIdentifier, pid, "Cancel should not restart the app")
        }
    }
}

extension NotesFixtureUITestCase {
    /// The sidebar's library label: its text is the element's value (`accessibilityElement(children: .combine)`).
    func libraryText(_ element: XCUIElement) -> String {
        [element.label, (element.value as? String) ?? ""].joined(separator: " ")
    }

    func libraryShot(_ name: String, _ window: XCUIElement) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("uitest-library-\(name).png")
        do {
            try window.screenshot().pngRepresentation.write(to: url, options: .atomic)
            print("[shot] library-\(name): wrote \(url.path)")
        } catch {
            print("[shot] library-\(name): could not write \(url.path) — \(error)")
        }
    }
}
