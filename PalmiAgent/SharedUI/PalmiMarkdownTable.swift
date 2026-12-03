import SwiftUI

enum MarkdownTableAlignment: Equatable, Sendable {
    case leading
    case center
    case trailing
}

struct MarkdownTableContent: Equatable, Sendable {
    let headers: [String]
    let alignments: [MarkdownTableAlignment]
    let rows: [[String]]
    let rawMarkdown: String
}

enum MarkdownTableParser {
    enum Segment: Equatable, Sendable {
        case prose([String])
        case table(MarkdownTableContent)
    }

    static func split(_ lines: [String]) -> [Segment] {
        var segments: [Segment] = []
        var proseBuffer: [String] = []
        var index = 0

        func flushProse() {
            guard !proseBuffer.isEmpty else { return }
            segments.append(.prose(proseBuffer))
            proseBuffer.removeAll(keepingCapacity: true)
        }

        while index < lines.count {
            if index + 1 < lines.count,
               let alignments = delimiterAlignments(in: lines[index + 1]),
               let headers = tableCells(in: lines[index]),
               headers.count == alignments.count {
                flushProse()

                var rawLines = [lines[index], lines[index + 1]]
                var rows: [[String]] = []
                var cursor = index + 2

                while cursor < lines.count {
                    let candidate = lines[cursor]
                    guard isBodyRowCandidate(candidate),
                          let parsedCells = tableCells(in: candidate) else {
                        break
                    }
                    rawLines.append(candidate)
                    var normalized = Array(parsedCells.prefix(headers.count))
                    while normalized.count < headers.count {
                        normalized.append("")
                    }
                    rows.append(normalized)
                    cursor += 1
                }

                segments.append(
                    .table(
                        MarkdownTableContent(
                            headers: headers,
                            alignments: alignments,
                            rows: rows,
                            rawMarkdown: rawLines.joined(separator: "\n")
                        )
                    )
                )
                index = cursor
            } else {
                proseBuffer.append(lines[index])
                index += 1
            }
        }

        flushProse()
        return segments
    }

    static func splitRow(_ line: String) -> [String] {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        var rawCells: [String] = []
        var current = ""
        var activeBacktickCount: Int?
        var idx = trimmed.startIndex

        while idx < trimmed.endIndex {
            let ch = trimmed[idx]

            if ch == "\\" {
                let next = trimmed.index(after: idx)
                if next < trimmed.endIndex, trimmed[next] == "|" {
                    current.append("|")
                    idx = trimmed.index(after: next)
                    continue
                }
                current.append(ch)
                idx = next
                continue
            }

            if ch == "`" {
                var runEnd = idx
                while runEnd < trimmed.endIndex, trimmed[runEnd] == "`" {
                    runEnd = trimmed.index(after: runEnd)
                }
                let runLength = trimmed.distance(from: idx, to: runEnd)
                current.append(contentsOf: trimmed[idx..<runEnd])
                if let open = activeBacktickCount {
                    if runLength == open { activeBacktickCount = nil }
                } else {
                    activeBacktickCount = runLength
                }
                idx = runEnd
                continue
            }

            if ch == "|" && activeBacktickCount == nil {
                rawCells.append(current)
                current = ""
                idx = trimmed.index(after: idx)
                continue
            }

            current.append(ch)
            idx = trimmed.index(after: idx)
        }
        rawCells.append(current)

        if trimmed.hasPrefix("|"), !rawCells.isEmpty {
            rawCells.removeFirst()
        }
        if trimmed.hasSuffix("|"), !trimmed.hasSuffix("\\|"), !rawCells.isEmpty {
            rawCells.removeLast()
        }

        return rawCells.map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static func tableCells(in line: String) -> [String]? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.contains("|"), !isBlockBoundary(trimmed) else {
            return nil
        }
        let cells = splitRow(trimmed)
        return cells.isEmpty ? nil : cells
    }

    private static func delimiterAlignments(in line: String) -> [MarkdownTableAlignment]? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.contains("|") else { return nil }
        let cells = splitRow(trimmed)
        guard !cells.isEmpty else { return nil }

