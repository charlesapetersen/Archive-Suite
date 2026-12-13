import ArchiveCore
import Foundation
import Testing

struct DurableLinkPropertyTests {
    @Test func linkFieldsSurviveEncodingAndParsing() throws {
        let count = ProcessInfo.processInfo.environment["ARCHIVE_INPUT_FUZZ_LONG"] == "1" ? 2_048 : 64
        let seed: UInt64 = 0x50C3_D001
        var state = seed
        let id = try #require(UUID(uuidString: "7f3a9c21-4b5e-4a8c-9d3f-1e2a6b7c8d9e"))
        let names = ["Café", "Cafe\u{0301}", "שלום", "日本語", "📚", "a & b #1", "x?y+z%"]
        let pages: [Int?] = [nil, 1, Int.max, 512]
        let blocks: [Int?] = [nil, 0, 1, Int.max]
        for index in 0..<count {
            state = state &* 6_364_136_223_846_793_005 &+ 1
            let name = names[Int((state >> 32) % UInt64(names.count))]
            let path = "Box \(index)/\(name).pdf"
            let jpeg = index.isMultiple(of: 2) ? nil : "Images/\(name).jpg"
            let page = pages[Int((state >> 48) % UInt64(pages.count))]
            let reader = DurableLink.readerReveal(rootGUID: id, relativePath: path, page: page, jpegRelativePath: jpeg)
            let context = "seed \(seed), case \(index), \(reader.url.absoluteString)"
            guard case let .readerReveal(parsedID, parsedPath, parsedPage, parsedJPEG)? = DurableLink(url: reader.url) else {
                Issue.record("Reader link refused: \(context)")
                continue
            }
            #expect(parsedID == id && parsedPage == page, "\(context)")
            #expect(Array(parsedPath.utf8) == Array(path.utf8), "\(context)")
            #expect(parsedJPEG.map { Array($0.utf8) } == jpeg.map { Array($0.utf8) }, "\(context)")

            let block = blocks[Int((state >> 56) % UInt64(blocks.count))]
            let notes = DurableLink.notesOpen(id: id, block: block)
            #expect(DurableLink(url: notes.url) == notes, "seed \(seed), case \(index), \(notes.url.absoluteString)")
            var components = try #require(URLComponents(url: notes.url, resolvingAgainstBaseURL: false))
            components.fragment = "block-\(Int.max)\(index)"
            let outOfRange = try #require(components.url)
            #expect(DurableLink(url: outOfRange) == .notesOpen(id: id, block: nil), "\(outOfRange)")

            components = try #require(URLComponents(url: reader.url, resolvingAgainstBaseURL: false))
            let requiredFields = (components.queryItems ?? []).filter { $0.name != "page" }
            for invalidPage in ["-\(index + 1)", "\(Int.max)\(index)", "\(index).5"] {
                components.queryItems = requiredFields + [URLQueryItem(name: "page", value: invalidPage)]
                let url = try #require(components.url)
                #expect(DurableLink(url: url) == nil, "\(url)")
            }
        }
    }
}
