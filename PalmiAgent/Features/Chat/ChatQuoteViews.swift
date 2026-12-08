import SwiftUI
import UIKit

struct ChatQuoteRequest: Identifiable {
    let quote: PalmiComposerQuote
    let selection: WorkspaceSelection
    let number: Int
    let displayedComment: String
    var readOnly = true
    var id: UUID { quote.id }
}

struct ChatQuoteInsertion: Equatable {
    let token = UUID()
    let quote: PalmiComposerQuote
    let placeAtStart: Bool
}

// MARK: - Read-only Quote Detail Sheet

struct ChatQuoteSheet: View {
    let request: ChatQuoteRequest
    @Environment(\.dismiss) private var dismiss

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

                    if !request.displayedComment.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(PalmiL10n.tr(request.quote.kind == .question ? "chat.quote.reply" : "chat.quote.comment"))
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.secondary)
                            Text(verbatim: request.displayedComment)
                                .font(.body)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(14)
                                .background(
                                    Color(uiColor: .secondarySystemFill),
                                    in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                                )
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
            }
            .navigationTitle(request.quote.displayLabel(number: request.number))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(PalmiL10n.tr("common.done")) { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - Inline Blue Quote Pill Attachment

enum PalmiQuotePillStyle {
    case composer
    case userBubble
}

final class PalmiQuoteTextAttachment: NSTextAttachment {
    let quote: PalmiComposerQuote

    init(
        quote: PalmiComposerQuote,
        style: PalmiQuotePillStyle,
        font: UIFont,
        traits: UITraitCollection,
        maxWidth: CGFloat = 216
    ) {
        self.quote = quote
        super.init(data: nil, ofType: nil)
        let rendered = Self.renderPillImage(
            quote: quote,
            style: style,
            font: font,
            traits: traits,
            maxWidth: maxWidth
        )
        self.image = rendered
        let yOffset = round((font.capHeight - rendered.size.height) / 2.0)
        self.bounds = CGRect(x: 0, y: yOffset, width: rendered.size.width, height: rendered.size.height)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private static func renderPillImage(
        quote: PalmiComposerQuote,
        style: PalmiQuotePillStyle,
        font: UIFont,
        traits: UITraitCollection,
        maxWidth: CGFloat
    ) -> UIImage {
        let isDark = traits.userInterfaceStyle == .dark
        let pillFont = UIFont.systemFont(ofSize: max(13, font.pointSize - 2), weight: .medium)
        let preview = quote.pillPreview

        let lightTraits = UITraitCollection { $0.userInterfaceStyle = .light }
        let blueOnWhite = UIColor.systemBlue.resolvedColor(with: lightTraits)

        let foregroundColor: UIColor
        let fillColor: UIColor
        let borderColor: UIColor
        switch style {
        case .composer:
            foregroundColor = blueOnWhite
            fillColor = .white
            borderColor = blueOnWhite.withAlphaComponent(isDark ? 0.35 : 0.26)
        case .userBubble:
            foregroundColor = blueOnWhite
            fillColor = .white
            borderColor = UIColor.white.withAlphaComponent(0.85)
        }

        let horizontalOuterMargin: CGFloat = 2
        let horizontalPadding: CGFloat = 8
        let iconSize: CGFloat = min(14, max(12, round(pillFont.pointSize * 0.92)))
        let iconTextSpacing: CGFloat = 4.5
        let pillHeight: CGFloat = max(23, ceil(pillFont.lineHeight) + 5)

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        let textAttributes: [NSAttributedString.Key: Any] = [
            .font: pillFont,
            .foregroundColor: foregroundColor,
            .paragraphStyle: paragraph
        ]
        let rawTextSize = (preview as NSString).size(withAttributes: textAttributes)
        let maxTextWidth = max(24, maxWidth - horizontalOuterMargin * 2 - horizontalPadding * 2 - iconSize - iconTextSpacing)
        let textWidth = min(ceil(rawTextSize.width), maxTextWidth)
        let textHeight = ceil(rawTextSize.height)

        let pillWidth = horizontalPadding * 2 + iconSize + iconTextSpacing + textWidth
        let canvasSize = CGSize(width: ceil(pillWidth + horizontalOuterMargin * 2), height: pillHeight)

        let format = UIGraphicsImageRendererFormat()
        format.scale = traits.displayScale > 0 ? traits.displayScale : 3
        format.opaque = false

        let renderer = UIGraphicsImageRenderer(size: canvasSize, format: format)
        return renderer.image { ctx in
            let pillRect = CGRect(
                x: horizontalOuterMargin,
                y: 0.5,
                width: pillWidth,
                height: pillHeight - 1
            )
            let cornerRadius = pillRect.height / 2.0
            let capsule = UIBezierPath(roundedRect: pillRect, cornerRadius: cornerRadius)

            fillColor.setFill()
            capsule.fill()

            borderColor.setStroke()
            capsule.lineWidth = 0.75
            capsule.stroke()

            let iconRect = CGRect(
                x: pillRect.minX + horizontalPadding,
                y: pillRect.midY - iconSize / 2.0,
                width: iconSize,
                height: iconSize
            )
            if let icon = UIImage(named: "PalmiQuoteBubble", in: .main, compatibleWith: traits)?
                .withRenderingMode(.alwaysTemplate) {
                foregroundColor.setFill()
                icon.withTintColor(foregroundColor, renderingMode: .alwaysOriginal).draw(in: iconRect)
            } else {
                drawFallbackChatIcon(in: iconRect, color: foregroundColor, context: ctx.cgContext)
            }

            let textRect = CGRect(
                x: iconRect.maxX + iconTextSpacing,
                y: pillRect.midY - textHeight / 2.0,
                width: textWidth,
                height: textHeight
            )
            (preview as NSString).draw(
                with: textRect,
                options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                attributes: textAttributes,
                context: nil
            )
        }
    }

    private static func drawFallbackChatIcon(in rect: CGRect, color: UIColor, context: CGContext) {
        context.saveGState()
        let bubbleRect = CGRect(x: rect.minX, y: rect.minY + rect.height * 0.08, width: rect.width, height: rect.height * 0.76)
        let path = UIBezierPath(roundedRect: bubbleRect, cornerRadius: bubbleRect.height * 0.45)
        color.setFill()
        path.fill()
        context.restoreGState()
    }
}

enum PalmiInlineQuoteAttributedBuilder {
    static func build(
        text: String,
        quotes: [PalmiComposerQuote],
        style: PalmiQuotePillStyle,
        textColor: UIColor,
        font: UIFont = .preferredFont(forTextStyle: .body),
        traits: UITraitCollection,
        includeLinks: Bool = false,
        maxPillWidth: CGFloat = 216
    ) -> NSAttributedString {
        let byID = Dictionary(uniqueKeysWithValues: quotes.map { ($0.id, $0) })
        let baseAttributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: textColor
        ]
        let result = NSMutableAttributedString()
        for segment in PalmiComposerQuote.parseInlineSegments(in: text) {
            switch segment {
            case .text(let chunk):
                result.append(NSAttributedString(string: chunk, attributes: baseAttributes))
            case .quote(let id):
                guard let quote = byID[id] else { continue }
                let attachment = PalmiQuoteTextAttachment(
                    quote: quote,
                    style: style,
                    font: font,
                    traits: traits,
                    maxWidth: maxPillWidth
                )
                let token = NSMutableAttributedString(attachment: attachment)
                var attrs: [NSAttributedString.Key: Any] = [.font: font]
                if includeLinks, let url = URL(string: quote.link) {
                    attrs[.link] = url
                }
                token.addAttributes(attrs, range: NSRange(location: 0, length: token.length))
                result.append(token)
            }
        }
        return result.copy() as! NSAttributedString
    }

    static func serialize(_ attributedText: NSAttributedString) -> (text: String, quoteIDs: [UUID]) {
        var result = ""
        var ids: [UUID] = []
        let nsString = attributedText.string as NSString
        var cursor = 0
        let length = attributedText.length
        while cursor < length {
            var effectiveRange = NSRange(location: 0, length: 0)
            let attachment = attributedText.attribute(.attachment, at: cursor, effectiveRange: &effectiveRange)
            if let quoteAttachment = attachment as? PalmiQuoteTextAttachment {
                for _ in 0..<effectiveRange.length {
                    result.append(quoteAttachment.quote.inlineToken)
                    ids.append(quoteAttachment.quote.id)
                }
            } else {
                result.append(nsString.substring(with: effectiveRange))
            }
            cursor = NSMaxRange(effectiveRange)
        }
        return (result, ids)
    }
}

// MARK: - Inline Quoted User Bubble Text View

struct PalmiInlineQuotedBubbleTextView: View {
    let text: String
    let quotes: [PalmiComposerQuote]
    let onTapQuote: (PalmiComposerQuote) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale

    private var traits: UITraitCollection {
        UITraitCollection { mutable in
            mutable.userInterfaceStyle = colorScheme == .dark ? .dark : .light
            mutable.displayScale = displayScale
        }
    }

    var body: some View {
        let attributed = PalmiInlineQuoteAttributedBuilder.build(
            text: text,
            quotes: quotes,
            style: .userBubble,
            textColor: .white,
            font: .preferredFont(forTextStyle: .body),
            traits: traits,
            includeLinks: true,
            maxPillWidth: 210
        )
        SelectableAttributedTextView(
            attributedText: attributed,
            tintColor: .white,
            widthBehavior: .fitContent
        ) { interaction in
            guard interaction.url.scheme?.lowercased() == "palmi-quote",
                  interaction.url.host == "ref",
                  let id = UUID(uuidString: interaction.url.lastPathComponent),
                  let quote = quotes.first(where: { $0.id == id }) else { return }
            onTapQuote(quote)
        }
    }
}

// MARK: - Inline Quote Composer TextView

struct PalmiQuoteComposerTextView: View {
    @Binding var text: String
    @Binding var pendingQuotes: [PalmiComposerQuote]
    @Binding var isFocused: Bool
    @Binding var pendingInsertion: ChatQuoteInsertion?
    let placeholder: String
    let onTapQuote: (PalmiComposerQuote) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        ZStack(alignment: .topLeading) {
            if text.isEmpty {
                Text(placeholder)
                    .font(.body)
                    .foregroundStyle(Color(uiColor: .placeholderText))
                    .padding(.horizontal, 4)
                    .padding(.top, 2)
                    .allowsHitTesting(false)
            }
            PalmiQuoteComposerTextViewRepresentable(
                text: $text,
                pendingQuotes: $pendingQuotes,
                isFocused: $isFocused,
                pendingInsertion: $pendingInsertion,
                colorScheme: colorScheme,
                displayScale: displayScale,
                onTapQuote: onTapQuote
            )
            .padding(.horizontal, 4)
            .padding(.top, 2)
        }
        .frame(minHeight: 28, alignment: .top)
        .onReceive(NotificationCenter.default.publisher(for: PalmiInputFocus.dismiss)) { _ in
            isFocused = false
        }
    }
}