        var alignments: [MarkdownTableAlignment] = []
        var maxDashCount = 0
        for cell in cells {
            guard let (alignment, dashes) = parseDelimiterCell(cell) else { return nil }
            alignments.append(alignment)
            maxDashCount = max(maxDashCount, dashes)
        }
        guard cells.count >= 2 || maxDashCount >= 3 else { return nil }
        return alignments
    }

    private static func parseDelimiterCell(_ raw: String) -> (MarkdownTableAlignment, Int)? {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }

        let hasLeadingColon = trimmed.hasPrefix(":")
        let hasTrailingColon = trimmed.hasSuffix(":")
        var core = trimmed[...]
        if hasLeadingColon { core = core.dropFirst() }
        if hasTrailingColon && !core.isEmpty { core = core.dropLast() }
        guard !core.isEmpty, core.allSatisfy({ $0 == "-" }) else { return nil }

        let alignment: MarkdownTableAlignment
        if hasLeadingColon && hasTrailingColon {
            alignment = .center
        } else if hasTrailingColon {
            alignment = .trailing
        } else {
            alignment = .leading
        }
        return (alignment, core.count)
    }

    private static func isBodyRowCandidate(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.contains("|") else { return false }
        return !isBlockBoundary(trimmed) && !isHorizontalRule(trimmed)
    }

    private static func isBlockBoundary(_ trimmed: String) -> Bool {
        trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~")
            || trimmed.hasPrefix(">") || trimmed.hasPrefix("#")
    }

    private static func isHorizontalRule(_ trimmed: String) -> Bool {
        let compact = trimmed.filter { !$0.isWhitespace }
        guard compact.count >= 3, let marker = compact.first,
              marker == "-" || marker == "*" || marker == "_" else {
            return false
        }
        return compact.allSatisfy { $0 == marker }
    }
}

struct MarkdownTableCard: View {
    let table: MarkdownTableContent

    @Environment(\.colorScheme) private var colorScheme
    @State private var containerWidth: CGFloat = 0
    @State private var isCopied = false

