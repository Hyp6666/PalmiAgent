import Foundation

struct PalmiChatSessionHeader: Codable, Sendable {
    let startedAt: Date
    let finishedAt: Date?
    let outputTokens: Int
    var tokenUsage: PalmiTokenUsageSnapshot?
    var taskProgress: PalmiTaskProgressSnapshot?
    var responsePresentation: PalmiResponsePresentation?

    init(
        startedAt: Date,
        finishedAt: Date? = nil,
        outputTokens: Int = 0,
        tokenUsage: PalmiTokenUsageSnapshot? = nil,
        taskProgress: PalmiTaskProgressSnapshot? = nil,
        responsePresentation: PalmiResponsePresentation? = nil
    ) {
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.outputTokens = outputTokens
        self.tokenUsage = tokenUsage
        self.taskProgress = taskProgress
        self.responsePresentation = responsePresentation
    }
}

struct PalmiTaskProgressSnapshot: Codable, Sendable {
    struct Item: Codable, Identifiable, Sendable {
        let id: String
        let title: String
        let status: AgentTaskItemStatus
    }

    let title: String
    let lifecycle: AgentTaskLifecycle
    let completedCount: Int
    let totalCount: Int
    let focusItemID: String?
    let items: [Item]

    init(state: AgentTaskState) {
        title = state.title
        lifecycle = state.lifecycle
        completedCount = state.completedCount
        totalCount = state.totalCount
        focusItemID = state.focusItemID
        items = state.items.map { Item(id: $0.id, title: $0.title, status: $0.status) }
    }
}

struct PalmiTokenUsageSnapshot: Codable, Equatable, Sendable {
    var inputTokens: Int
    var outputTokens: Int
    var cachedInputTokens: Int?
    var totalTokens: Int
    var source: AgentTokenUsageSource
    var cacheWarning: PalmiTokenCacheWarning?

    init(
        inputTokens: Int,
        outputTokens: Int,
        cachedInputTokens: Int?,
        totalTokens: Int,
        source: AgentTokenUsageSource,
        cacheWarning: PalmiTokenCacheWarning? = nil
    ) {
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.cachedInputTokens = cachedInputTokens
        self.totalTokens = totalTokens
        self.source = source
        self.cacheWarning = cacheWarning
    }

    init(modelUsage: AgentModelTokenUsage, fallbackTotalTokens: Int?) {
        let input = modelUsage.displayedInputTokens
        let output = modelUsage.displayedOutputTokens
        let total = input + output

        self.inputTokens = input
        self.outputTokens = output
        self.cachedInputTokens = modelUsage.cachedInputTokens
        self.totalTokens = total > 0 ? total : max(0, fallbackTotalTokens ?? 0)
        self.source = modelUsage.source
        self.cacheWarning = nil
    }
}

struct PalmiTokenCacheWarning: Codable, Equatable, Sendable {
    var estimatedSavingsTokens: Int
}

enum PalmiTokenCountFormatter {
    static func compact(_ value: Int) -> String {
        let value = max(0, value)
        if value < 1_000 {
            return "\(value)"
        }
        let number = Double(value) / 1_000.0
        return String(format: "%.1fk", number)
    }
}

enum PalmiCardKind: String, Codable, Sendable {
    case tool
    case phaseThought
    case modelThink
}

struct PalmiToolCallCard: Codable, Sendable {
    let cardKind: PalmiCardKind
    let toolTitle: String
    let toolName: String
    let presentationKind: ToolPresentationKind
    let status: ToolResult.Status
    let summary: String
    let details: String
    let argumentsJSON: String
    let requiresUserInteraction: Bool
    let isRunning: Bool?
    let relatedThreadIDs: [UUID]?
    let inlineMetadata: ToolCallInlineMetadata?

    init(
        cardKind: PalmiCardKind,
        toolTitle: String,
        toolName: String,
        presentationKind: ToolPresentationKind,
        status: ToolResult.Status,
        summary: String,
        details: String,
        argumentsJSON: String,
        requiresUserInteraction: Bool,
        isRunning: Bool? = nil,
        relatedThreadIDs: [UUID]? = nil,
        inlineMetadata: ToolCallInlineMetadata? = nil
    ) {
        self.cardKind = cardKind
        self.toolTitle = toolTitle
        self.toolName = toolName
        self.presentationKind = presentationKind
        self.status = status
        self.summary = summary
        self.details = details
        self.argumentsJSON = argumentsJSON
        self.requiresUserInteraction = requiresUserInteraction
        self.isRunning = isRunning
        self.relatedThreadIDs = relatedThreadIDs
        self.inlineMetadata = inlineMetadata
    }
}

enum PalmiChatTurnPlacement: String, Codable, Sendable {
    case leadingUser
    case inTurn
    case standalone
}

