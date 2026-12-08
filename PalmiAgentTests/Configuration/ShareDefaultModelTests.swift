import XCTest
@testable import PalmiAgent

@MainActor
final class ShareDefaultModelTests: XCTestCase {
    func testMainModelSelectionRotationAndClearingUpdateShareRoute() throws {
        let fixture = ModelLibraryFixture()
        defer { fixture.cleanUp() }
        let library = fixture.makeStore()
        let contracts = LLMWireProtocolContractStore(userDefaults: fixture.defaults)
        library.bootstrap()
        var latest = library.shareModelRoute(contracts: contracts)
        library.onShareModelChange = { [weak library] in
            guard let library else { return }
            latest = library.shareModelRoute(contracts: contracts)
        }
        XCTAssertEqual(latest, .failure(.notConfigured))
        var endpoints = try ModelLibraryStore.endpoints(forCustomAddress: "https://example.invalid/v1", preference: .automatic)
        endpoints.extraHeaders = ["X-Test-Tenant": "synthetic"]
        endpoints.messagesSendsBearer = false
        let connection = try library.addConnection(.init(userLabel: nil, templateID: nil, endpoints: endpoints, apiKey: "fixture-one"))
        let ids = try library.addModels(connectionID: connection, drafts: [
            .init(providerModelID: "first", userAlias: nil, supportsVision: true),
            .init(providerModelID: "second", userAlias: nil, wireProtocol: .chatCompletions)
        ])
        try library.setScopeBinding(.explicitModel(ids[1]), scope: .thread(UUID()))
        XCTAssertEqual(latest, .failure(.notConfigured))
        try library.setDefaultMainModel(ids[0])
        let first = try latest.get()
        XCTAssertEqual(first.model, "first")
        XCTAssertTrue(first.supportsVision)
        XCTAssertEqual(first.endpoints.map(\.wire), [.responses, .chatCompletions, .anthropicMessages])
        XCTAssertEqual(first.endpoints[0].headers["Authorization"], "Bearer fixture-one")
        XCTAssertEqual(first.endpoints[2].headers["x-api-key"], "fixture-one")
        XCTAssertNil(first.endpoints[2].headers["Authorization"])
        XCTAssertEqual(first.endpoints[2].headers["X-Test-Tenant"], "synthetic")

        contracts.onPreferredProtocolChange = library.onShareModelChange
        let runtime = try library.resolveMainModel(scope: nil).get().configuration.configuration
        contracts.recordSuccess(protocol: .chatCompletions, profileID: connection, modelID: "first",
                                endpoints: runtime.endpointResolution)
        XCTAssertEqual(try latest.get().endpoints.map(\.wire), [.chatCompletions, .anthropicMessages])

        try library.setDefaultMainModel(ids[1])
        XCTAssertEqual(try latest.get().model, "second")
        XCTAssertEqual(try latest.get().endpoints.map(\.wire), [.chatCompletions])
        try library.updateConnection(connection, label: nil, endpoints: nil, newAPIKey: "fixture-two", clearAPIKey: false)
        XCTAssertEqual(try latest.get().endpoints.first?.headers["Authorization"], "Bearer fixture-two")
        fixture.libraryCredentials.locked = true
        XCTAssertEqual(library.shareModelRoute(contracts: contracts), .failure(.credentialsUnavailable))
        fixture.libraryCredentials.locked = false
        XCTAssertEqual(try library.shareModelRoute(contracts: contracts).get(), try latest.get())

        let loaded = fixture.makeStore()
        loaded.bootstrap()
        XCTAssertEqual(try loaded.shareModelRoute(contracts: contracts).get(), try latest.get())
        try library.updateConnection(connection, label: nil, endpoints: nil, newAPIKey: nil, clearAPIKey: true)
        XCTAssertNil(try latest.get().endpoints.first?.headers["Authorization"])
        try library.setDefaultMainModel(nil)
        XCTAssertEqual(latest, .failure(.notConfigured))
    }

