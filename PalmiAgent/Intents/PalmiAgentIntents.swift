import AppIntents

struct OpenPalmiAgentIntent: AppIntent {
    static let title = LocalizedStringResource("intent.openDeveloper.title", table: "Localizable")
    static let description = IntentDescription(LocalizedStringResource("intent.openDeveloper.description", table: "Localizable"))
    static let isDiscoverable = false
    static var openAppWhenRun: Bool = true

    func perform() async throws -> some IntentResult {
        .result(dialog: IntentDialog(LocalizedStringResource("intent.openDeveloper.dialog", table: "Localizable")))
    }
}

struct CreateWorkspaceIntent: AppIntent {
    static let title = LocalizedStringResource("intent.createWorkspace.title", table: "Localizable")
    static let description = IntentDescription(LocalizedStringResource("intent.createWorkspace.description", table: "Localizable"))
    static let isDiscoverable = false
    static var openAppWhenRun: Bool = true

    func perform() async throws -> some IntentResult {
        try await MainActor.run {
            let manager = WorkspaceManager()
            _ = try manager.ensureWorkspace()
            _ = try manager.writeReadme()
        }
        return .result(dialog: IntentDialog(LocalizedStringResource("intent.createWorkspace.dialog", table: "Localizable")))
    }
}

struct PalmiAgentShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: QuickAskIntent(), phrases: ["Ask \(.applicationName) a question"],
                    shortTitle: LocalizedStringResource("quick", table: "PalmiShare"), systemImageName: "bubble.and.pencil")
        AppShortcut(intent: AnalyzeClipboardIntent(), phrases: ["Analyze my clipboard with \(.applicationName)"],
                    shortTitle: LocalizedStringResource("clipboard", table: "PalmiShare"), systemImageName: "clipboard")
        AppShortcut(intent: ImportWorkspaceFileIntent(), phrases: ["Import a file into \(.applicationName)"],
                    shortTitle: LocalizedStringResource("importFile", table: "PalmiShare"), systemImageName: "folder.badge.plus")
    }
}
