import AppKit
import XCTest

/// S-230 (`W50.rc2-notes-s230-verify`): the note list's inline Quality menu draws the rating first and its small
/// chevron after it, from the column's left edge. The borderless menu drew "⌄ ★★★" and "⌄ —" pushed against the
/// column's right edge. XCUITest sees the menu as one element, so the check reads the window's pixels inside each
/// Quality cell: the ink runs left to right, and the first run is the rating (the stars' yellow, or the dash, which
/// is flatter than the chevron). Read-only.
final class QualityCellLayoutUITests: NotesFixtureUITestCase {

    override var layoutLaunchArguments: [String] {
        ["-an.layoutMode", Layout.sideBySide.rawValue, "-an.showInspector", "NO", "-an.showTree", "YES",
         "-an.treeWidth", "220", "-an.detailWidth", "360"]
    }
    override var extraLaunchArguments: [String] { ["-an.windowWidth", "1440", "-an.windowHeight", "900"] }

    func testQualityCellsDrawTheRatingBeforeTheChevronFromTheLeft() throws {
        try withFixture {
            let window = mainWindow
            XCTAssertTrue(table.waitForExistence(timeout: 15), "the note list should be shown")
            let ids = [Self.idPlain, Self.idReader, Self.idZotero]
            let cells = ids.map { window.descendants(matching: .any)["an.cell.quality.\($0)"] }
            XCTAssertTrue(cells.allSatisfy { $0.waitForExistence(timeout: 10) }, "every note's Quality cell should exist")
            _ = pollUntil(timeout: 5) { cells.allSatisfy { !$0.frame.isEmpty } }
            let screenshot = window.screenshot()
            shot(screenshot, "S230-quality-cells")
            guard let bitmap = NSBitmapImageRep(data: screenshot.pngRepresentation) else {
                XCTFail("the window shot should decode")
                return
            }
            let scale = CGFloat(bitmap.pixelsWide) / window.frame.width
            var sawRated = false
            var sawUnrated = false
            for (id, cell) in zip(ids, cells) {
                // The column: from the Date cell's right edge to the Tags cell's left edge (Sources is hidden).
                let date = window.descendants(matching: .any)["an.cell.date.\(id)"].frame
                let tags = window.descendants(matching: .any)["an.cell.tags.\(id)"].frame
                let column = CGRect(x: date.maxX, y: date.minY, width: tags.minX - date.maxX, height: date.height)
                let rated = (cell.value as? String).map { $0 != "None" } ?? false
                let runs = inkRuns(in: bitmap, rect: column, origin: window.frame.origin, scale: scale)
                print("[s230] \(id) rated=\(rated) column \(column) cell \(cell.frame) runs (pt) "
                      + runs.map { "x \($0.minX / scale)…\($0.maxX / scale) h \($0.height / scale) "
                                   + "yellow \($0.yellow)" }.joined(separator: ", "))
                XCTAssertGreaterThanOrEqual(runs.count, 2, "the cell should draw a rating and a chevron (\(id))")
                guard let first = runs.first, let last = runs.last, runs.count >= 2 else { continue }
                XCTAssertLessThanOrEqual(first.minX / scale + window.frame.minX - column.minX, 14,
                                         "the rating should start at the column's left edge (\(id))")
                XCTAssertFalse(last.yellow, "the chevron, not the stars, should come last (\(id))")
                if rated {
                    sawRated = true
                    XCTAssertTrue(first.yellow, "the stars should come first (\(id))")
                } else {
                    sawUnrated = true
                    XCTAssertLessThan(first.height, last.height, "the flat dash should come before the chevron (\(id))")
                }
            }
            XCTAssertTrue(sawRated && sawUnrated, "the fixture should show a rated and an unrated note")
        }
    }

    private struct InkRun { var minX: CGFloat; var maxX: CGFloat; var minY: CGFloat; var maxY: CGFloat; var yellow: Bool
        var height: CGFloat { maxY - minY + 1 }
    }

    /// Runs of pixel columns with ink (dark text or the stars' yellow) inside `rect`, left to right, in pixels from the
    /// window's left edge. A gap of more than two pixel columns ends a run.
    private func inkRuns(in bitmap: NSBitmapImageRep, rect: CGRect, origin: CGPoint, scale: CGFloat) -> [InkRun] {
        let x0 = max(0, Int(((rect.minX - origin.x) * scale).rounded()) + 2)
        let x1 = min(bitmap.pixelsWide - 1, Int(((rect.maxX - origin.x) * scale).rounded()) - 2)
        let y0 = max(0, Int(((rect.minY - origin.y) * scale).rounded()) + 1)
        let y1 = min(bitmap.pixelsHigh - 1, Int(((rect.maxY - origin.y) * scale).rounded()) - 1)
        guard x0 < x1, y0 < y1 else { return [] }
        var runs: [InkRun] = []
        var gap = 0
        for x in x0...x1 {
            var top: Int?, bottom = 0, yellow = false
            for y in y0...y1 {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                let (r, g, b) = (color.redComponent, color.greenComponent, color.blueComponent)
                let isYellow = r > 0.75 && g > 0.55 && b < 0.4
                let isDark = 0.299 * r + 0.587 * g + 0.114 * b < 0.7
                if isYellow || isDark {
                    top = top ?? y
                    bottom = y
                    yellow = yellow || isYellow
                }
            }
            if let top {
                if var run = runs.last, gap <= 2, CGFloat(x) - run.maxX <= 3 {
                    run.maxX = CGFloat(x)
                    run.minY = min(run.minY, CGFloat(top))
                    run.maxY = max(run.maxY, CGFloat(bottom))
                    run.yellow = run.yellow || yellow
                    runs[runs.count - 1] = run
                } else {
                    runs.append(InkRun(minX: CGFloat(x), maxX: CGFloat(x), minY: CGFloat(top), maxY: CGFloat(bottom),
                                       yellow: yellow))
                }
                gap = 0
            } else {
                gap += 1
            }
        }
        return runs
    }

    private func shot(_ screenshot: XCUIScreenshot, _ name: String) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(name).png")
        try? screenshot.pngRepresentation.write(to: url)
        print("[shot] \(name): wrote \(url.path)")
    }
}
