import SwiftUI
import XCTest
@testable import ArchiveNotes

@MainActor
final class NoLibraryOpenLayoutTests: XCTestCase {
    func testLibraryActionsKeepTheirIdealWidthUnderCompression() throws {
        let actions = NoLibraryOpenActions(newLibrary: {}, openLibrary: {})
        let renderer = ImageRenderer(content: actions)
        renderer.scale = 2
        let idealImage = try XCTUnwrap(renderer.cgImage)

        // Model a narrow action slot independently of the AppKit metrics on the test Mac.
        renderer.proposedSize = ProposedViewSize(width: CGFloat(idealImage.width) / renderer.scale - 16,
                                                height: nil)
        let compressedImage = try XCTUnwrap(renderer.cgImage)
        XCTAssertEqual(compressedImage.width, idealImage.width, "Both buttons need room for their full labels")
    }
}
