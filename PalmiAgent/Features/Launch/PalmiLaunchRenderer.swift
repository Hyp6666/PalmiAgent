// Native adaptation of UImaxxing™ — © 2026 Yogi Suria. All rights reserved.
// See UImaxxing-LICENSE.txt. provenance-mark: uim1-1ea983e5.a0477fb8
import MetalKit
import simd
import ImageIO
import UniformTypeIdentifiers

/// The outline is the shipping icon's 620 × 548 rounded rectangle (radius 210).
/// Depth is an artistic extrusion. Nothing in the 2D recipe defines a side view.
private nonisolated struct LaunchMesh {
    struct Vertex {
        let position: SIMD3<Float>
        let normal: SIMD3<Float>
    }

    var vertices: [Vertex] = []
    var indices: [UInt16] = []

    init() {
        let samples = 13
        let rings = 24
        let sides = samples * 4
        for ring in 0...rings {
            let latitude = Float.pi * (Float(ring) / Float(rings) - 0.5)
            let radius = max(0, cos(latitude))
            for corner in 0..<4 {
                let offset = SIMD2<Float>(corner == 0 || corner == 3 ? 100 : -100,
                                          corner < 2 ? 64 : -64)
                for index in 0..<samples {
                    let angle = (Float(corner) + Float(index) / Float(samples - 1)) * .pi / 2
                    let direction = SIMD2<Float>(cos(angle), sin(angle))
                    let edge = (offset + direction * 210) / 310
                    let xy = edge * radius
                    let depth: Float = 0.58
                    let normal = SIMD3<Float>(direction.x * radius, direction.y * radius,
                                              simd_dot(direction, edge) * sin(latitude) / depth)
                    vertices.append(.init(position: SIMD3(xy.x, xy.y, sin(latitude) * depth),
                                          normal: simd_normalize(normal)))
                    if ring < rings {
                        let side = corner * samples + index
                        let a = UInt16(ring * sides + side)
                        let b = UInt16(ring * sides + (side + 1) % sides)
                        let c = a + UInt16(sides)
                        let d = b + UInt16(sides)
                        indices.append(contentsOf: [a, b, c, b, d, c])
                    }
                }
            }
        }
    }
}

private nonisolated struct FaceFrame {
    var rotation: SIMD4<Float>
    var layout: SIMD4<Float>
    var expression: SIMD4<Float>
    var touch: SIMD4<Float>
    var mood: SIMD4<Float>
    var light: SIMD4<Float>
    var halfway: SIMD4<Float>
    var material: PalmiMaterial.Uniforms
    var ripples: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>) = (.zero, .zero, .zero, .zero, .zero, .zero)
}

