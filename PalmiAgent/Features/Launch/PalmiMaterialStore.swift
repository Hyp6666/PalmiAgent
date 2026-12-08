import Foundation
import CoreFoundation
import Observation
import simd

nonisolated struct PalmiMaterial: Equatable, Codable, Sendable {
    enum Expression: String, Codable, CaseIterable {
        case auto, happy, curious, sleepy, surprised, angry

        var weights: SIMD4<Float> {
            switch self {
            case .auto, .happy: .zero
            case .curious: [1,0,0,0]
            case .sleepy: [0,1,0,0]
            case .surprised: [0,0,1,0]
            case .angry: [0,0,0,1]
            }
        }
    }
    enum Finish: String, CaseIterable {
        case glaze, satin, porcelain, chrome
        var lighting: SIMD4<Double> {
            switch self {
            case .glaze: [1.1, 0.7, 3, 3]
            case .satin: [0.34, 0.18, 1.3, 0.4]
            case .porcelain: [0.9, 0.46, 1.1, 1.2]
            case .chrome: [1.95, 0.95, 2.6, 1.65]
            }
        }
    }
    enum ColorMode: String, Codable, CaseIterable, Sendable {
        case duo, rainbow, aurora, iridescent, neon, sunset

        var shaderIndex: Float {
            switch self {
            case .duo: 0
            case .rainbow: 1
            case .aurora: 2
            case .iridescent: 3
            case .neon: 4
            case .sunset: 5
            }
        }
    }

    enum SurfaceStyle: String, Codable, CaseIterable, Sendable {
        case fluid, prism, aurora, caustics, mosaic

        var shaderIndex: Float {
            switch self {
            case .fluid: 0
            case .prism: 1
            case .aurora: 2
            case .caustics: 3
            case .mosaic: 4
            }
        }
    }

    struct Preset: Identifiable, Equatable, Sendable {
        let id: String
        let colors: [String]
        let colorMode: ColorMode
        let surfaceStyle: SurfaceStyle
        let finish: Finish
        let baseColor: String?
        let accentColor: String?
        var featureColor: String? = nil
        let pattern: Double
        let drift: Double
        let dots: Double

        func apply(to material: inout PalmiMaterial) {
            material.colorMode = colorMode
            material.surfaceStyle = surfaceStyle
            material.finishPreset = finish
            if let baseColor { material.baseColor = baseColor }
            if let accentColor { material.accentColor = accentColor }
            material.featureColor = featureColor
            material.pattern = pattern
            material.drift = drift
            material.dots = dots
        }

        func matches(_ material: PalmiMaterial) -> Bool {
            guard material.colorMode == colorMode,
                  material.surfaceStyle == surfaceStyle,
                  material.finishPreset == finish else { return false }
            if colorMode == .duo {
                return material.baseColor == baseColor && material.accentColor == accentColor
            }
            return true
        }
    }

    static let presets: [Preset] = [
        Preset(id: "jade", colors: ["#165E86", "#3AC4C7", "#6FFFE1"],
               colorMode: .duo, surfaceStyle: .fluid, finish: .glaze,
               baseColor: "#165E86", accentColor: "#6FFFE1", pattern: 1.1, drift: 2.8, dots: 3.0),
        Preset(id: "argb", colors: ["#FF2D55", "#FFCC00", "#34C759", "#00C7FF", "#AF52DE"],
               colorMode: .rainbow, surfaceStyle: .prism, finish: .chrome,
               baseColor: nil, accentColor: nil, pattern: 1.2, drift: 2.6, dots: 1.4),
        Preset(id: "aurora", colors: ["#181E5A", "#00D4B4", "#4BF29E", "#A64DFF"],
               colorMode: .aurora, surfaceStyle: .aurora, finish: .glaze,
               baseColor: nil, accentColor: nil, pattern: 1.0, drift: 1.8, dots: 2.2),
        Preset(id: "holo", colors: ["#B8F1FF", "#E5C6FF", "#FFD6EC", "#FFF0C2"],
               colorMode: .iridescent, surfaceStyle: .fluid, finish: .porcelain,
               baseColor: nil, accentColor: nil, pattern: 1.3, drift: 2.2, dots: 2.8),
        Preset(id: "cyber", colors: ["#120B2E", "#00F5FF", "#FF29B8", "#8B5CF6"],
               colorMode: .neon, surfaceStyle: .mosaic, finish: .chrome,
               baseColor: nil, accentColor: nil, featureColor: "#8CF6FF",
               pattern: 1.4, drift: 2.4, dots: 1.0),
        Preset(id: "ember", colors: ["#9E2638", "#FF6B35", "#FFD166", "#B35CFF"],
               colorMode: .sunset, surfaceStyle: .caustics, finish: .glaze,
               baseColor: nil, accentColor: nil, pattern: 1.2, drift: 2.0, dots: 2.4)
    ]

    var baseColor: String?
    var accentColor: String?
    var featureColor: String?
    var lightColor: String?
    var colorMode: ColorMode = .duo
    var surfaceStyle: SurfaceStyle = .fluid
    var expression: Expression = .auto
    var finishPreset: Finish? {
        get { Finish.allCases.first { $0.lighting == SIMD4(gloss, glossEdge, rim, glow) } }
        set {
            guard let v = newValue?.lighting else { return }
            (gloss, glossEdge, rim, glow) = (v.x, v.y, v.z, v.w)
        }
    }

    static func rgb(_ hex: String) -> SIMD3<Float>? {
        guard hex.utf8.count == 7, hex.first == "#", hex.dropFirst().allSatisfy({ $0.isHexDigit && $0.isASCII }),
              let n = UInt32(hex.dropFirst(), radix: 16) else { return nil }
        return SIMD3(Float(n >> 16), Float((n >> 8) & 255), Float(n & 255)) / 255
    }

    static func hex(_ rgb: SIMD3<Float>) -> String {
        let bytes = simd_clamp(rgb, .zero, .one) * 255
        return String(format: "#%02X%02X%02X", Int(bytes.x.rounded()), Int(bytes.y.rounded()), Int(bytes.z.rounded()))
    }

    func color(accent: Bool) -> SIMD3<Float> {
        if let hex = accent ? accentColor : baseColor, let rgb = Self.rgb(hex) { return rgb }
        let original: SIMD3<Float> = accent ? [0.87,0.98,1] : [0.22,0.53,0.97]
        let angle = Float(hue - 55) * .pi / 180
        let axis = SIMD3<Float>(repeating: 1 / sqrt(3))
        let rotated = original * cos(angle) + simd_cross(axis, original) * sin(angle)
            + axis * simd_dot(axis, original) * (1 - cos(angle))
        let grey = SIMD3<Float>(repeating: simd_dot(rotated, [0.299,0.587,0.114]))
        return simd_clamp(grey + Float(colour / 1.6) * (rotated - grey), .zero, .one)
    }

    func resolvedFeatureColor() -> SIMD3<Float> {
        if let featureColor, let rgb = Self.rgb(featureColor) { return rgb }
        return [0.071, 0.125, 0.165]
    }

    func resolvedLightColor() -> SIMD3<Float> {
        if let lightColor, let rgb = Self.rgb(lightColor) { return rgb }
        return [0.96, 0.98, 1.0]
    }

    var hue: Double = 55
    var colour: Double = 1.6
    var white: Double = 0.4
    var gloss: Double = 1.1
    var glossEdge: Double = 0.7
    var rim: Double = 3
    var glow: Double = 3
    var pattern: Double = 1.1
    var drift: Double = 2.8
    var dots: Double = 3
    var lightAngle: Double = -32
    var lightIntensity: Double = 1.0

    nonisolated struct Uniforms: Sendable {
        let tone: SIMD4<Float>
        let finish: SIMD4<Float>
        let pattern: SIMD4<Float>
        let base: SIMD4<Float>
        let accent: SIMD4<Float>
        var face: SIMD4<Float>
        var smile: SIMD4<Float>
        let feature: SIMD4<Float>     // rgb = eye/mouth color, w = lightAngle (radians)
        let lightTint: SIMD4<Float>   // rgb = light color, w = lightIntensity

        init(_ material: PalmiMaterial) {
            // The native palette already incorporates the original 55-degree preset.
            let custom = material.baseColor != nil || material.accentColor != nil
            base = SIMD4(material.color(accent: false), custom ? 1 : 0)
            accent = SIMD4(material.color(accent: true), material.colorMode.shaderIndex)
            face = material.expression.weights
            smile = SIMD4(material.expression == .happy ? 1 : 0, 0, 0, 0)
            let angle = (material.hue - 55) * .pi / 180
            tone = SIMD4(SIMD4<Double>(cos(angle), sin(angle), material.colour / 1.6, material.white - 0.4))
            finish = SIMD4(SIMD4<Double>(material.gloss / 1.1, material.glossEdge, material.rim / 3, material.glow / 3))
            pattern = SIMD4(SIMD4<Double>(material.pattern, material.drift, material.dots, Double(material.surfaceStyle.shaderIndex)))
            feature = SIMD4(material.resolvedFeatureColor(), Float(material.lightAngle * .pi / 180))
            lightTint = SIMD4(material.resolvedLightColor(), Float(material.lightIntensity))
        }
    }
}

