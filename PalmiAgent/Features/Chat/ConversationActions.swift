import SwiftUI

/// A bounded animation surface shared by both process presentations.
struct PalmiActivityDots: View {
    let isLive: Bool
    let isUsingTool: Bool
    let reduceMotion: Bool

    var body: some View {
        ZStack {
            if isLive {
                if reduceMotion {
                    dots(time: nil)
                } else {
                    TimelineView(.animation) { context in
                        dots(time: context.date.timeIntervalSinceReferenceDate)
                    }
                }
            }
        }
        .frame(width: 18, height: 18)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.28), value: isLive)
        .accessibilityHidden(true)
    }

    private func dots(time: Double?) -> some View {
        Canvas { context, size in
            let circulation = [0, 1, 2, 7, 8, 3, 6, 5, 4]
            for index in 0..<9 {
                let row = index / 3, column = index % 3
                let offset = isUsingTool ? Double(circulation[index]) / 9 : Double(row + column) / 9
                let wave = time.map {
                    (1 + cos(2 * .pi * ($0 / (isUsingTool ? 0.95 : 2.2) - offset))) / 2
                } ?? (0.5 + Double(row + column) / 9)
                let diameter = 2.9 + wave * 1.35
                let centerX = (Double(column) + 0.5) * size.width / 3
                let centerY = (Double(row) + 0.5) * size.height / 3
                let rect = CGRect(x: centerX - diameter / 2, y: centerY - diameter / 2,
                                  width: diameter, height: diameter)
                let gradient = Double(row + column) / 4
                let color = Color(red: 0.12 + 0.13 * gradient, green: 0.32 + 0.35 * gradient + 0.06 * wave,
                                  blue: 0.92 + 0.08 * gradient).opacity(0.42 + 0.58 * wave)
                context.fill(Path(ellipseIn: rect), with: .color(color))
            }
        }
    }
}

struct AnswerActionButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.90 : 1)
            .opacity(configuration.isPressed ? 0.7 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct EditChatMessageSheet: View {
    let message: PalmiChatMessage
    let resend: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var draft: String
    @State private var quotes: [PalmiComposerQuote]
    @State private var isFocused = false
    @State private var pendingInsertion: ChatQuoteInsertion?

    init(message: PalmiChatMessage, resend: @escaping (String) -> Void) {
        self.message = message
        self.resend = resend
        if let quoted = message.quotedInput, !quoted.quotes.isEmpty {
            _draft = State(initialValue: quoted.inlineDisplayText)
            _quotes = State(initialValue: quoted.quotes)
        } else {
            _draft = State(initialValue: message.content)
            _quotes = State(initialValue: [])
        }
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                ScrollView {
                    PalmiQuoteComposerTextView(
                        text: $draft,
                        pendingQuotes: $quotes,
                        isFocused: $isFocused,
                        pendingInsertion: $pendingInsertion,
                        placeholder: PalmiL10n.tr("chat.action.edit"),
                        onTapQuote: { _ in }
                    )
                    .frame(maxWidth: .infinity, minHeight: 120, alignment: .topLeading)
                }
                .padding(10)
                .background(
                    Color(uiColor: .secondarySystemFill),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                )
                Text(PalmiL10n.tr("chat.action.resendHint"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding()
            .navigationTitle(PalmiL10n.tr("chat.action.edit"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(PalmiL10n.tr("common.cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(PalmiL10n.tr("chat.action.resend")) {
                        dismiss()
                        resend(draft)
                    }
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && message.attachments.isEmpty && quotes.isEmpty)
                }
            }
            .onAppear { isFocused = true }
        }
        .presentationDetents([.medium, .large])
    }
}
