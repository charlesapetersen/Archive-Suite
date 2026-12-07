import SwiftUI
import Testing
@testable import ArchiveNotes

@MainActor
struct QualityInlineMenuTests {
    @Test(arguments: [nil, -1, 0, 4, Int(Int32.max)] as [Int?])
    func rendersMissingOrInvalidQualityAsUnrated(_ quality: Int?) {
        let menu = QualityInlineMenu(itemID: UUID(), quality: quality, onSet: { _ in })
        let renderer = ImageRenderer(content: menu)
        #expect(renderer.cgImage != nil)
        #expect(menu.ratingDisplay.label == "—")
        #expect(menu.ratingDisplay.accessibilityValue == "None")
        #expect(!menu.ratingDisplay.isRated)
    }

    @Test func preservesValidQualityRatings() {
        for (quality, stars) in [(1, "★"), (2, "★★"), (3, "★★★")] {
            let menu = QualityInlineMenu(itemID: UUID(), quality: quality, onSet: { _ in })
            #expect(menu.ratingDisplay.label == stars)
            #expect(menu.ratingDisplay.accessibilityValue == "Quality \(quality)")
            #expect(menu.ratingDisplay.isRated)
        }
    }
}
