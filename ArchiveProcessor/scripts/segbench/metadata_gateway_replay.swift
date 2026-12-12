import ArchiveCore
import Foundation
import ProcessorCore

// Invoked only on the local benchmark cache. The runner compiles this with the shipped image
// encoder and date application methods. No network or catalogue writes take place in Swift.
struct Page: Codable {
    let source: String
    let rotation: Int
    let image: String
}

struct Neighbour: Codable {
    let label: String
    let distance: Int
    let text: String
    let id: String

    var input: DateRoute.Neighbour {
        .init(label: label, dist: distance, text: text, file: id)
    }
}

struct Document: Codable {
    let id: String
    let texts: [String]
    let near: [Neighbour]
    let pages: [Page]
    let previous: String?
    let cover: String?
}

struct Requests: Encodable {
    let id: String
    let unified: String
    let trace: String
    let dateImage: String
    let needsImage: Bool
    let unifiedPages: [String]
    let datePages: [String]
}

struct Answer: Decodable {
    let unified: String?
    let trace: String?
    let image: String?
    let tagging: String?
    let item: String?
    /// A direct or OpenRouter backend: `DateRoute.route` has no image pass off the measured gateway (W46.p22).
    let noImageRoute: Bool?
}

struct DateResult: Encodable {
    let year: Int?
    let month: Int?
    let day: Int?
    let evidence: DateRoute.EvidenceClass
    let uncertain: Bool
    let sentWith: String?
    let traceParsed: Bool
}

struct Result: Encodable {
    let id: String
    let parsed: Bool
    let imageParsed: Bool?
    let names: EntityExtractor.Fields?
    let item: ItemFieldExtractor.Reading?
    let separateItem: ItemFieldExtractor.Reading?
    let combinedDate: DateResult
    let separateDate: DateResult
    let proposedRelation: Bool
    let combinedCover: String?
}

struct ReplayError: Error {
    let reason: String
}

@main
enum GatewayReplay {
    static func prepare(_ doc: Document, directory: URL, encodeImages: Bool = true) throws -> Requests {
        func encode(_ pages: [Page], side: Int) throws -> [String] {
            guard encodeImages else { return [] }
            return try pages.map { page in
                let out = directory.appending(path: "\(page.image)-\(side).jpg")
                if !FileManager.default.fileExists(atPath: out.path) {
                    guard let bytes = ImageEncoding.uprightJPEG(url: URL(fileURLWithPath: page.source),
                                                               rotationDegrees: page.rotation, longEdge: side)
                    else { throw ReplayError(reason: "cannot encode \(page.image)") }
                    try bytes.write(to: out, options: .atomic)
                }
                return out.lastPathComponent
            }
        }

        let near = doc.near.map(\.input)
        let own = doc.texts.prefix(DateRoute.docPages).joined(separator: "\n\n")
        let needsImage = DateRoute.candidates(own).isEmpty
        return Requests(id: doc.id,
                        unified: UnifiedMetadata.prompt(text: UnifiedMetadata.ownText(doc.texts), near: near,
                                                        dayFirst: false),
                        trace: DateRoute.tracePrompt(text: own, near: near),
                        dateImage: DateRoute.imagePromptForOrder, needsImage: needsImage,
                        unifiedPages: try encode(ItemFieldExtractor.capped(doc.pages),
                                                 side: ItemFieldExtractor.imageLongSide),
                        datePages: needsImage ? try encode(Array(doc.pages.prefix(DateRoute.imagePages)),
                                                           side: DateRoute.imageLongSide) : [])
    }

