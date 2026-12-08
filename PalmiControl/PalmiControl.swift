import AppIntents
import SwiftUI
import WidgetKit

@main
struct PalmiControls: WidgetBundle {
    var body: some Widget {
        QuickAskControl()
        QuickAskLockScreenWidget()
    }
}

struct QuickAskControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.hongyupeng.PalmiAgent.quickAsk") {
            ControlWidgetButton(action: QuickComposerIntent()) {
                Label(String(localized: "quick", table: "PalmiShare"), systemImage: "bubble.and.pencil")
            }
        }
        .displayName(LocalizedStringResource("quick", table: "PalmiShare"))
        .description(LocalizedStringResource("ask", table: "PalmiShare"))
    }
}

private struct QuickAskEntry: TimelineEntry {
    let date: Date
}

private struct QuickAskProvider: TimelineProvider {
    func placeholder(in context: Context) -> QuickAskEntry { .init(date: .now) }
    func getSnapshot(in context: Context, completion: @escaping (QuickAskEntry) -> Void) { completion(.init(date: .now)) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<QuickAskEntry>) -> Void) {
        completion(Timeline(entries: [.init(date: .now)], policy: .never))
    }
}

private struct QuickAskLockScreenWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "com.hongyupeng.PalmiAgent.quickAskAccessory", provider: QuickAskProvider()) { _ in
            Button(intent: QuickComposerIntent()) {
                Image(systemName: "bubble.and.pencil").font(.title2)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "quick", table: "PalmiShare"))
            .containerBackground(.clear, for: .widget)
        }
        .configurationDisplayName(String(localized: "quick", table: "PalmiShare"))
        .description(String(localized: "ask", table: "PalmiShare"))
        .supportedFamilies([.accessoryCircular])
    }
}
