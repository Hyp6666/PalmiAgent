import SwiftUI

/// Slot zero is Off. The remaining slots follow the model's existing effort menu order.
struct PalmiThinkingSelection {
    static let levels = ModelReasoningStrengthLevel.allCases
    let index: Int
    var count: Int { Self.levels.count + 1 }
    var title: String { index == 0 ? PalmiL10n.tr("chat.thinking.off") : Self.levels[index - 1].title }

    init(enabled: Bool?, effort: String?) {
        let value = ModelNativeReasoningPreferenceStore.supportedEffort(effort ?? LLMReasoningEffort.high.rawValue)
        index = enabled == false ? 0 : Self.levels.firstIndex { $0.effort == value }.map { $0 + 1 } ?? 0
    }
}

/// Only the button label and the adjustable row observe these per-model defaults.
struct PalmiThinkingPreferenceView<Content: View>: View {
    @AppStorage private var enabled: Bool?
    @AppStorage private var effort: String?
    let content: (PalmiThinkingSelection, @escaping (Int) -> Void) -> Content

    init(provider: APIProviderID, profile: UUID, model: String,
         @ViewBuilder content: @escaping (PalmiThinkingSelection, @escaping (Int) -> Void) -> Content) {
        typealias Preferences = ModelNativeReasoningPreferenceStore
        _enabled = AppStorage(Preferences.enabledKey(providerID: provider, profileID: profile, modelID: model), store: .standard)
        _effort = AppStorage(Preferences.effortKey(providerID: provider, profileID: profile, modelID: model), store: .standard)
        self.content = content
    }

    var body: some View {
        content(PalmiThinkingSelection(enabled: enabled, effort: effort), select)
    }

    private func select(_ index: Int) {
        let current = PalmiThinkingSelection(enabled: enabled, effort: effort)
        guard (0..<current.count).contains(index), index != current.index else { return }
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            if index == 0 {
                enabled = false
            } else {
                if enabled != true { enabled = true }
                let value = PalmiThinkingSelection.levels[index - 1].effort.rawValue
                if effort != value { effort = value }
            }
        }
    }
}

/// Custom multi-detent capsule slider for model reasoning effort tiers.
struct PalmiThinkingEffortSlider: View {
    let selectedIndex: Int
    let count: Int
    let isDisabled: Bool
    let onSelect: (Int) -> Void

    @State private var dragCenterX: CGFloat?

    private static let trackColor = Color.palmiAdaptive(
        light: Color(red: 0.94, green: 0.95, blue: 0.97),
        dark: Color.white.opacity(0.10)
    )

    private let trackHeight: CGFloat = 50
    private let inset: CGFloat = 5
    private var fillHeight: CGFloat { trackHeight - inset * 2 }
    private var fillRadius: CGFloat { fillHeight / 2 }
    private let thumbSize: CGFloat = 32

    private struct RGB {
        let r: Double
        let g: Double
        let b: Double

        var color: Color { Color(red: r, green: g, blue: b) }

        func interpolated(to other: RGB, t: Double) -> RGB {
            RGB(
                r: r + (other.r - r) * t,
                g: g + (other.g - g) * t,
                b: b + (other.b - b) * t
            )
        }
    }

    private static let spectrumStops: [(start: RGB, end: RGB)] = [
        (RGB(r: 0.56, g: 0.60, b: 0.66), RGB(r: 0.65, g: 0.69, b: 0.75)),
        (RGB(r: 0.22, g: 0.63, b: 1.00), RGB(r: 0.36, g: 0.75, b: 1.00)),
        (RGB(r: 0.04, g: 0.48, b: 1.00), RGB(r: 0.23, g: 0.61, b: 1.00)),
        (RGB(r: 0.29, g: 0.37, b: 1.00), RGB(r: 0.42, g: 0.48, b: 1.00)),
        (RGB(r: 0.49, g: 0.30, b: 1.00), RGB(r: 0.62, g: 0.42, b: 1.00)),
        (RGB(r: 0.66, g: 0.22, b: 0.91), RGB(r: 0.82, g: 0.28, b: 0.64))
    ]

    private static func interpolatedPair(forProgress progress: CGFloat) -> (start: RGB, end: RGB) {
        let clamped = min(max(0, Double(progress)), 1)
        let scaled = clamped * Double(spectrumStops.count - 1)
        let lowerIndex = min(Int(floor(scaled)), spectrumStops.count - 1)
        let upperIndex = min(lowerIndex + 1, spectrumStops.count - 1)
        let fraction = scaled - Double(lowerIndex)
        let lower = spectrumStops[lowerIndex]
        let upper = spectrumStops[upperIndex]
        return (
            lower.start.interpolated(to: upper.start, t: fraction),
            lower.end.interpolated(to: upper.end, t: fraction)
        )
    }

