import SwiftUI

/// Both surfaces send the model's full message. Only the compact caption is drawn.
struct PalmiReplyForkButtons: View {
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
            PalmiReplyForkButtons(fork: fork, customReply: customReply, choose: choose)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .frame(maxWidth: 500, alignment: .leading)
        .background(.thinMaterial, in: .rect(cornerRadius: 18))
        .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(.primary.opacity(0.08)) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("chat.answer.choices")
    }
}

/// Framed recommendation card shown to the right of the left-shifted top Palmi.
struct PalmiCompactForkCard: View {
    let fork: PalmiReplyFork
    let customReply: () -> Void
    let choose: (PalmiReplyFork.Choice) -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(fork.question)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    compactButton(fork.positive, affirmative: true, fullWidth: false)
                    compactButton(fork.alternative, affirmative: false, fullWidth: false)
                    keyboardButton
                }

                VStack(alignment: .leading, spacing: 6) {
                    compactButton(fork.positive, affirmative: true, fullWidth: true)
                    HStack(spacing: 6) {
                        compactButton(fork.alternative, affirmative: false, fullWidth: true)
                        keyboardButton
                    }
                }
            }
        }
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .glassEffect(.regular, in: .rect(cornerRadius: 20))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(.primary.opacity(0.08), lineWidth: 0.5)
        }
        .shadow(color: .black.opacity(0.08), radius: 12, y: 4)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("chat.top.answer.choices")
    }

    private var keyboardButton: some View {
        Button(action: customReply) {
            Image("PalmiReplyKeyboard")
                .resizable()
                .scaledToFit()
                .frame(width: 19, height: 19)
                .frame(width: 36, height: 36)
                .glassEffect(.regular.interactive(), in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(PalmiL10n.tr("chat.quote.custom"))
    }

    private func compactButton(_ choice: PalmiReplyFork.Choice, affirmative: Bool, fullWidth: Bool) -> some View {
        let ink = scheme == .dark ? Color.white : Color(red: 0.09, green: 0.14, blue: 0.19)
        let paper = scheme == .dark ? Color.black : Color.white
        return Button { choose(choice) } label: {
            Text(choice.label)
                .font(.footnote.weight(.semibold))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .foregroundStyle(affirmative ? paper : .primary)
                .padding(.horizontal, 10)
                .frame(maxWidth: fullWidth ? .infinity : nil)
                .frame(height: 36)
                .glassEffect(affirmative ? .regular.tint(ink).interactive() : .regular.interactive(), in: .capsule)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityHint(Text(verbatim: choice.message))
    }
}
