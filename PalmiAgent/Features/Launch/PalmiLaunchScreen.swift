import MetalKit
import SwiftUI

@MainActor
enum PalmiLaunchStill {
    private struct Poster: Codable {
        let material: PalmiMaterial
        let png: Data
    }

    private static let url = URL.cachesDirectory.appendingPathComponent("palmi-launch-still-v2.plist")
    private static var job: Task<Void, Never>?

    static func image(for material: PalmiMaterial) -> UIImage? {
        if material == PalmiMaterial() { return UIImage(named: "PalmiLaunchFace") }
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              let poster = try? PropertyListDecoder().decode(Poster.self, from: data),
              poster.material == material else { return nil }
        return UIImage(data: poster.png)
    }

    static func schedule(_ material: PalmiMaterial) {
        job?.cancel()
        guard material != PalmiMaterial() else { return }
        job = Task {
            do {
                try await Task.sleep(for: .milliseconds(250))
                let png = try await PalmiLaunchRenderer.snapshot(angles: .zero, material: .init(material), side: 384)
                try Task.checkCancellation()
                let data = try PropertyListEncoder().encode(Poster(material: material, png: png))
                try data.write(to: url, options: .atomic)
            } catch { return }
        }
    }
}

extension EnvironmentValues {
    @Entry var palmiLaunchIsCovering = false
}

struct PalmiRuntimeFace: View {
    let playbackActive: Bool
    var pose: PalmiCompanionPose? = nil
    var preview = false
    var eyeBandage = false
    var mouthBandage = false
    var contact: ((Bool) -> Void)? = nil
    let tapped: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var ready = false

    var body: some View {
        ZStack {
            if !ready, pose == nil, let image = PalmiLaunchStill.image(for: PalmiMaterialStore.shared.material) {
                Image(uiImage: image)
                    .resizable().scaledToFit().padding(5)
                    .accessibilityHidden(true)
            }
            LaunchSurface(reducedMotion: reduceMotion, playbackActive: playbackActive, firstFrame: { ready = true }, finish: {}, tapped: tapped, pose: pose, preview: preview, eyeBandage: eyeBandage, mouthBandage: mouthBandage, contact: contact)
        }
    }
}

struct PalmiLaunchCover: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showingLaunch = UserDefaults.standard.object(forKey: GreatPalmiSettingsScreen.launchKey) as? Bool ?? true

    func body(content: Content) -> some View {
        let covered = showingLaunch && !reduceMotion
        content
            .environment(\.palmiLaunchIsCovering, covered)
            .allowsHitTesting(!covered)
            .accessibilityHidden(covered)
            .overlay {
                if covered {
                    PalmiLaunchScreen { showingLaunch = false }
                        .ignoresSafeArea()
                        .transition(.identity)
                }
            }
            .onChange(of: reduceMotion, initial: true) { _, enabled in
                if enabled { showingLaunch = false }
            }
    }
}

private struct PalmiLaunchScreen: UIViewRepresentable {
    @Environment(\.scenePhase) private var phase
    let finish: () -> Void

    func makeUIView(context: Context) -> Host { Host() }

    func updateUIView(_ view: Host, context: Context) {
        view.finish = finish
        view.skip.setTitle(PalmiL10n.tr("common.skip"), for: .normal)
        view.setActive(phase == .active)
    }

    static func dismantleUIView(_ view: Host, coordinator: Void) { view.stop() }

    final class Host: UIView {
        // Only this private child is animated. SwiftUI owns the wrapper's layer.
        private let artwork = UIView()
        private let glow = CAGradientLayer()
        private let still = UIImageView(image: PalmiLaunchStill.image(for: PalmiMaterialStore.shared.material))
        private let surface = LaunchSurface.Surface(frame: .zero, device: PalmiLaunchRenderer.device)
        let skip = UIButton(type: .system)
        var finish: (() -> Void)?
        private var active = false
        private var started = false
        private var exitRequested = false
        private var fade: UIViewPropertyAnimator?
        private var watchdog: Task<Void, Never>?

