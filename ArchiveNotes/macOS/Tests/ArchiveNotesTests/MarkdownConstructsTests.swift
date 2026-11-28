import AppKit
import Testing
import XCTest
@testable import ArchiveNotes

@MainActor
struct MarkdownConstructsTests {
    @Test func tableKeepsBlankCellsExtraCellsAndEscapedPipesWhenEdited() throws {
        let table = """
        | Label | Detail |
        | :--- | ---: |
        | | |
        | a \\| b | detail | extra cell |
        """
        let original = "Before\n\n\(table)\n\nAfter"
        let outcome = MarkdownBridge.parseWithStatus(markdown: original)
        #expect(!outcome.failed)
        let styled = NSMutableAttributedString(attributedString: outcome.attributed)
        #expect(styled.string.contains(table))
        let header = try range(of: "Label", in: styled)
        #expect(styled.attribute(.backgroundColor, at: header.location, effectiveRange: nil) != nil)
        let pads = (0..<styled.length).filter {
            (styled.attribute(.kern, at: $0, effectiveRange: nil) as? CGFloat ?? 0) > 0
        }
        #expect(!pads.isEmpty)
        let detail = try range(of: "detail", in: styled)
        styled.replaceCharacters(in: detail, with: "updated")
        let written = MarkdownBridge.serialize(styled)
        #expect(written == original.replacingOccurrences(of: "| detail |", with: "| updated |"))
        #expect(MarkdownBridge.parse(markdown: written).string == styled.string)
    }

    @Test func nestedTablesKeepTheirContainersAndCodeTablesStayCode() throws {
        let source = """
        > | A | B |
        > | - | - |
        > | a | b |

        ~~~markdown
        | A | B |
        | - | - |
        | x | y |
        ~~~
        """
        let styled = MarkdownBridge.parse(markdown: source)
        let nested = try range(of: "> | A | B |", in: styled)
        #expect(styled.attribute(.noteVerbatimMarkdown, at: nested.location, effectiveRange: nil) as? Bool == true)
        let code = try range(of: "| x | y |", in: styled)
        #expect(styled.attribute(.noteBlockKind, at: code.location, effectiveRange: nil) as? BlockKind == .codeBlock("markdown"))
        let saved = MarkdownBridge.serialize(styled)
        #expect(saved.contains("> | A | B |\n> | - | - |\n> | a | b |"))
        #expect(saved.contains("| x | y |"))
    }

    @Test func tableCanFollowProseWithoutASeparatingBlankLine() throws {
        let source = "Welcome\n| Header | Other |\n| --- | --- |\n| one | two |"
        let styled = MarkdownBridge.parse(markdown: source)
        let greeting = try range(of: "Welcome", in: styled)
        let header = try range(of: "Header", in: styled)
        #expect(styled.attribute(.noteVerbatimMarkdown, at: greeting.location, effectiveRange: nil) == nil)
        #expect(styled.attribute(.backgroundColor, at: header.location, effectiveRange: nil) != nil)
        #expect(MarkdownBridge.serialize(styled) == source.replacingOccurrences(of: "Welcome\n", with: "Welcome\n\n"))
    }

    @Test func footnotesKeepLabelsDefinitionsAndContinuations() throws {
        let source = """
        A 🦉[^source] again[^SOURCE]. The open one is [^missing].

        [^source]: archive
            an indented continuation

            another paragraph

        [^unused]: plain-word
        [^unused]: a second definition with the same label

        Code: `[^source]` and escaped \\[^source].
        """
        let outcome = MarkdownBridge.parseWithStatus(markdown: source)
        #expect(!outcome.failed)
        let styled = outcome.attributed
        let reference = try range(of: "[^source]", in: styled)
        #expect(styled.attribute(.noteFootnoteReference, at: reference.location, effectiveRange: nil) as? String == "[^source]")
        #expect(styled.attribute(.baselineOffset, at: reference.location, effectiveRange: nil) != nil)
        let definitions = try range(of: "[^source]:", in: styled)
        #expect(styled.attribute(.noteFootnoteDefinition, at: definitions.location, effectiveRange: nil) as? String == "[^source]")
        let dangling = try range(of: "[^missing]", in: styled)
        #expect(styled.attribute(.baselineOffset, at: dangling.location, effectiveRange: nil) == nil)
        let saved = MarkdownBridge.serialize(styled)
        #expect(saved.contains("A 🦉[^source] again[^SOURCE]. The open one is [^missing]."))
        #expect(saved.contains("[^source]: archive\n    an indented continuation\n\n    another paragraph"))
        #expect(saved.contains("[^unused]: plain-word"))
        #expect(saved.contains("[^unused]: a second definition with the same label"))
        #expect(saved.contains("`[^source]`"))
        #expect(MarkdownBridge.parse(markdown: saved).string == styled.string)
    }

