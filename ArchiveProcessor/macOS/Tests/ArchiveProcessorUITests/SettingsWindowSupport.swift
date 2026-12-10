import XCTest

/// The Settings window's tabs (W49.proc-settings-redesign-core) for the UI suite: the window is found by any tab's
/// identifier, and a tab is shown by its toolbar button.
extension XCUIApplication {
    /// The design's 6 tabs, in the toolbar's order (Appearance folded into Processing, W52.ux-processor-calm).
    static let settingsPanels = ["Processing", "Output", "Capture", "Models", "Accounts", "Advanced"]

    /// The Settings window, whichever tab it shows.
    var settingsWindow: XCUIElement {
        windows.containing(NSPredicate(format: "identifier BEGINSWITH %@", "ap.settings.panel.")).firstMatch
    }

    /// Brings up Settings (⌘,) and returns its window.
    @discardableResult
    func showSettingsWindow(timeout: TimeInterval = 10) -> XCUIElement {
        activate()
        typeKey(",", modifierFlags: .command)
        let window = settingsWindow
        _ = window.waitForExistence(timeout: timeout)
        return window
    }

    /// The toolbar button of the Settings tab titled `title`.
    func settingsPanelButton(_ title: String) -> XCUIElement {
        settingsWindow.toolbars.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@ OR title == %@", title, title)).firstMatch
    }

    /// Shows the Settings tab titled `title` by its toolbar button; false when there is no such button.
    @discardableResult
    func showSettingsPanel(_ title: String) -> Bool {
        let window = settingsWindow
        guard window.waitForExistence(timeout: 5) else { return false }
        let button = settingsPanelButton(title)
        guard button.waitForExistence(timeout: 5) else { return false }
        button.click()
        let id = "ap.settings.panel." + Self.settingsPanelID(title)
        return window.descendants(matching: .any)[id].firstMatch.waitForExistence(timeout: 5)
    }

    /// A tab's identifier suffix (`SettingsTab.rawValue`).
    static func settingsPanelID(_ title: String) -> String { title.lowercased() }

    /// Opens Processing's Scope disclosure, collapsed until a collection is customized (4681fcbad). Its row is one
    /// DisclosureTriangle whose label holds a Help button; a click on the row's centre or trailing end leaves it shut
    /// and one on its leading chevron opens it (measured in the macOS 27.2 VM), so the chevron is clicked first.
    @discardableResult
    func expandScopeDisclosure(file: StaticString = #filePath, line: UInt = #line) -> Bool {
        let disclosure = settingsWindow.descendants(matching: .any)["ap.settings.scopeDisclosure"].firstMatch
        XCTAssertTrue(disclosure.waitForExistence(timeout: 10), "Processing has the Scope section", file: file, line: line)
        let isOpen = { "\(disclosure.value ?? 0)" == "1" }
        let pane = settingsWindow.scrollViews.firstMatch
        for _ in 0..<15 where !disclosure.isHittable { pane.scroll(byDeltaX: 0, deltaY: 300) }
        for dx in [0.02, 0.5] where !isOpen() {
            disclosure.coordinate(withNormalizedOffset: CGVector(dx: dx, dy: 0.5)).click()
            let deadline = Date().addingTimeInterval(3)
            while !isOpen(), Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.2)) }
        }
        XCTAssertTrue(isOpen(), "Scope opens: \(disclosure.debugDescription)", file: file, line: line)
        return isOpen()
    }

    /// Chooses `title` in the Processing tab's Reader menu (the tab must be showing).
    func chooseReader(_ title: String, file: StaticString = #filePath, line: UInt = #line) {
        let picker = settingsWindow.descendants(matching: .any)["ap.settings.readerPicker"].firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 10), "the Reader menu", file: file, line: line)
        if !picker.isHittable {
            settingsWindow.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: 9000)
            for _ in 0..<6 where !picker.isHittable {
                settingsWindow.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: -120)
            }
        }
        picker.click()
        let item = menuItems[title].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5), "the Reader menu offers \(title)", file: file, line: line)
        item.click()
    }
}