        override init(frame: CGRect) {
            super.init(frame: frame)
            isOpaque = false
            backgroundColor = .clear
            artwork.backgroundColor = UIColor(named: "PalmiLaunchBackground")
            artwork.layer.allowsGroupOpacity = true
            addSubview(artwork)
            glow.type = .radial
            glow.colors = [UIColor(red: 0.075, green: 0.15, blue: 0.23, alpha: 1).cgColor,
                           UIColor(red: 0.075, green: 0.15, blue: 0.23, alpha: 0).cgColor]
            glow.startPoint = CGPoint(x: 0.5, y: 0.5)
            glow.endPoint = CGPoint(x: 1, y: 1)
            artwork.layer.addSublayer(glow)
            artwork.clipsToBounds = true
            surface.isHidden = true
            artwork.addSubview(surface)
            artwork.addSubview(still)
            still.contentMode = .scaleAspectFit
            skip.titleLabel?.font = .preferredFont(forTextStyle: .subheadline)
            skip.setTitleColor(.white.withAlphaComponent(0.86), for: .normal)
            skip.accessibilityIdentifier = "palmi.launch.skip"
            skip.addTarget(self, action: #selector(requestExit), for: .touchUpInside)
            artwork.addSubview(skip)
        }

        required init?(coder: NSCoder) { nil }

        override func layoutSubviews() {
            super.layoutSubviews()
            artwork.frame = bounds
            let center = CGPoint(x: bounds.midX, y: bounds.midY)
            let diameter = min(bounds.width, bounds.height) * 1.3
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            glow.bounds = CGRect(x: 0, y: 0, width: diameter, height: diameter)
            glow.position = center
            CATransaction.commit()
            surface.bounds.size = CGSize(width: min(bounds.width, 740), height: min(bounds.height, 720))
            surface.center = center
            if PalmiMaterialStore.shared.material == PalmiMaterial() {
                still.sizeToFit()
            } else {
                let radius = min(123.5, min(surface.bounds.width, surface.bounds.height) * 0.48)
                let side = 2 * radius / 0.85
                still.bounds.size = CGSize(width: side, height: side)
            }
            still.center = center
            let safe = window.map { bounds.intersection(convert($0.safeAreaLayoutGuide.layoutFrame, from: $0)) }
                ?? safeAreaLayoutGuide.layoutFrame
            let width = max(44, skip.intrinsicContentSize.width + 24)
            let x = effectiveUserInterfaceLayoutDirection == .rightToLeft ? safe.minX + 8 : safe.maxX - width - 8
            skip.frame = CGRect(x: x, y: safe.minY, width: width, height: 44)
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            updatePlayback()
        }

        func setActive(_ value: Bool) {
            guard active != value else { return }
            active = value
            updatePlayback()
        }

        private func updatePlayback() {
            let visible = active && window != nil
            surface.setPlaybackSuspended(!visible)
            guard visible else {
                watchdog?.cancel()
                watchdog = nil
                if fade?.isRunning == true { fade?.pauseAnimation() }
                return
            }
            if !started {
                started = true
                surface.isHidden = false
                surface.prepare(launch: true, firstFrame: { [weak self] in
                    guard let self, !exitRequested else { return }
                    still.isHidden = true
                }, finish: { [weak self] in self?.requestExit() })
            }
            if exitRequested {
                requestExit()
            } else if watchdog == nil {
                watchdog = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(3))
                    if !Task.isCancelled, self?.surface.isHandlingTransform == false { self?.requestExit() }
                }
            }
        }

        @objc private func requestExit() {
            exitRequested = true
            guard active, window != nil else { return }
            if let fade {
                if fade.state == .active && !fade.isRunning { fade.startAnimation() }
                return
            }
            watchdog?.cancel()
            watchdog = nil
            // A timeout or an early skip can arrive before Metal presents. Fade the
            // visible still in that case, without introducing a new image mid-exit.
            if !still.isHidden { surface.isHidden = true }
            skip.isUserInteractionEnabled = false
            let fade = UIViewPropertyAnimator(duration: 0.8, curve: .easeInOut) { [weak artwork] in
                artwork?.alpha = 0
            }
            self.fade = fade
            fade.addCompletion { [weak self] position in
                if position == .end { self?.finish?() }
            }
            fade.startAnimation()
        }