    @Test func formattingHTMLIsStyledAndUnknownTagsStayLiteral() throws {
        let source = #"A <b>bold and <em>italic</em></b><br><br />H<sub>2</sub>O <span title="literal">raw</span> <i>unclosed"#
        let styled = MarkdownBridge.parse(markdown: source)
        #expect(styled.string == "A bold and italic\n\nH2O <span title=\"literal\">raw</span> <i>unclosed")
        let b = try range(of: "bold", in: styled)
        let font = try #require(styled.attribute(.font, at: b.location, effectiveRange: nil) as? NSFont)
        #expect(NSFontManager.shared.traits(of: font).contains(.boldFontMask))
        let sub = try range(of: "2", in: styled)
        #expect(styled.attribute(.superscript, at: sub.location, effectiveRange: nil) as? Int == -1)
        let saved = MarkdownBridge.serialize(styled)
        #expect(saved == source)
        #expect(MarkdownBridge.parse(markdown: saved).string == styled.string)
    }

    @Test func anHTMLBreakInsideAHeadingStaysInsideTheHeading() {
        let source = "# A<br>B"
        let styled = MarkdownBridge.parse(markdown: source)
        #expect(styled.string == "A\nB")
        #expect(MarkdownBridge.serialize(styled) == source)
    }

    @Test func formattingTagsCanTouchLiteralHTML() throws {
        let source = #"A <span title="<em>"><b>bold</b></span> B"#
        let styled = MarkdownBridge.parse(markdown: source)
        #expect(styled.string == #"A <span title="<em>">bold</span> B"#)
        let b = try range(of: "bold", in: styled)
        let font = try #require(styled.attribute(.font, at: b.location, effectiveRange: nil) as? NSFont)
        #expect(NSFontManager.shared.traits(of: font).contains(.boldFontMask))
        #expect(MarkdownBridge.serialize(styled) == source)
    }

    private func range(of string: String, in text: NSAttributedString) throws -> NSRange {
        let range = (text.string as NSString).range(of: string)
        try #require(range.location != NSNotFound, "\(string) should appear in \(text.string)")
        return range
    }
}

final class MarkdownConstructsRenderTests: XCTestCase {
    @MainActor
    func testStyledConstructsDrawOffscreen() throws {
        let styled = MarkdownBridge.parse(markdown: """
        A ~~draft~~ with <strong>ready</strong>[^archive].

        | Page | Status |
        | --- | --- |
        | 42 | Ready |

        [^archive]: Box 17
        """)
        let bounds = NSRect(x: 0, y: 0, width: 360, height: 180)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(bounds.width), pixelsHigh: Int(bounds.height),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0
        ))
        let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: bitmap))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        NSAppearance(named: .aqua)?.performAsCurrentDrawingAppearance {
            NSColor.white.setFill()
            NSBezierPath(rect: bounds).fill()
            styled.draw(with: bounds.insetBy(dx: 8, dy: 8), options: [.usesLineFragmentOrigin, .usesFontLeading])
        }
        context.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()
        var rowsWithInk = 0
        for y in 0..<bitmap.pixelsHigh {
            if (0..<bitmap.pixelsWide).contains(where: {
                guard let pixel = bitmap.colorAt(x: $0, y: y)?.usingColorSpace(.deviceRGB) else { return false }
                return min(pixel.redComponent, pixel.greenComponent, pixel.blueComponent) < 0.6
            }) { rowsWithInk += 1 }
        }
        XCTAssertGreaterThan(rowsWithInk, 35, "body, table rows and definition should draw to pixels")
        let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
        attachment.name = "notes-markdown-constructs"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
