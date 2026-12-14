import ProcessorCore
import XCTest

final class RotationReviewModeTests: XCTestCase {
    func testOnlyExplicitUncertaintyEntersTheDefaultReview() {
        let pages: [Bool?] = [nil, false, true, nil, true]
        XCTAssertEqual(pages.indices.filter { RotationReviewMode.uncertainOnly.includes(rotationUnsure: pages[$0]) },
                       [2, 4])
        XCTAssertEqual(pages.indices.filter { RotationReviewMode.allPages.includes(rotationUnsure: pages[$0]) },
                       Array(pages.indices))
        XCTAssertFalse(pages.contains { RotationReviewMode.off.includes(rotationUnsure: $0) })
    }

    func testNoUncertainPagesMeansNoRotationReview() {
        let pages: [Bool?] = [nil, false, nil]
        XCTAssertFalse(pages.contains { RotationReviewMode.uncertainOnly.includes(rotationUnsure: $0) })
    }

    func testLegacyPreferencesAndExplicitChoices() {
        XCTAssertEqual(RotationReviewMode(preference: nil, legacyEnabled: false), .off)
        XCTAssertEqual(RotationReviewMode(preference: "1", legacyEnabled: true), .uncertainOnly)
        XCTAssertEqual(RotationReviewMode(preference: "0", legacyEnabled: false), .off)
        for mode in RotationReviewMode.allCases {
            for oldValue in [true, false] {
                XCTAssertEqual(RotationReviewMode(preference: mode.rawValue, legacyEnabled: oldValue), mode)
            }
        }
    }
}