        func stop() {
            finish = nil
            watchdog?.cancel()
            if fade?.state == .active { fade?.stopAnimation(true) }
            surface.stop()
        }
    }
}

private struct LaunchSurface: UIViewRepresentable {
    var reducedMotion = false
    let playbackActive: Bool
    let firstFrame: () -> Void
    let finish: () -> Void

    var tapped: (() -> Void)?
    var pose: PalmiCompanionPose?
    var preview = false
    var eyeBandage = false
    var mouthBandage = false
    var contact: ((Bool) -> Void)?

    func makeUIView(context: Context) -> Surface {
        let view = Surface(frame: .zero, device: PalmiLaunchRenderer.device)
        view.pose = pose
        view.preview = preview
        view.setBandages(eye: eyeBandage, mouth: mouthBandage)
        view.setPlaybackSuspended(!playbackActive)
        view.prepare(launch: false, firstFrame: firstFrame, finish: finish)
        return view
    }

    func updateUIView(_ view: Surface, context: Context) {
        view.contact = contact
        view.tapped = tapped
        view.setBandages(eye: eyeBandage, mouth: mouthBandage)
        view.setPlaybackSuspended(!playbackActive)
        view.setReducedMotion(reducedMotion)
    }

    static func dismantleUIView(_ view: Surface, coordinator: Void) {
        view.stop()
    }

    final class Surface: MTKView, UIGestureRecognizerDelegate {
        var tapped: (() -> Void)?
        var pose: PalmiCompanionPose?
        var contact: ((Bool) -> Void)?
        var preview = false
        private var blinkTask: Task<Void, Never>?

        private var startup: Task<Void, Never>?
        private var renderer: PalmiLaunchRenderer?

        private var powerObserver: NSObjectProtocol?
        private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        private var playbackSuspended = false
        private var reducedMotion = false
        private var tracksFaceOnly = false
        private var resetExpression: Task<Void, Never>?
        private var primaryTouch: UITouch?
        private var primaryDrivesFace = false
        private var secondaryTouch: UITouch?
        private var lastSpan: CGVector = .zero
        private var waitingForLift = false
        private var faceDragLock: UIPanGestureRecognizer?
        private var bandageTargets = SIMD2<Float>.zero
        var isHandlingTransform: Bool { secondaryTouch != nil }

        func setBandages(eye: Bool, mouth: Bool) {
            let next = SIMD2<Float>(eye ? 1 : 0, mouth ? 1 : 0)
            guard next != bandageTargets else { return }
            bandageTargets = next
            renderer?.bandageTargets = next
            if reducedMotion && !playbackSuspended && window != nil { setNeedsDisplay() }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            guard bounds.width > 0, bounds.height > 0 else { return }
            let scale = window?.windowScene?.screen.nativeScale ?? traitCollection.displayScale
            let size = CGSize(width: max(1, (bounds.width * scale).rounded()),
                              height: max(1, (bounds.height * scale).rounded()))
            if drawableSize != size { drawableSize = size }
        }

