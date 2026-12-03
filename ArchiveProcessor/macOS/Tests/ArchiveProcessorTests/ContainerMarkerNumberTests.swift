import ArchiveCore
import ProcessorCore
import XCTest

final class ContainerMarkerNumberTests: XCTestCase {
    func testExplicitBoxNumberRecoversAcrossLineBreaksAndNormalizes() {
        let recovered = ContainerMarkerNumber.explicitMarkerNumber(
            in: "Test\n\nBox\n\n1", type: .box, reader: "OCR text")
        XCTAssertEqual(recovered?.value, "Box 1")
        XCTAssertEqual(recovered?.reader, "OCR text")

        let carton = ContainerMarkerNumber.explicitMarkerNumber(
            in: "Carton No. 17B", type: .box, reader: "Vision")
        XCTAssertEqual(carton?.value, "Carton 17B")
    }

    func testAmbiguousOrNonBoxTranscriptsProduceNoBoxNumber() {
        for transcript in ["Test Box I", "Page\n17", "Box 1\nBox 7", "Box 1-3"] {
            XCTAssertNil(
                ContainerMarkerNumber.explicitMarkerNumber(in: transcript, type: .box, reader: "OCR text"),
                "Unexpected box number from \(transcript.debugDescription)"
            )
        }
    }

    func testExplicitFolderLetterAndShortenedKeyword() {
        let shortened = ContainerMarkerNumber.explicitMarkerNumber(
            in: "Test Foldr A", type: .folder, reader: "OCR text")
        XCTAssertEqual(shortened?.value, "A")

        let numbered = ContainerMarkerNumber.explicitMarkerNumber(
            in: "Folder #12", type: .folder, reader: "OCR text")
        XCTAssertEqual(numbered?.value, "12")

        XCTAssertNil(ContainerMarkerNumber.explicitMarkerNumber(
            in: "Folder A\nFolder B", type: .folder, reader: "OCR text"))
    }

    func testContainerLabelReaderProposalsForBoxAndFolderLines() {
        let folder = ContainerLabelReader.proposals(lines: ["Folder 12"], type: .folder)
        XCTAssertEqual(folder[.folder]?.value, "12")
        let letterFolder = ContainerMarkerNumber.explicitMarkerNumber(
            in: "Test Folder A", type: .folder, reader: ContainerLabelReader.visionReader)
        XCTAssertEqual(letterFolder?.value, "A")
        let box = ContainerLabelReader.proposals(lines: ["HOOVER INSTITUTION ARCHIVES", "BOX NO. 17"], type: .box)
        XCTAssertEqual(box[.container]?.value, "Box 17")
    }
}