enum PalmiChatFoldBehavior: String, Codable, Sendable {
    case withTurn
    case alwaysVisible
}

struct PalmiContextCompactionNotice: Codable, Sendable {
    enum Status: String, Codable, Sendable {
        case running
        case completed
        case skipped
    }

    enum Source: String, Codable, Sendable {
        case automatic
        case manual
    }

    let status: Status
    let summary: String
    let source: Source

    init(
        status: Status,
        summary: String,
        source: Source = .manual
    ) {
        self.status = status
        self.summary = summary
        self.source = source
    }

    var localizedSummary: String {
        switch status {
        case .running:
            switch source {
            case .automatic:
                return PalmiL10n.tr("chat.contextCompaction.running.automatic")
            case .manual:
                return PalmiL10n.tr("chat.contextCompaction.running.manual")
            }
        case .completed:
            return PalmiL10n.tr("chat.contextCompaction.completed")
        case .skipped:
            return PalmiL10n.tr("chat.contextCompaction.skipped")
        }
    }

    private enum CodingKeys: String, CodingKey {
        case status
        case summary
        case source
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let status = try container.decode(Status.self, forKey: .status)
        let summary = try container.decodeIfPresent(String.self, forKey: .summary) ?? ""
        let source = try container.decodeIfPresent(Source.self, forKey: .source) ?? .manual
        self.init(status: status, summary: summary, source: source)
    }
}

struct PalmiChatAttachment: Identifiable, Hashable, Codable, Sendable {
    let id: UUID
    let name: String
    let relativePath: String
    let source: WorkspaceAttachmentSource
}

struct PalmiComposerQuote: Identifiable, Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable { case excerpt, question }
    var id = UUID()
    let kind: Kind
    let source: String
    var comment = ""

    static let inlineTokenPrefix = "⟦palmi-quote:"
    static let inlineTokenSuffix = "⟧"

    static func label(_ number: Int) -> String {
        PalmiL10n.tr("chat.quote.number", number)
    }

    func displayLabel(number: Int) -> String {
        kind == .question ? PalmiL10n.tr("chat.quote.followUp") : Self.label(number)
    }

    static func displayNumber(for quote: PalmiComposerQuote, in quotes: [PalmiComposerQuote]) -> Int {
        guard quote.kind == .excerpt else { return 1 }
        var ordinal = 0
        for item in quotes where item.kind == .excerpt {
            ordinal += 1
            if item.id == quote.id { return ordinal }
        }
        return max(1, ordinal)
    }

    var link: String { "palmi-quote://ref/" + id.uuidString.lowercased() }

    var inlineToken: String {
        Self.inlineTokenPrefix + id.uuidString.lowercased() + Self.inlineTokenSuffix
    }

    /// Compact single-line snippet shown inside the inline blue quote pill.
    var pillPreview: String {
        let collapsed = source
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard !collapsed.isEmpty else { return displayLabel(number: 1) }
        return Self.truncateForPill(collapsed, maxVisualUnits: 14.0)
    }

    private static func truncateForPill(_ text: String, maxVisualUnits: Double) -> String {
        var used = 0.0
        var endIndex = text.startIndex
        for idx in text.indices {
            let ch = text[idx]
            let weight: Double = ch.unicodeScalars.contains(where: { $0.value > 0x7F }) ? 1.0 : 0.55
            if used + weight > maxVisualUnits {
                let prefix = String(text[..<endIndex]).trimmingCharacters(in: .whitespaces)
                return (prefix.isEmpty ? String(text.prefix(1)) : prefix) + "…"
            }
            used += weight
            endIndex = text.index(after: idx)
        }
        return text
    }

    enum InlineSegment: Equatable {
        case text(String)
        case quote(UUID)
    }

    static func parseInlineSegments(in text: String) -> [InlineSegment] {
        guard text.contains(inlineTokenPrefix) else {
            return text.isEmpty ? [] : [.text(text)]
        }
        var segments: [InlineSegment] = []
        var cursor = text.startIndex
        while let prefixRange = text.range(of: inlineTokenPrefix, range: cursor..<text.endIndex),
              let suffixRange = text.range(of: inlineTokenSuffix, range: prefixRange.upperBound..<text.endIndex) {
            if cursor < prefixRange.lowerBound {
                segments.append(.text(String(text[cursor..<prefixRange.lowerBound])))
            }
            let rawID = String(text[prefixRange.upperBound..<suffixRange.lowerBound])
            if let uuid = UUID(uuidString: rawID) {
                segments.append(.quote(uuid))
            } else {
                segments.append(.text(String(text[prefixRange.lowerBound..<suffixRange.upperBound])))
            }
            cursor = suffixRange.upperBound
        }
        if cursor < text.endIndex {
            segments.append(.text(String(text[cursor..<text.endIndex])))
        }
        return segments
    }

    static func inlineQuoteIDs(in text: String) -> [UUID] {
        parseInlineSegments(in: text).compactMap {
            if case .quote(let id) = $0 { return id }
            return nil
        }
    }

    static func containsInlineToken(in text: String) -> Bool {
        !inlineQuoteIDs(in: text).isEmpty
    }

    static func replacingInlineTokens(in text: String, using transform: (UUID) -> String) -> String {
        parseInlineSegments(in: text).map { segment in
            switch segment {
            case .text(let chunk): return chunk
            case .quote(let id): return transform(id)
            }
        }.joined()
    }
}

