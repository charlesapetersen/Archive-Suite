import Foundation

// W46.p22-hydrogen-shipped-routes: the app's OCR request pieces, compiled beside the shipped OCRPrompt.swift and
// ImageEncoding.swift, so a page is read with the exact prompt, upload JPEG and header parser the app uses.
//   ocr-app-request prompt                    > the prompt for a first page (no previous text or image, no custom prompt)
//   ocr-app-request encode <in.jpg> <out.jpg> > ImageEncoding.loadImageAsJPEG at scale 1 (2,048 px long edge, q 0.85)
//   ocr-app-request parse  < {"id", "raw"} lines > {"id", "classification", "rotation", "text"} lines
// Only the classification type is stubbed, as in enclosure_prompt.swift.
enum DocumentClassification: String, CaseIterable {
    case boxLabel = "box_label", folderLabel = "folder_label"
    case documentStart = "document_start", documentContinuation = "document_continuation"
}

@main struct OCRAppRequest {
    static func main() {
        let args = CommandLine.arguments
        switch args.dropFirst().first ?? "" {
        case "prompt":
            print(OCRPrompt.build(previousText: nil, previousImageIncluded: false), terminator: "")
        case "encode" where args.count == 4:
            guard let data = ImageEncoding.loadImageAsJPEG(url: URL(fileURLWithPath: args[2])),
                  (try? data.write(to: URL(fileURLWithPath: args[3]), options: .atomic)) != nil else { exit(1) }
        case "parse":
            while let line = readLine(strippingNewline: true) {
                guard let data = line.data(using: .utf8),
                      let row = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let id = row["id"] as? String else { continue }
                let parsed = OCRPrompt.parseResponse(row["raw"] as? String ?? "")
                let out: [String: Any] = ["id": id, "classification": parsed.classification?.rawValue ?? NSNull(),
                                          "rotation": parsed.rotationDegrees, "text": parsed.text ?? NSNull()]
                let encoded = try! JSONSerialization.data(withJSONObject: out, options: [.sortedKeys])
                print(String(data: encoded, encoding: .utf8)!)
            }
        default:
            FileHandle.standardError.write("usage: ocr-app-request prompt | encode <in> <out> | parse < jsonl\n".data(using: .utf8)!)
            exit(2)
        }
    }
}