private struct PalmiQuoteComposerTextViewRepresentable: UIViewRepresentable {
    @Binding var text: String
    @Binding var pendingQuotes: [PalmiComposerQuote]
    @Binding var isFocused: Bool
    @Binding var pendingInsertion: ChatQuoteInsertion?
    let colorScheme: ColorScheme
    let displayScale: CGFloat
    let onTapQuote: (PalmiComposerQuote) -> Void

    private static let maxLines = 6

    private var traits: UITraitCollection {
        UITraitCollection { mutable in
            mutable.userInterfaceStyle = colorScheme == .dark ? .dark : .light
            mutable.displayScale = displayScale
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> UITextView {
        let textView = UITextView()
        textView.delegate = context.coordinator
        textView.backgroundColor = .clear
        textView.font = .preferredFont(forTextStyle: .body)
        textView.textColor = .label
        textView.adjustsFontForContentSizeCategory = true
        textView.textContainerInset = .zero
        textView.textContainer.lineFragmentPadding = 0
        textView.isScrollEnabled = false
        textView.showsVerticalScrollIndicator = false
        textView.keyboardDismissMode = .interactive
        textView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleAttachmentTap(_:)))
        tap.cancelsTouchesInView = true
        tap.delegate = context.coordinator
        textView.addGestureRecognizer(tap)

        context.coordinator.applyExternalText(text, quotes: pendingQuotes, traits: traits, to: textView)
        return textView
    }

