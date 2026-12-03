import SwiftUI
import XCTest
@testable import PalmiAgent

final class ModelNativeReasoningPreferenceStoreTests: XCTestCase {
    @MainActor
    func testRapidDetentsReachRequestReaderBeforeViewRefresh() throws {
        let profile = UUID()
        let model = APIModelDefinition(id: "slider-test", title: "Slider", summary: "")
        typealias Preferences = ModelNativeReasoningPreferenceStore
        defer {
            UserDefaults.standard.removeObject(forKey: Preferences.enabledKey(providerID: .customOpenAI, profileID: profile, modelID: model.id))
            UserDefaults.standard.removeObject(forKey: Preferences.effortKey(providerID: .customOpenAI, profileID: profile, modelID: model.id))
        }
        let checked = expectation(description: "Observed every selection synchronously")
        let control = PalmiThinkingPreferenceView(provider: .customOpenAI, profile: profile, model: model.id) { _, select in
            Color.clear.onAppear {
                let requests: [ModelReasoningRequest] = [.off, .low, .medium, .high, .xhigh, .max]
                for index in [3, 4, 5, 4, 3, 2, 1, 0, 5, 0] {
                    select(index)
                    XCTAssertEqual(Preferences.request(providerID: .customOpenAI, profileID: profile,
                                                       model: model, fallback: .automatic), requests[index])
                }
                XCTAssertEqual(Preferences.effort(providerID: .customOpenAI, profileID: profile, modelID: model.id), "max")
                checked.fulfill()
            }
        }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: control)
        window.isHidden = false
        defer { window.isHidden = true }
        wait(for: [checked], timeout: 5)
    }

    func testPreferencesAreIsolatedByConnectionProfile() throws {
        let defaults = try makeUserDefaults()
        let firstProfileID = UUID()
        let secondProfileID = UUID()
        let modelID = "same-opaque-model-id"

        ModelNativeReasoningPreferenceStore.setThinkingEnabled(
            false,
            providerID: .customOpenAI,
            profileID: firstProfileID,
            modelID: modelID,
            userDefaults: defaults
        )
        ModelNativeReasoningPreferenceStore.setEffort(
            LLMReasoningEffort.xhigh.rawValue,
            providerID: .customOpenAI,
            profileID: secondProfileID,
            modelID: modelID,
            userDefaults: defaults
        )

        XCTAssertFalse(ModelNativeReasoningPreferenceStore.isThinkingEnabled(
            providerID: .customOpenAI,
            profileID: firstProfileID,
            modelID: modelID,
            userDefaults: defaults
        ))
        XCTAssertTrue(ModelNativeReasoningPreferenceStore.isThinkingEnabled(
            providerID: .customOpenAI,
            profileID: secondProfileID,
            modelID: modelID,
            userDefaults: defaults
        ))
        XCTAssertEqual(ModelNativeReasoningPreferenceStore.effort(
            providerID: .customOpenAI,
            profileID: firstProfileID,
            modelID: modelID,
            userDefaults: defaults
        ), LLMReasoningEffort.high.rawValue)
        XCTAssertEqual(ModelNativeReasoningPreferenceStore.effort(
            providerID: .customOpenAI,
            profileID: secondProfileID,
            modelID: modelID,
            userDefaults: defaults
        ), LLMReasoningEffort.xhigh.rawValue)
    }

    func testExplicitReasoningRequestAlwaysWinsOverStoredUIPreference() throws {
        let defaults = try makeUserDefaults()
        let profileID = UUID()
        let model = APIModelDefinition(id: "opaque-model-id", title: "Opaque", summary: "")

        ModelNativeReasoningPreferenceStore.setThinkingEnabled(
            true,
            providerID: .customOpenAI,
            profileID: profileID,
            modelID: model.id,
            userDefaults: defaults
        )
        ModelNativeReasoningPreferenceStore.setEffort(
            LLMReasoningEffort.max.rawValue,
            providerID: .customOpenAI,
            profileID: profileID,
            modelID: model.id,
            userDefaults: defaults
        )

        XCTAssertEqual(ModelNativeReasoningPreferenceStore.request(
            providerID: .customOpenAI,
            profileID: profileID,
            model: model,
            fallback: .off,
            userDefaults: defaults
        ), .off)
        XCTAssertEqual(ModelNativeReasoningPreferenceStore.request(
            providerID: .customOpenAI,
            profileID: profileID,
            model: model,
            fallback: .low,
            userDefaults: defaults
        ), .low)
    }

    func testAutomaticRequestUsesStoredUIPreference() throws {
        let defaults = try makeUserDefaults()
        let profileID = UUID()
        let model = APIModelDefinition(id: "opaque-model-id", title: "Opaque", summary: "")

        ModelNativeReasoningPreferenceStore.setThinkingEnabled(
            false,
            providerID: .customOpenAI,
            profileID: profileID,
            modelID: model.id,
            userDefaults: defaults
        )
        XCTAssertEqual(ModelNativeReasoningPreferenceStore.request(
            providerID: .customOpenAI,
            profileID: profileID,
            model: model,
            fallback: .automatic,
            userDefaults: defaults
        ), .off)

        ModelNativeReasoningPreferenceStore.setThinkingEnabled(
            true,
            providerID: .customOpenAI,
            profileID: profileID,
            modelID: model.id,
            userDefaults: defaults
        )
        ModelNativeReasoningPreferenceStore.setEffort(
            LLMReasoningEffort.xhigh.rawValue,
            providerID: .customOpenAI,
            profileID: profileID,
            modelID: model.id,
            userDefaults: defaults
        )
        XCTAssertEqual(ModelNativeReasoningPreferenceStore.request(
            providerID: .customOpenAI,
            profileID: profileID,
            model: model,
            fallback: .automatic,
            userDefaults: defaults
        ), .xhigh)
    }

    private func makeUserDefaults() throws -> UserDefaults {
        let suiteName = "ModelNativeReasoningPreferenceStoreTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        addTeardownBlock {
            defaults.removePersistentDomain(forName: suiteName)
        }
        return defaults
    }
}