/// Startup and conversation surfaces share immutable GPU resources. Each surface
/// keeps its own timeline, touch state, and in-flight submission limit.
// Metal's buffer/texture protocols permit mutation. These privately owned buffers
// and the noise volume are populated before publication and only bound for reading.
private nonisolated final class FaceResources: @unchecked Sendable {
    @MainActor private static var pending: Task<FaceResources?, Never>?
    @MainActor static func shared(_ device: MTLDevice) async -> FaceResources? {
        if let pending { return await pending.value }
        let task = Task.detached(priority: .userInitiated) { await FaceResources(device: device) }
        pending = task
        let value = await task.value
        if value == nil { pending = nil }
        return value
    }
    let pipeline: MTLRenderPipelineState
    let depth: MTLDepthStencilState
    let queue: MTLCommandQueue
    let vertices: MTLBuffer
    let indices: MTLBuffer
    let indexCount: Int
    let noise: MTLTexture
    @MainActor private(set) var neutralPipeline: MTLRenderPipelineState?
    @MainActor private var requestedNeutralPipeline = false

    private static func makePipeline(device: MTLDevice, neutralShapes: Bool) async -> MTLRenderPipelineState? {
        let constants = MTLFunctionConstantValues()
        var neutral = neutralShapes
        constants.setConstantValue(&neutral, type: .bool, index: 0)
        guard let library = device.makeDefaultLibrary(),
              let vertex = library.makeFunction(name: "launchFaceVertex"),
              let fragment = try? await library.makeFunction(name: "launchFaceFragment", constantValues: constants)
        else { return nil }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = vertex
        descriptor.fragmentFunction = fragment
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        descriptor.depthAttachmentPixelFormat = .depth32Float
        return try? await device.makeRenderPipelineState(descriptor: descriptor)
    }

    // Draw with the full shader until the optional specialization is ready.
    @MainActor func prepareNeutralPipeline() {
        guard !requestedNeutralPipeline else { return }
        requestedNeutralPipeline = true
        Task(priority: .utility) {
            neutralPipeline = await Self.makePipeline(device: queue.device, neutralShapes: true)
        }
    }

    init?(device: MTLDevice) async {
        guard let queue = device.makeCommandQueue(),
              let pipeline = await Self.makePipeline(device: device, neutralShapes: false) else { return nil }
        let mesh = LaunchMesh()
        let depthConfig = MTLDepthStencilDescriptor()
        depthConfig.depthCompareFunction = .less
        depthConfig.isDepthWriteEnabled = true
        guard let depth = device.makeDepthStencilState(descriptor: depthConfig),
              let vertices = device.makeBuffer(bytes: mesh.vertices, length: mesh.vertices.count * MemoryLayout<LaunchMesh.Vertex>.stride),
              let indices = device.makeBuffer(bytes: mesh.indices, length: mesh.indices.count * MemoryLayout<UInt16>.stride),
              let noise = Self.makeNoise(device) else { return nil }
        self.queue = queue
        self.pipeline = pipeline
        self.depth = depth
        self.vertices = vertices
        self.indices = indices
        self.indexCount = mesh.indices.count
        self.noise = noise
    }

    func encode(_ frame: inout FaceFrame, into encoder: MTLRenderCommandEncoder,
                neutralPipeline: MTLRenderPipelineState? = nil) {
        let neutralShapes = frame.mood.z == 0 && frame.material.face.z == 0
        encoder.setRenderPipelineState(neutralShapes ? (neutralPipeline ?? pipeline) : pipeline)
        encoder.setDepthStencilState(depth)
        encoder.setVertexBuffer(vertices, offset: 0, index: 0)
        encoder.setVertexBytes(&frame, length: MemoryLayout<FaceFrame>.stride, index: 1)
        encoder.setFragmentBytes(&frame, length: MemoryLayout<FaceFrame>.stride, index: 1)
        encoder.setFragmentTexture(noise, index: 0)
        encoder.drawIndexedPrimitives(type: .triangle, indexCount: indexCount, indexType: .uint16,
                                      indexBuffer: indices, indexBufferOffset: 0)
        encoder.endEncoding()
    }

    func snapshot(angles: SIMD3<Float>, material: PalmiMaterial.Uniforms, side: Int = 768) throws -> Data {
        let unavailable = AppError.operationFailed(PalmiL10n.tr("tool.material.snapshotFailed"))
        let color = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: side, height: side, mipmapped: false)
        color.usage = .renderTarget
        color.storageMode = .shared
        let depthTarget = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .depth32Float, width: side, height: side, mipmapped: false)
        depthTarget.usage = .renderTarget
        depthTarget.storageMode = .private
        guard let target = queue.device.makeTexture(descriptor: color),
              let depthTexture = queue.device.makeTexture(descriptor: depthTarget),
              let command = queue.makeCommandBuffer() else { throw unavailable }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.depthAttachment.texture = depthTexture
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.clearDepth = 1
        pass.depthAttachment.storeAction = .dontCare
        guard let encoder = command.makeRenderCommandEncoder(descriptor: pass) else { throw unavailable }
        let radians = angles * (.pi / 180)
        let rotation = simd_quatf(angle: radians.z, axis: [0,0,1])
            * simd_quatf(angle: radians.y, axis: [0,1,0]) * simd_quatf(angle: radians.x, axis: [1,0,0])
        let lightAngle = material.feature.w
        let light = simd_normalize(SIMD3<Float>(sin(lightAngle) * 0.65, cos(lightAngle) * 0.65 + 0.055, 0.8))
        var frame = FaceFrame(rotation: rotation.vector, layout: [0.85,0.85,0,0], expression: [1,0,0,0],
                              touch: .zero, mood: .zero, light: SIMD4(light, 0),
                              halfway: SIMD4(simd_normalize(light + [0,0,1]), 0), material: material)
        encode(&frame, into: encoder)
        command.commit()
        command.waitUntilCompleted()
        guard command.status == .completed else { throw unavailable }
        let stride = side * 4
        var bytes = Data(count: stride * side)
        bytes.withUnsafeMutableBytes { buffer in
            target.getBytes(buffer.baseAddress!, bytesPerRow: stride, from: MTLRegionMake2D(0, 0, side, side), mipmapLevel: 0)
        }
        guard let provider = CGDataProvider(data: bytes as CFData),
              let image = CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: stride, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: [.byteOrder32Little, CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue)],
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { throw unavailable }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { throw unavailable }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw unavailable }
        return data as Data
    }

    private static func makeNoise(_ device: MTLDevice) -> MTLTexture? {
        // One 32 KiB tiled volume in place of eight hashes per noise sample.
        let side = 32
        let descriptor = MTLTextureDescriptor()
        descriptor.textureType = .type3D
        descriptor.pixelFormat = .r8Unorm
        descriptor.width = side
        descriptor.height = side
        descriptor.depth = side
        descriptor.storageMode = .shared
        descriptor.usage = .shaderRead
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        var state: UInt32 = 0x50414C4D
        let bytes = (0..<(side * side * side)).map { _ -> UInt8 in
            state = state &* 1664525 &+ 1013904223
            return UInt8(state >> 24)
        }
        bytes.withUnsafeBytes { data in
            texture.replace(region: MTLRegionMake3D(0, 0, 0, side, side, side), mipmapLevel: 0,
                            slice: 0, withBytes: data.baseAddress!, bytesPerRow: side, bytesPerImage: side * side)
        }
        return texture
    }

}

