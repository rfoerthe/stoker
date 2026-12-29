import Foundation
import XCTest
@testable import Stoker

final class MarkdownTests: XCTestCase {
    func testOnlyAssistantRepliesRenderMarkdown() throws {
        let source = "# Dienst\n\n**Fett**, *kursiv*, ~~alt~~ und `KeepAlive`.\nNächste Zeile."
        let question = ChatLine(user: true, text: source)
        XCTAssertNil(question.markdown)
        XCTAssertEqual(question.text, source)

        let answer = ChatLine(user: false, text: source)
        XCTAssertEqual(answer.text, source)
        let blocks = try XCTUnwrap(answer.markdown?.blocks)
        XCTAssertEqual(blocks.count, 2)
        guard case .heading(1, let title) = blocks.first?.content,
              case .paragraph(let value) = blocks.last?.content else { return XCTFail("Missing paragraphs") }
        XCTAssertEqual(String(title.characters), "Dienst")
        XCTAssertEqual(String(value.characters), "Fett, kursiv, alt und KeepAlive.\nNächste Zeile.")
        for style: InlinePresentationIntent in [.stronglyEmphasized, .emphasized, .strikethrough, .code] {
            XCTAssertTrue(value.runs.contains { $0.inlinePresentationIntent?.contains(style) == true })
        }
    }

    func testNestedListsWithContinuationAndQuote() {
        let blocks = AssistantMarkdown("""
        3. Zuerst

           Fortsetzung
           - Unterpunkt
        4. Danach

        ---

        > Hinweis
        """).blocks
        XCTAssertEqual(blocks.map(\.marker), ["3.", nil, "•", "4.", nil, nil])
        XCTAssertEqual(blocks.map(\.depth), [1, 1, 2, 1, 0, 0])
        XCTAssertTrue(blocks.last?.quoted == true)
        guard blocks.count == 6, case .divider = blocks[4].content else { return XCTFail("Missing divider") }
    }

    func testFencedAndBareXMLPreserveLiteralValuesAndReview() throws {
        let plist = """
        <plist version="1.0">
          <dict>
            <key>Label</key>
            <string>A &amp; B_**test**</string>
          </dict>
        </plist>
        """
        let declaration = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<!DOCTYPE plist>\n"
        for xml in [plist, declaration + plist, "<plist><dict><key>Label</key><string>A &amp; **B**</string></dict></plist>"] {
            for snippet in [xml, "```xml\n\(xml)\n```"] {
                let source = "**Vorschlag**\n\(snippet)\n\nBitte prüfen."
                let reply = ChatLine(user: false, text: source)
                XCTAssertEqual(reply.text, source)
                XCTAssertEqual(reply.xml, xml.hasPrefix(declaration) ? plist : xml)
                XCTAssertNil(ChatLine(user: true, text: source).xml)
                let blocks = try XCTUnwrap(reply.markdown?.blocks)
                guard blocks.count == 3, case .code("xml", let code) = blocks[1].content else {
                    return XCTFail("Missing XML block for \(snippet)")
                }
                XCTAssertEqual(code, xml)
            }
        }
    }

    func testMultipleXMLExamplesPreserveLanguageAndSurroundingMarkdown() {
        let xml = "<plist><dict><key>Größe</key><string>A &amp; B</string></dict></plist>"
        let blocks = AssistantMarkdown("""
        **Änderung**
        ~~~plist
        \(xml)
        ~~~

        ## Alternative
        \(xml)
        **Fertig**
        """).blocks
        guard blocks.count == 5, case .code("plist", let first) = blocks[1].content,
              case .heading(2, _) = blocks[2].content, case .code("xml", let second) = blocks[3].content,
              case .paragraph(let end) = blocks[4].content else { return XCTFail("Examples split incorrectly") }
        XCTAssertEqual(first, xml)
        XCTAssertEqual(second, xml)
        XCTAssertEqual(end.inlinePresentationIntent, .stronglyEmphasized)
    }

    func testTableKeepsEmptyCellsAndInlineStyles() {
        let blocks = AssistantMarkdown("""
        | Name | Wert | Quelle |
        |:-----|-----:|:------:|
        | `RunAtLoad` | | Datei |
        | | **Ja** | |
        """).blocks
        XCTAssertEqual(blocks.count, 1)
        guard case .table(let table) = blocks.first?.content else { return XCTFail("Missing table") }
        XCTAssertEqual(table.columns.map(\.alignment), [.left, .right, .center])
        XCTAssertEqual(table.rows[0]?[0], AttributedString("Name"))
        XCTAssertNil(table.rows[1]?[1])
        XCTAssertEqual(table.rows[1]?[2], AttributedString("Datei"))
        XCTAssertEqual(table.rows[2]?[1]?.inlinePresentationIntent, .stronglyEmphasized)
    }

    func testOnlyWebLinksAreInteractiveAndImagesStayLocal() {
        let source = "[Hilfe](https://example.com) [Datei](file:///etc/hosts) [App](custom://open) ![Bild](https://example.com/test.png)"
        guard case .paragraph(let value) = AssistantMarkdown(source).blocks.first?.content else {
            return XCTFail("Missing paragraph")
        }
        XCTAssertEqual(String(value.characters), "Hilfe Datei App Bild")
        XCTAssertEqual(value.runs.compactMap(\.link?.absoluteString), ["https://example.com"])
        XCTAssertTrue(value.runs.allSatisfy { $0.imageURL == nil })
    }
}
