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
                VStack(alignment: .leading, spacing: 20) {
                    Text(verbatim: request.quote.source)
                        .font(.body)
                        .textSelection(.enabled)
                        .padding(.leading, 12)
                        .overlay(alignment: .leading) { Rectangle().fill(.blue.opacity(0.45)).frame(width: 2) }
                    if !request.readOnly || !comment.isEmpty {
                        Divider()
                        VStack(alignment: .leading, spacing: 8) {
                            Text(PalmiL10n.tr("chat.quote.comment")).font(.subheadline).foregroundStyle(.secondary)
                            if request.readOnly {
                                Text(verbatim: comment).textSelection(.enabled)
                            } else {
                                TextField("", text: $comment, axis: .vertical)
                                    .accessibilityLabel(PalmiL10n.tr("chat.quote.comment"))
                                    .lineLimit(2...8)
                                    .focused($focused)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
            }
            .navigationTitle(PalmiComposerQuote.label(request.number))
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
            HStack(spacing: 6) {
                ForEach(Array(quotes.enumerated()), id: \.element.id) { index, quote in
                    HStack(spacing: 0) {
                        Button { open(quote, index + 1) } label: {
                            HStack(spacing: 5) {
                                Text(PalmiComposerQuote.label(index + 1))
                                    .font(.footnote.weight(.medium)).foregroundStyle(.blue)
                                Text(verbatim: quote.source)
                                    .font(.footnote).foregroundStyle(.secondary)
                                    .lineLimit(1).frame(maxWidth: 145, alignment: .leading)
                            }
                            .frame(minHeight: 44)
                            .contentShape(.rect)
                        }
                        if let remove {
                            Button { remove(quote.id) } label: {
                                Image(systemName: "xmark").font(.caption2.weight(.medium)).foregroundStyle(.secondary)
                                    .frame(width: 44, height: 44).contentShape(.rect)
                            }
                            .accessibilityLabel(PalmiL10n.tr("bionic.cancelQuote"))
                        }
                    }
                    .buttonStyle(.plain)

                }
            }
        }
        .defaultScrollAnchor(remove == nil ? .trailing : .leading, for: .alignment)
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        .fixedSize(horizontal: false, vertical: true)
    }
}
