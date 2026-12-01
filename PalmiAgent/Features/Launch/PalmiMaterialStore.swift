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
    var baseColor: String?
    var accentColor: String?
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

    nonisolated struct Uniforms: Sendable {
        let tone: SIMD4<Float>
        let finish: SIMD4<Float>
        let pattern: SIMD4<Float>
        let base: SIMD4<Float>
        let accent: SIMD4<Float>
        var face: SIMD4<Float>
        var smile: SIMD4<Float>

        init(_ material: PalmiMaterial) {
            // The native palette already incorporates the original 55-degree preset.
            let custom = material.baseColor != nil || material.accentColor != nil
            base = SIMD4(material.color(accent: false), custom ? 1 : 0)
            accent = SIMD4(material.color(accent: true), 0)
            face = material.expression.weights
            smile = SIMD4(material.expression == .happy ? 1 : 0, 0, 0, 0)
            let angle = (material.hue - 55) * .pi / 180
            tone = SIMD4(SIMD4<Double>(cos(angle), sin(angle), material.colour / 1.6, material.white - 0.4))
            finish = SIMD4(SIMD4<Double>(material.gloss / 1.1, material.glossEdge, material.rim / 3, material.glow / 3))
            pattern = SIMD4(SIMD4<Double>(material.pattern, material.drift, material.dots, 0))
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
        var step: Double { path == \PalmiMaterial.hue ? 1 : 0.1 }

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
        .init("dots", "Microdot intensity", 0...3, \.dots)
    ]
    static let textureFields = fields.filter { ["pattern", "drift", "dots"].contains($0.name) }

    static var schema: JSONValue {
        var properties: [String: JSONValue] = [:]
        properties["base_color"] = ToolJSONSchema.string(description: "Body color in sRGB #RRGGBB.")
        properties["accent_color"] = ToolJSONSchema.string(description: "Second color woven through the body, sRGB #RRGGBB.")
        properties["finish"] = ToolJSONSchema.string(description: "Surface lighting preset.", enumValues: PalmiMaterial.Finish.allCases.map(\.rawValue))
        properties["expression"] = ToolJSONSchema.string(description: "Resting expression. auto follows touch and gaze.", enumValues: PalmiMaterial.Expression.allCases.map(\.rawValue))
        for field in textureFields {
            properties[field.name] = .object(["type": .string("number"), "description": .string(field.label),
                "minimum": .number(field.range.lowerBound), "maximum": .number(field.range.upperBound),
                "default": .number(PalmiMaterial()[keyPath: field.path])])
        }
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
        for (key, path) in [("base_color", \PalmiMaterial.baseColor), ("accent_color", \PalmiMaterial.accentColor)] {
            if let hex = saved[key] as? String, PalmiMaterial.rgb(hex) != nil { material[keyPath: path] = hex }
        }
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
              Set(arguments.keys).isSubset(of: Set(Self.fields.map(\.name) + ["reset", "snapshot", "base_color", "accent_color", "expression", "finish"])) else { throw invalid }
        var next = material
        if let raw = arguments.anyValue("reset") {
            guard let flag = raw as? NSNumber, CFGetTypeID(flag) == CFBooleanGetTypeID() else { throw invalid }
            if flag.boolValue { next = PalmiMaterial() }
        }
        for (key, path) in [("base_color", \PalmiMaterial.baseColor), ("accent_color", \PalmiMaterial.accentColor)] where arguments.contains(key) {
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
        var result = values(of: next)
        result["base_color"] = PalmiMaterial.hex(next.color(accent: false))
        result["accent_color"] = PalmiMaterial.hex(next.color(accent: true))
        result["finish"] = next.finishPreset?.rawValue ?? "custom"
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
