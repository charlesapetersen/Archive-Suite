#if DEBUG
import Darwin
import PDFKit
import XCTest

final class ProcessorCloudInputTests: XCTestCase {
    func testPDFProbesSkipPlaceholderWithOtherwiseReadablePDFBytes() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let local = folder.appendingPathComponent("Letter.pdf")
        let placeholder = folder.appendingPathComponent(".Letter.pdf.icloud")
        let pdf = PDFDocument()
        pdf.insert(PDFPage(), at: 0)
        pdf.insert(PDFPage(), at: 1)
        let bytes = try XCTUnwrap(pdf.dataRepresentation())
        try bytes.write(to: local)
        try bytes.write(to: placeholder)
        XCTAssertEqual(PDFToImageConverter.multiPagePDFPageCount(local), 2)
        XCTAssertNil(PDFToImageConverter.multiPagePDFPageCount(placeholder))
        XCTAssertNil(PDFToImageConverter.renderAllPages(of: placeholder))
        XCTAssertEqual(try Data(contentsOf: placeholder), bytes)
    }
}
#endif