    func updateUIView(_ uiView: UITextView, context: Context) {
        context.coordinator.parent = self
        let currentTraits = traits

        // Handle pending quote insertion first so cursor position is preserved.
        if let insertion = pendingInsertion, insertion.token != context.coordinator.lastHandledInsertionToken {
            context.coordinator.lastHandledInsertionToken = insertion.token
            context.coordinator.insertQuote(insertion, traits: currentTraits, into: uiView)
            DispatchQueue.main.async {
                if self.pendingInsertion?.token == insertion.token {
                    self.pendingInsertion = nil
                }
            }
        } else if !context.coordinator.isUpdatingFromUserEdit, uiView.markedTextRange == nil {
            let needsThemeRefresh = context.coordinator.lastRenderedColorScheme != colorScheme
            let serialized = PalmiInlineQuoteAttributedBuilder.serialize(uiView.attributedText ?? NSAttributedString()).text
            if serialized != text || needsThemeRefresh {
                context.coordinator.applyExternalText(text, quotes: pendingQuotes, traits: currentTraits, to: uiView)
            }
        }

        // Sync focus state.
        if isFocused && !uiView.isFirstResponder {
            DispatchQueue.main.async {
                if self.isFocused && !uiView.isFirstResponder {
                    uiView.becomeFirstResponder()
                }
            }
        } else if !isFocused && uiView.isFirstResponder {
            DispatchQueue.main.async {
                if !self.isFocused && uiView.isFirstResponder {
                    uiView.resignFirstResponder()
                }
            }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        let width = max(1, proposal.width ?? uiView.bounds.width)
        let font = uiView.font ?? .preferredFont(forTextStyle: .body)
        let minHeight: CGFloat = max(28, ceil(font.lineHeight) + 4)
        let maxHeight: CGFloat = ceil(font.lineHeight * CGFloat(Self.maxLines)) + 8
        let fitted = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        let clampedHeight = min(maxHeight, max(minHeight, ceil(fitted.height)))
        let shouldScroll = ceil(fitted.height) > maxHeight + 1
        if uiView.isScrollEnabled != shouldScroll {
            uiView.isScrollEnabled = shouldScroll
        }
        return CGSize(width: width, height: clampedHeight)
    }

    final class Coordinator: NSObject, UITextViewDelegate, UIGestureRecognizerDelegate {
        var parent: PalmiQuoteComposerTextViewRepresentable
        var isUpdatingFromUserEdit = false
        var lastHandledInsertionToken: UUID?
        var lastRenderedColorScheme: ColorScheme?

        init(parent: PalmiQuoteComposerTextViewRepresentable) {
            self.parent = parent
        }

        private var baseTypingAttributes: [NSAttributedString.Key: Any] {
            [
                .font: UIFont.preferredFont(forTextStyle: .body),
                .foregroundColor: UIColor.label
            ]
        }

        func applyExternalText(
            _ text: String,
            quotes: [PalmiComposerQuote],
            traits: UITraitCollection,
            to textView: UITextView
        ) {
            let previousSelection = textView.selectedRange
            let built = PalmiInlineQuoteAttributedBuilder.build(
                text: text,
                quotes: quotes,
                style: .composer,
                textColor: .label,
                font: .preferredFont(forTextStyle: .body),
                traits: traits,
                includeLinks: false
            )
            textView.attributedText = built
            textView.typingAttributes = baseTypingAttributes
            lastRenderedColorScheme = parent.colorScheme

            let maxLocation = built.length
            let safeLocation = min(previousSelection.location, maxLocation)
            let safeLength = min(previousSelection.length, maxLocation - safeLocation)
            textView.selectedRange = NSRange(location: safeLocation, length: safeLength)
            textView.invalidateIntrinsicContentSize()
        }

        func insertQuote(_ insertion: ChatQuoteInsertion, traits: UITraitCollection, into textView: UITextView) {
            let quote = insertion.quote
            let mutable = NSMutableAttributedString(attributedString: textView.attributedText ?? NSAttributedString())

            // For follow-up questions: if the exact same question is already present, just focus after it;
            // if a different follow-up question is present, replace it cleanly.
            if quote.kind == .question {
                if let existingRange = rangeOfQuestionAttachment(in: mutable, matchingSource: quote.source) {
                    let cursor = min(mutable.length, NSMaxRange(existingRange) + (hasTrailingSpace(in: mutable, after: existingRange) ? 1 : 0))
                    textView.selectedRange = NSRange(location: cursor, length: 0)
                    textView.typingAttributes = baseTypingAttributes
                    if !textView.isFirstResponder { textView.becomeFirstResponder() }
                    return
                }
                removeAllQuestionAttachments(in: mutable)
            }

            let attachment = PalmiQuoteTextAttachment(
                quote: quote,
                style: .composer,
                font: .preferredFont(forTextStyle: .body),
                traits: traits
            )
            let pill = NSMutableAttributedString(attachment: attachment)
            pill.addAttribute(.font, value: UIFont.preferredFont(forTextStyle: .body), range: NSRange(location: 0, length: pill.length))

            let insertLocation: Int
            if insertion.placeAtStart {
                insertLocation = 0
            } else if textView.isFirstResponder {
                let sel = textView.selectedRange
                if sel.length > 0, NSMaxRange(sel) <= mutable.length {
                    mutable.deleteCharacters(in: sel)
                }
                insertLocation = min(sel.location, mutable.length)
            } else {
                insertLocation = mutable.length
            }

            let chunk = NSMutableAttributedString()
            if insertLocation > 0 {
                let prevChar = (mutable.string as NSString).substring(with: NSRange(location: insertLocation - 1, length: 1))
                if !prevChar.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && prevChar != "\u{FFFC}" {
                    chunk.append(NSAttributedString(string: " ", attributes: baseTypingAttributes))
                }
            }
            chunk.append(pill)
            let needsTrailingSpace: Bool = {
                if insertLocation >= mutable.length { return true }
                let nextChar = (mutable.string as NSString).substring(with: NSRange(location: insertLocation, length: 1))
                return !nextChar.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }()
            if needsTrailingSpace {
                chunk.append(NSAttributedString(string: " ", attributes: baseTypingAttributes))
            }

            mutable.insert(chunk, at: insertLocation)
            textView.attributedText = mutable
            textView.typingAttributes = baseTypingAttributes
            textView.selectedRange = NSRange(location: insertLocation + chunk.length, length: 0)
            lastRenderedColorScheme = parent.colorScheme
            textView.invalidateIntrinsicContentSize()

            syncToBindings(from: textView, addedQuote: quote)
            if !textView.isFirstResponder {
                textView.becomeFirstResponder()
            }
        }

        private func rangeOfQuestionAttachment(in text: NSAttributedString, matchingSource source: String) -> NSRange? {
            var found: NSRange?
            text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length)) { value, range, stop in
                if let att = value as? PalmiQuoteTextAttachment,
                   att.quote.kind == .question,
                   att.quote.source == source {
                    found = range
                    stop.pointee = true
                }
            }
            return found
        }

