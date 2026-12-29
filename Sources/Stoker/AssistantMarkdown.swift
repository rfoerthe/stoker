import SwiftUI

/// A display-only interpretation of an answer. Requests and XML review use ChatLine.text.
struct AssistantMarkdown {
    struct Block {
        enum Content {
            case paragraph(AttributedString)
            case heading(Int, AttributedString)
            case code(String?, String)
            case divider
            case table(Table)
        }

        let content: Content
        var depth = 0
        var marker: String?
        var quoted = false
    }

    final class Table {
        let columns: [PresentationIntent.TableColumn]
        fileprivate(set) var rows: [Int: [Int: AttributedString]] = [:]

        init(_ columns: [PresentationIntent.TableColumn]) { self.columns = columns }
    }

    private(set) var blocks: [Block] = []

    init(_ source: String) {
        let hasXML = source.contains("<plist") && source.contains("</plist>")
        let options = AttributedString.MarkdownParsingOptions(appliesSourcePositionAttributes: hasXML)
        guard let parsed = try? AttributedString(markdown: source, options: options), !parsed.characters.isEmpty else {
            blocks = [Block(content: .paragraph(AttributedString(source)))]
            return
        }

        // Keep standalone plists literal, including entities and indentation. Leave XML
        // already inside code fences to the Markdown parser, preserving its language hint.
        if hasXML {
            let code = parsed.runs.compactMap { run -> Range<String.Index>? in
                guard case .codeBlock = run.presentationIntent?.components.first?.kind,
                      let position = run.markdownSourcePosition else { return nil }
                return Range(position, in: source)
            }
            let plist = #/(?ms)^[ \t]*(?:<\?xml\b[^>]*\?>\s*)?(?:<!DOCTYPE plist\b[^>]*>\s*)?<plist\b.*?</plist>[ \t]*$/#
            var start = source.startIndex
            for xml in source.ranges(of: plist) where !code.contains(where: { $0.overlaps(xml) }) {
                appendText(source[start..<xml.lowerBound])
                blocks.append(Block(content: .code("xml", String(source[xml]))))
                start = xml.upperBound
            }
            if start != source.startIndex {
                appendText(source[start...])
                return
            }
        }
        append(parsed)
    }

    private mutating func appendText(_ text: Substring) {
        guard !text.allSatisfy(\.isWhitespace) else { return }
        let source = String(text)
        append((try? AttributedString(markdown: source)) ?? AttributedString(source))
    }

    private mutating func append(_ parsed: AttributedString) {
        // Foundation supplies inline styling, but Text does not lay out block intents.
        var seenItems = Set<Int>()
        var tables: [Int: Table] = [:]
        for (intent, range) in parsed.runs[\.presentationIntent] {
            let components = intent?.components ?? []
            let part = AttributedString(parsed[range])
            let content: Block.Content
            switch components.first?.kind {
            case .header(let level):
                content = .heading(level, Self.inline(part))
            case .codeBlock(let language):
                var code = String(part.characters)
                if code.last == "\n" { code.removeLast() }
                content = .code(language, code)
            case .thematicBreak:
                content = .divider
            case .tableCell(let column) where components.count >= 3:
                let row: Int
                if case .tableRow(let index) = components[1].kind { row = index } else { row = 0 }
                let parent = components[2]
                guard case .table(let columns) = parent.kind else {
                    content = .paragraph(Self.inline(part))
                    break
                }
                let table = tables[parent.identity] ?? Table(columns)
                table.rows[row, default: [:]][column] = Self.inline(part)
                if tables[parent.identity] != nil { continue }
                tables[parent.identity] = table
                content = .table(table)
            default:
                content = .paragraph(Self.inline(part))
            }

            var block = Block(content: content)
            for (index, component) in components.enumerated() {
                switch component.kind {
                case .blockQuote:
                    block.quoted = true
                case .listItem(let ordinal):
                    block.depth += 1
                    if block.depth == 1, seenItems.insert(component.identity).inserted {
                        if index + 1 < components.count, case .orderedList = components[index + 1].kind {
                            block.marker = "\(ordinal)."
                        } else {
                            block.marker = "•"
                        }
                    }
                default: break
                }
            }
            blocks.append(block)
        }
    }

