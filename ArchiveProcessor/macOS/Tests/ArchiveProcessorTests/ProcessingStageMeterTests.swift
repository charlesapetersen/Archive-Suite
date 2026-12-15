import SwiftUI
import XCTest

final class ProcessingStageMeterTests: XCTestCase {
    @MainActor
    func testRendersEachStageWithoutMovingTheFilesPane() throws {
        let stages: [ProcessingStageProgress.Stage] = [
            .readingPages, .detectingLabels, .proposingBoundaries,
            .readingLabels, .namingCollections, .writingPDFs
        ]
        let heights = try stages.map { phase in
            let stage = ProcessingStageProgress(phase, completed: 2, total: 4)
            XCTAssertEqual(stage.fraction, 0.5)
            let view = ProcessingStageMeter(stage: stage, status: stage.label, showsProgress: true)
                .font(.caption)
                .frame(width: 280)
                .padding(8)
            let image = try XCTUnwrap(ImageRenderer(content: view).cgImage)
            XCTAssertEqual(image.width, 296)
            return image.height
        }
        XCTAssertGreaterThan(try XCTUnwrap(heights.first), 24)
        XCTAssertEqual(Set(heights).count, 1)
    }
}
