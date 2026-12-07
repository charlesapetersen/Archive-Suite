#if DEBUG
import Foundation
import ProcessorCore
import XCTest

final class ProcessFilesMigrationPreviewTests: XCTestCase {
    func testStartIsReadyAfterResumeRestoresTheSameFiles() {
        let files = [FileManager.default.temporaryDirectory.appendingPathComponent("page.jpg")]
        var preview = ProcessFilesMigrationPreview()
        let initialCheck = preview.request(for: files)
        XCTAssertTrue(preview.apply(.success(nil), for: initialCheck, selection: files))
        XCTAssertFalse(preview.isChecking(files))

        preview.reset() // replaceFilesForResume delegates to replaceFiles(with:).
        let resumedCheck = preview.request(for: files)
        // SwiftUI only starts another folder check when the task identity changes.
        if resumedCheck != initialCheck {
            XCTAssertTrue(preview.apply(.success(nil), for: resumedCheck, selection: files))
        }

        // After the resumed run finishes, the folder check must no longer block Start.
        XCTAssertFalse(preview.isChecking(files), "Start is still waiting for the selected folders after resume")
        XCTAssertNil(preview.error)
    }

    func testChangedSelectionWaitsForValidationAndStillBlocksInvalidStagedInput() {
        let folder = FileManager.default.temporaryDirectory
        let original = [folder.appendingPathComponent("page.jpg")]
        let staged = [folder.appendingPathComponent("staged/000001.jpg")]
        var preview = ProcessFilesMigrationPreview()
        let initialCheck = preview.request(for: original)
        XCTAssertTrue(preview.apply(.success(nil), for: initialCheck, selection: original))

        preview.reset()
        let stagedCheck = preview.request(for: staged)
        XCTAssertNotEqual(initialCheck, stagedCheck)
        XCTAssertTrue(preview.isChecking(staged))
        XCTAssertFalse(preview.apply(.success(nil), for: initialCheck, selection: staged))
        let invalid = StagedMigrationBatch.Failure.incompleteSelection
        XCTAssertTrue(preview.apply(.failure(invalid), for: stagedCheck, selection: staged))
        XCTAssertFalse(preview.isChecking(staged))
        XCTAssertEqual(preview.error, "Check the staged Migration Kit files. \(invalid.localizedDescription)")
    }

    func testResultFromBeforeResumeCannotReplaceTheNewCheck() {
        let files = [FileManager.default.temporaryDirectory.appendingPathComponent("page.jpg")]
        var preview = ProcessFilesMigrationPreview()
        let initialCheck = preview.request(for: files)

        preview.reset()
        let resumedCheck = preview.request(for: files)
        XCTAssertTrue(preview.apply(.success(nil), for: resumedCheck, selection: files))
        XCTAssertFalse(preview.apply(.failure(StagedMigrationBatch.Failure.incompleteSelection),
                                     for: initialCheck, selection: files))
        XCTAssertFalse(preview.isChecking(files))
        XCTAssertNil(preview.error)
    }
}
#endif
