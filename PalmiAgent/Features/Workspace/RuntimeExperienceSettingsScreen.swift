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
    @State private var eyeBandageVisible = false
    @State private var mouthBandageVisible = false
    @State private var eyeBandageTask: Task<Void, Never>?
    @State private var mouthBandageTask: Task<Void, Never>?
    private let store = PalmiMaterialStore.shared

    var body: some View {
        GeometryReader { bounds in
            let previewHeight = min(215, bounds.size.height * 0.27)
            VStack(spacing: 0) {
                PalmiRuntimeFace(
                    playbackActive: phase == .active,
                    eyeBandage: eyeBandageVisible,
                    mouthBandage: mouthBandageVisible,
                    tapped: {}
                )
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
        .onChange(of: launchEnabled) { _, enabled in
            triggerBandage(isMouth: false, show: !enabled)
        }
        .onChange(of: runtimeEnabled) { _, enabled in
            triggerBandage(isMouth: true, show: !enabled)
        }
        .onChange(of: phase) { _, phase in
            if phase != .active { store.saveIfNeeded() }
        }
        .onDisappear {
            eyeBandageTask?.cancel()
            mouthBandageTask?.cancel()
            eyeBandageTask = nil
            mouthBandageTask = nil
            store.saveIfNeeded()
        }
    }

    private func triggerBandage(isMouth: Bool, show: Bool) {
        if isMouth {
            mouthBandageTask?.cancel()
            mouthBandageTask = nil
        } else {
            eyeBandageTask?.cancel()
            eyeBandageTask = nil
        }

        guard show else {
            if isMouth { mouthBandageVisible = false } else { eyeBandageVisible = false }
            return
        }

        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        if isMouth { mouthBandageVisible = true } else { eyeBandageVisible = true }

        let task = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(2400))
            guard !Task.isCancelled else { return }
            if isMouth {
                mouthBandageVisible = false
                mouthBandageTask = nil
            } else {
                eyeBandageVisible = false
                eyeBandageTask = nil
            }
        }
        if isMouth { mouthBandageTask = task } else { eyeBandageTask = task }
    }
}

private struct PalmiMaterialControls: View {
    let store: PalmiMaterialStore
    @Environment(\.self) private var environment
    @State private var draggingField: String?

