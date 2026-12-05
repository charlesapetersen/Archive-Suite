// W46.place-geom — the Vision OCR lab's own text-layer writer, driven from a JSON of lines (F-placement §2: "Our
// Vision OCR writer draws one run per Vision line in Helvetica and fits the width by font size").
//
// Compiled against the lab's sources rather than a replica of them, as the lab's Tools/README.md requires:
//
//     mkdir -p /tmp/pgw && cp place_geom_writer.swift /tmp/pgw/main.swift
//     swiftc -O -o /tmp/place_geom_writer -target "$(uname -m)-apple-macos13.0" \
//       $(ls ~/Claude/vision-ocr/Sources/*.swift | grep -v App.swift) /tmp/pgw/main.swift
//
//     place_geom_writer <jobs.json>
//
// jobs.json: [{"out": PDF path, "width": points, "height": points, "lines": [{"text", "box": [x, y, w, h]}]}], boxes
// normalised with a top-left origin, as `SearchableWriter.BoundingBox` takes them. Each job writes a one-page PDF that
// carries the invisible layer only (`drawImages: false`): selection and Find read the text, not the picture. A blank
// page of the job's size stands in as `visible`, which compose needs for the page count and geometry.
// `joinHyphenated: false`, so every arm's layer holds the same words (the join is the same on every arm, and
// leaving it out keeps a truth line's expected words what Vision read). Prints the lines compose could not place.

import CoreGraphics
import CoreText
import Foundation

struct Job: Decodable {
    struct Word: Decodable { let text: String; let box: [Double] }
    struct Line: Decodable { let text: String; let box: [Double]; let words: [Word]? }
    let out: String
    let width: Double
    let height: Double
    let lines: [Line]
    let mode: String?  // nil or "lab" (SearchableWriter.compose), or "ctc" (one BT..ET run per line, words at CTC spans)
}

func pdfEscape(_ s: String) -> String {
    var out = ""
    for ch in s.unicodeScalars {
        let v = ch.value
        if v == 0x5C { out += "\\\\" }
        else if v == 0x28 { out += "\\(" }
        else if v == 0x29 { out += "\\)" }
        else if v >= 0x20 && v <= 0x7E { out.append(Character(ch)) }
        else if v <= 0xFF { out += String(format: "\\%03o", v) }
        else { out += "?" }
    }
    return out
}

func helveticaWidth(_ s: String, fontSize: Double) -> Double {
    let font = CTFontCreateWithName("Helvetica" as CFString, CGFloat(fontSize), nil)
    let attr = NSAttributedString(string: s, attributes: [.font: font])
    let line = CTLineCreateWithAttributedString(attr)
    let w = CTLineGetTypographicBounds(line, nil, nil, nil)
    return max(0.01, Double(w))
}

