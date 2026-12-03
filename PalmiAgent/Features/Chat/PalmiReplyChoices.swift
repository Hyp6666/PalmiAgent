import SwiftUI

/// Both surfaces send the model's full message. Only the compact caption is drawn.
private struct ForkButtons: View {
    let fork: PalmiReplyFork
    let customReply: () -> Void
    let choose: (PalmiReplyFork.Choice) -> Void
    @Environment(\.colorScheme) private var scheme
    @ScaledMetric(relativeTo: .subheadline) private var scaledHeight: CGFloat = 44
    private var height: CGFloat { max(44, scaledHeight) }

    var body: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 8) {
                choices
                Button(action: customReply) {
                    Image("PalmiReplyKeyboard")
                        .resizable().scaledToFit()
                        .frame(width: height * 0.54)
                        .frame(width: height, height: height)
                        .glassEffect(.regular.interactive(), in: .circle)
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(PalmiL10n.tr("chat.quote.custom"))
            }
        }
    }

    @ViewBuilder private var choices: some View {
        button(fork.positive, affirmative: true)
        button(fork.alternative, affirmative: false)
    }

    private func button(_ choice: PalmiReplyFork.Choice, affirmative: Bool) -> some View {
        let ink = scheme == .dark ? Color.white : Color(red: 0.09, green: 0.14, blue: 0.19)
        let paper = scheme == .dark ? Color.black : Color.white
        return Button { choose(choice) } label: {
            Text(choice.label)
                .font(.subheadline.weight(.semibold))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .foregroundStyle(affirmative ? paper : .primary)
                .padding(.horizontal, 12)
                .frame(height: height)
                .glassEffect(affirmative ? .regular.tint(ink).interactive() : .regular.interactive(), in: .capsule)
                .frame(minHeight: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityHint(Text(verbatim: choice.message))
    }
}

struct PalmiAnswerForkCard: View {
    let fork: PalmiReplyFork
    let customReply: () -> Void
    let choose: (PalmiReplyFork.Choice) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(fork.question)
                .font(.body)
                .fixedSize(horizontal: false, vertical: true)
            ForkButtons(fork: fork, customReply: customReply, choose: choose)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .frame(maxWidth: 500, alignment: .leading)
        .background(.thinMaterial, in: .rect(cornerRadius: 18))
        .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(.primary.opacity(0.08)) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("chat.answer.choices")
    }
}