final class PalmiCompanionPose {
    let epoch = CACurrentMediaTime()
    var rotation = simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0))
}

final class PalmiLaunchRenderer: NSObject, MTKViewDelegate {
    static let device = MTLCreateSystemDefaultDevice()

    static func snapshot(angles: SIMD3<Float>, material: PalmiMaterial.Uniforms, side: Int = 768) async throws -> Data {
        guard let device, let resources = await FaceResources.shared(device) else {
            throw AppError.operationFailed(PalmiL10n.tr("tool.material.snapshotFailed"))
        }
        return try await Task.detached(priority: .userInitiated) {
            try resources.snapshot(angles: angles, material: material, side: side)
        }.value
    }

    private let resources: FaceResources
    private let slots = DispatchSemaphore(value: 2)
    private let launch: Bool
    var reducedMotion = false
    var previewBlink: Float?
    var bandageTargets = SIMD2<Float>.zero
    private var easedBandage = SIMD2<Float>.zero
    private weak var companionPose: PalmiCompanionPose?
    func restorePose(from pose: PalmiCompanionPose?) {
        companionPose = pose
        if let pose {
            origin = pose.epoch
            motion.restoreRotation(pose.rotation)
        }
    }

    var lowPower = false
    private var origin: CFTimeInterval?
    private var previous: Float = 0
    private var motion = PalmiFaceMotion()
    private var easedFace: SIMD4<Float>?
    private var easedSmile: SIMD4<Float>?
    private let exitStyle: PalmiLaunchExit
    private var zoom: Float = 1
    private var hasTransformed = false
    private var transforming = false
    private var nextAutoSpin: Float = 0.72
    private var unscaledRadius: Float = 0
    private var drawnRadius: Float = 0
    private(set) var transformedFaceBounds: CGRect?
    var onTap: (() -> Void)?
    var onFirstFrame: (() -> Void)?
    var onFinish: (() -> Void)?

    init?(device: MTLDevice, launch: Bool) async {
        guard let resources = await FaceResources.shared(device) else { return nil }
        self.resources = resources
        self.launch = launch
        exitStyle = launch ? PalmiLaunchExit.next() : .spin
        super.init()
    }

    private var elapsed: Float {
        origin.map { Float(CACurrentMediaTime() - $0) } ?? 0
    }

    private func radius(in size: CGSize) -> Float {
        let width = Float(size.width), height = Float(size.height)
        return launch ? min(width * 0.395, height * 0.325, 260) : min(width * 0.45, height * 0.48)
    }

    func beginTransform() {
        motion.beginTransform()
        transforming = true
        hasTransformed = true
    }

    // Support of the rounded face along a view axis, including its extruded depth.
    // This keeps the silhouette inside the panel even when a corner points upward.
    private func halfExtent(along axis: SIMD3<Float>) -> Float {
        let v = motion.rotation.inverse.act(axis)
        let outline = (100 * abs(v.x) + 64 * abs(v.y) + 210 * simd_length(SIMD2(v.x, v.y))) / 310
        return hypot(outline, 0.58 * v.z)
    }

