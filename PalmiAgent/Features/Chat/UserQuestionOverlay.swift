import SwiftUI
import UIKit

/// A scene-local, nonmodal window. Only the panel's rectangle intercepts touches;
/// the rest of the app remains interactive, including a presented browser or sheet.
@MainActor
final class UserQuestionOverlay {
    private weak var service: UserQuestionService?
    private var window: QuestionWindow?

    init(service: UserQuestionService) { self.service = service }

    var isVisible: Bool {
        guard let window else { return false }
        return !window.isHidden && window.windowScene?.activationState == .foregroundActive
            && window.interactiveView?.window === window
    }

    func show() {
        guard let mainWindow = PresentationWindow.main(), let scene = mainWindow.windowScene, let service else { return }
        if window?.windowScene !== scene {
            hide()
            let panelWindow = QuestionWindow(windowScene: scene)
            panelWindow.mainWindow = mainWindow
            // Above app content, below system alerts/keyboard. Not a modal presenter.
            panelWindow.windowLevel = UIWindow.Level(rawValue: UIWindow.Level.normal.rawValue + 1)
            panelWindow.backgroundColor = .clear
            let host = UIHostingController(rootView: UserQuestionFloatingView(service: service))
            host.view.backgroundColor = .clear
            panelWindow.rootViewController = host
            window = panelWindow
        }
        // Do not steal keyboard focus from the chat just because a question arrived.
        window?.isHidden = false
    }

    func beginEditing() {
        window?.mainWindow?.endEditing(true)
        window?.makeKey()
    }

    func endEditing() { window?.returnKeyboardFocus() }

    func hide() {
        endEditing()
        window?.isHidden = true
        window?.rootViewController = nil
        window = nil
    }
}

@MainActor
private final class QuestionWindow: UIWindow {
    weak var interactiveView: UIView?
    weak var mainWindow: UIWindow?

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard let region = interactiveView, region.window === self,
              region.bounds.contains(region.convert(point, from: self)) else {
            if event?.type == .touches, isKeyWindow { returnKeyboardFocus() }
            return nil
        }
        return super.hitTest(point, with: event)
    }

    func returnKeyboardFocus() {
        endEditing(true)
        if isKeyWindow { mainWindow?.makeKey() }
    }
}

/// Register an actual laid-out view, so touch routing never depends on stale geometry state.
private struct QuestionHitRegion: UIViewRepresentable {
    func makeUIView(context: Context) -> Region { Region() }
    func updateUIView(_ uiView: Region, context: Context) { }

    final class Region: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            (window as? QuestionWindow)?.interactiveView = self
        }
    }
}

private struct UserQuestionFloatingView: View {
    let service: UserQuestionService
    @State private var isEditingCustomAnswer = false
    @State private var collapseDragOffset: CGFloat = 0

    private var session: UserQuestionSession { service.session }

    var body: some View {
        GeometryReader { geometry in
            if let prompt = session.prompt {
                let container = geometry.size
                let expanded = session.isExpanded
                let bottomInset = isEditingCustomAnswer ? 8 : max(12, service.activeBottomClearance + 8)
                let width = min(400, max(0, container.width - 24))
                let maxHeight = min(420, max(160, container.height - bottomInset - 24))

                Group {
                    if expanded {
                        UserQuestionPanel(
                            service: service,
                            prompt: prompt,
                            maxExpandedHeight: maxHeight,
                            isEditingCustomAnswer: $isEditingCustomAnswer,
                            headerDragGesture: collapseGesture(promptID: prompt.id)
                        )
                        .id(prompt.id)
                        .frame(width: width)
                        .offset(y: collapseDragOffset)
                        .transition(.scale(scale: 0.94, anchor: .bottom).combined(with: .opacity))
                    } else {
                        collapsedPill(prompt: prompt)
                            .transition(.scale(scale: 0.9, anchor: .bottomTrailing).combined(with: .opacity))
                    }
                }
                .background(QuestionHitRegion())
                .padding(.trailing, expanded ? 0 : 14)
                .padding(.bottom, bottomInset)
                .frame(
                    maxWidth: .infinity,
                    maxHeight: .infinity,
                    alignment: expanded ? .bottom : .bottomTrailing
                )
                .animation(.spring(response: 0.30, dampingFraction: 0.88), value: expanded)
                .animation(.spring(response: 0.28, dampingFraction: 0.9), value: bottomInset)
                .onChange(of: prompt.id) { _, _ in
                    isEditingCustomAnswer = false
                    collapseDragOffset = 0
                }
            }
        }
    }

