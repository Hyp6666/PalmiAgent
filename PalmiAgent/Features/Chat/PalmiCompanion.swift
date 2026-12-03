import SwiftUI

/// Toolbar orb displays the tinted Liquid Glass SVG icon and collapses smoothly when the 3D Palmi expands.
struct PalmiCompanionOrbButton: View {
    let visible: Bool
    let tapped: () -> Void

    var body: some View {
        let tone = PalmiMaterialStore.shared.material.color(accent: false)
        let tint = Color(red: Double(tone.x), green: Double(tone.y), blue: Double(tone.z))
        Button(action: tapped) {
            Image("GreatPalmiOutline")
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .frame(width: 25, height: 25)
                .foregroundStyle(.primary)
                .frame(width: 44, height: 44)
                .glassEffect(.regular.tint(tint.opacity(0.14)).interactive(), in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .opacity(visible ? 1 : 0)
        .scaleEffect(visible ? 1 : 0.76)
        .allowsHitTesting(visible)
        .accessibilityHidden(!visible)
        .accessibilityLabel(PalmiL10n.tr("greatPalmi.title"))
        .accessibilityHint(PalmiL10n.tr("ui.expand"))
        .accessibilityIdentifier("chat.palmi.well")
    }
}

/// Progressive depth-of-field backdrop behind the top expanded Palmi with no hard bottom edge.
struct PalmiProgressiveFocusMask: View {
    let tint: Color

    var body: some View {
        ZStack {
            Rectangle()
                .fill(.regularMaterial)
                .mask {
                    LinearGradient(
                        stops: [
                            .init(color: .white, location: 0),
                            .init(color: .white, location: 0.36),
                            .init(color: .clear, location: 0.72)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }

            Rectangle()
                .fill(.ultraThinMaterial)
                .mask {
                    LinearGradient(
                        stops: [
                            .init(color: .white, location: 0),
                            .init(color: .white, location: 0.52),
                            .init(color: .clear, location: 1.0)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }

            LinearGradient(
                stops: [
                    .init(color: tint.opacity(0.58), location: 0),
                    .init(color: tint.opacity(0.36), location: 0.42),
                    .init(color: tint.opacity(0.10), location: 0.74),
                    .init(color: tint.opacity(0), location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct PalmiTopStageOverlay: View {
    let availableHeight: CGFloat
    let navigationBarTop: CGFloat
    let backdropTint: Color
    let pose: PalmiCompanionPose
    let active: Bool
    let fork: PalmiReplyFork?
    let showsCapsules: Bool
    let contact: (Bool) -> Void
    let faceTapped: () -> Void
    let customReply: () -> Void
    let choose: (PalmiReplyFork.Choice) -> Void
    let dismiss: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { viewport in
            let topPadding = max(navigationBarTop + 6, 16)
            let showsSideCard = showsCapsules && fork != nil
            let centeredSide = min(
                220,
                max(164, availableHeight * 0.34),
                max(164, viewport.size.width - 110)
            )
            let shiftedSide = min(124, max(96, viewport.size.width * 0.30))
            let faceSide = showsSideCard ? shiftedSide : centeredSide
            let maskHeight = topPadding + (showsSideCard ? max(faceSide, 196) : faceSide) + 84

            ZStack(alignment: .top) {
                Color.clear
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: dismiss)
                    .gesture(
                        DragGesture(minimumDistance: 24)
                            .onEnded { value in
                                if value.translation.height < -28,
                                   abs(value.translation.height) > abs(value.translation.width) {
                                    dismiss()
                                }
                            }
                    )

                PalmiProgressiveFocusMask(tint: backdropTint)
                    .frame(maxWidth: .infinity)
                    .frame(height: maskHeight)

                HStack(alignment: .center, spacing: showsSideCard ? 8 : 0) {
                    PalmiRuntimeFace(
                        playbackActive: active,
                        pose: pose,
                        contact: contact,
                        tapped: faceTapped
                    )
                    .frame(width: faceSide, height: faceSide)

                    if showsSideCard, let fork {
                        PalmiCompactForkCard(fork: fork, customReply: customReply, choose: choose)
                            .frame(maxWidth: .infinity)
                            .transition(
                                reduceMotion
                                ? .opacity
                                : .opacity.combined(with: .scale(scale: 0.94, anchor: .leading))
                            )
                    }
                }
                .padding(.horizontal, showsSideCard ? 12 : 0)
                .padding(.top, topPadding)
                .frame(maxWidth: .infinity, alignment: showsSideCard ? .leading : .center)
                .animation(reduceMotion ? .easeOut(duration: 0.12) : .smooth(duration: 0.28), value: showsSideCard)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .ignoresSafeArea(.container, edges: .top)
    }
}

struct PalmiBottomWaitStage: View {
    let availableHeight: CGFloat
    let pose: PalmiCompanionPose
    let active: Bool
    let contact: (Bool) -> Void

    var body: some View {
        let side = min(204, max(144, availableHeight * 0.34))
        PalmiRuntimeFace(playbackActive: active, pose: pose, contact: contact, tapped: {})
            .frame(width: side, height: side)
            .frame(maxWidth: .infinity)
    }
}
