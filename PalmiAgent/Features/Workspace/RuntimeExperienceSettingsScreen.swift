import SwiftUI

struct RuntimeExperienceSettingsScreen: View {
    @AppStorage(PalmiReasoningUIStyle.storageKey) private var styleRaw = PalmiReasoningUIStyle.defaultStyle.rawValue

    var body: some View {
        List {
            Section {
                ForEach(PalmiReasoningUIStyle.allCases) { style in
                    Button {
                        styleRaw = style.rawValue
                    } label: {
                        HStack(spacing: 14) {
                            Image(systemName: style == .neo ? "circle.hexagongrid" : "terminal")
                                .font(.title3)
                                .foregroundStyle(.secondary)
                                .frame(width: 28)
                            VStack(alignment: .leading, spacing: 5) {
                                Text(style.title).font(.body.weight(.medium)).foregroundStyle(.primary)
                                Text(style.caption).font(.footnote).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 8)
                            if PalmiReasoningUIStyle.resolve(styleRaw) == style {
                                Image(systemName: "checkmark").font(.body.weight(.semibold))
                            }
                        }
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("runtime-style-\(style.rawValue)")
                    .accessibilityAddTraits(PalmiReasoningUIStyle.resolve(styleRaw) == style ? .isSelected : [])
                }
            } header: {
                Text(PalmiL10n.tr("settings.runtime.professionalStyle"))
            } footer: {
                Text(PalmiL10n.tr("settings.runtime.progressiveScope"))
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(PalmiL10n.tr("settings.row.runtime"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct GreatPalmiSettingsScreen: View {
    static let launchKey = "palmi.greatPalmi.launch"
    static let runtimeKey = "palmi.greatPalmi.runtime"
    @AppStorage(Self.launchKey) private var launchEnabled = true
    @AppStorage(Self.runtimeKey) private var runtimeEnabled = true
    @Environment(\.scenePhase) private var phase
    private let store = PalmiMaterialStore.shared

    var body: some View {
        GeometryReader { bounds in
            let previewHeight = min(215, bounds.size.height * 0.27)
            VStack(spacing: 0) {
                PalmiRuntimeFace(playbackActive: phase == .active, tapped: {})
                    .frame(width: min(bounds.size.width, previewHeight * 1.5), height: previewHeight)
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Palmi")
                    .accessibilityAddTraits(.isImage)
                Form {
                    PalmiMaterialControls(store: store)
                    Section {
                        Toggle(PalmiL10n.tr("greatPalmi.launch"), isOn: $launchEnabled)
                        Toggle(PalmiL10n.tr("greatPalmi.runtime"), isOn: $runtimeEnabled)
                    }
                }
                .contentMargins(.top, 8, for: .scrollContent)
            }
            .background(Color(uiColor: .systemGroupedBackground))
        }
        .navigationTitle(PalmiL10n.tr("greatPalmi.title"))
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: phase) { _, phase in
            if phase != .active { store.saveIfNeeded() }
        }
        .onDisappear { store.saveIfNeeded() }
    }
}

private struct PalmiMaterialControls: View {
    let store: PalmiMaterialStore
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var draggingField: String?

    var body: some View {
        Section {
            VStack(spacing: 4) {
                HStack {
                    Text(PalmiL10n.tr("greatPalmi.tune")).font(.headline)
                    Spacer()
                    Button(PalmiL10n.tr("greatPalmi.reset")) { store.reset() }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .controlSize(.small)
                        .disabled(store.material == PalmiMaterial())
                }
                .padding(.bottom, 4)
                HStack(spacing: 16) {
                    paletteButton("tide", "#165E86", "#6FFFE1")
                    paletteButton("dusk", "#533180", "#FF9FAD")
                    paletteButton("ember", "#A52C36", "#FFD28A")
                    Spacer(minLength: 0)
                }
                .padding(.bottom, 8)
                colorPicker(accent: false)
                colorPicker(accent: true)
                Picker(PalmiL10n.tr("tool.material.field.finish"), selection: Binding(
                    get: { store.material.finishPreset },
                    set: { value in if let value { store.edit { $0.finishPreset = value } } }
                )) {
                    if store.material.finishPreset == nil { Text(PalmiL10n.tr("greatPalmi.custom")).tag(nil as PalmiMaterial.Finish?) }
                    ForEach(PalmiMaterial.Finish.allCases, id: \.self) { style in
                        Text(PalmiL10n.tr("greatPalmi.finish." + style.rawValue)).tag(Optional(style))
                    }
                }
                Picker(PalmiL10n.tr("tool.material.field.expression"), selection: Binding(
                    get: { store.material.expression }, set: { value in store.edit { $0.expression = value } }
                )) {
                    ForEach(PalmiMaterial.Expression.allCases, id: \.self) { value in
                        Text(PalmiL10n.tr("greatPalmi.expression." + value.rawValue)).tag(value)
                    }
                }
                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 2) {
                    ForEach(PalmiMaterialStore.textureFields, id: \.name) { field in
                        let title = PalmiL10n.tr("tool.material.field." + field.name)
                        let value = store.material[keyPath: field.path]
                        if typeSize.isAccessibilitySize {
                            GridRow {
                                VStack(alignment: .leading, spacing: 0) {
                                    HStack {
                                        Text(title).accessibilityHidden(true)
                                        Spacer()
                                        number(value, field)
                                    }
                                    slider(field, title)
                                }
                                .padding(.vertical, 4)
                            }
                        } else {
                            GridRow {
                                Text(title).foregroundStyle(.secondary)
                                    .frame(maxWidth: 96, alignment: .leading)
                                    .accessibilityHidden(true)
                                slider(field, title)
                                number(value, field).gridColumnAlignment(.trailing)
                            }
                        }
                    }
                }
                .font(.subheadline)
            }
            .padding(.vertical, 4)
        }
    }

    private func paletteButton(_ name: String, _ base: String, _ accent: String) -> some View {
        Button {
            store.edit { $0.baseColor = base; $0.accentColor = accent }
        } label: {
            Capsule().fill(LinearGradient(colors: [swatch(PalmiMaterial.rgb(base)!), swatch(PalmiMaterial.rgb(accent)!)],
                                          startPoint: .leading, endPoint: .trailing))
                .frame(width: 48, height: 24)
                .overlay {
                    if store.material.baseColor == base && store.material.accentColor == accent {
                        Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(.white).shadow(radius: 2)
                    }
                }
                .frame(minHeight: 44)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(PalmiL10n.tr("greatPalmi.palette." + name))
    }

    private func swatch(_ v: SIMD3<Float>) -> Color {
        Color(.sRGB, red: Double(v.x), green: Double(v.y), blue: Double(v.z))
    }

    @Environment(\.self) private var environment
    private func colorPicker(accent: Bool) -> some View {
        ColorPicker(PalmiL10n.tr(accent ? "tool.material.field.accent_color" : "tool.material.field.base_color"),
                    selection: Binding(get: { swatch(store.material.color(accent: accent)) }, set: { selection in
                        let c = selection.resolve(in: environment)
                        let hex = PalmiMaterial.hex([c.red, c.green, c.blue])
                        store.edit { if accent { $0.accentColor = hex } else { $0.baseColor = hex } }
                    }), supportsOpacity: false)
            .frame(minHeight: 44)
    }

    private func number(_ value: Double, _ field: PalmiMaterialStore.Field) -> some View {
        Text(value, format: .number.precision(.fractionLength((field.step == 1 ? 0 : 1)...4)))
            .monospacedDigit()
            .accessibilityHidden(true)
    }

    private func slider(_ field: PalmiMaterialStore.Field, _ title: String) -> some View {
        Slider(value: Binding(
            get: { store.material[keyPath: field.path] },
            set: { store.set($0, for: field, persist: draggingField != field.name) }
        ), in: field.range, step: field.step) {
            Text(title)
        } onEditingChanged: { editing in
            draggingField = editing ? field.name : nil
            if !editing { store.saveIfNeeded() }
        }
        .labelsHidden()
        .tint(.primary)
        .accessibilityValue(store.material[keyPath: field.path].formatted())
        .frame(minHeight: 44)
    }
}
