import Foundation

/// A share conversation needs only public assistant text. Model selection, endpoint
/// discovery and credential refresh are performed before the resolved route arrives here.
nonisolated enum ShareModelTransport {
    typealias TextUpdate = @MainActor (String) -> Void
    private typealias Object = [String: Any]
    private static let unsupportedEndpoint = [404, 405, 415, 501]

    static func stream(route: ShareModelRoute, instructions: String, history: [SharedTurn],
                       question: String, images: [Data], onText: @escaping TextUpdate) async throws {
        try await stream(route: route, instructions: instructions, history: history, question: question,
                         images: images, configuration: .ephemeral, onText: onText)
    }

    @concurrent static func stream(route: ShareModelRoute, instructions: String, history: [SharedTurn],
                       question: String, images: [Data], configuration: URLSessionConfiguration,
                       onText: @escaping TextUpdate) async throws {
        guard !route.endpoints.isEmpty, !route.model.isEmpty else { throw ShareModelError.notConfigured }
        let config = configuration.copy() as! URLSessionConfiguration
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.urlCache = nil
        let session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        try await withTaskCancellationHandler {
            for (index, endpoint) in route.endpoints.enumerated() {
                try Task.checkCancellation()
                let request = try makeRequest(route: route, endpoint: endpoint, instructions: instructions,
                                              history: history, question: question, images: images)
                do {
                    let (bytes, response) = try await session.bytes(for: request)
                    guard let http = response as? HTTPURLResponse else { throw ShareModelError.invalidResponse }
                    guard (200..<300).contains(http.statusCode) else {
                        bytes.task.cancel()
                        if route.chatGPTAccountID == nil, index < route.endpoints.count - 1,
                           unsupportedEndpoint.contains(http.statusCode) { continue }
                        throw ShareModelError.httpStatus(http.statusCode)
                    }
                    try await read(bytes, wire: endpoint.wire, onText: onText)
                    try Task.checkCancellation()
                    return
                } catch {
                    try Task.checkCancellation()
                    if error is SSEStreamProtocolError { throw ShareModelError.invalidResponse }
                    throw error
                }
            }
            throw ShareModelError.notConfigured
        } onCancel: { session.invalidateAndCancel() }
    }

    static func makeRequest(route: ShareModelRoute, endpoint: ShareModelRoute.Endpoint,
                            instructions: String, history: [SharedTurn], question: String, images: [Data]) throws -> URLRequest {
        let url = endpoint.url
        guard let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              url.host != nil, url.user == nil, url.password == nil, url.fragment == nil else {
            throw ShareModelError.notConfigured
        }
        if let account = route.chatGPTAccountID {
            guard scheme == "https", url.host?.lowercased() == "chatgpt.com", (url.port ?? 443) == 443,
                  url.query == nil, url.path == "/backend-api/codex/responses", endpoint.wire == .responses else {
                throw ShareModelError.notConfigured
            }
            let headers = endpoint.headers
            guard headers.first(where: { $0.key.caseInsensitiveCompare("ChatGPT-Account-Id") == .orderedSame })?.value == account,
                  let bearer = headers.first(where: { $0.key.caseInsensitiveCompare("Authorization") == .orderedSame })?.value,
                  bearer.hasPrefix("Bearer "), bearer.count > 7 else { throw ShareModelError.credentialsUnavailable }
        }
        let pictures = route.supportsVision ? images.map { $0.base64EncodedString() } : []
        var messages: [Object] = []
        func message(_ role: String, _ text: String, pictures: [String] = []) -> Object {
            var parts: [Object] = []
            switch endpoint.wire {
            case .chatCompletions:
                if pictures.isEmpty { return ["role": role, "content": text] }
                parts.append(["type": "text", "text": text])
                for jpeg in pictures {
                    parts.append(["type": "image_url", "image_url": ["url": "data:image/jpeg;base64," + jpeg]])
                }
            case .responses:
                parts.append(["type": role == "assistant" ? "output_text" : "input_text", "text": text])
                for jpeg in pictures { parts.append(["type": "input_image", "image_url": "data:image/jpeg;base64," + jpeg]) }
                return ["type": "message", "role": role, "content": parts]
            case .anthropicMessages:
                for jpeg in pictures {
                    parts.append(["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": jpeg]])
                }
                parts.append(["type": "text", "text": text])
            }
            return ["role": role, "content": parts]
        }
        var body: Object = ["model": route.model, "stream": true]
        switch endpoint.wire {
        case .chatCompletions:
            if !instructions.isEmpty { messages.append(message("system", instructions)) }
        case .responses:
            body["store"] = false
            body["instructions"] = instructions
        case .anthropicMessages:
            body["max_tokens"] = 4096
            if !instructions.isEmpty { body["system"] = instructions }
        }
        // Preserve full turns for handoff, but keep the extension's follow-up request small.
        for turn in history.suffix(8) {
            if !turn.question.isEmpty { messages.append(message("user", excerpt(turn.question, limit: 600))) }
            if !turn.answer.isEmpty { messages.append(message("assistant", excerpt(turn.answer, limit: 1800))) }
        }
        messages.append(message("user", question, pictures: pictures))
        body[endpoint.wire == .responses ? "input" : "messages"] = messages

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 120)
        request.httpMethod = "POST"
        request.httpShouldHandleCookies = false
        for (field, value) in endpoint.headers { request.setValue(value, forHTTPHeaderField: field) }
        if request.value(forHTTPHeaderField: "Content-Type") == nil {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        if endpoint.wire == .anthropicMessages, request.value(forHTTPHeaderField: "anthropic-version") == nil {
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    private static func excerpt(_ text: String, limit: Int) -> String {
        let prefix = text.prefix(limit)
        guard prefix.endIndex < text.endIndex else { return text }
        return String(prefix.prefix(limit / 2)) + "\n…\n" + text.suffix(limit / 2)
    }

    private static func read(_ bytes: URLSession.AsyncBytes, wire: ShareModelRoute.Wire,
                             onText: @escaping TextUpdate) async throws {
        var decoder = SSEByteDecoder()
        var state = Reply(wire: wire)
        var isJSON: Bool?
        var buffer = Data()
        var count = 0
        for try await byte in bytes {
            try Task.checkCancellation()
            count += 1
            // Includes streamed reasoning/metadata even though these are never sent to the UI.
            guard count <= 8 * 1024 * 1024 else { throw ShareModelError.outputTooLarge }
            if isJSON == nil {
                // Some compatible providers return plain JSON to a streaming request.
                if [0x09, 0x0A, 0x0D, 0x20, 0xEF, 0xBB, 0xBF].contains(byte) { continue }
                isJSON = byte == 0x7B
            }
            if isJSON == true { buffer.append(byte); continue }
            for frame in try decoder.consume(byte: byte) {
                if let text = try state.consume(frame) { await onText(text) }
                if state.finished { try state.validate(); return }
            }
        }
        try Task.checkCancellation()
        if isJSON == true {
            if let text = try state.snapshot(object(buffer)) { await onText(text) }
        } else {
            for frame in try decoder.finish() {
                if let text = try state.consume(frame) { await onText(text) }
            }
        }
        try state.validate()
    }

    private static func object(_ data: Data) throws -> Object {
        guard let value = try? JSONSerialization.jsonObject(with: data) as? Object else { throw ShareModelError.invalidResponse }
        if let error = value["error"], !(error is NSNull) { throw ShareModelError.invalidResponse }
        if value["type"] as? String == "error" { throw ShareModelError.invalidResponse }
        return value
    }

    final class NoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    }

    /// Response item/content indices also identify snapshots repeated at the end of a stream.
    private struct Slot: Hashable, Comparable {
        let item: Int
        let part: Int
        static func < (lhs: Self, rhs: Self) -> Bool { (lhs.item, lhs.part) < (rhs.item, rhs.part) }
    }

    private struct Reply {
        let wire: ShareModelRoute.Wire
        private var blocks: [Slot: String] = [:]
        private(set) var finished = false
        private var visible = ""
        private var filter = ChatPublicStreamFilter()
        private var pending = ""
        private var lastSlot: Slot?
        private var rebuild = false

        init(wire: ShareModelRoute.Wire) { self.wire = wire }

        mutating func consume(_ frame: SSEFrame) throws -> String? {
            guard case .payload(let payload) = frame else { finished = true; return nil }
            let event = try object(Data(payload.utf8))
            switch wire {
            case .chatCompletions:
                guard let choice = (event["choices"] as? [Object])?.first(where: { ($0["index"] as? Int ?? 0) == 0 }) else { return nil }
                let delta = choice["delta"] as? Object ?? [:]
                append(chatText(delta), slot: Slot(item: 0, part: 0))
                try checkStop(choice["finish_reason"] as? String)
                finished = choice["finish_reason"] is String
            case .responses:
                try responses(event)
            case .anthropicMessages:
                let slot = Slot(item: 0, part: event["index"] as? Int ?? 0)
                switch event["type"] as? String {
                case "content_block_start":
                    if let block = event["content_block"] as? Object, block["type"] as? String == "text" {
                        if let text = block["text"] as? String { replace(text, at: slot) }
                    }
                case "content_block_delta":
                    if let delta = event["delta"] as? Object, delta["type"] as? String == "text_delta" {
                        append(delta["text"] as? String ?? "", slot: slot)
                    }
                case "message_delta": try checkStop((event["delta"] as? Object)?["stop_reason"] as? String)
                case "message_stop": finished = true
                default: return nil
                }
            }
            return try publication()
        }

        private mutating func responses(_ event: Object) throws {
            let slot = Slot(item: event["output_index"] as? Int ?? 0, part: event["content_index"] as? Int ?? 0)
            switch event["type"] as? String {
            case "response.output_text.delta", "response.refusal.delta": append(event["delta"] as? String ?? "", slot: slot)
            case "response.output_text.done", "response.refusal.done":
                if let final = event["text"] as? String ?? event["refusal"] as? String { replace(final, at: slot) }
            case "response.content_part.done":
                if let part = event["part"] as? Object, let final = responseText(part) { replace(final, at: slot) }
            case "response.output_item.done":
                if let item = event["item"] as? Object { loadMessage(item, index: slot.item) }
            case "response.completed":
                if let final = event["response"] as? Object { try loadResponse(final) }
                finished = true
            case "response.incomplete": throw ShareModelError.outputTooLarge
            case "response.failed", "response.cancelled", "error": throw ShareModelError.invalidResponse
            default: break
            }
        }

        mutating func snapshot(_ value: Object) throws -> String? {
            switch wire {
            case .chatCompletions:
                guard let choice = (value["choices"] as? [Object])?.first, let message = choice["message"] as? Object else { throw ShareModelError.invalidResponse }
                try checkStop(choice["finish_reason"] as? String)
                replace(chatText(message), at: Slot(item: 0, part: 0))
            case .responses: try loadResponse(value)
            case .anthropicMessages:
                try checkStop(value["stop_reason"] as? String)
                for (index, part) in (value["content"] as? [Object] ?? []).enumerated() where part["type"] as? String == "text" {
                    if let text = part["text"] as? String { replace(text, at: Slot(item: 0, part: index)) }
                }
            }
            finished = true
            return try publication()
        }

        private mutating func loadResponse(_ value: Object) throws {
            switch value["status"] as? String {
            case "incomplete": throw ShareModelError.outputTooLarge
            case "failed", "cancelled", "in_progress", "queued": throw ShareModelError.invalidResponse
            default: break
            }
            if let text = value["output_text"] as? String, !text.isEmpty {
                blocks = [Slot(item: 0, part: 0): text]
                rebuild = true
            } else {
                // A terminal snapshot can omit reasoning/tool entries and therefore
                // renumber visible items compared with the preceding stream.
                var finalBlocks: [Slot: String] = [:]
                for (index, item) in (value["output"] as? [Object] ?? []).enumerated() {
                    for (slot, text) in messageParts(item, index: index) { finalBlocks[slot] = text }
                }
                if !finalBlocks.isEmpty {
                    blocks = finalBlocks
                    rebuild = true
                }
            }
        }

        private mutating func loadMessage(_ item: Object, index: Int) {
            for (slot, text) in messageParts(item, index: index) { replace(text, at: slot) }
        }

        private func messageParts(_ item: Object, index: Int) -> [(Slot, String)] {
            guard item["type"] as? String == "message" else { return [] }
            return (item["content"] as? [Object] ?? []).enumerated().compactMap { part, value in
                responseText(value).map { (Slot(item: index, part: part), $0) }
            }
        }

        private func responseText(_ part: Object) -> String? {
            switch part["type"] as? String {
            case "output_text": return part["text"] as? String
            case "refusal": return part["refusal"] as? String ?? part["text"] as? String
            default: return nil
            }
        }

        private func chatText(_ value: Object) -> String {
            if let text = value["content"] as? String, !text.isEmpty { return text }
            if let parts = value["content"] as? [Object] {
                return parts.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined()
            }
            return value["refusal"] as? String ?? ""
        }

        private func checkStop(_ reason: String?) throws {
            if ["length", "max_tokens", "model_context_window_exceeded"].contains(reason ?? "") { throw ShareModelError.outputTooLarge }
        }

        private mutating func append(_ delta: String, slot: Slot) {
            guard !delta.isEmpty else { return }
            blocks[slot, default: ""] += delta
            if let lastSlot, slot < lastSlot {
                rebuild = true
            } else {
                lastSlot = slot
                pending += delta
            }
        }

        private mutating func replace(_ text: String, at slot: Slot) {
            guard let stored = blocks[slot] else { append(text, slot: slot); return }
            guard text != stored else { return }
            blocks[slot] = text
            rebuild = true
        }

        private mutating func publication() throws -> String? {
            defer { pending = ""; rebuild = false }
            if rebuild {
                // A terminal snapshot may correct or reorder blocks emitted earlier.
                // Otherwise the filter processes only newly arrived characters.
                filter = ChatPublicStreamFilter()
                let raw = blocks.keys.sorted().compactMap { blocks[$0] }.joined()
                let corrected = filter.append(raw).text
                guard corrected != visible else { return nil }
                visible = corrected
            } else {
                guard !pending.isEmpty else { return nil }
                let delta = filter.append(pending).text
                guard !delta.isEmpty else { return nil }
                visible += delta
            }
            guard visible.utf8.count <= 2 * 1024 * 1024 else { throw ShareModelError.outputTooLarge }
            return visible
        }

        func validate() throws {
            guard finished, !visible.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw ShareModelError.invalidResponse }
        }
    }
}
