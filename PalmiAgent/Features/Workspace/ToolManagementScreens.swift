import SwiftUI

struct ToolManagementOverviewScreen: View {
    var body: some View {
        List {
            ForEach(ToolManagementCatalog.sections) { section in
                Section(section.id.localizedTitle) {
                    ForEach(ToolManagementCatalog.groups(in: section.id)) { group in
                        NavigationLink {
                            ToolBrowserGroup(group: group)
                        } label: {
                            let appearance = ToolManagementGroupAppearance.forGroup(group.id)
                            Label { Text(group.id.localizedTitle) } icon: {
                                Image(systemName: appearance.symbolName).foregroundStyle(appearance.tint)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle(PalmiL10n.tr("tool.management.title"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct ToolBrowserGroup: View {
    let group: ToolManagementGroupDefinition

    var body: some View {
        let actions = ActionCatalog.all.filter { group.actionIDs.contains($0.id) }
        let facades = AgentExternalToolFacadeCatalog.availableFacades(from: actions)
        let definitions = LLMToolDefinitionBuilder.makeToolDefinitions(for: actions)
        let backingIDs = Set(facades.flatMap(\.backingActionIDs))
        List {
            ForEach(facades) { facade in
                if let definition = definitions.first(where: { $0.function.name == facade.modelToolName }) {
                    NavigationLink(facade.localizedTitle) {
                        ToolBrowserDetail(title: facade.localizedTitle, function: definition.function,
                            backing: actions.filter { facade.backingActionIDs.contains($0.id) },
                            children: facade.name == .browser ? BrowserRuntimeTools.definitions(askUserEnabled: true) : [])
                    }
                }
            }
            ForEach(actions.filter { !backingIDs.contains($0.id) }) { action in
                NavigationLink(action.localizedTitleForUI) {
                    ToolBrowserDetail(title: action.localizedTitleForUI,
                                      function: LLMToolDefinitionBuilder.makeToolDefinition(for: action).function)
                }
            }
            if group.id == .conversationCollaboration {
                Section(PalmiL10n.tr("tool.browse.runtime")) {
                    ToolFunctionLinks(definitions: AgentInfrastructureToolDefinitionFactory.makeToolDefinitions(
                        includesTaskTool: true, includesAgentTool: true
                    ) + [AgentLoop.phaseThoughtToolDefinition(), NextPromptSuggestionService.tool, ToolReviewer.definition])
                }
            }
            if group.id == .bionicPersonas {
                Section(PalmiL10n.tr("tool.browse.runtime")) {
                    ToolFunctionLinks(definitions: (try? BionicToolbox.definitions(BionicToolbox.schemas.keys.sorted())) ?? [])
                }
            }
        }
        .navigationTitle(group.id.localizedTitle)
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct ToolFunctionLinks: View {
    let definitions: [AgentModelToolDefinition]
    var body: some View {
        ForEach(definitions, id: \.function.name) { item in
            NavigationLink(item.function.name) {
                ToolBrowserDetail(title: item.function.name, function: item.function)
            }
        }
    }
}

private struct ToolBrowserDetail: View {
    let title: String
    let function: AgentModelFunctionDefinition
    var backing: [ToolAction] = []
    var children: [AgentModelToolDefinition] = []
    @State private var showJSON = false

    var body: some View {
        List {
            if title != function.name {
                Text(verbatim: function.name).font(.body.monospaced()).textSelection(.enabled)
            }
            if case .object(let schema) = function.parameters,
               case .object(let fields) = schema["properties"] {
                Section(PalmiL10n.tr("tool.browse.fields")) {
                    if fields.isEmpty { Text(PalmiL10n.tr("tool.browse.noFields")).foregroundStyle(.secondary) }
                    let required = schema["required"]?.strings ?? []
                    ForEach(fields.keys.sorted(), id: \.self) { name in
                        if case .object(let field) = fields[name] {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(verbatim: name).font(.subheadline.monospaced().weight(.medium))
                                    Spacer()
                                    if required.contains(name) {
                                        Text(PalmiL10n.tr("tool.browse.required")).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                if case .string(let type) = field["type"] {
                                    let values = field["enum"]?.strings ?? []
                                    let range = Self.formattedRange(field)
                                    Text(verbatim: ([type] + range + values).joined(separator: " · "))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                if case .string(let description) = field["description"] {
                                    let material = function.name == AgentExternalToolName.tunePalmi.rawValue || function.name == ToolActionID.tunePalmi.rawValue
                                    Text(verbatim: material ? PalmiL10n.tr("tool.material.field." + name) : description)
                                        .font(.footnote).foregroundStyle(.secondary)
                                }
                            }
                            .textSelection(.enabled)
                        }
                    }
                }
            }
            Section {
                DisclosureGroup("JSON Schema", isExpanded: $showJSON) {
                    if showJSON {
                        Text(verbatim: Self.json(function.parameters))
                            .font(.caption.monospaced()).textSelection(.enabled)
                    }
                }
            }
            if !children.isEmpty {
                Section(PalmiL10n.tr("tool.browse.runtime")) { ToolFunctionLinks(definitions: children) }
            }
            if !backing.isEmpty {
                Section(PalmiL10n.tr("tool.browse.actions")) {
                    ForEach(backing) { action in
                        NavigationLink(action.id.rawValue) {
                            let raw = LLMToolDefinitionBuilder.makeToolDefinition(for: action).function
                            ToolBrowserDetail(title: action.localizedTitleForUI, function: .init(name: action.id.rawValue,
                                description: raw.description, parameters: raw.parameters))
                        }
                    }
                }
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private static func formattedRange(_ field: [String: JSONValue]) -> [String] {
        guard case .number(let lower) = field["minimum"], case .number(let upper) = field["maximum"] else { return [] }
        return [lower.formatted() + " … " + upper.formatted()]
    }

    private static func json(_ schema: JSONValue) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(schema)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }
}

private extension JSONValue {
    var strings: [String] {
        guard case .array(let values) = self else { return [] }
        return values.compactMap { if case .string(let value) = $0 { return value }; return nil }
    }
}

private struct ToolManagementGroupAppearance {
    let symbolName: String
    let tint: Color

    static func forGroup(_ groupID: ToolManagementGroupID) -> ToolManagementGroupAppearance {
        switch groupID {
        case .imageGeneration:
            .init(symbolName: "photo.badge.plus", tint: .blue)
        case .calendar:
            .init(symbolName: "calendar", tint: .red)
        case .reminders:
            .init(symbolName: "checklist", tint: .orange)
        case .contacts:
            .init(symbolName: "person.crop.circle", tint: .blue)
        case .timeAlarms:
            .init(symbolName: "clock", tint: .purple)
        case .mapsLocation:
            .init(symbolName: "location", tint: .green)
        case .cameraPhotos:
            .init(symbolName: "camera", tint: .pink)
        case .scanRecognition:
            .init(symbolName: "doc.text.viewfinder", tint: .teal)
        case .notificationsSpeech:
            .init(symbolName: "waveform", tint: .mint)
        case .communication:
            .init(symbolName: "message", tint: .indigo)
        case .systemEntrypoints:
            .init(symbolName: "square.grid.2x2", tint: .gray)
        case .workspaceFiles:
            .init(symbolName: "folder", tint: .blue)
        case .skills:
            .init(symbolName: "sparkles.rectangle.stack", tint: .indigo)
        case .multimodal:
            .init(symbolName: "viewfinder", tint: .purple)
        case .conversationCollaboration:
            .init(symbolName: "bubble.left.and.bubble.right", tint: .indigo)
        case .webResearch:
            .init(symbolName: "globe.americas.fill", tint: .cyan)
        case .bionicPersonas:
            .init(symbolName: "person.crop.circle.badge.plus", tint: .purple)
        }
    }
}