    private func collapsedPill(prompt: UserQuestionSession.Prompt) -> some View {
        Button {
            service.setExpanded(true, promptID: prompt.id)
        } label: {
            HStack(spacing: 8) {
                UserQuestionCountdownRing(
                    remaining: session.countdownRemainingSeconds,
                    isRunning: session.isCountdownRunning
                )
                Text(PalmiL10n.tr("askUser.pending"))
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                if session.pendingCount > 1 {
                    Text("\(session.pendingCount)")
                        .font(.caption.bold())
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.accentColor.opacity(0.15), in: Capsule())
                        .foregroundStyle(Color.accentColor)
                }
                Image(systemName: "chevron.up")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .glassEffect(.regular.interactive(), in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(PalmiL10n.tr("askUser.expand"))
        .accessibilityValue(PalmiL10n.tr("askUser.pendingCount", session.pendingCount))
        .accessibilityIdentifier("ask-user-toggle")
    }

    private func collapseGesture(promptID: UUID) -> some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .global)
            .onChanged { value in
                collapseDragOffset = max(0, value.translation.height * 0.65)
            }
            .onEnded { value in
                if value.translation.height > 36 {
                    isEditingCustomAnswer = false
                    service.setExpanded(false, promptID: promptID)
                }
                withAnimation(.spring(response: 0.25, dampingFraction: 0.9)) {
                    collapseDragOffset = 0
                }
            }
    }
}

private struct UserQuestionPanel<Collapse: Gesture>: View {
    let service: UserQuestionService
    let prompt: UserQuestionSession.Prompt
    let maxExpandedHeight: CGFloat
    @Binding var isEditingCustomAnswer: Bool
    let headerDragGesture: Collapse
    @FocusState private var isEditing: Bool
    @State private var contentHeight: CGFloat = 0
    @Environment(\.colorScheme) private var colorScheme

    private var session: UserQuestionSession { service.session }
    private var draft: Binding<String> {
        Binding(get: { session.draft }, set: { session.setDraft($0, promptID: prompt.id) })
    }

    private var showsReturnToConversation: Bool {
        session.isExpanded && prompt.source != nil && prompt.source != service.activeSelection
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.highPriorityGesture(headerDragGesture)
            if session.isExpanded {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(prompt.question)
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(.primary)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.bottom, 2)

                            GlassEffectContainer(spacing: 8) {
                                VStack(spacing: 8) {
                                    ForEach(Array(prompt.options.enumerated()), id: \.offset) { index, option in
                                        optionButton(option, index: index)
                                    }
                                }
                            }

                            answerField.id("answer")
                        }
                        .padding(.horizontal, 14)
                        .padding(.top, 2)
                        .padding(.bottom, 14)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                            if abs(contentHeight - height) > 0.5 { contentHeight = height }
                        }
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .scrollDismissesKeyboard(.interactively)
                    // 内容多高就多高，超过上限才滚动。
                    .frame(height: min(max(contentHeight, 120), max(120, maxExpandedHeight - 54)))
                    .onChange(of: isEditing) { _, editing in
                        isEditingCustomAnswer = editing
                        if editing {
                            service.beginEditing(promptID: prompt.id)
                            withAnimation { proxy.scrollTo("answer", anchor: .bottom) }
                        }
                    }
                }
            }
        }
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .glassEffect(.regular, in: .rect(cornerRadius: 26))
        .overlay {
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.08), lineWidth: 0.5)
        }
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.36 : 0.12), radius: 18, y: 6)
        .accessibilityIdentifier("ask-user-panel")
        .onDisappear { isEditingCustomAnswer = false }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text(PalmiL10n.tr("askUser.pending"))
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            if session.pendingCount > 1 {
                Text("\(session.pendingCount)")
                    .font(.caption.bold())
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Color.accentColor.opacity(0.15), in: Capsule())
                    .foregroundStyle(Color.accentColor)
            }

            Spacer(minLength: 4)

            if let remaining = session.countdownRemainingSeconds {
                UserQuestionCountdownPill(
                    remaining: remaining,
                    isRunning: session.isCountdownRunning
                )
            }

            if showsReturnToConversation {
                Button {
                    isEditing = false
                    isEditingCustomAnswer = false
                    service.returnToConversation(promptID: prompt.id)
                } label: {
                    Label(PalmiL10n.tr("askUser.returnToConversation"), systemImage: "arrow.uturn.backward")
                        .font(.caption.weight(.semibold))
                        .labelStyle(.titleAndIcon)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(Color.accentColor.opacity(0.12), in: Capsule())
                        .foregroundStyle(Color.accentColor)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("ask-user-return")
            }

            Button {
                isEditing = false
                isEditingCustomAnswer = false
                service.setExpanded(!session.isExpanded, promptID: prompt.id)
            } label: {
                Image(systemName: session.isExpanded ? "chevron.down" : "chevron.up")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .background(Color.primary.opacity(0.06), in: .circle)
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(PalmiL10n.tr(session.isExpanded ? "askUser.collapse" : "askUser.expand"))
            .accessibilityValue(PalmiL10n.tr("askUser.pendingCount", session.pendingCount))
            .accessibilityIdentifier("ask-user-toggle")
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .contentShape(Rectangle())
    }

    private func optionButton(_ option: String, index: Int) -> some View {
        let isDefault = index == 0
        let ink = colorScheme == .dark ? Color.white : Color(red: 0.09, green: 0.14, blue: 0.19)
        let paper = colorScheme == .dark ? Color.black : Color.white
        return Button { session.submit(option, promptID: prompt.id) } label: {
            Text(option)
                .font(.subheadline.weight(.semibold))
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .foregroundStyle(isDefault ? paper : .primary)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .glassEffect(
                    isDefault ? .regular.tint(ink).interactive() : .regular.interactive(),
                    in: .rect(cornerRadius: 16)
                )
                .contentShape(.rect(cornerRadius: 16))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("ask-user-option-\(index)")
    }

    private var answerField: some View {
        let canSend = !session.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let ink = colorScheme == .dark ? Color.white : Color(red: 0.09, green: 0.14, blue: 0.19)
        let paper = colorScheme == .dark ? Color.black : Color.white
        return HStack(alignment: .bottom, spacing: 8) {
            TextField(PalmiL10n.tr("askUser.placeholder"), text: draft, axis: .vertical)
                .font(.subheadline)
                .lineLimit(1...4)
                .focused($isEditing)
                .submitLabel(.send)
                .onSubmit { session.submit(session.draft, promptID: prompt.id) }
                .padding(.vertical, 7)
                .padding(.leading, 8)
                .accessibilityIdentifier("ask-user-draft")

            Button { session.submit(session.draft, promptID: prompt.id) } label: {
                Image(systemName: "arrow.up")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(canSend ? paper : Color.secondary.opacity(0.6))
                    .frame(width: 32, height: 32)
                    .background(
                        canSend ? ink : Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.08),
                        in: .circle
                    )
            }
            .buttonStyle(.plain)
            .disabled(!canSend)
            .accessibilityLabel(PalmiL10n.tr("askUser.send"))
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .background(
            Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.055),
            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
        }
        .padding(.top, 2)
    }
}

