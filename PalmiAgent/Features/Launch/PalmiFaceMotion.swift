// Interaction adapted from UImaxxing™ — © 2026 Yogi Suria. All rights reserved.
// See UImaxxing-LICENSE.txt. provenance-mark: uim1-1ea983e5.a0477fb8
import simd
import Foundation
import CoreGraphics

enum PalmiLaunchExit: Int, CaseIterable {
    case spin, tumble, tilt, roll
    var axis: SIMD3<Float> {
        switch self {
        case .spin: simd_normalize([0.12,1,0])
        case .tumble: simd_normalize([1,-0.32,0.12])
        case .tilt: simd_normalize([-0.52,-1,0.38])
        case .roll: simd_normalize([0.18,0.46,-1])
        }
    }
    var zoom: Float {
        switch self { case .spin: 0.32; case .tumble: -0.16; case .tilt: 0.12; case .roll: -0.27 }
    }
    var rise: Float {
        switch self { case .spin: 0.035; case .tumble: 0.115; case .tilt: -0.08; case .roll: 0.06 }
    }
    static func next() -> Self {
        let key = "palmi.lastLaunchExit"
        let last = UserDefaults.standard.object(forKey: key) as? Int
        let choice = allCases.filter { $0.rawValue != last }.randomElement() ?? .spin
        UserDefaults.standard.set(choice.rawValue, forKey: key)
        return choice
    }
}

/// Screen-space input uses radii, with positive y pointing down. Rotation is
/// applied in camera space so a diagonal drag keeps its axis after a half turn.
struct PalmiFaceMotion {
    private static let glances: [(SIMD2<Float>, Float, Float)] = [
        ([-0.85, -0.25], 0.8, 0), ([0.75, -0.45], 0.7, 0.42), ([0.05, 0.15], 0.9, 0.18),
        ([0.9, 0.2], 0.6, 0.30), ([-0.55, 0.45], 0.7, 0), ([0, -0.6], 0.8, 0.48),
        ([-0.9, -0.05], 0.7, 0.20), ([0.4, -0.15], 0.9, 0)
    ]
    private static let glanceSpan = glances.reduce(Float.zero) { $0 + $1.1 }
    private static let identity = simd_quatf(angle: 0, axis: SIMD3(0,1,0))
    struct Ripple: Sendable {
        var center: SIMD2<Float>
        var startTime: Float
        var progress: Float
        var gate: Float
    }
    static let maxRipples = 6

    private(set) var rotation = identity
    private(set) var gaze = SIMD2<Float>.zero
    private(set) var mood = SIMD3<Float>.zero
    private(set) var press: Float = 0
    private(set) var touch = SIMD2<Float>.zero
    private(set) var ripples: [Ripple] = []
    private(set) var down = false
    private(set) var spinStart: Float?
    private(set) var axis = simd_normalize(SIMD3<Float>(0.12, 1, 0))
    private var omega = SIMD2<Float>.zero
    private var gazeVelocity = SIMD2<Float>.zero
    private var lastPoint = CGPoint.zero
    private var lastMove: Float = 0
    private var downTime: Float = 0
    private var distance: CGFloat = 0
    private var smileVelocity: Float = 0
    private var dizzyUntil: Float = 0
    private var touchedDuringCoast = false
    private var moodUntil: Float = 0

    mutating func restoreRotation(_ value: simd_quatf) {
        rotation = value
    }

    mutating func begin(at point: CGPoint, normalized: SIMD2<Float>, time: Float) {
        touchedDuringCoast = simd_length(omega) > 0.08 || spinStart != nil
        down = true
        downTime = time
        lastMove = time
        lastPoint = point
        distance = 0
        omega = .zero
        spinStart = nil
        touch = normalized
        if ripples.count >= Self.maxRipples {
            ripples.removeFirst()
        }
        ripples.append(Ripple(center: normalized, startTime: time, progress: 0, gate: 0))
    }

    mutating func move(to point: CGPoint, normalized: SIMD2<Float>, radius: Float, time: Float) {
        guard down else { return }
        let dx = Float(point.x - lastPoint.x), dy = Float(point.y - lastPoint.y)
        let delta = SIMD2(dy, dx) / max(radius, 1)
        let magnitude = simd_length(delta)
        if magnitude > 0 {
            axis = SIMD3(delta.x, delta.y, 0) / magnitude
            rotation = simd_normalize(simd_quatf(angle: magnitude, axis: axis) * rotation)
            let interval = max(time - lastMove, 1/240)
            let velocity = delta / interval
            omega += (velocity - omega) * (1 - exp(-interval * 33))
            distance += CGFloat(hypot(dx, dy))
            lastMove = time
            lastPoint = point
        }
        touch = normalized
    }