@MainActor
@Observable
final class PalmiMaterialStore {
    struct Field {
        let name: String
        let label: String
        let range: ClosedRange<Double>
        let path: WritableKeyPath<PalmiMaterial, Double>
        var step: Double {
            if path == \PalmiMaterial.hue { return 1 }
            if path == \PalmiMaterial.lightAngle { return 5 }
            if path == \PalmiMaterial.lightIntensity { return 0.05 }
            return 0.1
        }

        init(_ name: String, _ label: String, _ range: ClosedRange<Double>, _ path: WritableKeyPath<PalmiMaterial, Double>) {
            self.name = name
            self.label = label
            self.range = range
            self.path = path
        }
    }

    static let fields: [Field] = [
        .init("hue", "Hue rotation in degrees", -180...180, \.hue),
        .init("colour", "Colour saturation", 0...1.6, \.colour),
        .init("white", "White pigment", 0...2, \.white),
        .init("gloss", "Gloss intensity", 0...2, \.gloss),
        .init("gloss_edge", "Sharpness of the reflected highlight", 0...1, \.glossEdge),
        .init("rim_light", "Rim lighting", 0...3, \.rim),
        .init("glow", "Crown and touch-wave glow", 0...3, \.glow),
        .init("pattern", "Material pattern scale", 0.4...2.4, \.pattern),
        .init("drift", "Material pattern speed", 0...4, \.drift),
        .init("dots", "Microdot intensity", 0...3, \.dots),
        .init("light_angle", "Key light azimuth angle in degrees", -180...180, \.lightAngle),
        .init("light_intensity", "Key light brightness multiplier", 0.2...2.0, \.lightIntensity)
    ]
    static let textureFields = fields.filter { ["pattern", "drift", "dots"].contains($0.name) }
    static let lightingFields = fields.filter { ["light_angle", "light_intensity"].contains($0.name) }

