import Foundation

/// A review target in the completed run. The job ID links to the reading even when filenames repeat.
struct FlaggedOCRPage: Identifiable {
    let jobID: OCRJob.ID
    let sourceURL: URL
    let number: Int?

    var id: String { "\(jobID)-\(number ?? 0)" }

    func name(qualified: Bool = false) -> String {
        let file = qualified ? sourceURL.path : sourceURL.lastPathComponent
        return number.map { "\(file), page \($0)" } ?? file
    }

    /// The PDF's pages to inspect: those flagged, and (W50.rc-proc-vertical-cjk-warning) a vertical page Vision read
    /// nothing of, which carries the message in place of a flag.
    static func numbers(in results: [OCRResult]) -> [Int]? {
        let numbers = results.enumerated().compactMap { index, result in
            (result.errorMessage == nil && result.readPoorly != nil) || result.errorMessage == VerticalScript.message
                ? index + 1 : nil
        }
        return numbers.isEmpty ? nil : numbers
    }

    static func pages(in jobs: [OCRJob]) -> [Self] {
        jobs.flatMap { job -> [Self] in
            guard job.status == .succeeded, let result = job.result,
                  result.readPoorly != nil, result.errorMessage == nil else { return [] }
            if let numbers = result.flaggedPDFPages {
                return numbers.map { Self(jobID: job.id, sourceURL: job.sourceURL, number: $0) }
            }
            return [Self(jobID: job.id, sourceURL: job.sourceURL, number: nil)]
        }
    }

    /// W50.rc-proc-vertical-cjk-warning: how many of these jobs' files look like vertical Japanese or Chinese, whether
    /// Vision read a few characters (the flag) or none (the page's message). A multi-page PDF counts once.
    static func verticalScriptFiles(in jobs: [OCRJob]) -> Int {
        jobs.filter { job in job.result.map(VerticalScript.marks) ?? false }.count
    }
}