private struct UserQuestionCountdownPill: View {
    let remaining: Int
    let isRunning: Bool

    var body: some View {
        HStack(spacing: 5) {
            ZStack {
                Circle()
                    .stroke(Color.secondary.opacity(0.22), lineWidth: 2)
                Circle()
                    .trim(from: 0, to: CGFloat(remaining) / CGFloat(UserQuestionCountdown.duration))
                    .stroke(
                        Color.accentColor.opacity(isRunning ? 1 : 0.45),
                        style: StrokeStyle(lineWidth: 2, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                    .animation(.linear(duration: 0.25), value: remaining)
            }
            .frame(width: 14, height: 14)

            Text("\(remaining)s")
                .font(.caption.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(isRunning ? .primary : .secondary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Color.primary.opacity(0.06), in: Capsule())
        .opacity(isRunning ? 1 : 0.72)
        .accessibilityHidden(true)
    }
}

/// 倒计时圆环：真正在走时每秒闪一下；暂停等待时静止，以此表达时间是否在流动。
private struct UserQuestionCountdownRing: View {
    let remaining: Int?
    let isRunning: Bool
    @State private var flash = false

    var body: some View {
        ZStack {
            Circle().stroke(Color.secondary.opacity(0.22), lineWidth: 3)
            if let remaining {
                Circle()
                    .trim(from: 0, to: CGFloat(remaining) / CGFloat(UserQuestionCountdown.duration))
                    .stroke(Color.accentColor.opacity(isRunning ? 1 : 0.45),
                            style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.linear(duration: 0.25), value: remaining)
                Text("\(remaining)")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(isRunning ? Color.primary : Color.secondary)
            } else {
                Image(systemName: "questionmark").font(.caption.weight(.semibold))
            }
        }
        .frame(width: 30, height: 30)
        .scaleEffect(flash ? 1.12 : 1)
        .opacity(flash ? 0.55 : 1)
        .onChange(of: remaining) { _, _ in
            guard isRunning else { return }
            flash = true
            withAnimation(.easeOut(duration: 0.6)) { flash = false }
        }
        .accessibilityHidden(true)
    }
}