    static var schema: JSONValue {
        var properties: [String: JSONValue] = [:]
        properties["color_mode"] = ToolJSONSchema.string(
            description: "Color palette mode. duo uses base_color and accent_color; rainbow/aurora/iridescent/neon/sunset render simultaneous multi-color effects.",
            enumValues: PalmiMaterial.ColorMode.allCases.map(\.rawValue)
        )
        properties["style"] = ToolJSONSchema.string(
            description: "Surface pattern style rendered by the Metal shader.",
            enumValues: PalmiMaterial.SurfaceStyle.allCases.map(\.rawValue)
        )
        properties["base_color"] = ToolJSONSchema.string(description: "Body color in sRGB #RRGGBB (used in duo color_mode).")
        properties["accent_color"] = ToolJSONSchema.string(description: "Second color woven through the body, sRGB #RRGGBB (used in duo color_mode).")
        properties["feature_color"] = ToolJSONSchema.string(description: "Eye and mouth color in sRGB #RRGGBB.")
        properties["light_color"] = ToolJSONSchema.string(description: "Key light color in sRGB #RRGGBB.")
        properties["finish"] = ToolJSONSchema.string(description: "Surface lighting preset.", enumValues: PalmiMaterial.Finish.allCases.map(\.rawValue))
        properties["expression"] = ToolJSONSchema.string(description: "Resting expression. auto follows touch and gaze.", enumValues: PalmiMaterial.Expression.allCases.map(\.rawValue))
        for field in textureFields + lightingFields {
            properties[field.name] = .object(["type": .string("number"), "description": .string(field.label),
                "minimum": .number(field.range.lowerBound), "maximum": .number(field.range.upperBound),
                "default": .number(PalmiMaterial()[keyPath: field.path])])
        }
        properties["show_at_launch"] = ToolJSONSchema.bool(description: "Show Palmi at app launch.")
        properties["show_in_chat"] = ToolJSONSchema.bool(description: "Show Palmi at the top of conversations.")
        properties["reset"] = ToolJSONSchema.bool(description: "Restore the default material first.")
        let angle: JSONValue = .object(["type": .string("number"), "minimum": .number(-180),
                                        "maximum": .number(180), "default": .number(0)])
        properties["snapshot"] = ToolJSONSchema.object(properties: ["x": angle, "y": angle, "z": angle],
            description: "Export the current face as a workspace PNG. Use {} for front view, or supply rotations in degrees around X, Y, Z in that order. Returns path.")
        return ToolJSONSchema.object(properties: properties)
    }

