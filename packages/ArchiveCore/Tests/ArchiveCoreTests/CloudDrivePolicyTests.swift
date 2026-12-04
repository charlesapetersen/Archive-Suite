import ArchiveCore
import Foundation
import XCTest

final class CloudDrivePolicyTests: XCTestCase {
    func testProviderDetectionAndFinderTagSurvivalPolicy() {
        let icloud = URL(fileURLWithPath: "/Users/alice/Library/Mobile Documents/com~apple~CloudDocs/Archive/Box1")
        let gdrive = URL(fileURLWithPath: "/Users/alice/Library/CloudStorage/GoogleDrive-alice@example.com/My Drive/Archive")
        let onedrive = URL(fileURLWithPath: "/Users/alice/Library/CloudStorage/OneDrive-Stanford/Archive")
        let dropbox = URL(fileURLWithPath: "/Users/alice/Library/CloudStorage/Dropbox/Archive")
        let local = URL(fileURLWithPath: "/Users/alice/Documents/Archive")

        XCTAssertEqual(CloudDrivePolicy.provider(for: icloud), .iCloudDrive)
        XCTAssertTrue(CloudDrivePolicy.provider(for: icloud)?.finderTagsSurviveRoundTrip == true)

        XCTAssertEqual(CloudDrivePolicy.provider(for: gdrive), .googleDrive)
        XCTAssertFalse(CloudDrivePolicy.provider(for: gdrive)?.finderTagsSurviveRoundTrip == true)

        XCTAssertEqual(CloudDrivePolicy.provider(for: onedrive), .oneDrive)
        XCTAssertFalse(CloudDrivePolicy.provider(for: onedrive)?.finderTagsSurviveRoundTrip == true)

        XCTAssertEqual(CloudDrivePolicy.provider(for: dropbox), .dropbox)
        XCTAssertFalse(CloudDrivePolicy.provider(for: dropbox)?.finderTagsSurviveRoundTrip == true)

        XCTAssertNil(CloudDrivePolicy.provider(for: local))
    }

    func testPlaceholderStubDetection() {
        let stub = URL(fileURLWithPath: "/tmp/.Letter_1954.pdf.icloud")
        let normal = URL(fileURLWithPath: "/tmp/Letter_1954.pdf")
        XCTAssertEqual(CloudDrivePolicy.placeholderState(for: stub), .placeholder)
        XCTAssertEqual(CloudDrivePolicy.placeholderState(for: normal), .local)
    }

    func testConflictCopyDetectionAndFalsePositiveGuards() {
        let dropbox = URL(fileURLWithPath: "/tmp/Memo (Jane's conflicted copy 2026-12-03).pdf")
        let dropboxConflict = CloudDrivePolicy.conflictCopy(for: dropbox)
        XCTAssertEqual(dropboxConflict?.baseFileName, "Memo.pdf")

        let gdriveConflict = CloudDrivePolicy.conflictCopy(for: URL(fileURLWithPath: "/tmp/Report (Conflict).pdf"))
        XCTAssertEqual(gdriveConflict?.baseFileName, "Report.pdf")

        // Numbered duplicate matches ONLY when sibling base exists
        let dup = URL(fileURLWithPath: "/tmp/Letter (1).pdf")
        XCTAssertNil(CloudDrivePolicy.conflictCopy(for: dup, siblingNames: ["Other.pdf"]))
        XCTAssertEqual(CloudDrivePolicy.conflictCopy(for: dup, siblingNames: ["Letter.pdf", "Letter (1).pdf"])?.baseFileName, "Letter.pdf")

        let icloudDup = URL(fileURLWithPath: "/tmp/Box 2.pdf")
        XCTAssertNil(CloudDrivePolicy.conflictCopy(for: icloudDup, siblingNames: ["Box 1.pdf", "Box 2.pdf"]))
        XCTAssertEqual(CloudDrivePolicy.conflictCopy(for: icloudDup, siblingNames: ["Box.pdf", "Box 2.pdf"])?.baseFileName, "Box.pdf")
    }
}