    static func gradientColors(forProgress progress: CGFloat) -> (start: Color, end: Color) {
        let pair = interpolatedPair(forProgress: progress)
        return (pair.start.color, pair.end.color)
    }

    static func accentColor(for index: Int, count: Int) -> Color {
        guard count > 1 else { return spectrumStops[0].start.color }
        let clamped = min(max(0, index), count - 1)
        let progress = CGFloat(clamped) / CGFloat(count - 1)
        return interpolatedPair(forProgress: progress).start.color
    }

    var body: some View {
        let safeCount = max(1, count)
        let clampedSelected = min(max(0, selectedIndex), safeCount - 1)

        GeometryReader { geometry in
            let width = max(trackHeight, geometry.size.width)
            let minX = inset + fillRadius
            let maxX = max(minX, width - inset - fillRadius)
            let span = max(0, maxX - minX)
            let steps = max(1, safeCount - 1)

            let stepX: (Int) -> CGFloat = { index in
                guard safeCount > 1 else { return minX }
                return minX + span * CGFloat(index) / CGFloat(steps)
            }

            let targetCenterX = stepX(clampedSelected)
            let currentCenterX = dragCenterX ?? targetCenterX
            let fillWidth = max(fillHeight, (currentCenterX - inset) + fillRadius)
            let liveProgress = span > 0 ? (currentCenterX - minX) / span : 0
            let colors = Self.gradientColors(forProgress: liveProgress)

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Self.trackColor)
                    .overlay {
                        Capsule()
                            .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
                    }
                    .shadow(color: .black.opacity(0.06), radius: 6, y: 2)

                Capsule()
                    .fill(
                        LinearGradient(
                            colors: isDisabled
                                ? [Color.secondary.opacity(0.35), Color.secondary.opacity(0.28)]
                                : [colors.start, colors.end],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: fillWidth, height: fillHeight)
                    .padding(.leading, inset)

                ForEach(0..<safeCount, id: \.self) { index in
                    let dotX = stepX(index)
                    let isCoveredByFill = dotX < currentCenterX
                    Circle()
                        .fill(
                            isCoveredByFill
                                ? Color.white.opacity(0.34)
                                : Color.primary.opacity(0.18)
                        )
                        .frame(width: 6.5, height: 6.5)
                        .position(x: dotX, y: trackHeight / 2)
                        .allowsHitTesting(false)
                }

                Circle()
                    .fill(.white)
                    .frame(width: thumbSize, height: thumbSize)
                    .shadow(color: .black.opacity(0.16), radius: 4, y: 1)
                    .position(x: currentCenterX, y: trackHeight / 2)
                    .allowsHitTesting(false)
            }
            .frame(width: width, height: trackHeight)
            .contentShape(Capsule())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard !isDisabled, safeCount > 1 else { return }
                        let clampedX = min(max(value.location.x, minX), maxX)
                        let previousX = dragCenterX ?? targetCenterX
                        dragCenterX = clampedX
                        let progress = span > 0 ? (clampedX - minX) / span : 0
                        let liveIndex = min(max(0, Int((progress * CGFloat(steps)).rounded())), safeCount - 1)
                        let previousProgress = span > 0 ? (previousX - minX) / span : 0
                        if liveIndex != Int((previousProgress * CGFloat(steps)).rounded()) {
                            onSelect(liveIndex)
                        }
                    }
                    .onEnded { value in
                        guard !isDisabled, safeCount > 1 else {
                            dragCenterX = nil
                            return
                        }
                        let clampedX = min(max(value.location.x, minX), maxX)
                        let progress = span > 0 ? (clampedX - minX) / span : 0
                        let finalIndex = min(max(0, Int((progress * CGFloat(steps)).rounded())), safeCount - 1)
                        onSelect(finalIndex)
                        withAnimation(.spring(response: 0.26, dampingFraction: 0.82)) {
                            dragCenterX = nil
                        }
                    }
            )
            .animation(.spring(response: 0.26, dampingFraction: 0.84), value: clampedSelected)
        }
        .frame(height: trackHeight)
        .opacity(isDisabled ? 0.55 : 1)
        .sensoryFeedback(.selection, trigger: clampedSelected)
        .accessibilityElement()
        .accessibilityAdjustableAction { direction in
            guard !isDisabled, safeCount > 1 else { return }
            switch direction {
            case .increment:
                if clampedSelected + 1 < safeCount { onSelect(clampedSelected + 1) }
            case .decrement:
                if clampedSelected > 0 { onSelect(clampedSelected - 1) }
            @unknown default:
                break
            }
        }
    }
}