struct PalmiQuotedInput: Codable, Equatable, Sendable {
    let quotes: [PalmiComposerQuote]
    let text: String

    var hasInlineTokens: Bool {
        PalmiComposerQuote.containsInlineToken(in: text)
    }

    /// Canonical inline-tokenized string used to render the user bubble (backwards-compatible with legacy quotes).
    var inlineDisplayText: String {
        let referenced = Set(PalmiComposerQuote.inlineQuoteIDs(in: text))
        let unreferenced = quotes.filter { !referenced.contains($0.id) }
        guard !unreferenced.isEmpty else { return text }
        let prefix = unreferenced.map(\.inlineToken).joined(separator: " ")
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? prefix : "\(prefix) \(trimmed)"
    }

    var formatted: String { render(forModel: false) }
    var modelText: String { render(forModel: true) }

    func comment(for quote: PalmiComposerQuote) -> String {
        if quote.kind == .question {
            return quote.comment.isEmpty && !hasInlineTokens ? text : quote.comment
        }
        return quote.comment
    }

    private func render(forModel: Bool) -> String {
        if hasInlineTokens {
            return renderInline(forModel: forModel)
        }
        var blocks = quotes.map { quote in
            let number = PalmiComposerQuote.displayNumber(for: quote, in: quotes)
            let label = quote.displayLabel(number: number)
            let heading = forModel ? "[\(label)](\(quote.link))" : label
            let source = forModel
                ? quote.source.components(separatedBy: .newlines).map { "> " + $0 }.joined(separator: "\n")
                : quote.source
            var sections = [heading, source]
            let comment = comment(for: quote)
            if !comment.isEmpty { sections += [PalmiL10n.tr("chat.quote.comment"), comment] }
            return sections.joined(separator: "\n")
        }
        if !text.isEmpty && !quotes.contains(where: { $0.kind == .question && $0.comment.isEmpty }) {
            blocks.append(text)
        }
        return blocks.joined(separator: "\n\n")
    }

    private func renderInline(forModel: Bool) -> String {
        let byID = Dictionary(uniqueKeysWithValues: quotes.map { ($0.id, $0) })
        if !forModel {
            return PalmiComposerQuote.replacingInlineTokens(in: text) { id in
                guard let quote = byID[id] else { return "" }
                return "「\(quote.pillPreview)」"
            }
            .trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let body = PalmiComposerQuote.replacingInlineTokens(in: text) { id in
            guard let quote = byID[id] else { return "" }
            let number = PalmiComposerQuote.displayNumber(for: quote, in: quotes)
            return "[\(quote.displayLabel(number: number))](\(quote.link))"
        }
        .trimmingCharacters(in: .whitespacesAndNewlines)

        let orderedIDs = PalmiComposerQuote.inlineQuoteIDs(in: text)
        var seen = Set<UUID>()
        var orderedQuotes: [PalmiComposerQuote] = []
        for id in orderedIDs where seen.insert(id).inserted {
            if let quote = byID[id] { orderedQuotes.append(quote) }
        }
        for quote in quotes where seen.insert(quote.id).inserted {
            orderedQuotes.append(quote)
        }

        let referenceBlocks = orderedQuotes.map { quote in
            let number = PalmiComposerQuote.displayNumber(for: quote, in: quotes)
            let heading = "[\(quote.displayLabel(number: number))](\(quote.link))"
            let source = quote.source
                .components(separatedBy: .newlines)
                .map { "> " + $0 }
                .joined(separator: "\n")
            return "\(heading)\n\(source)"
        }

        var parts: [String] = []
        if !body.isEmpty { parts.append(body) }
        parts.append(contentsOf: referenceBlocks)
        return parts.joined(separator: "\n\n")
    }
}

struct PalmiChatMessage: Identifiable, Codable, Sendable {
    enum Role: String, Codable, Sendable {
        case user
        case agent
    }

    enum Kind: String, Codable, Sendable {
        case normal
        case toolCall
        case summary
        case sessionHeader
        case contextCompaction
    }