    func testSharedKeychainReadsOnlyMatchingGenerationAndRevokesUnavailableRoutes() async throws {
        let id = UUID().uuidString
        let marker = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        let vault = ShareModelKeychain(service: "PalmiAgent.Tests.ShareModelRoute", account: id)
        let store = ShareModelRouteStore(vault: vault, markerURL: { marker })
        defer {
            try? vault.remove()
            try? FileManager.default.removeItem(at: marker)
        }
        let route = ShareModelRoute(model: "fixture", endpoints: [
            .init(wire: .responses, url: URL(string: "https://example.invalid/token-route")!,
                  headers: ["Authorization": "Bearer test-secret"])
        ], supportsVision: false, chatGPTAccountID: nil)
        try store.replace(with: .success(route))
        let first = try await store.readRoute()
        XCTAssertEqual(first, route)
        let markerText = try String(contentsOf: marker, encoding: .utf8)
        XCTAssertFalse(markerText.contains("test-secret"))
        XCTAssertFalse(markerText.contains("token-route"))
        let old = try XCTUnwrap(vault.read())
        try store.replace(with: .failure(.credentialsUnavailable))
        // Simulate an obsolete item remaining after a failed keychain removal.
        try vault.write(old.data)
        do { _ = try await store.readRoute(); XCTFail("A revoked credential was returned") }
        catch { XCTAssertEqual(error as? ShareModelError, .credentialsUnavailable) }
        try store.replace(with: .failure(.notConfigured))
        do { _ = try await store.readRoute(); XCTFail("Cleared route returned") }
        catch { XCTAssertEqual(error as? ShareModelError, .notConfigured) }
        XCTAssertNil(try vault.read())
    }
    func testOAuthRefreshPersistsRotatedTokenAndCannotReviveSignedOutAccount() async throws {
        let id = UUID().uuidString
        let vault = ShareModelKeychain(service: "PalmiAgent.Tests.ShareOAuth", account: id)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer {
            try? vault.remove()
            try? FileManager.default.removeItem(at: directory)
        }
        let account = ChatGPTAccountReference(accountID: id, email: "fixture@example.invalid")
        let expiring = SharedChatGPTAuth.Credentials(account: account, access: "old", refresh: "first",
                                                      expiresAt: .now.addingTimeInterval(15))
        let fresh = SharedChatGPTAuth.Credentials(account: account, access: "new", refresh: "rotated",
                                                  expiresAt: .now.addingTimeInterval(3_600))
        try vault.write(JSONEncoder().encode(expiring))
        let value = try await SharedChatGPTAuth.accessToken(accountID: id, forceRefresh: false, vault: vault,
                                                            lockDirectory: { directory }) { old in
            XCTAssertEqual(old.refresh, "first")
            return fresh
        }
        XCTAssertEqual(value, "new")
        let persisted = try JSONDecoder().decode(SharedChatGPTAuth.Credentials.self, from: XCTUnwrap(vault.read()).data)
        XCTAssertEqual(persisted.refresh, "rotated")
        let reused = try await SharedChatGPTAuth.accessToken(accountID: id, forceRefresh: false, vault: vault,
                                                             lockDirectory: { directory }) { _ in
            XCTFail("Unexpired token should be reused")
            return fresh
        }
        XCTAssertEqual(reused, "new")
        do {
            _ = try await SharedChatGPTAuth.accessToken(accountID: id, forceRefresh: true, vault: vault,
                                                        lockDirectory: { directory }) { _ in
                try vault.remove()
                return fresh
            }
            XCTFail("A refresh after sign-out should be discarded")
        } catch { XCTAssertEqual(error as? ShareModelError, .credentialsUnavailable) }
        XCTAssertNil(try vault.read())
    }

    func testInterruptedLegacyMigrationKeepsTheAlreadyRotatedSharedCredential() throws {
        let id = UUID().uuidString
        let vault = ShareModelKeychain(service: "PalmiAgent.Tests.LegacyShareOAuth", account: id)
        defer { try? vault.remove() }
        let account = ChatGPTAccountReference(accountID: id, email: "")
        let legacy = SharedChatGPTAuth.Credentials(account: account, access: "original", refresh: "first", expiresAt: .now)
        let old = try JSONEncoder().encode(legacy)
        XCTAssertThrowsError(try ChatGPTAccountStore.migrateLegacyCredential(old, to: vault) {
            throw CocoaError(.fileWriteNoPermission)
        })
        let first = try XCTUnwrap(vault.read())
        XCTAssertEqual(first.data, old)
        let rotated = SharedChatGPTAuth.Credentials(account: account, access: "new", refresh: "second", expiresAt: .distantFuture)
        let updated = try JSONEncoder().encode(rotated)
        try vault.write(updated, replacing: first.version)
        var removed = false
        try ChatGPTAccountStore.migrateLegacyCredential(old, to: vault) { removed = true }
        XCTAssertTrue(removed)
        XCTAssertEqual(try vault.read()?.data, updated)
    }

    func testConcurrentExpiredTokensUseOneRefreshExchange() async throws {
        actor Calls {
            var count = 0
            func record() { count += 1 }
        }
        let id = UUID().uuidString
        let vault = ShareModelKeychain(service: "PalmiAgent.Tests.ConcurrentOAuth", account: id)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer {
            try? vault.remove()
            try? FileManager.default.removeItem(at: directory)
        }
        let account = ChatGPTAccountReference(accountID: id, email: "")
        let expired = SharedChatGPTAuth.Credentials(account: account, access: "expired", refresh: "old", expiresAt: .distantPast)
        try vault.write(JSONEncoder().encode(expired))
        let calls = Calls()
        let values = try await withThrowingTaskGroup(of: String.self, returning: [String].self) { group in
            for _ in 0..<2 {
                group.addTask {
                    try await SharedChatGPTAuth.accessToken(accountID: id, forceRefresh: false, vault: vault,
                                                            lockDirectory: { directory }) { _ in
                        await calls.record()
                        try await Task.sleep(for: .milliseconds(120))
                        return .init(account: account, access: "fresh", refresh: "rotated", expiresAt: .distantFuture)
                    }
                }
            }
            var values: [String] = []
            for try await value in group { values.append(value) }
            return values
        }
        XCTAssertEqual(values, ["fresh", "fresh"])
        let count = await calls.count
        XCTAssertEqual(count, 1)
    }

}
