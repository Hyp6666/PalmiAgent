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
            for language in PalmiLanguage.allCases {
                let bundle = PalmiL10n.bundle(for: language)
                for item in items {
                    let key = "updates.\(edition.version).\(item)"
                    XCTAssertNotEqual(bundle.localizedString(forKey: key, value: nil, table: "Localizable"), key, language.rawValue)
                }
                for feature in edition.featuredItems {
                    let name = edition.poster(feature.image, language: language)
                    XCTAssertNotNil(UIImage(named: name), name)
                }
            }
        }
    }

    func testUpgradeShowsReleaseNotesOnlyUntilAcknowledged() async throws {
        let defaults = UserDefaults.standard
        let keys = [OnboardingStorage.hasCompletedKey, ReleaseNotesCatalog.acknowledgedKey]
        let previous = keys.map { defaults.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, previous) {
                if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
            }
        }
        defaults.set(true, forKey: OnboardingStorage.hasCompletedKey)
        for acknowledged in ["release-26.11", ReleaseNotesCatalog.currentID] {
            defaults.set(acknowledged, forKey: ReleaseNotesCatalog.acknowledgedKey)
            let fixture = try ChatReadFixture(surface: .chat)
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
            try await Task.sleep(for: .milliseconds(800))
            XCTAssertEqual(host.presentedViewController?.isModalInPresentation == true, acknowledged != ReleaseNotesCatalog.currentID)
            XCTAssertEqual(defaults.string(forKey: ReleaseNotesCatalog.acknowledgedKey), ReleaseNotesCatalog.currentID)
            if acknowledged != ReleaseNotesCatalog.currentID {
                let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                    window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
                }
                let screenshot = XCTAttachment(image: image)
                screenshot.lifetime = .keepAlways
                add(screenshot)
            }
        }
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