    static func evaluate(_ docs: [Document], answers: [String: Answer]) -> [Result] {
        typealias Applied = (tags: GeneratedTags, decision: DateRoute.Decision)
        var separate: [String: Applied] = [:]
        var combined: [String: Applied] = [:]
        var combinedCovers: [String: String] = [:]
        return docs.map { doc in
            let answer = answers[doc.id]
            let near = doc.near.map(\.input)
            let own = doc.texts.prefix(DateRoute.docPages).joined(separator: "\n\n")
            let full = UnifiedMetadata.ownText(doc.texts)
            let reply = UnifiedMetadata.parse(answer?.unified)
            let noRoute = answer?.noImageRoute == true
            let image = noRoute ? nil : answer?.image.map { DateRoute.readImage($0) }
            let wanted = DateRoute.candidates(own).isEmpty
            let note = noRoute ? (wanted ? DateRoute.imageNoRoute : DateRoute.imageNotNeeded)
                : image.map { $0.ok ? DateRoute.imageSent : DateRoute.imageFailed }
                ?? (wanted ? DateRoute.imageFailed : DateRoute.imageNotNeeded)
            let proposal = reply.flatMap { UnifiedMetadata.enclosure($0, text: full, near: near) }
            let proposedRelation = proposal?.proposesSentWithPrevious == true
            let combinedCover = doc.cover ?? (proposedRelation ? doc.previous.map { combinedCovers[$0] ?? $0 } : nil)
            if let combinedCover { combinedCovers[doc.id] = combinedCover }

            func apply(_ base: DateRoute.Decision, tags: GeneratedTags, cover: String?,
                       prior: [String: Applied]) -> Applied {
                let coveredBy = cover.flatMap { prior[$0] }
                let inherited = DateRoute.Inheritance(base: base, folder: nil)
                    .resolve(cover: coveredBy.map { ($0.tags, cover) },
                             coverDatedByFolder: coveredBy?.decision.evidenceClass == .folder)
                var tags = tags
                inherited.apply(to: &tags)
                EnclosureDates.applySentWith(fromCover: coveredBy?.tags, to: &tags)
                return (tags, inherited)
            }

            let combinedBase = DateRoute.decide(text: own, near: near,
                trace: reply.map(UnifiedMetadata.trace) ?? DateRoute.Trace(), image: image,
                imageNote: note, context: UnifiedMetadata.context(text: full, near: near))
            let separateBase = DateRoute.decide(text: own, near: near, traceRaw: answer?.trace,
                                               image: image, imageNote: note)
            let separateTags = answer?.tagging.flatMap { TagResponseParser.parse($0) } ?? GeneratedTags()
            let a = apply(separateBase, tags: separateTags, cover: doc.cover, prior: separate)
            let b = apply(combinedBase,
                          tags: reply.map { UnifiedMetadata.tags($0, vocabulary: []) } ?? GeneratedTags(),
                          cover: combinedCover, prior: combined)
            separate[doc.id] = a
            combined[doc.id] = b

            func date(_ value: Applied) -> DateResult {
                DateResult(year: value.tags.year.flatMap(Int.init) ?? value.tags.historicalDate?.year,
                           month: value.tags.month.flatMap { GeneratedTags.monthNumber(from: $0) }
                               ?? value.tags.historicalDate?.month,
                           day: value.tags.day.flatMap { GeneratedTags.dayNumber(from: $0) }
                               ?? value.tags.historicalDate?.day,
                           evidence: value.decision.evidenceClass, uncertain: value.tags.dateUncertain,
                           sentWith: value.tags.sentWith?.wireValue, traceParsed: value.decision.trace.parsed)
            }

            func filled(_ reading: ItemFieldExtractor.Reading) -> ItemFieldExtractor.Reading? {
                ItemFieldResult(route: "Gateway · " + DateRoute.gatewayModel, outcome: .read(reading)).filled
            }

            return Result(id: doc.id, parsed: reply != nil, imageParsed: image?.ok,
                          names: reply.map { UnifiedMetadata.names($0, text: full) },
                          item: reply.map(UnifiedMetadata.itemReading).flatMap(filled),
                          separateItem: answer?.item.flatMap(ItemFieldExtractor.parse).flatMap(filled),
                          combinedDate: date(b), separateDate: date(a),
                          proposedRelation: proposedRelation, combinedCover: combinedCover)
        }
    }

    static func main() throws {
        let args = CommandLine.arguments
        let decoder = JSONDecoder()
        let docs = try decoder.decode([Document].self, from: Data(contentsOf: URL(fileURLWithPath: args[2])))
        let file = URL(fileURLWithPath: args[3])
        let output: Data
        if args[1] == "prepare" || args[1] == "prompts" {
            // `prompts` renders the requests without encoding page images (W46.p22's text-only request).
            output = try JSONEncoder().encode(docs.map {
                try prepare($0, directory: file.deletingLastPathComponent(), encodeImages: args[1] == "prepare")
            })
        } else {
            let answers = try decoder.decode([String: Answer].self, from: Data(contentsOf: URL(fileURLWithPath: args[4])))
            output = try JSONEncoder().encode(evaluate(docs, answers: answers))
        }
        try output.write(to: file, options: .atomic)
    }
}
