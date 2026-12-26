import ShipdeckCore
import SwiftUI

/// Text from GitHub, drawn with native views. No web view, so a long thread still scrolls smoothly.
/// GitHub's own rendering comes first; the Markdown source is read only while that is missing.
struct MarkdownView: View {
    let blocks: [MarkdownBlock]

    init(_ source: String, html: String? = nil) {
        if let html, !html.isEmpty { blocks = Parsed.html(html) } else { blocks = Parsed.markdown(source) }
    }
    fileprivate init(blocks: [MarkdownBlock]) { self.blocks = blocks }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in BlockView(block: block) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Words with a height limit: one very long comment must not push everything else away.
struct FoldingText: View {
    let text: String
    var html: String?
    var limit: CGFloat = 900
    @State private var height: CGFloat = 0
    @State private var isOpen = false

    var body: some View {
        let isLong = height > limit + 120
        VStack(alignment: .leading, spacing: 0) {
            MarkdownView(text, html: html)
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
                .frame(height: isLong && !isOpen ? limit : nil, alignment: .top)
                .clipped()
                .contentShape(Rectangle())
            if isLong {
                Button { Motion.run(Motion.enter) { isOpen.toggle() } } label: {
                    Text(isOpen ? "Show Less" : "Show All").fontWeight(.medium).foregroundStyle(Theme.accent).padding(.top, 10).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

private struct BlockView: View {
    let block: MarkdownBlock

    var body: some View {
        switch block {
        case .heading(let level, let text):
            VStack(alignment: .leading, spacing: 6) {
                words(text).font(.system(size: level == 1 ? 20 : level == 2 ? 17 : level == 3 ? 15 : 13, weight: .semibold))
                if level < 3 { Rectangle().fill(Theme.hairline).frame(height: 1) }
            }
            .padding(.top, 4)
        case .paragraph(let text): words(text)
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
                Text(Parsed.line(text)).font(.system(size: 12, design: .monospaced)).lineSpacing(2).textSelection(.enabled).fixedSize().padding(12)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.control, in: RoundedRectangle(cornerRadius: 6))
        case .quote(let inside):
            MarkdownView(blocks: inside).foregroundStyle(Theme.secondary).padding(.leading, 14)
                .overlay(alignment: .leading) { Rectangle().fill(Theme.border).frame(width: 3) }
        case .table(let header, let rows): TableView(header: header, rows: rows)
        case .details(let summary, let inside): Details(summary: summary, inside: inside)
        case .pictures(let all): PictureRow(pictures: all)
        case .rule: Rectangle().fill(Theme.border).frame(height: 1).padding(.vertical, 4)
        }
    }

    private func words(_ text: Rich) -> some View {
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
    let header: [Rich]
    let rows: [[Rich]]

    var body: some View {
        Grid(alignment: .topLeading, horizontalSpacing: 0, verticalSpacing: 0) {
            if !header.isEmpty { line(header, isHeader: true) }
            ForEach(Array(rows.enumerated()), id: \.offset) { i, row in
                if i > 0 || !header.isEmpty { Rectangle().fill(Theme.border).frame(height: 1).gridCellUnsizedAxes(.horizontal) }
                line(row, isHeader: false)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .clipShape(RoundedRectangle(cornerRadius: 6)).overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.border) }
    }

    private func line(_ cells: [Rich], isHeader: Bool) -> some View {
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
    let summary: Rich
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

// MARK: - Pictures

private struct PictureRow: View {
    let pictures: [WebPicture]

    var body: some View {
        // Badges stand in a row, screenshots below each other.
        if pictures.count > 1, pictures.allSatisfy({ ($0.width ?? 0) < 200 }) {
            FlowRow(spacing: 6) { ForEach(Array(pictures.enumerated()), id: \.offset) { _, p in RemotePicture(picture: p) } }
        } else {
            VStack(alignment: .leading, spacing: 8) { ForEach(Array(pictures.enumerated()), id: \.offset) { _, p in RemotePicture(picture: p) } }
        }
    }
}

private struct RemotePicture: View {
    @Environment(\.openURL) private var openURL
    let picture: WebPicture
    @State private var image: NSImage?
    @State private var isGone = false

    var body: some View {
        Group {
            if let image {
                let width = picture.width.map { CGFloat($0) } ?? image.size.width
                Image(nsImage: image).resizable().scaledToFit().frame(maxWidth: min(max(width, 1), 900), maxHeight: 700, alignment: .leading)
                    .onTapGesture { openURL(picture.link ?? picture.url) }
                    .help(picture.words)
            } else if isGone {
                HStack(spacing: 6) { IconView(icon: .eye, size: 14); Text(picture.words.isEmpty ? "Image" : picture.words) }.foregroundStyle(Theme.accent)
                    .onTapGesture { openURL(picture.link ?? picture.url) }
            } else {
                RoundedRectangle(cornerRadius: 4).fill(Theme.hover).frame(width: min(CGFloat(picture.width ?? 90), 400), height: 20)
            }
        }
        .accessibilityLabel(picture.words.isEmpty ? "Image" : picture.words)
        .task(id: picture.url) {
            if let hit = await Pictures.shared.image(picture.url) { image = hit } else { isGone = true }
        }
    }
}

/// Loads pictures from GitHub's own servers only. GitHub passes on pictures from elsewhere, so nobody else learns who reads.
@MainActor
final class Pictures {
    static let shared = Pictures()
    private let cache = NSCache<NSURL, NSImage>()
    private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 20
        return URLSession(configuration: c)
    }()

    func image(_ url: URL) async -> NSImage? {
        guard url.scheme == "https", let host = url.host, host == "github.com" || host.hasSuffix(".githubusercontent.com") || host.hasSuffix(".githubassets.com") else { return nil }
        if let hit = cache.object(forKey: url as NSURL) { return hit }
        guard let (data, answer) = try? await session.data(from: url), (answer as? HTTPURLResponse)?.statusCode == 200, data.count < 20_000_000, let image = NSImage(data: data), image.size.width > 0 else { return nil }
        cache.setObject(image, forKey: url as NSURL)
        return image
    }
}

/// Places views in a row and starts a new one when the width is used up.
struct FlowRow: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let places = arrange(proposal.width ?? .infinity, subviews)
        return CGSize(width: places.map(\.maxX).max() ?? 0, height: places.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, place) in zip(subviews, arrange(bounds.width, subviews)) {
            view.place(at: CGPoint(x: bounds.minX + place.minX, y: bounds.minY + place.minY), proposal: ProposedViewSize(place.size))
        }
    }

    private func arrange(_ width: CGFloat, _ subviews: Subviews) -> [CGRect] {
        var out: [CGRect] = [], x: CGFloat = 0, y: CGFloat = 0, tall: CGFloat = 0
        for view in subviews {
            var size = view.sizeThatFits(.unspecified)
            size.width = min(size.width, width)
            if x > 0, x + size.width > width { x = 0; y += tall + spacing; tall = 0 }
            out.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            tall = max(tall, size.height)
        }
        return out
    }
}

// MARK: - Cache

/// Every text is taken apart once. Scrolling and the clock redraw rows often.
@MainActor
enum Parsed {
    private static var blocks: [String: [MarkdownBlock]] = [:]
    private static var lines: [Rich: AttributedString] = [:]
    private static var painted = ""

    static func markdown(_ source: String) -> [MarkdownBlock] { keep("m" + source) { Markdown.parse(source) } }
    static func html(_ source: String) -> [MarkdownBlock] { keep("h" + source) { HTMLReader.parse(source) } }

    private static func keep(_ key: String, _ make: () -> [MarkdownBlock]) -> [MarkdownBlock] {
        if let hit = blocks[key] { return hit }
        if blocks.count > 500 { blocks = [:] }
        let made = make()
        blocks[key] = made
        return made
    }

    static func line(_ text: Rich) -> AttributedString {
        // The colors are part of what is kept.
        let paint = Paint.shared.coat.id
        if paint != painted { lines = [:]; painted = paint }
        if let hit = lines[text] { return hit }
        if lines.count > 6000 { lines = [:] }
        let made: AttributedString
        switch text {
        case .markdown(let source): made = read(source)
        case .spans(let spans): made = join(spans)
        }
        lines[text] = made
        return made
    }

    static func join(_ spans: [Span]) -> AttributedString {
        var all = AttributedString()
        for span in spans {
            var part = AttributedString(span.text)
            var intent: InlinePresentationIntent = []
            if span.bold { intent.insert(.stronglyEmphasized) }
            if span.italic { intent.insert(.emphasized) }
            if span.strike { intent.insert(.strikethrough) }
            if !intent.isEmpty { part.inlinePresentationIntent = intent }
            if span.code {
                part.font = .system(size: 12, design: .monospaced)
                part.backgroundColor = Theme.control
            }
            if let tone = span.tone { part.foregroundColor = tone.color }
            if let link = span.link { part.link = link; part.foregroundColor = Theme.accent }
            all += part
        }
        return all
    }

    private static func read(_ source: String) -> AttributedString {
        var made = (try? AttributedString(markdown: source, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(source)
        for run in made.runs {
            if run.inlinePresentationIntent?.contains(.code) == true {
                made[run.range].font = .system(size: 12, design: .monospaced)
                made[run.range].backgroundColor = Theme.control
            }
            if run.link != nil { made[run.range].foregroundColor = Theme.accent }
        }
        return made
    }
}

extension Span.Tone {
    /// Primer's colors for code.
    @MainActor var color: Color {
        switch self {
        case .keyword: Theme.codeKeyword
        case .string: Theme.codeString
        case .comment: Theme.secondary
        case .constant: Theme.accent
        case .name: Theme.purple
        }
    }
}
