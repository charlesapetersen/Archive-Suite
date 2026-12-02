// W49.proc-s074-check: read a saved scan image with Apple Vision and print each line's box in PDF points
// (612 x 792 page, origin bottom-left), so link rectangles and destinations can be matched to printed text.
import Foundation
import Vision

for path in CommandLine.arguments.dropFirst() {
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    try VNImageRequestHandler(url: URL(fileURLWithPath: path)).perform([request])
    print("== \((path as NSString).lastPathComponent)")
    for line in request.results ?? [] {
        guard let text = line.topCandidates(1).first?.string else { continue }
        let b = line.boundingBox
        print(String(format: "  x %.1f-%.1f  y %.1f-%.1f  %@", b.minX * 612, b.maxX * 612,
                     b.minY * 792, b.maxY * 792, text))
    }
}