    private let presetColumns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 3)

    var body: some View {
        Section {
            LazyVGrid(columns: presetColumns, spacing: 10) {
                ForEach(PalmiMaterial.presets) { preset in
                    presetTile(preset)
                }
            }
            .padding(.vertical, 6)
        } header: {
            HStack {
                Text(PalmiL10n.tr("greatPalmi.section.presets"))
                Spacer()
                Button(PalmiL10n.tr("greatPalmi.reset")) {
                    withAnimation(.snappy(duration: 0.25)) { store.reset() }
                }
                .font(.footnote.weight(.medium))
                .textCase(nil)
                .disabled(store.material == PalmiMaterial())
            }
        }

        Section(PalmiL10n.tr("greatPalmi.section.appearance")) {
            Picker(PalmiL10n.tr("tool.material.field.color_mode"), selection: Binding(
                get: { store.material.colorMode },
                set: { value in
                    withAnimation(.snappy(duration: 0.22)) {
                        store.edit { $0.colorMode = value }
                    }
                }
            )) {
                ForEach(PalmiMaterial.ColorMode.allCases, id: \.self) { mode in
                    Text(PalmiL10n.tr("greatPalmi.colorMode." + mode.rawValue)).tag(mode)
                }
            }

            if store.material.colorMode == .duo {
                colorPicker(accent: false)
                colorPicker(accent: true)
            }

            Picker(PalmiL10n.tr("tool.material.field.style"), selection: Binding(
                get: { store.material.surfaceStyle },
                set: { value in store.edit { $0.surfaceStyle = value } }
            )) {
                ForEach(PalmiMaterial.SurfaceStyle.allCases, id: \.self) { style in
                    Text(PalmiL10n.tr("greatPalmi.style." + style.rawValue)).tag(style)
                }
            }

            Picker(PalmiL10n.tr("tool.material.field.finish"), selection: Binding(
                get: { store.material.finishPreset },
                set: { value in if let value { store.edit { $0.finishPreset = value } } }
            )) {
                if store.material.finishPreset == nil {
                    Text(PalmiL10n.tr("greatPalmi.custom")).tag(nil as PalmiMaterial.Finish?)
                }
                ForEach(PalmiMaterial.Finish.allCases, id: \.self) { style in
                    Text(PalmiL10n.tr("greatPalmi.finish." + style.rawValue)).tag(Optional(style))
                }
            }

            Picker(PalmiL10n.tr("tool.material.field.expression"), selection: Binding(
                get: { store.material.expression },
                set: { value in store.edit { $0.expression = value } }
            )) {
                ForEach(PalmiMaterial.Expression.allCases, id: \.self) { value in
                    Text(PalmiL10n.tr("greatPalmi.expression." + value.rawValue)).tag(value)
                }
            }

            ColorPicker(PalmiL10n.tr("tool.material.field.feature_color"), selection: Binding(
                get: { swatch(store.material.resolvedFeatureColor()) },
                set: { selection in
                    let c = selection.resolve(in: environment)
                    let hex = PalmiMaterial.hex([c.red, c.green, c.blue])
                    store.edit { $0.featureColor = hex }
                }
            ), supportsOpacity: false)
        }

        Section(PalmiL10n.tr("greatPalmi.section.dynamics")) {
            ForEach(PalmiMaterialStore.textureFields, id: \.name) { field in
                sliderRow(for: field)
            }
        }

        Section(PalmiL10n.tr("greatPalmi.section.lighting")) {
            ColorPicker(PalmiL10n.tr("tool.material.field.light_color"), selection: Binding(
                get: { swatch(store.material.resolvedLightColor()) },
                set: { selection in
                    let c = selection.resolve(in: environment)
                    let hex = PalmiMaterial.hex([c.red, c.green, c.blue])
                    store.edit { $0.lightColor = hex }
                }
            ), supportsOpacity: false)

            ForEach(PalmiMaterialStore.lightingFields, id: \.name) { field in
                sliderRow(for: field)
            }
        }
    }

    private func sliderRow(for field: PalmiMaterialStore.Field) -> some View {
        let title = PalmiL10n.tr("tool.material.field." + field.name)
        let value = store.material[keyPath: field.path]
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                Spacer()
                number(value, field)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            slider(field, title)
        }
        .padding(.vertical, 4)
    }

    private func presetTile(_ preset: PalmiMaterial.Preset) -> some View {
        let isSelected = preset.matches(store.material)
        let colors = preset.colors.compactMap { PalmiMaterial.rgb($0).map(swatch) }
        return Button {
            withAnimation(.snappy(duration: 0.25)) {
                store.edit { preset.apply(to: &$0) }
            }
        } label: {
            VStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: colors.isEmpty ? [.blue, .cyan] : colors,
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(height: 36)
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [.white.opacity(0.32), .clear],
                                    startPoint: .top,
                                    endPoint: .center
                                )
                            )
                    }
                    .overlay {
                        if isSelected {
                            Image(systemName: "checkmark")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                                .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                        }
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(
                                isSelected ? Color.accentColor : Color.primary.opacity(0.10),
                                lineWidth: isSelected ? 2 : 0.75
                            )
                    }

                Text(PalmiL10n.tr("greatPalmi.preset." + preset.id))
                    .font(.caption.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? .primary : .secondary)
                    .lineLimit(1)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(PalmiL10n.tr("greatPalmi.preset." + preset.id))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func swatch(_ v: SIMD3<Float>) -> Color {
        Color(.sRGB, red: Double(v.x), green: Double(v.y), blue: Double(v.z))
    }

    private func colorPicker(accent: Bool) -> some View {
        ColorPicker(PalmiL10n.tr(accent ? "tool.material.field.accent_color" : "tool.material.field.base_color"),
                    selection: Binding(get: { swatch(store.material.color(accent: accent)) }, set: { selection in
                        let c = selection.resolve(in: environment)
                        let hex = PalmiMaterial.hex([c.red, c.green, c.blue])
                        store.edit {
                            $0.colorMode = .duo
                            if accent { $0.accentColor = hex } else { $0.baseColor = hex }
                        }
                    }), supportsOpacity: false)
    }

    @ViewBuilder
    private func number(_ value: Double, _ field: PalmiMaterialStore.Field) -> some View {
        if field.name == "light_angle" {
            Text("\(Int(value.rounded()))°")
                .monospacedDigit()
                .accessibilityHidden(true)
        } else {
            Text(value, format: .number.precision(.fractionLength((field.step >= 1 ? 0 : (field.step < 0.1 ? 2 : 1))...4)))
                .monospacedDigit()
                .accessibilityHidden(true)
        }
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
        .tint(.accentColor)
        .accessibilityValue(store.material[keyPath: field.path].formatted())
    }
}
