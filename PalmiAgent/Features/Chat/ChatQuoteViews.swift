import SwiftUI

struct ChatQuoteRequest: Identifiable {
    let quote: PalmiComposerQuote
    let selection: WorkspaceSelection
    let number: Int
    let displayedComment: String
    var readOnly = false
    var id: UUID { quote.id }
}

struct ChatQuoteSheet: View {
    let request: ChatQuoteRequest
    let save: (PalmiComposerQuote) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var comment: String
    @FocusState private var focused: Bool

    init(request: ChatQuoteRequest, save: @escaping (PalmiComposerQuote) -> Void) {
        self.request = request
        self.save = save
        _comment = State(initialValue: request.displayedComment)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(verbatim: request.quote.source)
                        .font(.body)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, 12)
                        .overlay(alignment: .leading) {
                            Capsule()
                                .fill(Color.accentColor.opacity(0.65))
                                .frame(width: 3)
                        }
                        .padding(14)
                        .background(
                            Color(uiColor: .secondarySystemFill),
                            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                        )

                    if !request.readOnly || !comment.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(PalmiL10n.tr(request.quote.kind == .question ? "chat.quote.reply" : "chat.quote.comment"))
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.secondary)
                            if request.readOnly {
                                Text(verbatim: comment)
                                    .font(.body)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(14)
                                    .background(
                                        Color(uiColor: .secondarySystemFill),
                                        in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    )
                            } else {
                                TextField("", text: $comment, axis: .vertical)
                                    .font(.body)
                                    .accessibilityLabel(
                                        PalmiL10n.tr(request.quote.kind == .question ? "chat.quote.reply" : "chat.quote.comment")
                                    )
                                    .lineLimit(2...8)
                                    .focused($focused)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 12)
                                    .background(
                                        Color(uiColor: .secondarySystemFill),
                                        in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    )
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
            }
            .navigationTitle(request.quote.displayLabel(number: request.number))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !request.readOnly {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(PalmiL10n.tr("common.cancel")) { dismiss() }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(PalmiL10n.tr("common.done")) {
                        if !request.readOnly {
                            var quote = request.quote
                            quote.comment = comment.trimmingCharacters(in: .whitespacesAndNewlines)
                            save(quote)
                        }
                        dismiss()
                    }
                    .disabled(!request.readOnly && comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear { focused = !request.readOnly }
        }
        .presentationDetents([.medium, .large])
    }
}

struct ChatQuoteStrip: View {
    let quotes: [PalmiComposerQuote]
    let open: (PalmiComposerQuote, Int) -> Void
    var remove: ((UUID) -> Void)? = nil

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(quotes) { quote in
                    let number = PalmiComposerQuote.displayNumber(for: quote, in: quotes)
                    let badge = quote.displayLabel(number: number)
                    chip(for: quote, number: number, badge: badge)
                }
            }
            .padding(.vertical, 2)
        }
        .defaultScrollAnchor(remove == nil ? .trailing : .leading, for: .alignment)
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func chip(for quote: PalmiComposerQuote, number: Int, badge: String) -> some View {
        let content = HStack(spacing: 2) {
            Button { open(quote, number) } label: {
                HStack(spacing: 6) {
                    Text(badge)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(quote.kind == .question ? Color.primary : Color.accentColor)
                    Text(verbatim: quote.source)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .frame(maxWidth: 160, alignment: .leading)
                }
                .frame(minHeight: 30)
                .contentShape(.capsule)
            }
            .buttonStyle(.plain)

            if let remove {
                Button { remove(quote.id) } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                        .background(Color.primary.opacity(0.08), in: .circle)
                        .frame(width: 32, height: 34)
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(PalmiL10n.tr("bionic.cancelQuote"))
            }
        }

        if remove != nil {
            content
                .padding(.leading, 12)
                .padding(.trailing, 4)
                .frame(height: 34)
                .glassEffect(.regular.interactive(), in: .capsule)
        } else {
            content
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(Color.primary.opacity(0.055), in: .capsule)
                .overlay {
                    Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                }
        }
    }
}
