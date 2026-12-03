import SwiftUI

/// The toolbar and the stage use the same mesh, material and last camera-space orientation.
struct PalmiCompanionButton: View {
    let form: PalmiCompanionForm
    let pose: PalmiCompanionPose
    let active: Bool
    let attentive: Bool
    let pending: Bool
    let tapped: () -> Void

    var body: some View {
        Button(action: tapped) {
            ZStack {
                if form == .preview {
                    PalmiRuntimeFace(playbackActive: active, pose: pose, preview: true,
                                     gazeBias: attentive ? -1 : 0, tapped: {})
                        .frame(width: 34, height: 34)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                } else {
                    Image(systemName: "chevron.up").font(.subheadline.bold())
                }
            }
            .frame(width: 44, height: 44)
            .glassEffect(.regular.interactive(), in: .circle)
            .overlay(alignment: .topTrailing) {
                if pending && form == .preview {
                    Image(systemName: "questionmark.circle.fill")
                        .symbolRenderingMode(.palette).foregroundStyle(.white, Color.accentColor)
                        .font(.system(size: 16, weight: .bold))
                        .allowsHitTesting(false)
                }
            }
            .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(PalmiL10n.tr(pending ? "askUser.pending" : "greatPalmi.title"))
        .accessibilityHint(PalmiL10n.tr(form == .preview ? "ui.expand" : "browser.live.collapse"))
        .accessibilityIdentifier("chat.palmi.well")
    }
}

struct PalmiCompanionStage: View {
    let form: PalmiCompanionForm
    let pose: PalmiCompanionPose
    let active: Bool
    let height: CGFloat
    let lookingDown: Bool
    let showsExpand: Bool
    let expand: () -> Void
    let tapped: () -> Void
    let contact: (Bool) -> Void

    var body: some View {
        let window = form == .window
        let side = min(height, window ? 112 : 236)
        ZStack {
            if window {
                Button(action: expand) { Circle().fill(.clear).frame(width: side, height: side) }
                    .buttonStyle(.plain)
                    .glassEffect(.regular, in: .circle)
                    .accessibilityHidden(true)
                    .allowsHitTesting(showsExpand)
            }
            PalmiRuntimeFace(playbackActive: active, pose: pose, gazeBias: lookingDown ? 1 : 0,
                             contact: contact, tapped: tapped)
                .frame(width: side * (window ? 0.77 : 1), height: side * (window ? 0.77 : 1))
            if window && showsExpand {
                Button(action: expand) {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 24, height: 24)
                        .glassEffect(.regular.interactive(), in: .circle)
                        .frame(width: 44, height: 44)
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(PalmiL10n.tr("ui.expand"))
                .accessibilityIdentifier("chat.palmi.expand")
                .frame(width: side, height: side, alignment: .bottomTrailing)
            }
        }
        .frame(height: side)
    }
}
