import CryptoKit
import Foundation
import XCTest

@MainActor
struct CatalogueCloudSyncFixture {
    let root: URL
    let canonical: URL
    let copy: URL
    let copyBytes: Data

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("Cloud Sync Fixture \(UUID())")
        let suite = root.appendingPathComponent(".archivesuite")
        canonical = suite.appendingPathComponent("containers.json")
        copy = suite.appendingPathComponent("containers.sync-conflict-20261206-120000-DEVICE.json")
        try FileManager.default.createDirectory(at: suite, withIntermediateDirectories: true)

        func record(_ revision: UUID, parents: [UUID], value: String) throws -> Data {
            try JSONSerialization.data(withJSONObject: [
                "schemaVersion": 2, "revision": revision.uuidString, "parents": parents.map(\.uuidString),
                "directory": ["fields": ["collectionTitle": ["value": value, "source": "user"]]], "runs": []
            ], options: [.sortedKeys])
        }
        func digest(_ data: Data) -> String {
            SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        }
        let baseID = UUID()
        let base = try record(baseID, parents: [], value: "Original title")
        let primary = try record(UUID(), parents: [baseID], value: "Archive title")
        copyBytes = try record(UUID(), parents: [baseID], value: "Synced title")
        try primary.write(to: canonical)
        try copyBytes.write(to: copy)
        for branch in [primary, copyBytes] {
            try base.write(to: suite.appendingPathComponent(".archivesuite-cloud-\(digest(base))-\(digest(branch)).json"))
        }
    }

    func cleanUp() { try? FileManager.default.removeItem(at: root) }

    func verifySheet(in app: XCUIApplication, prefix: String) throws {
        let heading = app.staticTexts["Catalogue Sync Conflicts"].firstMatch
        XCTAssertTrue(heading.waitForExistence(timeout: 10), app.debugDescription)
        let synced = app.radioButtons.containing(NSPredicate(format: "label CONTAINS %@", "Synced title")).firstMatch
        XCTAssertTrue(synced.waitForExistence(timeout: 10), app.debugDescription)
        let save = app.buttons["Save Resolution"].firstMatch
        XCTAssertFalse(save.isEnabled)
        let shot = FileManager.default.temporaryDirectory.appendingPathComponent("\(prefix)-catalogue-sync-resolution.png")
        try app.screenshot().pngRepresentation.write(to: shot)
        print("[shot] \(prefix)-catalogue-sync-resolution: wrote \(shot.path)")
        synced.click()
        XCTAssertTrue(save.isEnabled)
        save.click()
        let merged = app.staticTexts["Combined edits from 1 sync copy."].firstMatch
        XCTAssertTrue(merged.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(try Data(contentsOf: copy), copyBytes)
        let live = try Data(contentsOf: canonical)
        XCTAssertTrue(String(decoding: live, as: UTF8.self).contains("Synced title"))
        XCTAssertFalse(String(decoding: live, as: UTF8.self).contains("Archive title"))
        app.buttons["Done"].firstMatch.click()
        XCTAssertTrue(heading.waitForNonExistence(timeout: 5))
    }
}