        private func hasTrailingSpace(in text: NSAttributedString, after range: NSRange) -> Bool {
            let next = NSMaxRange(range)
            guard next < text.length else { return false }
            return (text.string as NSString).substring(with: NSRange(location: next, length: 1)) == " "
        }

        private func removeAllQuestionAttachments(in mutable: NSMutableAttributedString) {
            var ranges: [NSRange] = []
            mutable.enumerateAttribute(.attachment, in: NSRange(location: 0, length: mutable.length)) { value, range, _ in
                if let att = value as? PalmiQuoteTextAttachment, att.quote.kind == .question {
                    ranges.append(range)
                }
            }
            for range in ranges.reversed() {
                var deleteRange = range
                if hasTrailingSpace(in: mutable, after: range) {
                    deleteRange.length += 1
                }
                mutable.deleteCharacters(in: deleteRange)
            }
        }

        private func syncToBindings(from textView: UITextView, addedQuote: PalmiComposerQuote? = nil) {
            let (serialized, presentIDs) = PalmiInlineQuoteAttributedBuilder.serialize(textView.attributedText ?? NSAttributedString())
            let presentSet = Set(presentIDs)

            var updatedQuotes = parent.pendingQuotes
            if let addedQuote, !updatedQuotes.contains(where: { $0.id == addedQuote.id }) {
                if addedQuote.kind == .question {
                    updatedQuotes.removeAll { $0.kind == .question }
                }
                updatedQuotes.append(addedQuote)
            }
            updatedQuotes.removeAll { !presentSet.contains($0.id) }

            isUpdatingFromUserEdit = true
            if parent.pendingQuotes != updatedQuotes {
                parent.pendingQuotes = updatedQuotes
            }
            if parent.text != serialized {
                parent.text = serialized
            }
            isUpdatingFromUserEdit = false
        }