        func prepare(launch: Bool, firstFrame: @escaping () -> Void, finish: @escaping () -> Void) {
            isPaused = true
            autoResizeDrawable = false
            isOpaque = false
            layer.isOpaque = false
            backgroundColor = .clear
            clearColor = MTLClearColorMake(0, 0, 0, 0)
            depthStencilPixelFormat = .depth32Float
            depthStencilStorageMode = .memoryless
            NotificationCenter.default.addObserver(self, selector: #selector(materialChanged),
                                                   name: PalmiMaterialStore.changed, object: nil)
            powerObserver = NotificationCenter.default.addObserver(forName: .NSProcessInfoPowerStateDidChange,
                                                                    object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.powerStateChanged() }
            }
            powerStateChanged()
            tracksFaceOnly = !launch
            isMultipleTouchEnabled = true
            if faceDragLock == nil {
                // Claim drags that start on the face so ancestor sheet-dismiss or
                // NavigationStack swipe-back pan gestures never cancel rotation.
                let lock = UIPanGestureRecognizer(target: self, action: #selector(handleFaceDragLock(_:)))
                lock.minimumNumberOfTouches = 1
                lock.maximumNumberOfTouches = 2
                lock.cancelsTouchesInView = false
                lock.delaysTouchesBegan = false
                lock.delaysTouchesEnded = false
                lock.delegate = self
                addGestureRecognizer(lock)
                faceDragLock = lock
            }
            isAccessibilityElement = !launch
            accessibilityLabel = "Palmi"
            accessibilityTraits = .button
            accessibilityIdentifier = launch ? "palmi.launch.face" : "palmi.runtime.face"
            startup = Task { [weak self] in
                guard let device = self?.device,
                      let renderer = await PalmiLaunchRenderer(device: device, launch: launch) else {
                    if !Task.isCancelled { finish() }
                    return
                }
                guard !Task.isCancelled, let self else { return }
                renderer.onTap = { [weak self] in self?.tapped?() }
                renderer.onFirstFrame = firstFrame
                renderer.onFinish = finish
                renderer.restorePose(from: pose)
                renderer.previewBlink = preview ? 1 : nil
                renderer.bandageTargets = bandageTargets
                self.renderer = renderer
                renderer.lowPower = lowPower
                if secondaryTouch != nil {
                    renderer.beginTransform()
                } else if primaryDrivesFace, let primaryTouch {
                    renderer.touch(.began, at: primaryTouch.location(in: self), in: self)
                }
                delegate = renderer
                applyClock()
            }
        }

        @objc private func materialChanged() {
            if (reducedMotion || preview) && !playbackSuspended && window != nil { setNeedsDisplay() }
        }

        private func powerStateChanged() {
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
            renderer?.lowPower = lowPower
            preferredFramesPerSecond = lowPower ? 30 : 60
            if preview { applyClock() }
            setNeedsLayout()
        }

        func setReducedMotion(_ value: Bool) {
            guard value != reducedMotion else { return }
            reducedMotion = value
            applyClock()
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            setNeedsLayout()
            applyClock()
        }

        func setPlaybackSuspended(_ value: Bool) {
            guard playbackSuspended != value else { return }
            playbackSuspended = value
            applyClock()
        }

        private func applyClock() {
            renderer?.reducedMotion = reducedMotion
            let visible = !playbackSuspended && renderer != nil && window != nil
            let onDemand = reducedMotion || preview
            enableSetNeedsDisplay = visible && onDemand
            isPaused = !visible || onDemand
            blinkTask?.cancel()
            blinkTask = nil
            if preview { renderer?.previewBlink = 1 }
            if visible && onDemand { setNeedsDisplay() }
            if visible && preview && !reducedMotion && !lowPower {
                blinkTask = Task { [weak self] in
                    do {
                        while !Task.isCancelled {
                            try await Task.sleep(for: .seconds(4.8))
                            for openness: Float in [0.7, 0.25, 0.08, 0.45, 0.85, 1] {
                                self?.renderer?.previewBlink = openness
                                self?.setNeedsDisplay()
                                try await Task.sleep(for: .milliseconds(32))
                            }
                        }
                    } catch { return }
                }
            }
        }

        // Pinching may start in the empty margin on either side of a small face.
        // Only the one-finger action needs to hit the face itself.
        private func singleTouchHitsFace(_ point: CGPoint) -> Bool {
            guard tracksFaceOnly else { return true }
            if let bounds = renderer?.transformedFaceBounds {
                return bounds.insetBy(dx: -6, dy: -6).contains(point)
            }
            let radius = min(bounds.width * 0.45, bounds.height * 0.48)
            let hitBounds = CGRect(x: bounds.midX-radius, y: bounds.midY-radius*0.9,
                                   width: 2*radius, height: 1.8*radius).insetBy(dx: -6, dy: -6)
            return UIBezierPath(roundedRect: hitBounds, cornerRadius: radius*0.68).contains(point)
        }

        private func span(from first: UITouch, to second: UITouch) -> CGVector {
            let a = first.location(in: self), b = second.location(in: self)
            return CGVector(dx: b.x - a.x, dy: b.y - a.y)
        }

