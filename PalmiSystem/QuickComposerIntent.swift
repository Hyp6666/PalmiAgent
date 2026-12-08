import AppIntents

struct QuickComposerIntent: AppIntent {
    static let title = LocalizedStringResource("quick", table: "PalmiShare")
    static let openAppWhenRun = true

    func perform() async throws -> some IntentResult {
        try ShareInbox.enqueue(SharedRequest(action: .composer))
        return .result()
    }
}
