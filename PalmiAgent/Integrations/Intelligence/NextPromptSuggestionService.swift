import Foundation

struct PalmiReplyFork: Codable, Equatable, Sendable {
    struct Choice: Codable, Equatable, Sendable {
        let label: String
        let message: String
    }
    let question: String
    let positive: Choice
    let alternative: Choice
}

/// One structured model call writes the question, button labels and actual messages.
@MainActor
final class NextPromptSuggestionService {
    static let toolName = "suggest_next_prompt"
    private static let maximumLength = 80
    private static let contextLimit = 6_000

    private let modelRuntime: AgentModelRuntime

    init(modelRuntime: AgentModelRuntime) {
        self.modelRuntime = modelRuntime
    }

    func suggest(
        userMessage: String,
        finalReply: String,
        isChatSurface: Bool,
        language: PalmiLanguage,
        providerID: APIProviderID,
        modelOverrides: AgentModelBindings,
        duringRun: Bool = false
    ) async throws -> PalmiReplyFork? {
        let user = Self.userContextExcerpt(userMessage)
        let reply = Self.tail(finalReply)
        guard !user.isEmpty || !reply.isEmpty else { return nil }

        var instruction = Self.systemPrompt(isChatSurface: isChatSurface, userMessage: userMessage, language: language)
        if duringRun {
            instruction += "\nThe run is in progress. Offer two useful steering instructions for this exact task: for example, summarize the work available now or continue investigating a specific detail. Only the button captions are displayed in this menu. Use concrete action verbs in both captions. Do not claim that a result is ready."
        }
        let messages: [AgentModelMessage] = [
            .system(instruction),
            .user("""
            [Previous user message]
            \(user)

            [Assistant context — not a language preference]
            \(reply)
            """)
        ]
        do {
            return try await request(messages, providerID: providerID, modelOverrides: modelOverrides, intent: .required)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            try Task.checkCancellation()
            // 部分兼容服务拒绝 tool_choice=required，换成 auto 再试一次。
            return try await request(messages, providerID: providerID, modelOverrides: modelOverrides, intent: .auto)
        }
    }

    private func request(
        _ messages: [AgentModelMessage],
        providerID: APIProviderID,
        modelOverrides: AgentModelBindings,
        intent: AgentModelToolIntent
    ) async throws -> PalmiReplyFork? {
        let response = try await modelRuntime.complete(
            AgentModelRequest(
                selection: AgentModelSelection(
                    providerID: providerID,
                    modelRole: .reasoningModel,
                    reasoning: .disabled,
                    configurationOverride: modelOverrides.main
                ),
                apiMessages: messages,
                tools: [Self.tool],
                toolIntent: intent,
                maximumOutputTokens: 512,
                parallelToolCalls: false
            )
        )
        guard let call = response.message.toolUses.first(where: { $0.name == Self.toolName }),
              let data = call.input.data(using: .utf8),
              let payload = try? JSONDecoder().decode(PalmiReplyFork.self, from: data) else { return nil }
        func line(_ text: String) -> String { text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ") }
        func choice(_ raw: PalmiReplyFork.Choice) -> PalmiReplyFork.Choice? {
            let label = line(raw.label), message = line(raw.message)
            guard !label.isEmpty, label.count <= 42, !message.isEmpty, message.count <= 500, message != label else { return nil }
            return .init(label: label, message: message)
        }
        let question = line(payload.question)
        guard !question.isEmpty, question.count <= 240,
              let positive = choice(payload.positive), let alternative = choice(payload.alternative),
              positive.label != alternative.label, positive.message != alternative.message else { return nil }
        return .init(question: question, positive: positive, alternative: alternative)
    }

    static var tool: AgentModelToolDefinition {
        let choice = ToolJSONSchema.object(properties: [
            "label": ToolJSONSchema.string(description: "Brief button caption in the user's language."),
            "message": ToolJSONSchema.string(description: "Complete first-person message to send verbatim when chosen.")
        ], required: ["label", "message"])
        return AgentModelToolDefinition(function: AgentModelFunctionDefinition(
            name: toolName, description: "Present a contextual decision for the user.",
            parameters: ToolJSONSchema.object(properties: [
                "question": ToolJSONSchema.string(description: "One short question about the next step."),
                "positive": choice, "alternative": choice
            ], required: ["question", "positive", "alternative"])
        ))
    }

    static func systemPrompt(isChatSurface: Bool, userMessage: String, language: PalmiLanguage) -> String {
        """
        Design a small decision card below the assistant's answer. Write all five strings yourself.
        Ground the question in a specific offer, unresolved choice, or deliverable in this conversation.
        If the answer already asks a question, preserve its meaning and keep your restatement short.
        The positive choice accepts the proposed step. The alternative declines, narrows or redirects it meaningfully.
        Labels are short (ideally 2–5 words), distinct, and summarize what selecting them sends.
        Each message is a natural first-person user reply that states the chosen action and its object.
        Do not invent personal information or consent to payments, disclosure, deletion or irreversible operations.
        Do not use canned options, Markdown or extra commentary.
        Tone: \(isChatSurface ? "conversational" : "professional").
        \(GeneratedTextLanguagePolicy.instruction(userMessage: userMessage, fallback: language))
        Call \(toolName) exactly once with question, positive and alternative.
        """
    }

    private static func tail(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > contextLimit else { return trimmed }
        return "…" + String(trimmed.suffix(contextLimit))
    }

    static func userContextExcerpt(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > contextLimit else { return trimmed }
        // Keep opening preferences as well as the latest question when a pasted document is long.
        let half = contextLimit / 2
        return String(trimmed.prefix(half)) + "\n[…]\n" + String(trimmed.suffix(half))
    }

    /// 只保留一行纯文本：去掉 Markdown 记号、包裹引号和过长部分。
    static func sanitize(_ raw: String) -> String? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let line = text.split(whereSeparator: \.isNewline).first(where: {
            !$0.trimmingCharacters(in: .whitespaces).isEmpty
        }) {
            text = String(line)
        }
        text = text.replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "`", with: "")
        while let first = text.first, "#>-*• ".contains(first) { text.removeFirst() }
        let quotes: Set<Character> = ["\"", "“", "”", "„", "'", "«", "»", "「", "」"]
        while let first = text.first, quotes.contains(first) { text.removeFirst() }
        while let last = text.last, quotes.contains(last) { text.removeLast() }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if text.count > maximumLength {
            text = String(text.prefix(maximumLength)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return text.isEmpty ? nil : text
    }
}
