import SwiftUI

/// A small block renderer keeps streaming Markdown readable without linking the app's chat runtime.
struct ShareMarkdown: View {
    let source: String

    private struct Block: Identifiable {
        enum Style { case body, heading, code, quote }
        let id: Int
        let text: String
        let style: Style
    }

    private var blocks: [Block] {
        var result: [Block] = []
        var code: [String] = []
        var insideCode = false
        for (index, line) in source.components(separatedBy: .newlines).enumerated() {
            if line.hasPrefix("\u{60}\u{60}\u{60}") {
                if insideCode {
                    result.append(.init(id: index, text: code.joined(separator: "\n"), style: .code))
                    code.removeAll()
                }
                insideCode.toggle()
            } else if insideCode {
                code.append(line)
            } else if !line.isEmpty {
                let hashes = line.prefix(while: { $0 == "#" }).count
                if (1...6).contains(hashes), line.dropFirst(hashes).first == " " {
                    result.append(.init(id: index, text: String(line.dropFirst(hashes + 1)), style: .heading))
                } else if line.hasPrefix("> ") {
                    result.append(.init(id: index, text: String(line.dropFirst(2)), style: .quote))
                } else {
                    let list = line.hasPrefix("- ") || line.hasPrefix("* ")
                    result.append(.init(id: index, text: list ? "• " + line.dropFirst(2) : line, style: .body))
                }
            }
        }
        if insideCode { result.append(.init(id: -1, text: code.joined(separator: "\n"), style: .code)) }
        return result
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(blocks) { block in
                if block.style == .code {
                    ScrollView(.horizontal) {
                        Text(verbatim: block.text).font(.system(.callout, design: .monospaced)).padding(8)
                    }
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
                } else {
                    let attributed = (try? AttributedString(markdown: block.text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(block.text)
                    Text(attributed).font(block.style == .heading ? .headline : .body)
                        .foregroundStyle(block.style == .quote ? .secondary : .primary)
                }
            }
        }
        .textSelection(.enabled)
    }
}
