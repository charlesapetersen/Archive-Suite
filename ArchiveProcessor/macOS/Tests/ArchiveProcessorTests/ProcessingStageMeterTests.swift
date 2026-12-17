import SwiftUI
import XCTest

final class ProcessingStageMeterTests: XCTestCase {
    @MainActor
    func testRendersEachStageWithoutMovingTheFilesPane() throws {
        let stages: [ProcessingStageProgress.Stage] = [
            .readingPages, .retryingPages, .detectingLabels, .proposingBoundaries,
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

    func testTaggingLabelIsDeterminateAndPlain() {
        let stage = ProcessingStageProgress(.taggingDocuments, completed: 3, total: 70)
        XCTAssertEqual(stage.label, "Tagging documents (3 of 70)…")
        XCTAssertEqual(try XCTUnwrap(stage.fraction), 3.0 / 70.0, accuracy: 1e-9)
        XCTAssertFalse(stage.label.contains("GB"))
        XCTAssertEqual(ProcessingStageProgress(.datingDocuments, completed: 1, total: 2).label,
                       "Dating documents (1 of 2)…")
    }

    func testWeightedFractionClampsAndRetryingStageIsDistinctFromReading() throws {
        XCTAssertNotEqual(ProcessingStageProgress.Stage.retryingPages, .readingPages)
        XCTAssertEqual(try XCTUnwrap(ProcessingStageProgress(.readingPages, fraction: -0.25).fraction), 0.0, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(ProcessingStageProgress(.readingPages, fraction: 0.375).fraction), 0.375, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(ProcessingStageProgress(.readingPages, fraction: 1.5).fraction), 1.0, accuracy: 1e-9)
    }
}
