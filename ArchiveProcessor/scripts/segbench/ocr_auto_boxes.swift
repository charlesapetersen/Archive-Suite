// segbench helper: Apple Vision text with each observation's box (minX, minY, width, height, normalised,
// origin bottom left), accurate with language correction, for scripts whose reading order needs rebuilding.
// Usage: segbench-ocr-auto-boxes <jobs.tsv> <language|auto>   each line "<image path>\t<output .tsv path>".
// An existing output file is skipped, so a run can be resumed. Exit status 1 if any image failed.
import Foundation
import Vision
import ImageIO
let args = CommandLine.arguments
guard args.count == 3 else { FileHandle.standardError.write("usage: segbench-ocr-auto-boxes <jobs.tsv> <language|auto>\n".data(using: .utf8)!); exit(2) }
var failed = 0
for line in (try! String(contentsOfFile: args[1], encoding: .utf8)).split(separator: "\n") {
    let p = line.split(separator: "\t").map(String.init)
    if FileManager.default.fileExists(atPath: p[1]) { continue }
    autoreleasepool {
        do {
            guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: p[0]) as CFURL, nil),
                  let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { throw NSError(domain: "load", code: 1) }
            let r = VNRecognizeTextRequest()
            r.recognitionLevel = .accurate
            r.usesLanguageCorrection = true
            if args[2] == "auto" { r.automaticallyDetectsLanguage = true } else { r.recognitionLanguages = [args[2]] }
            try VNImageRequestHandler(cgImage: img, options: [:]).perform([r])
            let obs = r.results ?? []
            var rows: [String] = []
            for o in obs { if let c = o.topCandidates(1).first {
                let b = o.boundingBox
                rows.append(String(format: "%.4f\t%.4f\t%.4f\t%.4f\t", b.minX, b.minY, b.width, b.height) + c.string) } }
            try rows.joined(separator: "\n").write(toFile: p[1], atomically: true, encoding: .utf8)
            print("ok \(p[0].split(separator: "/").last!) \(img.width)x\(img.height) obs=\(obs.count)")
        } catch { failed += 1; print("FAIL \(p[0]): \(error)") }
    }
}
exit(failed > 0 ? 1 : 0)