    private func fittedRadius(in size: CGSize, extent: SIMD2<Float>, lift: Float) -> Float {
        min(Float(size.width) * 0.5 / extent.x, Float(size.height) * (0.5 - 0.5 * exitStyle.rise * lift) / extent.y)
    }

    func transform(scale: Float, roll: Float, in view: MTKView) {
        guard transforming else { return }
        motion.roll(by: roll)
        let extent = SIMD2(halfExtent(along: [1, 0, 0]), halfExtent(along: [0, 1, 0]))
        let base = unscaledRadius > 0 ? unscaledRadius : radius(in: view.bounds.size)
        let maximum = fittedRadius(in: view.bounds.size, extent: extent, lift: 0) / max(1, base)
        zoom = min(max(min(zoom, maximum) * scale, 0.45), maximum)
        if reducedMotion { view.setNeedsDisplay() }
    }

    func endTransform() {
        transforming = false
        nextAutoSpin = elapsed + 0.55
    }

    func touch(_ phase: UITouch.Phase, at point: CGPoint, in view: MTKView) {
        if launch && motion.spinStart != nil { return }
        let r = max(1, hasTransformed && drawnRadius > 0 ? drawnRadius : radius(in: view.bounds.size))
        let normalized = simd_clamp(SIMD2(Float(point.x - view.bounds.midX), Float(point.y - view.bounds.midY)) / r,
                                    SIMD2(repeating: -1), SIMD2(repeating: 1))
        switch phase {
        case .began: motion.begin(at: point, normalized: normalized, time: elapsed)
        case .moved: motion.move(to: point, normalized: normalized, radius: r, time: elapsed)
        case .ended, .cancelled:
            if motion.end(time: elapsed, cancelled: phase == .cancelled, launch: launch) { onTap?() }
        default: break
        }
        if reducedMotion { view.setNeedsDisplay() }
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard view.bounds.width > 0, view.bounds.height > 0 else { return }
        if origin == nil { origin = CACurrentMediaTime() }
        let time = elapsed
        let dt = min(1.0 / 20, max(0, time - previous))
        previous = time
        if launch && !transforming && motion.spinStart == nil && time >= max(nextAutoSpin, motion.down ? 1.55 : 0) { motion.beginSpin(time, autoAxis: exitStyle.axis) }
        motion.step(time: time, dt: dt, launch: launch, reducedMotion: reducedMotion)
        let spin = motion.spinStart.map { time - $0 } ?? 0
        let bandageAnimating = abs(easedBandage.x - bandageTargets.x) > 0.004 || abs(easedBandage.y - bandageTargets.y) > 0.004
        if !reducedMotion {
            let fps = launch || transforming || motion.interacting || bandageAnimating ? (lowPower ? 30 : 60) : (lowPower ? 15 : 30)
            if view.preferredFramesPerSecond != fps { view.preferredFramesPerSecond = fps }
        }
        guard slots.wait(timeout: .now()) == .success else { return }
        guard let command = resources.queue.makeCommandBuffer(), let pass = view.currentRenderPassDescriptor,
              let drawable = view.currentDrawable, let encoder = command.makeRenderCommandEncoder(descriptor: pass)
        else { slots.signal(); return }
        let size = SIMD2<Float>(Float(view.bounds.width), Float(view.bounds.height))
        let rise = min(time / 0.50, 1) - 1
        let arrival: Float = reducedMotion ? 1 : 1 + 2.4 * rise * rise * rise + 1.4 * rise * rise
        let lift: Float = launch ? simd_smoothstep(0.12, 1.05, spin) : 0
        let restingRadius = radius(in: view.bounds.size)
        let initialRadius = launch ? min(123.5, min(size.x, size.y) * 0.48) : restingRadius * 0.88
        let breathe: Float = reducedMotion ? 1 : 1 + sin(time * 1.3) * 0.012
        var radius = (initialRadius + (restingRadius - initialRadius) * arrival + restingRadius * exitStyle.zoom * lift)
            * breathe * (1 - motion.press * 0.035)
        unscaledRadius = radius
        if hasTransformed {
            let extent = SIMD2(halfExtent(along: [1, 0, 0]), halfExtent(along: [0, 1, 0]))
            radius = min(radius * zoom, fittedRadius(in: view.bounds.size, extent: extent, lift: lift))
            let half = extent * radius
            transformedFaceBounds = CGRect(x: CGFloat(size.x / 2 - half.x), y: CGFloat(size.y * (0.5 - 0.5 * exitStyle.rise * lift) - half.y),
                                           width: CGFloat(2 * half.x), height: CGFloat(2 * half.y))
        }
        drawnRadius = radius
        let b = (time + (launch ? 3.39 : 0)).truncatingRemainder(dividingBy: 3.7)
        let b2 = (time + 1.1).truncatingRemainder(dividingBy: 9.3)
        let blink: Float = reducedMotion ? 1 : 1 - 0.94 * max(exp(-pow((b-0.2)/0.07,2)), exp(-pow((b2-0.2)/0.07,2)))
        if previewBlink == nil { companionPose?.rotation = motion.rotation }
        let gaze = motion.gaze * SIMD2<Float>(22,13)
        let t: Float = reducedMotion ? 0 : time
        var material = PalmiMaterialStore.shared.uniforms
        let lightAngle = material.feature.w
        let light = simd_normalize(SIMD3(sin(lightAngle) * 0.65 + 0.7 * motion.touch.x + 0.12 * sin(t * 0.85),
                                         cos(lightAngle) * 0.65 - 0.7 * motion.touch.y + 0.055 * sin(t * 0.61), 0.8))
        let halfway = simd_normalize(light + SIMD3(0, 0, 1))
        let activeRipples = reducedMotion ? [] : motion.ripples
        let primaryFlood: Float = activeRipples.last?.progress ?? 0
        let anyRippleGate: Float = activeRipples.contains(where: { $0.gate > 0.001 }) ? 1 : 0
        func rippleSlot(_ index: Int) -> SIMD4<Float> {
            guard index < activeRipples.count else { return .zero }
            let r = activeRipples[index]
            return SIMD4(r.center.x, r.center.y, r.progress, r.gate)
        }
        let blend: Float = reducedMotion || previewBlink != nil ? 1 : 1 - exp(-12 * dt)
        if let previous = easedFace { material.face = previous + (material.face - previous) * blend }
        if let previous = easedSmile { material.smile = previous + (material.smile - previous) * blend }
        easedFace = material.face
        easedSmile = material.smile
        if reducedMotion {
            easedBandage = bandageTargets
        } else {
            let eyeRate: Float = bandageTargets.x > easedBandage.x ? 16 : 4.2
            let mouthRate: Float = bandageTargets.y > easedBandage.y ? 16 : 4.2
            easedBandage.x += (bandageTargets.x - easedBandage.x) * (1 - exp(-eyeRate * dt))
            easedBandage.y += (bandageTargets.y - easedBandage.y) * (1 - exp(-mouthRate * dt))
            if abs(easedBandage.x - bandageTargets.x) < 0.002 { easedBandage.x = bandageTargets.x }
            if abs(easedBandage.y - bandageTargets.y) < 0.002 { easedBandage.y = bandageTargets.y }
        }
        var frame = FaceFrame(rotation: motion.rotation.vector,
                          layout: SIMD4(2*radius/size.x, 2*radius/size.y, exitStyle.rise*lift, t),
                          expression: SIMD4(previewBlink ?? blink, gaze.x, gaze.y, 0),
                          touch: SIMD4(motion.touch.x, motion.touch.y, motion.press, primaryFlood),
                          mood: SIMD4(motion.mood.x, easedBandage.x, motion.mood.z, easedBandage.y),
                          light: SIMD4(light, anyRippleGate), halfway: SIMD4(halfway, 0), material: material,
                          ripples: (rippleSlot(0), rippleSlot(1), rippleSlot(2), rippleSlot(3), rippleSlot(4), rippleSlot(5)))
        resources.encode(&frame, into: encoder, neutralPipeline: resources.neutralPipeline)
        let slots = self.slots
        command.addCompletedHandler { _ in slots.signal() }
        if let onFirstFrame {
            self.onFirstFrame = nil
            resources.prepareNeutralPipeline()
            #if targetEnvironment(simulator)
            // The simulator SDK doesn't expose MTLDrawable's presentation callback.
            command.addCompletedHandler { _ in
                Task { @MainActor in onFirstFrame() }
            }
            #else
            drawable.addPresentedHandler { _ in
                Task { @MainActor in onFirstFrame() }
            }
            #endif
        }
        command.present(drawable)
        command.commit()
        if launch && spin >= 0.82, let finish = onFinish {
            onFinish = nil
            // Keep drawing through the crossfade. Dismantling the surface ends the clock.
            finish()
        }
    }
}