/// Write a single-page invisible-text PDF with one BT..ET text object per line,
/// placing each word at its CTC horizontal span via Tm + Tz inside that single run.
/// Lines without per-word CTC boxes degrade cleanly to one line-wide fitted run.
func writeCTCLinePDF(job: Job) throws -> [[String: Any]] {
    let W = job.width
    let H = job.height
    var stream = ""
    var skipped: [[String: Any]] = []

    for line in job.lines {
        guard line.box.count == 4, line.box[2] > 0, line.box[3] > 0 else {
            skipped.append(["out": job.out, "text": line.text, "reason": "invalid-box"])
            continue
        }
        let lx = line.box[0] * W
        let ly = line.box[1] * H
        let lw = line.box[2] * W
        let lh = line.box[3] * H
        let fs = max(4.0, min(72.0, lh * 0.78))
        let baselineY = max(1.0, H - (ly + lh * 0.82))

        let ctcWords = (line.words ?? []).filter { !$0.text.isEmpty && $0.box.count == 4 && $0.box[2] > 0 }
        stream += "BT\n3 Tr\n/F1 \(String(format: "%.3f", fs)) Tf\n"
        if !ctcWords.isEmpty {
            let spaceNat = helveticaWidth(" ", fontSize: fs)
            for (idx, w) in ctcWords.enumerated() {
                let wx = w.box[0] * W
                let ww = max(1.0, w.box[2] * W)
                let nat = helveticaWidth(w.text, fontSize: fs)
                let tz = max(10.0, min(600.0, (ww / nat) * 100.0))
                stream += String(format: "%.2f Tz\n1 0 0 1 %.3f %.3f Tm\n(%@) Tj\n", tz, wx, baselineY, pdfEscape(w.text))
                if idx + 1 < ctcWords.count {
                    let nextX = ctcWords[idx + 1].box[0] * W
                    let gap = max(0.5, nextX - (wx + ww))
                    let spaceTz = max(10.0, min(600.0, (gap / spaceNat) * 100.0))
                    stream += String(format: "%.2f Tz\n( ) Tj\n", spaceTz)
                }
            }
        } else {
            // Degrade cleanly when CTC has no per-word boxes: single fitted run across line.box
            let nat = helveticaWidth(line.text, fontSize: fs)
            let tz = max(10.0, min(600.0, (lw / nat) * 100.0))
            stream += String(format: "%.2f Tz\n1 0 0 1 %.3f %.3f Tm\n(%@) Tj\n", tz, lx, baselineY, pdfEscape(line.text))
        }
        stream += "ET\n"
    }

    let streamData = Data(stream.utf8)
    var pdf = Data()
    var offsets: [Int] = [0]
    func appendObj(_ body: String) {
        offsets.append(pdf.count)
        pdf.append(Data(body.utf8))
    }
    pdf.append(Data("%PDF-1.4\n".utf8))
    appendObj("1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n")
    appendObj("2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n")
    appendObj(String(format: "3 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 %.3f %.3f] /Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >>\nendobj\n", W, H))
    appendObj("4 0 obj\n<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>\nendobj\n")
    offsets.append(pdf.count)
    pdf.append(Data("5 0 obj\n<< /Length \(streamData.count) >>\nstream\n".utf8))
    pdf.append(streamData)
    pdf.append(Data("endstream\nendobj\n".utf8))

    let xrefOffset = pdf.count
    var xref = "xref\n0 \(offsets.count)\n0000000000 65535 f \n"
    for i in 1..<offsets.count {
        xref += String(format: "%010d 00000 n \n", offsets[i])
    }
    xref += "trailer\n<< /Size \(offsets.count) /Root 1 0 R >>\nstartxref\n\(xrefOffset)\n%%EOF\n"
    pdf.append(Data(xref.utf8))
    try pdf.write(to: URL(fileURLWithPath: job.out))
    return skipped
}

let args = CommandLine.arguments
guard args.count == 2, let data = FileManager.default.contents(atPath: args[1]),
      let jobs = try? JSONDecoder().decode([Job].self, from: data) else {
    FileHandle.standardError.write("usage: place_geom_writer <jobs.json>\n".data(using: .utf8)!)
    exit(2)
}

let blankDir = FileManager.default.temporaryDirectory.appendingPathComponent("place-geom-blank-\(getpid())")
try? FileManager.default.createDirectory(at: blankDir, withIntermediateDirectories: true)
var unplaced: [[String: Any]] = []
for job in jobs {
    if job.mode == "ctc" {
        unplaced.append(contentsOf: try writeCTCLinePDF(job: job))
        continue
    }
    let blank = blankDir.appendingPathComponent("\(Int(job.width))x\(Int(job.height)).pdf")
    if !FileManager.default.fileExists(atPath: blank.path) {
        var media = CGRect(x: 0, y: 0, width: job.width, height: job.height)
        guard let ctx = CGContext(blank as CFURL, mediaBox: &media, nil) else { exit(3) }
        ctx.beginPDFPage(nil)
        ctx.endPDFPage()
        ctx.closePDF()
    }
    let obs = job.lines.compactMap { l -> SearchableWriter.Observation? in
        guard l.box.count == 4, l.box[2] > 0, l.box[3] > 0 else { return nil }
        return SearchableWriter.Observation(
            boundingBox: .init(x: l.box[0], y: l.box[1], width: l.box[2], height: l.box[3]),
            text: l.text, confidence: 1)
    }
    let skipped = try SearchableWriter.compose(visible: blank, observations: [1: obs],
                                               to: URL(fileURLWithPath: job.out), drawImages: false,
                                               joinHyphenated: false)
    for s in skipped { unplaced.append(["out": job.out, "text": s.text, "reason": s.reason]) }
}
try? FileManager.default.removeItem(at: blankDir)
let summary: [String: Any] = ["jobs": jobs.count, "unplaced": unplaced]
print(String(data: try JSONSerialization.data(withJSONObject: summary, options: [.sortedKeys]), encoding: .utf8)!)
