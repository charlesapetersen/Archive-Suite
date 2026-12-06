import ArchiveCore
import Foundation
import VisionOCRKit

func prepareReadingPDF(_ bytes: Data, identity: CataloguePDFIdentity) throws -> Data {
    guard let qpdf = CompressedPage.qpdf else { throw MigrationCommandError("Install qpdf to prepare a reading PDF.") }
    var budget: PDFChildBudget?
    let prepared = try CataloguePDFCopy.addingIdentity(to: bytes, identity: identity) { arguments, pages in
        let active = budget ?? PDFChildBudget(seconds: PDFChildBudget.secondsPerPage * Double(pages))
        budget = active
        let process = Process()
        process.executableURL = qpdf
        process.arguments = arguments
        let (stdout, stderr) = try active.capture(process)
        guard process.terminationReason == .exit, process.terminationStatus == 0 else {
            let details = String(decoding: stderr.prefix(300), as: UTF8.self)
            throw MigrationCommandError("qpdf could not copy the PDF (exit \(process.terminationStatus)). \(details)")
        }
        return stdout
    }
    try budget?.check()
    return prepared
}
