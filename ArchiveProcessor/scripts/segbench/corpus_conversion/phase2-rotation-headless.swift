import Foundation

// W49.colab-corpus-convert-full Stage 1 rotation: the app's two free detectors on each page image, as stored (not
// turned), for the agreement rule (segbench-results/rotation-routes.md): RotationDetector (Apple Vision text
// direction, may abstain) and RotationLCNet (the bundled PP-LCNet Core ML model, always answers). The images are
// read-only. One JSON line per page: {"id", "vision", "lcnet"} with null for an abstention or a failure.
//   phase2-rotation MODEL.mlmodelc LIST.tsv   (lines: id<TAB>path to the page image)
@main
struct Phase2RotationDriver {
    static func main() async throws {
        setbuf(stdout, nil)
        RotationLCNet.modelURLOverride = URL(fileURLWithPath: CommandLine.arguments[1])
        guard RotationLCNet.isAvailable else { FileHandle.standardError.write(Data("model did not load\n".utf8)); exit(2) }
        let list = try String(contentsOfFile: CommandLine.arguments[2], encoding: .utf8)
        let pages: [(String, URL)] = list.split(separator: "\n").compactMap { line in
            let f = line.split(separator: "\t", maxSplits: 1).map(String.init)
            return f.count == 2 ? (f[0], URL(fileURLWithPath: f[1])) : nil
        }
        // Four pages in flight matches RotationDetector's Vision queue width; LCNet serialises on its own queue.
        let width = 4
        await withTaskGroup(of: String.self) { group in
            var next = 0
            func add() {
                let (id, url) = pages[next]
                next += 1
                group.addTask {
                    async let vision = RotationDetector.detectCorrection(imageURL: url)
                    async let lcnet = RotationLCNet.detectCorrection(imageURL: url)
                    let v = await vision, l = await lcnet
                    let idJSON = String(data: try! JSONSerialization.data(withJSONObject: [id]), encoding: .utf8)!
                    return "{\"id\":\(idJSON.dropFirst().dropLast()),\"vision\":\(v.map(String.init) ?? "null"),"
                        + "\"lcnet\":\(l.map(String.init) ?? "null")}"
                }
            }
            while next < min(width, pages.count) { add() }
            for await line in group {
                print(line)
                if next < pages.count { add() }
            }
        }
    }
}
