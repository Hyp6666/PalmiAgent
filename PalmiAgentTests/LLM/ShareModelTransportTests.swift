import Foundation
import XCTest
@testable import PalmiAgent

@MainActor
final class ShareModelTransportTests: XCTestCase {
    private let images = [Data([1, 2, 3]), Data([4, 5, 6])]
    private let history = [SharedTurn(id: UUID(), question: "First", answer: "Previous")]

    func testRequestsPreserveHostEndpointAndPerWireAuthenticationAndImages() throws {
        for wire in [ShareModelRoute.Wire.chatCompletions, .responses, .anthropicMessages] {
            let route = makeRoute([wire])
            let request = try ShareModelTransport.makeRequest(route: route, endpoint: route.endpoints[0], instructions: "System",
                                                              history: history, question: "Describe", images: images)
            XCTAssertEqual(request.url, route.endpoints[0].url)
            XCTAssertEqual(request.url?.query, "deployment=opaque")
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Client"), "share-tests")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fixture")
            let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
            XCTAssertEqual(object["stream"] as? Bool, true)
            XCTAssertEqual(object["model"] as? String, "opaque-model")
            let messages = try XCTUnwrap(object[wire == .responses ? "input" : "messages"] as? [[String: Any]])
            let blocks = try XCTUnwrap(messages.last?["content"] as? [[String: Any]])
            switch wire {
            case .chatCompletions:
                XCTAssertEqual(messages.compactMap { $0["role"] as? String }, ["system", "user", "assistant", "user"])
                XCTAssertEqual(blocks.compactMap { ($0["image_url"] as? [String: String])?["url"] },
                               ["data:image/jpeg;base64,AQID", "data:image/jpeg;base64,BAUG"])
            case .responses:
                XCTAssertEqual(object["instructions"] as? String, "System")
                XCTAssertEqual(object["store"] as? Bool, false)
                XCTAssertEqual((messages[1]["content"] as? [[String: String]])?.first?["type"], "output_text")
                XCTAssertEqual(blocks.compactMap { $0["image_url"] as? String }, ["data:image/jpeg;base64,AQID", "data:image/jpeg;base64,BAUG"])
            case .anthropicMessages:
                XCTAssertEqual(object["system"] as? String, "System")
                XCTAssertNotNil(object["max_tokens"])
                XCTAssertEqual(request.value(forHTTPHeaderField: "anthropic-version"), "2023-06-01")
                XCTAssertEqual(request.value(forHTTPHeaderField: "x-api-key"), "fixture")
                XCTAssertEqual(blocks.compactMap { ($0["source"] as? [String: String])?["data"] }, ["AQID", "BAUG"])
            }
        }
    }

    func testFollowUpKeepsRecentContextAndBoundsLongTurns() throws {
        let route = makeRoute([.chatCompletions])
        let turns = (0..<10).map { index in
            SharedTurn(id: UUID(), question: "Q\(index)", answer: "Start" + String(repeating: "中", count: 6000) + "End")
        }
        let request = try ShareModelTransport.makeRequest(route: route, endpoint: route.endpoints[0], instructions: "",
                                                          history: turns, question: "Now", images: [])
        let body = try XCTUnwrap(try JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
        let messages = try XCTUnwrap(body["messages"] as? [[String: String]])
        XCTAssertEqual(messages.count, 17)
        XCTAssertEqual(messages.first?["content"], "Q2")
        XCTAssertEqual(messages.last?["content"], "Now")
        let answer = try XCTUnwrap(messages[1]["content"])
        XCTAssertTrue(answer.hasPrefix("Start"))
        XCTAssertTrue(answer.hasSuffix("End"))
        XCTAssertLessThan(answer.count, 1900)
        XCTAssertGreaterThan(turns[2].answer.count, 6000)
    }

    func testOAuthIsPinnedAndUsesCodexResponsesBody() throws {
        var route = makeRoute([.responses])
        route.chatGPTAccountID = "fixture-account"
        route.endpoints[0].url = try XCTUnwrap(URL(string: "https://chatgpt.com/backend-api/codex/responses"))
        route.endpoints[0].headers["ChatGPT-Account-Id"] = "fixture-account"
        func request() throws -> URLRequest {
            try ShareModelTransport.makeRequest(route: route, endpoint: route.endpoints[0], instructions: "Summarize",
                                                history: history, question: "Now", images: [])
        }
        let body = try XCTUnwrap(try JSONSerialization.jsonObject(with: XCTUnwrap(request().httpBody)) as? [String: Any])
        XCTAssertEqual(body["instructions"] as? String, "Summarize")
        XCTAssertEqual(body["stream"] as? Bool, true)
        XCTAssertEqual(body["store"] as? Bool, false)
        XCTAssertNil(body["max_output_tokens"])
        route.endpoints[0].headers.removeValue(forKey: "Authorization")
        XCTAssertThrowsError(try request()) { XCTAssertEqual($0 as? ShareModelError, .credentialsUnavailable) }
        route.endpoints[0].url = try XCTUnwrap(URL(string: "https://custom.invalid/backend-api/codex/responses"))
        XCTAssertThrowsError(try request()) { XCTAssertEqual($0 as? ShareModelError, .notConfigured) }
    }

    func testResponsesSSEEmitsPublicCumulativeTextWithoutRepeatingFinalSnapshots() async throws {
        let route = makeRoute([.responses])
        let payload = """
        : keepalive

        event: response.reasoning_summary_text.delta
        data: {"type":"response.reasoning_summary_text.delta","delta":"private"}

        data: {"type":"response.output_text.delta",
        data: "output_index":1,"delta":"你"}

        data: {"type":"response.output_text.delta","output_index":1,"delta":"好"}

        data: {"type":"response.output_item.done","output_index":1,"item":{"type":"message","content":[{"type":"output_text","text":"你好"}]}}

        data: {"type":"response.completed","response":{"status":"completed","output":[{"type":"message","content":[{"type":"output_text","text":"你好！"}]}]}}
        """
        let encoded = Data(("\u{feff}" + payload.replacingOccurrences(of: "\n", with: "\r\n")).utf8)
        Stub.register(route.endpoints[0].url, reply: .init(bytes: encoded))
        var events: [String] = []
        try await run(route) { events.append($0) }
        XCTAssertEqual(events, ["你", "你好", "你好！"])
    }

    func testChatInlineReasoningIsFilteredAcrossChunksAndCodeRemainsLiteral() async throws {
        let route = makeRoute([.chatCompletions])
        let payload = [
            #"{"choices":[{"delta":{"content":"A<th"}}]}"#,
            #"{"choices":[{"delta":{"content":"ink>hidden</think>B"}}]}"#,
            #"{"choices":[{"delta":{"content":" `<think>`"},"finish_reason":"stop"}]}"#
        ]
        Stub.register(route.endpoints[0].url, reply: .sse(payload))
        var values: [String] = []
        try await run(route) { values.append($0) }
        XCTAssertEqual(values, ["A", "AB", "AB `<think>`"])
    }

    func testAnthropicStreamingOmitsThinkingAndToolJSON() async throws {
        let route = makeRoute([.anthropicMessages])
        let lines = [
            #"{"type":"content_block_start","index":0,"content_block":{"type":"thinking","thinking":"private"}}"#,
            #"{"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":"also private"}}"#,
            #"{"type":"content_block_start","index":1,"content_block":{"type":"text","text":"A"}}"#,
            #"{"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"B"}}"#,
            #"{"type":"message_delta","delta":{"stop_reason":"end_turn"}}"#,
            #"{"type":"message_stop"}"#
        ]
        Stub.register(route.endpoints[0].url, reply: .sse(lines))
        var values: [String] = []
        try await run(route) { values.append($0) }
        XCTAssertEqual(values, ["A", "AB"])
    }

    func testFallsBackOnlyOnUnsupportedHTTPStatusAndDecodesJSONWhenStreamingIgnored() async throws {
        let route = makeRoute([.responses, .chatCompletions])
        Stub.register(route.endpoints[0].url, reply: .init(status: 404))
        Stub.register(route.endpoints[1].url, reply: .init(bytes: Data(#"{"choices":[{"message":{"content":"Complete"},"finish_reason":"stop"}]}"#.utf8)))
        var values: [String] = []
        try await run(route) { values.append($0) }
        XCTAssertEqual(values, ["Complete"])
        XCTAssertEqual(Stub.count(route.endpoints[1].url), 1)
        Stub.register(route.endpoints[0].url, reply: .init(status: 401))
        do { try await run(route) { _ in }; XCTFail("Expected authentication error") }
        catch { XCTAssertEqual(error as? ShareModelError, .httpStatus(401)) }
        XCTAssertEqual(Stub.count(route.endpoints[1].url), 1)
    }

    func testInterruptedProviderAndTruncationErrorsDoNotReplayPaidRequests() async throws {
        let cases: [([String], ShareModelError)] = [
            ([#"{"choices":[{"delta":{"content":"partial"}}]}"#], .invalidResponse),
            ([#"{"type":"error","error":{"message":"private request contents"}}"#], .invalidResponse),
            ([#"{"choices":[{"delta":{},"finish_reason":"length"}]}"#], .outputTooLarge)
        ]
        for (payload, expected) in cases {
            let route = makeRoute([.chatCompletions, .responses])
            Stub.register(route.endpoints[0].url, reply: .sse(payload))
            do { try await run(route) { _ in }; XCTFail("Expected stream error") }
            catch { XCTAssertEqual(error as? ShareModelError, expected) }
            XCTAssertEqual(Stub.count(route.endpoints[1].url), 0)
        }
    }

    func testCancellationAfterVisibleDeltaStopsPendingStream() async throws {
        let route = makeRoute([.chatCompletions, .responses])
        Stub.register(route.endpoints[0].url, reply: .sse([#"{"choices":[{"delta":{"content":"prefix"}}]}"#], keepOpen: true))
        let partial = expectation(description: "Visible prefix arrives before the connection closes")
        let task = Task {
            try await run(route) { value in XCTAssertEqual(value, "prefix"); partial.fulfill() }
        }
        await fulfillment(of: [partial], timeout: 5)
        task.cancel()
        do { try await task.value; XCTFail("Expected cancellation") }
        catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(Stub.count(route.endpoints[1].url), 0)
    }

    func testRedirectIsRejectedBeforeAnyCredentialBearingReplay() async throws {
        let route = makeRoute([.responses, .chatCompletions])
        let from = route.endpoints[0].url
        let destination = try XCTUnwrap(URL(string: "https://unrelated.invalid/model"))
        let redirect = try XCTUnwrap(HTTPURLResponse(url: from, statusCode: 307, httpVersion: "HTTP/1.1",
                                                     headerFields: ["Location": destination.absoluteString]))
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [Stub.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let rejected = expectation(description: "Redirect delegate supplies no follow-up request")
        ShareModelTransport.NoRedirect().urlSession(session, task: session.dataTask(with: from),
                                                    willPerformHTTPRedirection: redirect, newRequest: URLRequest(url: destination)) {
            XCTAssertNil($0)
            rejected.fulfill()
        }
        await fulfillment(of: [rejected], timeout: 1)
        Stub.register(from, reply: .init(status: 307))
        do { try await run(route) { _ in }; XCTFail("Expected redirect error") }
        catch { XCTAssertEqual(error as? ShareModelError, .httpStatus(307)) }
        XCTAssertEqual(Stub.count(destination), 0)
        XCTAssertEqual(Stub.count(route.endpoints[1].url), 0)
    }

    private func makeRoute(_ wires: [ShareModelRoute.Wire]) -> ShareModelRoute {
        ShareModelRoute(model: "opaque-model", endpoints: wires.map {
            ShareModelRoute.Endpoint(wire: $0, url: URL(string: "https://share-transport.invalid/\(UUID())?deployment=opaque")!,
                                     headers: ["X-Client": "share-tests", "Authorization": "Bearer fixture", "X-Api-Key": "fixture"])
        }, supportsVision: true, chatGPTAccountID: nil)
    }

    private func run(_ route: ShareModelRoute, onText: @escaping ShareModelTransport.TextUpdate) async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [Stub.self]
        try await ShareModelTransport.stream(route: route, instructions: "System", history: history, question: "Question",
                                             images: [], configuration: config, onText: onText)
    }
}

nonisolated private final class Stub: URLProtocol, @unchecked Sendable {
    struct Reply {
        var status = 200
        var bytes = Data()
        var keepOpen = false
        static func sse(_ payloads: [String], keepOpen: Bool = false) -> Reply {
            Reply(bytes: Data(payloads.map { "data: " + $0 + "\n\n" }.joined().utf8), keepOpen: keepOpen)
        }
    }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var responses: [URL: Reply] = [:]
    nonisolated(unsafe) private static var counts: [URL: Int] = [:]

    static func register(_ url: URL, reply: Reply) { lock.withLock { responses[url] = reply } }
    static func count(_ url: URL) -> Int { lock.withLock { counts[url] ?? 0 } }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url, let reply = Self.lock.withLock({
            Self.counts[url, default: 0] += 1
            return Self.responses[url]
        }) else { client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL)); return }
        let response = HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "text/event-stream"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if !reply.bytes.isEmpty { client?.urlProtocol(self, didLoad: reply.bytes) }
        if !reply.keepOpen { client?.urlProtocolDidFinishLoading(self) }
    }
    override func stopLoading() {}
}