    let id: UUID
    let role: Role
    let kind: Kind
    let content: String
    let toolCall: PalmiToolCallCard?
    let sessionHeader: PalmiChatSessionHeader?
    let contextCompaction: PalmiContextCompactionNotice?
    let attachments: [PalmiChatAttachment]
    let quotedInput: PalmiQuotedInput?
    let turnPlacement: PalmiChatTurnPlacement
    let foldBehavior: PalmiChatFoldBehavior
    let responseSegment: PalmiResponseSegment?
    let richContentVersion: Int?
    let timestamp: Date

    init(
        id: UUID = UUID(),
        role: Role,
        kind: Kind = .normal,
        content: String,
        toolCall: PalmiToolCallCard? = nil,
        sessionHeader: PalmiChatSessionHeader? = nil,
        contextCompaction: PalmiContextCompactionNotice? = nil,
        attachments: [PalmiChatAttachment] = [],
        quotedInput: PalmiQuotedInput? = nil,
        turnPlacement: PalmiChatTurnPlacement? = nil,
        foldBehavior: PalmiChatFoldBehavior? = nil,
        responseSegment: PalmiResponseSegment? = nil,
        richContentVersion: Int? = nil,
        timestamp: Date = Date()
    ) {
        self.id = id
        self.role = role
        self.kind = kind
        self.content = content
        self.toolCall = toolCall
        self.sessionHeader = sessionHeader
        self.contextCompaction = contextCompaction
        self.quotedInput = quotedInput
        self.attachments = attachments
        self.turnPlacement = turnPlacement ?? Self.defaultTurnPlacement(for: role, kind: kind)
        self.foldBehavior = foldBehavior ?? Self.defaultFoldBehavior(for: role, kind: kind)
        self.responseSegment = responseSegment
        self.richContentVersion = richContentVersion
        self.timestamp = timestamp
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case role
        case kind
        case content
        case toolCall
        case sessionHeader
        case contextCompaction
        case attachments
        case quotedInput
        case turnPlacement
        case foldBehavior
        case responseSegment
        case richContentVersion
        case timestamp
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let id = try container.decode(UUID.self, forKey: .id)
        let role = try container.decode(Role.self, forKey: .role)
        let kind = try container.decode(Kind.self, forKey: .kind)
        let content = try container.decode(String.self, forKey: .content)
        let toolCall = try container.decodeIfPresent(PalmiToolCallCard.self, forKey: .toolCall)
        let sessionHeader = try container.decodeIfPresent(PalmiChatSessionHeader.self, forKey: .sessionHeader)
        let contextCompaction = try container.decodeIfPresent(
            PalmiContextCompactionNotice.self,
            forKey: .contextCompaction
        )
        let attachments = try container.decodeIfPresent(
            [PalmiChatAttachment].self,
            forKey: .attachments
        ) ?? []
        let turnPlacement = try container.decodeIfPresent(
            PalmiChatTurnPlacement.self,
            forKey: .turnPlacement
        ) ?? Self.defaultTurnPlacement(for: role, kind: kind)
        let foldBehavior = try container.decodeIfPresent(
            PalmiChatFoldBehavior.self,
            forKey: .foldBehavior
        ) ?? Self.defaultFoldBehavior(for: role, kind: kind)
        let timestamp = try container.decode(Date.self, forKey: .timestamp)

        self.init(
            id: id,
            role: role,
            kind: kind,
            content: content,
            toolCall: toolCall,
            sessionHeader: sessionHeader,
            contextCompaction: contextCompaction,
            attachments: attachments,
            quotedInput: try container.decodeIfPresent(PalmiQuotedInput.self, forKey: .quotedInput),
            turnPlacement: turnPlacement,
            foldBehavior: foldBehavior,
            responseSegment: try container.decodeIfPresent(PalmiResponseSegment.self, forKey: .responseSegment),
            richContentVersion: try container.decodeIfPresent(Int.self, forKey: .richContentVersion),
            timestamp: timestamp
        )
    }

    var isLeadingUserMessage: Bool {
        role == .user && turnPlacement == .leadingUser
    }

    var isInTurnUserBubble: Bool {
        role == .user && turnPlacement == .inTurn
    }

    private static func defaultTurnPlacement(for role: Role, kind: Kind) -> PalmiChatTurnPlacement {
        switch kind {
        case .contextCompaction:
            return .standalone
        case .sessionHeader, .toolCall, .summary:
            return .inTurn
        case .normal:
            return role == .user ? .leadingUser : .inTurn
        }
    }

    private static func defaultFoldBehavior(for role: Role, kind: Kind) -> PalmiChatFoldBehavior {
        switch kind {
        case .sessionHeader, .summary:
            return .alwaysVisible
        case .contextCompaction:
            return .alwaysVisible
        case .toolCall:
            return .withTurn
        case .normal:
            return role == .user ? .alwaysVisible : .withTurn
        }
    }
}
