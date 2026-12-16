import XCTest
import SwiftUI
import UIKit
@testable import PalmiAgent

@MainActor
final class WorkspaceShellNavigationTests: XCTestCase {
    func testReleaseNotesMatchShippingVersionAndResources() throws {
        let version = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
        XCTAssertEqual(ReleaseNotesCatalog.current.version, version.split(separator: ".").prefix(2).joined(separator: "."))
        XCTAssertNotEqual(ReleaseNotesCatalog.currentID, "release-26.11")
        for edition in [ReleaseNotesCatalog.current, ReleaseNotesCatalog.release2611] {
            let items = edition.featuredItems.map(\.item) + edition.listedItems
            XCTAssertEqual(Set(items).count, items.count)
            XCTAssertEqual(edition.featuredItems.count, edition.version == "26.12" ? 5 : 4)
            for feature in edition.featuredItems {
                let image = try XCTUnwrap(UIImage(named: feature.image), feature.image)
                if edition.hasHeadlines {
                    XCTAssertGreaterThan(image.size.width, image.size.height)
                }
            }
            for language in PalmiLanguage.allCases {
                let bundle = PalmiL10n.bundle(for: language)
                let titles = edition.hasHeadlines ? edition.featuredItems.map { $0.item + ".title" } : []
                for item in items + titles {
                    let key = "updates.\(edition.version).\(item)"
                    let value = bundle.localizedString(forKey: key, value: nil, table: "Localizable")
                    XCTAssertNotEqual(value, key, language.rawValue)
                    XCTAssertFalse(value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, key)
                }
            }
        }
    }

    func testUpgradeShowsReleaseNotesOnlyUntilAcknowledged() async throws {
        let states = [(true, "release-26.11"), (true, ReleaseNotesCatalog.currentID), (true, ""), (false, "")]
        for (completed, acknowledged) in states {
            let fixture = try ChatReadFixture(surface: .chat)
            defer { fixture.cleanUp() }
            let defaults = fixture.defaults
            defaults.set(completed, forKey: OnboardingStorage.hasCompletedKey)
            defaults.set(acknowledged, forKey: ReleaseNotesCatalog.acknowledgedKey)
            let shell = WorkspaceShellScreen(workspaceStore: fixture.workspace, manualLabStore: fixture.manualLab,
                skillRegistry: fixture.registry, chatStore: fixture.store, bionicStore: fixture.bionic)
                .defaultAppStorage(defaults)
            let host = UIHostingController(rootView: shell.environment(\.palmiLaunchIsCovering, true))
            let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            let window = UIWindow(windowScene: scene)
            window.rootViewController = host
            window.makeKeyAndVisible()
            defer { window.isHidden = true; window.rootViewController = nil }
            host.view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(200))
            XCTAssertNil(host.presentedViewController)
            if completed {
                XCTAssertEqual(defaults.string(forKey: ReleaseNotesCatalog.acknowledgedKey), acknowledged)
            }
            host.rootView = shell.environment(\.palmiLaunchIsCovering, false)
            try await Task.sleep(for: .milliseconds(900))
            let needsUpdate = completed && acknowledged != ReleaseNotesCatalog.currentID
            if needsUpdate {
                XCTAssertTrue(try XCTUnwrap(host.presentedViewController).isModalInPresentation)
            } else if completed {
                XCTAssertNil(host.presentedViewController)
            } else {
                let onboarding = try XCTUnwrap(host.presentedViewController)
                XCTAssertTrue([UIModalPresentationStyle.fullScreen, .overFullScreen].contains(onboarding.modalPresentationStyle),
                              "Unexpected presentation style \(onboarding.modalPresentationStyle.rawValue)")
            }
            XCTAssertEqual(defaults.string(forKey: ReleaseNotesCatalog.acknowledgedKey), ReleaseNotesCatalog.currentID)
            if needsUpdate || !completed {
                let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                    window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
                }
                let screenshot = XCTAttachment(image: image)
                screenshot.name = completed ? "upgrade-\(acknowledged)" : "onboarding"
                screenshot.lifetime = .keepAlways
                add(screenshot)
            }
        }
    }

    func testViewingPreviousEditionDoesNotAcknowledgeCurrentUpdate() async throws {
        let key = ReleaseNotesCatalog.acknowledgedKey
        let fixture = try ChatReadFixture(surface: .chat)
        defer { fixture.cleanUp() }
        fixture.defaults.set("release-26.11", forKey: key)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: NavigationStack {
            CurrentReleaseNotesScreen(edition: ReleaseNotesCatalog.release2611)
        }.defaultAppStorage(fixture.defaults))
        window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil }
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(fixture.defaults.string(forKey: key), "release-26.11")
    }

    func testFullScreenRoundTripPreservesConversationInBothAssistantModes() async throws {
        let defaults = UserDefaults.standard
        let keys = [OnboardingStorage.hasCompletedKey, "palmi.app-shell-mode", ReleaseNotesCatalog.acknowledgedKey]
        let previous = keys.map { defaults.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, previous) {
                if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
            }
        }
        defaults.set(true, forKey: OnboardingStorage.hasCompletedKey)
        defaults.set(ReleaseNotesCatalog.currentID, forKey: ReleaseNotesCatalog.acknowledgedKey)
        for surface in [WorkspaceProjectSurface.chat, .professional] {
            defaults.set(surface == .chat ? "chat" : "professional", forKey: "palmi.app-shell-mode")
            let fixture = try ChatReadFixture(surface: surface)
            defer { fixture.cleanUp() }
            let shell = WorkspaceShellScreen(workspaceStore: fixture.workspace, manualLabStore: fixture.manualLab,
                skillRegistry: fixture.registry, chatStore: fixture.store, bionicStore: fixture.bionic)
            let host = UIHostingController(rootView: shell)
            let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            let window = UIWindow(windowScene: scene)
            window.rootViewController = host
            window.makeKeyAndVisible()
            defer { window.isHidden = true; window.rootViewController = nil }
            host.view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(200))
            // Startup opens a draft. Select a real conversation before entering a full-screen surface.
            if surface == .chat {
                fixture.workspace.selectChatConversation(try XCTUnwrap(fixture.workspace.chatProjects.first))
            } else {
                fixture.workspace.selectThread(try XCTUnwrap(fixture.workspace.thread(for: fixture.selection)))
            }
            XCTAssertEqual(fixture.workspace.selectedSelection, fixture.selection)
            for _ in 0..<2 {
                let browser = UIViewController()
                browser.modalPresentationStyle = .fullScreen
                await withCheckedContinuation { continuation in
                    host.present(browser, animated: false) { continuation.resume() }
                }
                await withCheckedContinuation { continuation in
                    browser.dismiss(animated: false) { continuation.resume() }
                }
                try await Task.sleep(for: .milliseconds(100))
                XCTAssertEqual(fixture.workspace.selectedSelection, fixture.selection,
                    "Returning from a full-screen browser must preserve the selected conversation")
            }
        }
    }
}