    private let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)

    var body: some View {
        let widths = Self.columnWidths(for: table, availableWidth: containerWidth)

        VStack(spacing: 0) {
            topStrip

            ScrollView(.horizontal, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 0) {
                    headerRow(widths: widths)

                    Rectangle()
                        .fill(Color.primary.opacity(0.14))
                        .frame(height: 0.75)

                    ForEach(Array(table.rows.enumerated()), id: \.offset) { rowIndex, row in
                        if rowIndex > 0 {
                            Rectangle()
                                .fill(Color.primary.opacity(0.08))
                                .frame(height: 0.5)
                        }
                        bodyRow(row, widths: widths)
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color(uiColor: .secondarySystemBackground).opacity(colorScheme == .dark ? 0.50 : 0.42),
            in: shape
        )
        .overlay {
            shape.strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.5)
        }
        .clipShape(shape)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
            if abs(containerWidth - width) > 0.5 {
                containerWidth = width
            }
        }
        .task(id: isCopied) {
            guard isCopied else { return }
            try? await Task.sleep(nanoseconds: 1_400_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.16)) {
                isCopied = false
            }
        }
    }

    private var topStrip: some View {
        HStack {
            Spacer(minLength: 0)
            Button(action: copyTable) {
                Label(
                    isCopied ? PalmiL10n.tr("chat.code.copied") : PalmiL10n.tr("chat.code.copy"),
                    systemImage: isCopied ? "checkmark" : "doc.on.doc"
                )
                .font(.caption.weight(.medium))
                .foregroundStyle(isCopied ? Color.green : Color.secondary)
                .contentTransition(.opacity)
                .padding(.horizontal, 12)
                .frame(height: 30)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(
                isCopied ? PalmiL10n.tr("chat.code.copied") : PalmiL10n.tr("chat.code.copy")
            )
        }
        .background(Color.primary.opacity(colorScheme == .dark ? 0.05 : 0.03))
    }

    private func headerRow(widths: [CGFloat]) -> some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(Array(table.headers.enumerated()), id: \.offset) { colIndex, header in
                let alignment = table.alignments.indices.contains(colIndex)
                    ? table.alignments[colIndex]
                    : .leading
                cellText(header, isHeader: true, alignment: alignment)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .frame(
                        width: widths.indices.contains(colIndex) ? widths[colIndex] : nil,
                        alignment: Alignment(horizontal: alignment.horizontal, vertical: .top)
                    )
            }
        }
        .background(Color.primary.opacity(colorScheme == .dark ? 0.05 : 0.03))
    }

    private func bodyRow(_ row: [String], widths: [CGFloat]) -> some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(0..<table.headers.count, id: \.self) { colIndex in
                let value = row.indices.contains(colIndex) ? row[colIndex] : ""
                let alignment = table.alignments.indices.contains(colIndex)
                    ? table.alignments[colIndex]
                    : .leading
                cellText(value, isHeader: false, alignment: alignment)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .frame(
                        width: widths.indices.contains(colIndex) ? widths[colIndex] : nil,
                        alignment: Alignment(horizontal: alignment.horizontal, vertical: .top)
                    )
            }
        }
    }

    @ViewBuilder
    private func cellText(_ raw: String, isHeader: Bool, alignment: MarkdownTableAlignment) -> some View {
        let formatted = Self.displayCellText(raw)
        let textView: Text = {
            if let attributed = try? AttributedString(
                markdown: formatted,
                options: AttributedString.MarkdownParsingOptions(
                    interpretedSyntax: .inlineOnlyPreservingWhitespace
                )
            ) {
                return Text(attributed)
            }
            return Text(verbatim: formatted)
        }()

        textView
            .font(isHeader ? .footnote.weight(.semibold) : .subheadline)
            .foregroundStyle(isHeader ? .secondary : .primary)
            .monospacedDigit()
            .lineSpacing(3)
            .multilineTextAlignment(alignment.textAlignment)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
    }

    private func copyTable() {
        UIPasteboard.general.string = table.rawMarkdown
        withAnimation(.easeInOut(duration: 0.16)) {
            isCopied = true
        }
    }

    static func columnWidths(for table: MarkdownTableContent, availableWidth: CGFloat) -> [CGFloat] {
        let count = table.headers.count
        guard count > 0 else { return [] }

        var widths: [CGFloat] = []
        widths.reserveCapacity(count)

        for colIndex in 0..<count {
            let headerEstimated = estimatedLineWidth(of: table.headers[colIndex])
            let minColWidth = max(64, ceil(headerEstimated) + 26)
            var maxCellEstimated = headerEstimated

            for row in table.rows where row.indices.contains(colIndex) {
                maxCellEstimated = max(maxCellEstimated, estimatedLineWidth(of: row[colIndex]))
            }

            let natural = min(256, max(minColWidth, ceil(maxCellEstimated) + 26))
            widths.append(natural)
        }

        let total = widths.reduce(0, +)
        if availableWidth > 0, total < availableWidth, total > 0 {
            let extra = availableWidth - total
            widths = widths.map { $0 + extra * ($0 / total) }
        }
        return widths
    }

    private static func displayCellText(_ raw: String) -> String {
        raw.replacingOccurrences(
            of: #"<br\s*/?>"#,
            with: "\n",
            options: [.regularExpression, .caseInsensitive]
        )
    }

    private static func estimatedLineWidth(of raw: String) -> CGFloat {
        let normalized = displayCellText(raw)
        let strippedLinks = normalized.replacingOccurrences(
            of: #"\[([^\]]+)\]\([^)]+\)"#,
            with: "$1",
            options: .regularExpression
        )
        let plain = strippedLinks
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "__", with: "")
            .replacingOccurrences(of: "`", with: "")
            .replacingOccurrences(of: "~~", with: "")

        var widest: CGFloat = 0
        for line in plain.components(separatedBy: "\n") {
            var lineWidth: CGFloat = 0
            for scalar in line.unicodeScalars {
                lineWidth += scalar.value >= 0x2E80 ? 14.5 : 8.2
            }
            widest = max(widest, lineWidth)
        }
        return widest
    }
}

private extension MarkdownTableAlignment {
    var horizontal: HorizontalAlignment {
        switch self {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }

    var textAlignment: TextAlignment {
        switch self {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }
}
