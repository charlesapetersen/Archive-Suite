import XCTest
@testable import ProcessorCore

/// W52.proc-mac-item-fields-six-page-cap: the on-Mac call reads the first 4 and the last 2 pages of a longer document
/// and its prompt says so; the gateway's cap and prompt are unchanged.
final class ItemFieldMacCapTests: XCTestCase {
    func testMacCapIsFourPlusTwoAndGatewayKeepsEightPlusTwo() {
        let eleven = Array(0..<11)
        XCTAssertEqual(ItemFieldExtractor.capped(eleven, head: ItemFieldExtractor.macHeadPages), [0, 1, 2, 3, 9, 10])
        XCTAssertEqual(ItemFieldExtractor.capped(eleven), [0, 1, 2, 3, 4, 5, 6, 7, 9, 10])
        XCTAssertEqual(ItemFieldExtractor.capped(Array(0..<6), head: ItemFieldExtractor.macHeadPages), Array(0..<6))
        XCTAssertEqual(ItemFieldExtractor.capped(Array(0..<7), head: ItemFieldExtractor.macHeadPages), [0, 1, 2, 3, 5, 6])
    }

    func testMacPromptsNameTheMacCap() {
        let image = ItemFieldExtractor.macPrompt(marked: "TEXT", images: true)
        let text = ItemFieldExtractor.macPrompt(marked: "TEXT", images: false)
        for prompt in [image, text] {
            XCTAssertTrue(prompt.contains("for a long document the first 4 and the last 2)"), prompt)
            XCTAssertFalse(prompt.contains("first 8"), prompt)
            XCTAssertTrue(prompt.hasSuffix("---\nTEXT\n---"), prompt)
        }
        XCTAssertTrue(image.contains("Read the images as well as the text."))
        XCTAssertTrue(text.contains("No images are given: read the text."))
        // Only the opening differs from the gateway's measured prompt.
        let gateway = ItemFieldExtractor.template.replacingOccurrences(of: "{text}", with: "TEXT")
        XCTAssertEqual(image.replacingOccurrences(of: "first 4", with: "first 8"), gateway)
        XCTAssertTrue(ItemFieldExtractor.prompt(texts: ["a"]).contains("the first 8 and the last 2"))
    }
}