    /// A tap opens the actions. Catching a moving face only brakes it.
    mutating func end(time: Float, cancelled: Bool, launch: Bool) -> Bool {
        guard down else { return false }
        down = false
        let tap = !cancelled && !touchedDuringCoast && distance < 8 && time - downTime < 0.35
        let speed = simd_length(omega)
        if cancelled || time - lastMove > 0.085 || speed < 3.2 || distance < 8 {
            omega = .zero
        } else if launch {
            axis = SIMD3(omega.x, omega.y, 0) / speed
            beginSpin(time)
        } else {
            omega *= min(1, 13 / speed)
            dizzyUntil = time + 0.85
        }
        if tap { moodUntil = time + 1.15 }
        return tap
    }

    mutating func beginTransform() {
        down = false
        spinStart = nil
        omega = .zero
    }

    mutating func roll(by angle: Float) {
        rotation = simd_normalize(simd_quatf(angle: angle, axis: SIMD3(0, 0, 1)) * rotation)
    }

    mutating func beginSpin(_ time: Float, autoAxis: SIMD3<Float>? = nil) {
        if let autoAxis { axis = autoAxis }
        spinStart = time
        omega = .zero
        down = false
        dizzyUntil = time + 0.55
    }

    mutating func step(time: Float, dt: Float, launch: Bool, reducedMotion: Bool) {
        if reducedMotion {
            omega = .zero
            spinStart = nil
        }
        if let start = spinStart {
            let span: Float = launch ? 1.2 : 3.6
            let s = time - start
            let pace = simd_smoothstep(0, launch ? 0.30 : 0.45, s)
                * (1 - simd_smoothstep(launch ? 0.48 : 1.2, span, s))
            rotation = simd_normalize(simd_quatf(angle: 11 * pace * dt, axis: axis) * rotation)
            if !launch && s >= span { spinStart = nil }
        } else if !down {
            let speed = simd_length(omega)
            if speed > 0.01 {
                let axis = SIMD3(omega.x, omega.y, 0) / speed
                let damping = exp(-3.2 * dt)
                let angle = speed * (1 - damping) / 3.2
                rotation = simd_normalize(simd_quatf(angle: angle, axis: axis) * rotation)
                omega *= damping
            }

        }

        var phase = time.truncatingRemainder(dividingBy: Self.glanceSpan)
        var glance = Self.glances[0]
        for step in Self.glances {
            glance = step
            if phase < step.1 { break }
            phase -= step.1
        }
        let target = down ? touch : (reducedMotion ? .zero : glance.0)
        gazeVelocity += ((target - gaze) * 90 - gazeVelocity * 17) * dt
        gaze += gazeVelocity * dt
        let releasedSmile = max(0, min(1, (moodUntil - time) / 0.55))
        let idleSmile: Float = launch || reducedMotion ? 0 : glance.2
        let targetSmile: Float = down ? 0.22 : max(idleSmile, releasedSmile)
        smileVelocity += ((targetSmile - mood.x) * 54 - smileVelocity * 14) * dt
        mood.x = max(0, min(1, mood.x + smileVelocity * dt))
        let dizzy = down ? 0 : max(0, min(1, (dizzyUntil - time) / 0.5))
        mood.z += (dizzy - mood.z) * (1 - exp(-8 * dt))
        press += ((down ? 1 : 0) - press) * (1 - exp(-8 * dt))
        if reducedMotion {
            gaze = down ? touch : .zero
            press = down ? 1 : 0
            mood.x = targetSmile
            mood.z = 0
        }
        if reducedMotion {
            ripples.removeAll()
        } else {
            for index in ripples.indices {
                let progress = min(1, max(0, (time - ripples[index].startTime) / 1.25))
                ripples[index].progress = progress
                ripples[index].gate = simd_smoothstep(0, 0.08, progress) * (1 - simd_smoothstep(0.75, 1, progress))
            }
            ripples.removeAll { $0.progress >= 1 }
        }
    }

    var interacting: Bool { down || spinStart != nil || !ripples.isEmpty || simd_length(omega) > 0.1 }
}