        @objc private func handleFaceDragLock(_ recognizer: UIPanGestureRecognizer) {}

        override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            if gestureRecognizer === faceDragLock {
                return primaryDrivesFace || secondaryTouch != nil || singleTouchHitsFace(gestureRecognizer.location(in: self))
            }
            if gestureRecognizer.view !== self, primaryDrivesFace || secondaryTouch != nil {
                return false
            }
            return super.gestureRecognizerShouldBegin(gestureRecognizer)
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            false
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            gestureRecognizer === faceDragLock && otherGestureRecognizer.view !== self
        }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard !waitingForLift else { return }
            for touch in touches {
                if let primaryTouch {
                    guard secondaryTouch == nil else { continue }
                    secondaryTouch = touch
                    lastSpan = span(from: primaryTouch, to: touch)
                    renderer?.beginTransform()
                } else {
                    primaryTouch = touch
                    contact?(true)
                    let location = touch.location(in: self)
                    primaryDrivesFace = singleTouchHitsFace(location)
                    if primaryDrivesFace { renderer?.touch(.began, at: location, in: self) }
                }
            }
        }

        private func updateTransform(_ first: UITouch, _ second: UITouch) {
            let next = span(from: first, to: second)
            defer { lastSpan = next }
            let oldLength = hypot(lastSpan.dx, lastSpan.dy)
            let length = hypot(next.dx, next.dy)
            guard min(oldLength, length) >= 6 else { return }
            let cross = lastSpan.dx * next.dy - lastSpan.dy * next.dx
            let dot = lastSpan.dx * next.dx + lastSpan.dy * next.dy
            // UIKit y increases downward. Camera-space y increases upward.
            renderer?.transform(scale: Float(length / oldLength), roll: -Float(atan2(cross, dot)), in: self)
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard let primaryTouch else { return }
            if let secondaryTouch {
                updateTransform(primaryTouch, secondaryTouch)
            } else if primaryDrivesFace, touches.contains(primaryTouch) {
                renderer?.touch(.moved, at: primaryTouch.location(in: self), in: self)
            }
        }

        private func finishTouches(_ touches: Set<UITouch>, event: UIEvent?, cancelled: Bool) {
            if let first = primaryTouch, let second = secondaryTouch {
                if touches.contains(first) || touches.contains(second) {
                    if !cancelled { updateTransform(first, second) }
                    renderer?.endTransform()
                    primaryTouch = nil
                    secondaryTouch = nil
                    waitingForLift = true
                    restoreRestingExpression()
                }
            } else if let first = primaryTouch, touches.contains(first) {
                if primaryDrivesFace {
                    renderer?.touch(cancelled ? .cancelled : .ended, at: first.location(in: self), in: self)
                    restoreRestingExpression()
                }
                primaryTouch = nil
            }
            if waitingForLift {
                waitingForLift = event?.allTouches?.contains {
                    $0.view === self && $0.phase != .ended && $0.phase != .cancelled
                } == true
            }
            if primaryTouch == nil && !waitingForLift { contact?(false) }
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
            finishTouches(touches, event: event, cancelled: false)
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
            finishTouches(touches, event: event, cancelled: true)
        }

        override func accessibilityActivate() -> Bool {
            guard let tapped else { return false }
            tapped()
            return true
        }

        private func restoreRestingExpression() {
            guard reducedMotion else { return }
            resetExpression?.cancel()
            resetExpression = Task { [weak self] in
                try? await Task.sleep(for: .seconds(1.05))
                if !Task.isCancelled { self?.setNeedsDisplay() }
            }
        }

        func stop() {
            isPaused = true
            NotificationCenter.default.removeObserver(self, name: PalmiMaterialStore.changed, object: nil)
            if let powerObserver { NotificationCenter.default.removeObserver(powerObserver) }
            powerObserver = nil
            primaryTouch = nil
            secondaryTouch = nil
            blinkTask?.cancel()
            startup?.cancel()
            resetExpression?.cancel()
            renderer?.onFinish = nil
            delegate = nil
            renderer = nil
            releaseDrawables()
        }
    }
}
