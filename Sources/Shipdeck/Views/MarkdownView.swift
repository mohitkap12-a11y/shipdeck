import ShipdeckCore
import SwiftUI

/// A comment as GitHub shows it, drawn with native text. No web view, so a long thread still scrolls smoothly.
struct MarkdownView: View {
    let blocks: [MarkdownBlock]

    init(_ source: String) { blocks = Parsed.blocks(source) }
    fileprivate init(blocks: [MarkdownBlock]) { self.blocks = blocks }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in BlockView(block: block) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A comment in its box. Very long ones start folded, so one bot can't push everything else away.
struct CommentBody: View {
    let text: String
    @State private var height: CGFloat = 0
    @State private var isOpen = false
    private let limit: CGFloat = 360

    var body: some View {
        let isLong = height > limit + 60
        VStack(alignment: .leading, spacing: 0) {
            MarkdownView(text)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 12).padding(.vertical, 10)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
                .frame(height: isLong && !isOpen ? limit : nil, alignment: .top)
                .clipped()
                .contentShape(Rectangle())
            if isLong {
                RowButton(radius: 0) { Motion.run(Motion.enter) { isOpen.toggle() } } label: {
                    Text(isOpen ? "Show Less" : "Show All").fontWeight(.medium).foregroundStyle(Theme.accent).padding(.horizontal, 12).frame(height: 32)
                }
                .hairline(.top)
            }
        }
        .background(Theme.muted).clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.hairline) }
        // Anyone can write a comment, so it may open web pages and mail, and nothing else on this Mac.
        .environment(\.openURL, OpenURLAction { url in
            ["https", "http", "mailto"].contains(url.scheme?.lowercased() ?? "") ? .systemAction : .discarded
        })
    }
}

private struct BlockView: View {
    let block: MarkdownBlock

    var body: some View {
        switch block {
        case .heading(let level, let text):
            words(text).font(.system(size: level == 1 ? 18 : level == 2 ? 16 : 14, weight: .semibold)).padding(.top, 4)
        case .paragraph(let text):
            words(text)
        case .list(let items):
            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        marker(item.marker).frame(minWidth: 16, alignment: .trailing)
                        words(item.text)
                    }
                    .padding(.leading, CGFloat(item.depth) * 22)
                }
            }
        case .code(let text):
            ScrollView(.horizontal) {
                Text(text).font(.system(size: 12, design: .monospaced)).lineSpacing(2).textSelection(.enabled).fixedSize().padding(10)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.control, in: RoundedRectangle(cornerRadius: 6))
        case .quote(let inside):
            MarkdownView(blocks: inside).foregroundStyle(Theme.secondary).padding(.leading, 14)
                .overlay(alignment: .leading) { Rectangle().fill(Theme.border).frame(width: 3) }
        case .table(let header, let rows):
            TableView(header: header, rows: rows)
        case .details(let summary, let inside):
            Details(summary: summary, inside: inside)
        case .rule:
            Rectangle().fill(Theme.border).frame(height: 1).padding(.vertical, 4)
        }
    }

    private func words(_ text: String) -> some View {
        Text(Parsed.line(text)).lineSpacing(3).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func marker(_ marker: MarkdownBlock.Item.Marker) -> some View {
        switch marker {
        case .bullet: Text("•").foregroundStyle(Theme.secondary)
        case .number(let n): Text("\(n).").foregroundStyle(Theme.secondary).monospacedDigit()
        case .task(let done): Image(systemName: done ? "checkmark.square.fill" : "square").foregroundStyle(done ? Theme.accent : Theme.secondary).accessibilityLabel(done ? "Done" : "To do")
        }
    }
}

private struct TableView: View {
    let header: [String]
    let rows: [[String]]

    var body: some View {
        Grid(alignment: .topLeading, horizontalSpacing: 0, verticalSpacing: 0) {
            line(header, isHeader: true)
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                Rectangle().fill(Theme.border).frame(height: 1).gridCellUnsizedAxes(.horizontal)
                line(row, isHeader: false)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .clipShape(RoundedRectangle(cornerRadius: 6)).overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.border) }
    }

    private func line(_ cells: [String], isHeader: Bool) -> some View {
        GridRow {
            ForEach(Array(cells.enumerated()), id: \.offset) { i, cell in
                Text(Parsed.line(cell)).fontWeight(isHeader ? .semibold : .regular).lineSpacing(3).textSelection(.enabled)
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .frame(maxHeight: .infinity, alignment: .topLeading)
                    .overlay(alignment: .leading) { if i > 0 { Rectangle().fill(Theme.border).frame(width: 1) } }
            }
        }
    }
}

private struct Details: View {
    let summary: String
    let inside: [MarkdownBlock]
    @State private var isOpen = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { Motion.run(Motion.quick) { isOpen.toggle() } } label: {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    IconView(icon: .chevron, size: 12).foregroundStyle(Theme.secondary).rotationEffect(.degrees(isOpen ? 0 : -90)).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
                    Text(Parsed.line(summary)).multilineTextAlignment(.leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityValue(isOpen ? "Open" : "Folded")
            if isOpen { MarkdownView(blocks: inside).padding(.leading, 18) }
        }
    }
}

/// Every comment is taken apart once. Scrolling and the clock redraw rows often.
@MainActor
private enum Parsed {
    private static var allBlocks: [String: [MarkdownBlock]] = [:]
    private static var allLines: [String: AttributedString] = [:]

    static func blocks(_ source: String) -> [MarkdownBlock] {
        if let hit = allBlocks[source] { return hit }
        if allBlocks.count > 500 { allBlocks = [:] }
        let made = Markdown.parse(source)
        allBlocks[source] = made
        return made
    }

    static func line(_ text: String) -> AttributedString {
        if let hit = allLines[text] { return hit }
        if allLines.count > 4000 { allLines = [:] }
        var made = (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
        for run in made.runs {
            if run.inlinePresentationIntent?.contains(.code) == true {
                made[run.range].font = .system(size: 12, design: .monospaced)
                made[run.range].backgroundColor = Theme.control
            }
            if run.link != nil { made[run.range].foregroundColor = Theme.accent }
        }
        allLines[text] = made
        return made
    }
}
