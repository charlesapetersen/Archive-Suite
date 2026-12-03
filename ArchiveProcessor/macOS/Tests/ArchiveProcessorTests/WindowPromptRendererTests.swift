import ProcessorCore
import XCTest

final class WindowPromptRendererTests: XCTestCase {
    private func occurrences(of part: String, in text: String) -> Int {
        text.components(separatedBy: part).count - 1
    }

    func testC3ReplacesFullMagazineRule10WithArticleWithinIssue() {
        XCTAssertEqual(occurrences(of: WindowPromptTemplates.rule10FullMagazine, in: WindowPromptTemplates.c1), 1)
        XCTAssertEqual(occurrences(of: WindowPromptTemplates.rule10ArticleWithinIssue, in: WindowPromptTemplates.g2), 1)
        XCTAssertEqual(occurrences(of: WindowPromptTemplates.rule10ArticleWithinIssue, in: WindowPromptTemplates.c3), 1)
        XCTAssertEqual(occurrences(of: WindowPromptTemplates.rule10FullMagazine, in: WindowPromptTemplates.c3), 0)
    }

    func testG2tReplacesImageParagraphWithTextParagraph() {
        XCTAssertEqual(occurrences(of: WindowPromptTemplates.imageParagraph, in: WindowPromptTemplates.g2), 1)
        XCTAssertEqual(occurrences(of: WindowPromptTemplates.imageParagraph, in: WindowPromptTemplates.g2t), 0)
        XCTAssertEqual(occurrences(of: WindowPromptTemplates.textParagraph, in: WindowPromptTemplates.g2t), 1)
    }

    func testFormatHandlesLiteralBracesInOnePass() {
        XCTAssertEqual(
            WindowPromptRenderer.format("{{x}} {a} {b}", ["a": "{b}", "b": "B"]),
            "{x} {b} B"
        )
    }

    func testRenderPopulatesWindowFieldsAndTruncatesPageText() {
        XCTAssertEqual(WindowPromptRenderer.fileName(7), "page-0007.jpg")
        XCTAssertEqual(WindowPromptRenderer.pageText("   \n ", maxText: 10), "(no text found)")
        XCTAssertEqual(WindowPromptRenderer.pageText("abcdef", maxText: 4), "abcd [...]")

        let c3 = WindowPromptRenderer.render(.c3, pageNumbers: [4, 5], texts: ["First {k}", "Second"], maxText: 100)
        XCTAssertTrue(c3.contains("page-0004.jpg"))
        XCTAssertTrue(c3.contains("page-0005.jpg"))
        XCTAssertTrue(c3.contains("[4, 5]"))
        XCTAssertTrue(c3.contains("--- page 4 ---\nFirst {k}"))
        XCTAssertTrue(c3.contains(WindowPromptTemplates.rule10ArticleWithinIssue))
    }
}