    static let shared = PalmiMaterialStore()
    static let changed = Notification.Name("palmi.material.changed")
    private static let storageKey = "palmi.greatPalmi.material.v1"
    private let defaults: UserDefaults
    private(set) var material: PalmiMaterial
    @ObservationIgnored private(set) var uniforms: PalmiMaterial.Uniforms
    @ObservationIgnored private var needsSave = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let saved = defaults.dictionary(forKey: Self.storageKey) ?? [:]
        var material = PalmiMaterial()
        for field in Self.fields {
            if let value = saved[field.name] as? NSNumber, field.range.contains(value.doubleValue) {
                material[keyPath: field.path] = value.doubleValue
            }
        }
        for (key, path) in [
            ("base_color", \PalmiMaterial.baseColor),
            ("accent_color", \PalmiMaterial.accentColor),
            ("feature_color", \PalmiMaterial.featureColor),
            ("light_color", \PalmiMaterial.lightColor)
        ] {
            if let hex = saved[key] as? String, PalmiMaterial.rgb(hex) != nil { material[keyPath: path] = hex }
        }
        material.colorMode = (saved["color_mode"] as? String).flatMap(PalmiMaterial.ColorMode.init(rawValue:)) ?? .duo
        material.surfaceStyle = (saved["style"] as? String).flatMap(PalmiMaterial.SurfaceStyle.init(rawValue:)) ?? .fluid
        material.expression = (saved["expression"] as? String).flatMap(PalmiMaterial.Expression.init(rawValue:)) ?? .auto
        self.material = material
        uniforms = .init(material)
    }

    func snapshotAngles(_ arguments: ToolArguments) throws -> SIMD3<Float>? {
        guard let raw = arguments.anyValue("snapshot") else { return nil }
        let invalid = AppError.invalidState(PalmiL10n.tr("tool.material.invalid"))
        let axes = ["x", "y", "z"]
        guard let values = raw as? [String: Any], Set(values.keys).isSubset(of: Set(axes)) else { throw invalid }
        var angles = SIMD3<Float>.zero
        for (index, axis) in axes.enumerated() {
            guard let value = values[axis] else { continue }
            guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
                  (-180.0...180.0).contains(number.doubleValue) else { throw invalid }
            angles[index] = number.floatValue
        }
        return angles
    }

    func proposedMaterial(_ arguments: ToolArguments) throws -> PalmiMaterial {
        let invalid = AppError.invalidState(PalmiL10n.tr("tool.material.invalid"))
        guard !arguments.isEmpty,
              Set(arguments.keys).isSubset(of: Set(Self.fields.map(\.name) + ["reset", "snapshot", "base_color", "accent_color", "feature_color", "light_color", "color_mode", "style", "expression", "finish", "show_at_launch", "show_in_chat"])) else { throw invalid }
        for boolKey in ["show_at_launch", "show_in_chat"] where arguments.contains(boolKey) {
            guard let flag = arguments.anyValue(boolKey) as? NSNumber,
                  CFGetTypeID(flag) == CFBooleanGetTypeID() else { throw invalid }
        }
        var next = material
        if let raw = arguments.anyValue("reset") {
            guard let flag = raw as? NSNumber, CFGetTypeID(flag) == CFBooleanGetTypeID() else { throw invalid }
            if flag.boolValue { next = PalmiMaterial() }
        }
        if arguments.contains("color_mode") {
            guard let mode = arguments.string("color_mode").flatMap(PalmiMaterial.ColorMode.init(rawValue:)) else { throw invalid }
            next.colorMode = mode
        }
        if arguments.contains("style") {
            guard let style = arguments.string("style").flatMap(PalmiMaterial.SurfaceStyle.init(rawValue:)) else { throw invalid }
            next.surfaceStyle = style
        }
        var updatedCustomColor = false
        for (key, path) in [("base_color", \PalmiMaterial.baseColor), ("accent_color", \PalmiMaterial.accentColor)] where arguments.contains(key) {
            guard let hex = arguments.string(key), PalmiMaterial.rgb(hex) != nil else { throw invalid }
            next[keyPath: path] = hex.uppercased()
            updatedCustomColor = true
        }
        if updatedCustomColor && !arguments.contains("color_mode") {
            next.colorMode = .duo
        }
        for (key, path) in [("feature_color", \PalmiMaterial.featureColor), ("light_color", \PalmiMaterial.lightColor)] where arguments.contains(key) {
            guard let hex = arguments.string(key), PalmiMaterial.rgb(hex) != nil else { throw invalid }
            next[keyPath: path] = hex.uppercased()
        }
        if arguments.contains("expression") {
            guard let expression = arguments.string("expression").flatMap(PalmiMaterial.Expression.init(rawValue:)) else { throw invalid }
            next.expression = expression
        }
        if arguments.contains("finish") {
            guard let finish = arguments.string("finish").flatMap(PalmiMaterial.Finish.init(rawValue:)) else { throw invalid }
            next.finishPreset = finish
        }
        for field in Self.fields {
            guard let raw = arguments.anyValue(field.name) else { continue }
            guard let number = raw as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
                  field.range.contains(number.doubleValue) else { throw invalid }
            next[keyPath: field.path] = number.doubleValue
        }
        return next
    }

    func apply(_ arguments: ToolArguments) throws -> String {
        let next = try proposedMaterial(arguments)
        if let launch = (arguments.anyValue("show_at_launch") as? NSNumber)?.boolValue {
            defaults.set(launch, forKey: GreatPalmiSettingsScreen.launchKey)
        }
        if let runtime = (arguments.anyValue("show_in_chat") as? NSNumber)?.boolValue {
            defaults.set(runtime, forKey: GreatPalmiSettingsScreen.runtimeKey)
        }
        var result = values(of: next)
        result["base_color"] = PalmiMaterial.hex(next.color(accent: false))
        result["accent_color"] = PalmiMaterial.hex(next.color(accent: true))
        result["feature_color"] = PalmiMaterial.hex(next.resolvedFeatureColor())
        result["light_color"] = PalmiMaterial.hex(next.resolvedLightColor())
        result["finish"] = next.finishPreset?.rawValue ?? "custom"
        result["show_at_launch"] = defaults.object(forKey: GreatPalmiSettingsScreen.launchKey) as? Bool ?? true
        result["show_in_chat"] = defaults.object(forKey: GreatPalmiSettingsScreen.runtimeKey) as? Bool ?? true
        let data = try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys])
        update(next, persist: true)
        return String(decoding: data, as: UTF8.self)
    }

    func set(_ value: Double, for field: Field, persist: Bool) {
        guard field.range.contains(value) else { return }
        var next = material
        next[keyPath: field.path] = value
        update(next, persist: persist)
    }

    func edit(_ change: (inout PalmiMaterial) -> Void) {
        var next = material
        change(&next)
        update(next, persist: true)
    }

    func reset() { update(PalmiMaterial(), persist: true) }

    func saveIfNeeded() {
        guard needsSave else { return }
        defaults.set(values(of: material), forKey: Self.storageKey)
        needsSave = false
        PalmiLaunchStill.schedule(material)
    }

    private func values(of material: PalmiMaterial) -> [String: Any] {
        var values: [String: Any] = Dictionary(uniqueKeysWithValues: Self.fields.map { ($0.name, material[keyPath: $0.path] as Any) })
        values["base_color"] = material.baseColor
        values["accent_color"] = material.accentColor
        values["feature_color"] = material.featureColor
        values["light_color"] = material.lightColor
        values["color_mode"] = material.colorMode.rawValue
        values["style"] = material.surfaceStyle.rawValue
        values["expression"] = material.expression.rawValue
        return values
    }

    private func update(_ next: PalmiMaterial, persist: Bool) {
        if material != next {
            uniforms = .init(next)
            material = next
            needsSave = true
            NotificationCenter.default.post(name: Self.changed, object: self)
        }
        if persist { saveIfNeeded() }
    }
}