    private static func inline(_ text: AttributedString) -> AttributedString {
        var result = AttributedString()
        for run in text.runs {
            var part = AttributedString(text[run.range])
            part.presentationIntent = nil
            part.markdownSourcePosition = nil
            part.imageURL = nil
            if let link = part.link,
               !["https", "http"].contains(link.scheme?.lowercased() ?? "") ||
                link.host?.isEmpty != false || link.user != nil {
                part.link = nil
            }
            let style = run.inlinePresentationIntent ?? []
            if style.contains(.softBreak) || (style.contains(.inlineHTML) &&
                ["<br>", "<br/>", "<br />"].contains(String(part.characters).lowercased())) {
                part = AttributedString("\n")
            } else if style.contains(.code) {
                part.backgroundColor = .focus
            }
            result.append(part)
        }
        return result
    }
}

struct MarkdownAnswer: View {
    let document: AssistantMarkdown

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(document.blocks.indices, id: \.self) { index in
                let block = document.blocks[index]
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    if block.depth > 0 {
                        Text(verbatim: block.marker ?? "").monospacedDigit().foregroundStyle(Color.muted)
                            .frame(minWidth: 14, alignment: .trailing)
                    }
                    content(block.content)
                }
                .padding(.leading, CGFloat(min(6, max(0, block.depth - 1))) * 21)
                .padding(.leading, block.quoted ? 12 : 0)
                .overlay(alignment: .leading) {
                    if block.quoted { Capsule().fill(Color.active.opacity(0.65)).frame(width: 3) }
                }
                .padding(.top, index == 0 ? 0 : (block.depth > 0 ? 5 : 10))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled).tint(.active)
    }

    @ViewBuilder private func content(_ content: AssistantMarkdown.Block.Content) -> some View {
        switch content {
        case .paragraph(let value):
            Text(value).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
        case .heading(let level, let value):
            Text(value).font(level == 1 ? .title2.bold() : level == 2 ? .title3.bold() : .headline)
                .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
        case .divider:
            VStack { Divider() }
        case .code(let language, let code):
            VStack(spacing: 0) {
                HStack {
                    Text(verbatim: language?.uppercased() ?? "Code").font(.caption.weight(.medium))
                        .foregroundStyle(Color.muted).lineLimit(1)
                    Spacer()
                    GlyphButton("doc.on.doc", L("Code kopieren", "Copy Code"), size: 13) { copyText(code) }
                }.padding(.leading, 11).padding(.trailing, 4)
                Divider()
                ScrollView(.horizontal) {
                    Text(verbatim: code).font(.system(size: 12, design: .monospaced))
                        .lineSpacing(2).fixedSize().padding(11)
                }.fixedSize(horizontal: false, vertical: true)
            }
            .background(Color.paper, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.rule))
        case .table(let table):
            let rows = table.rows.keys.sorted()
            ScrollView(.horizontal) {
                Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                    ForEach(rows, id: \.self) { row in
                        GridRow(alignment: .firstTextBaseline) {
                            ForEach(table.columns.indices, id: \.self) { column in
                                let alignment = table.columns[column].alignment
                                Text(table.rows[row]?[column] ?? AttributedString())
                                    .fontWeight(row == 0 ? .semibold : .regular)
                                    .padding(.horizontal, 10).padding(.vertical, 6)
                                    .frame(maxWidth: .infinity, alignment: alignment == .right ? .trailing : alignment == .center ? .center : .leading)
                            }
                        }
                        .background(row == 0 ? Color.focus : Color.clear)
                        if row != rows.last { Divider().gridCellUnsizedAxes(.horizontal) }
                    }
                }.fixedSize()
                    .background(Color.paper)
                    .clipShape(RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.rule))
            }.fixedSize(horizontal: false, vertical: true)
        }
    }
}