        func textViewDidBeginEditing(_ textView: UITextView) {
            textView.typingAttributes = baseTypingAttributes
            if !parent.isFocused {
                DispatchQueue.main.async {
                    self.parent.isFocused = true
                }
            }
        }

        func textViewDidEndEditing(_ textView: UITextView) {
            if parent.isFocused {
                DispatchQueue.main.async {
                    self.parent.isFocused = false
                }
            }
        }

        func textViewDidChange(_ textView: UITextView) {
            textView.typingAttributes = baseTypingAttributes
            guard textView.markedTextRange == nil else { return }
            syncToBindings(from: textView)
            textView.invalidateIntrinsicContentSize()
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let tap = gestureRecognizer as? UITapGestureRecognizer,
                  let textView = tap.view as? UITextView else { return false }
            return quoteAttachment(at: tap.location(in: textView), in: textView) != nil
        }

        @objc func handleAttachmentTap(_ recognizer: UITapGestureRecognizer) {
            guard recognizer.state == .ended,
                  let textView = recognizer.view as? UITextView,
                  let quote = quoteAttachment(at: recognizer.location(in: textView), in: textView) else { return }
            parent.onTapQuote(quote)
        }

        private func quoteAttachment(at point: CGPoint, in textView: UITextView) -> PalmiComposerQuote? {
            let containerPoint = CGPoint(
                x: point.x - textView.textContainerInset.left + textView.contentOffset.x,
                y: point.y - textView.textContainerInset.top + textView.contentOffset.y
            )
            textView.layoutManager.ensureLayout(for: textView.textContainer)
            var fraction: CGFloat = 0
            let glyphIndex = textView.layoutManager.glyphIndex(
                for: containerPoint,
                in: textView.textContainer,
                fractionOfDistanceThroughGlyph: &fraction
            )
            guard glyphIndex < textView.layoutManager.numberOfGlyphs else { return nil }
            let glyphRect = textView.layoutManager.boundingRect(
                forGlyphRange: NSRange(location: glyphIndex, length: 1),
                in: textView.textContainer
            )
            guard glyphRect.insetBy(dx: -3, dy: -4).contains(containerPoint) else { return nil }
            let charIndex = textView.layoutManager.characterIndexForGlyph(at: glyphIndex)
            guard let attributed = textView.attributedText, charIndex < attributed.length else { return nil }
            let attachment = attributed.attribute(.attachment, at: charIndex, effectiveRange: nil) as? PalmiQuoteTextAttachment
            return attachment?.quote
        }
    }
}
