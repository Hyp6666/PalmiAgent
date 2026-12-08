import Foundation

enum AgentExternalToolName: String, CaseIterable, Codable, Hashable, Sendable {
    case read
    case breakDown = "break_down"
    case edit
    case workspace
    case python
    case readSkill = "read_skill"
    case importSkill = "import_skill"
    case ocr
    case vision
    case webSearch = "web_search"
    case fetch
    case browser
    case systemTime = "get_system_time"
    case location = "get_location"
    case createBionicPersona = "create_bionic_persona"
    case generateImage = "generate_image"
    case tunePalmi = "tune_palmi"
    case askUser = "ask_user"

    var localizedTitle: String {
        switch self {
        case .generateImage: PalmiL10n.tr("image.generate")
        case .tunePalmi: ToolActionID.tunePalmi.localizedTitleForUI
        case .askUser: PalmiL10n.tr("tool.facade.askUser")
        case .read:
            PalmiL10n.tr("tool.facade.read")
        case .breakDown:
            PalmiL10n.tr("tool.facade.break_down")
        case .edit:
            PalmiL10n.tr("tool.facade.edit")
        case .workspace:
            PalmiL10n.tr("tool.facade.workspace")
        case .python:
            "Python"
        case .readSkill:
            PalmiL10n.tr("tool.facade.readSkill")
        case .importSkill:
            PalmiL10n.tr("tool.facade.importSkill")
        case .ocr:
            "OCR"
        case .vision:
            PalmiL10n.tr("tool.facade.vision")
        case .webSearch:
            PalmiL10n.tr("tool.facade.webSearch")
        case .fetch:
            PalmiL10n.tr("tool.facade.fetch")
        case .browser:
            PalmiL10n.tr("tool.facade.browser")
        case .systemTime:
            ToolActionID.getCurrentDateTime.localizedTitleForUI
        case .location:
            ToolActionID.requestLocation.localizedTitleForUI
        case .createBionicPersona:
            PalmiL10n.tr("tool.facade.createBionicPersona")
        }
    }
}

struct AgentExternalToolFacade: Identifiable, Hashable, Sendable {
    let name: AgentExternalToolName
    let backingActionIDs: [ToolActionID]

    var id: AgentExternalToolName { name }
    var modelToolName: String { name.rawValue }
    var localizedTitle: String { name.localizedTitle }
}

struct AgentExternalToolResolution: Sendable {
    let facade: AgentExternalToolFacade
    let action: ToolAction
}

enum AgentExternalToolFacadeCatalog {
    static let all: [AgentExternalToolFacade] = [
        .init(name: .read, backingActionIDs: [.fileRead]),
        .init(name: .breakDown, backingActionIDs: [.breakDownFile]),
        .init(name: .edit, backingActionIDs: [.fileWrite, .fileAppend]),
        .init(name: .workspace, backingActionIDs: [.listDirectory, .fileManage]),
        .init(name: .python, backingActionIDs: [.runPython]),
        .init(name: .readSkill, backingActionIDs: [.readSkill]),
        .init(name: .importSkill, backingActionIDs: [.importSkill]),
        .init(name: .ocr, backingActionIDs: [.recognizeImageText]),
        .init(name: .vision, backingActionIDs: [.scanImageWithMultimodalModel]),
        .init(name: .webSearch, backingActionIDs: [.searchWeb]),
        .init(name: .fetch, backingActionIDs: [.fetchStaticWebPage]),
        .init(name: .browser, backingActionIDs: [.browser]),
        .init(name: .systemTime, backingActionIDs: [.getCurrentDateTime]),
        .init(name: .location, backingActionIDs: [.requestLocation]),
        .init(name: .createBionicPersona, backingActionIDs: [.createBionicPersona]),
        .init(name: .generateImage, backingActionIDs: [.generateImage]),
        .init(name: .tunePalmi, backingActionIDs: [.tunePalmi]),
        .init(name: .askUser, backingActionIDs: [.askUser])
    ]

    static func availableFacades(from actions: [ToolAction]) -> [AgentExternalToolFacade] {
        let availableActionIDs = Set(actions.map(\.id))
        return all.filter { facade in
            facade.backingActionIDs.allSatisfy(availableActionIDs.contains)
        }
    }

    static func facade(named name: String) -> AgentExternalToolFacade? {
        if let canonicalName = AgentExternalToolName(rawValue: name) {
            return all.first { $0.name == canonicalName }
        }
        guard let legacyActionID = ToolActionID(rawValue: name) else {
            return nil
        }
        return facade(backing: legacyActionID)
    }

    static func facade(backing actionID: ToolActionID) -> AgentExternalToolFacade? {
        all.first { $0.backingActionIDs.contains(actionID) }
    }

    static func canonicalToolName(for actionID: ToolActionID) -> String {
        facade(backing: actionID)?.modelToolName ?? actionID.rawValue
    }

    static func localizedTitle(for toolName: String) -> String? {
        if let facade = facade(named: toolName) {
            return facade.localizedTitle
        }
        guard let actionID = ToolActionID(rawValue: toolName) else {
            return nil
        }
        return actionID.localizedTitleForUI
    }

    static func resolve(
        toolName: String,
        arguments: ToolArguments,
        actions: [ToolAction]
    ) throws -> AgentExternalToolResolution {
        guard let facade = facade(named: toolName) else {
            throw AppError.invalidState("未知工具：\(toolName)")
        }

        let actionID: ToolActionID
        if let legacyActionID = ToolActionID(rawValue: toolName),
           facade.backingActionIDs.contains(legacyActionID) {
            actionID = legacyActionID
        } else {
            actionID = try resolvedActionID(for: facade, arguments: arguments)
        }

        guard let action = actions.first(where: { $0.id == actionID }) else {
            throw AppError.invalidState("工具当前未启用：\(facade.modelToolName)")
        }
        try validate(arguments: arguments, for: facade.name, actionID: actionID)
        return AgentExternalToolResolution(facade: facade, action: action)
    }

    private static func resolvedActionID(
        for facade: AgentExternalToolFacade,
        arguments: ToolArguments
    ) throws -> ToolActionID {
        switch facade.name {
        case .browser:
            _ = try BrowserTaskRequest(arguments: arguments)
            return .browser
        case .edit:
            switch try editOperation(arguments) {
            case "write", "replace":
                return .fileWrite
            case "append":
                return .fileAppend
            default:
                if OfficeDocumentOperation.names.contains(try editOperation(arguments)) { return .fileWrite }
                throw AppError.invalidState("Use replace with old_string and new_string, write/append with content, or a document operation from the schema.")
            }
        case .workspace:
            let operation = WorkspaceSearch.operation(for: arguments)
            if ["list", "glob", "grep"].contains(operation) {
                return .listDirectory
            }
            guard ["mkdir", "delete", "move", "rename", "copy", "info", "exists"].contains(operation) else {
                throw AppError.invalidState("workspace.operation 不受支持：\(operation)")
            }
            return .fileManage
        case .readSkill:
            return .readSkill
        case .importSkill:
            return .importSkill
        case .createBionicPersona:
            return .createBionicPersona
        default:
            guard let actionID = facade.backingActionIDs.first else {
                throw AppError.invalidState("工具没有可执行的底层动作：\(facade.modelToolName)")
            }
            return actionID
        }
    }

    private static func validate(
        arguments: ToolArguments,
        for facadeName: AgentExternalToolName,
        actionID: ToolActionID
    ) throws {
        switch facadeName {
        case .browser:
            _ = try BrowserTaskRequest(arguments: arguments)
        case .generateImage:
            let prompt = try arguments.requiredString("prompt")
            guard (1...6000).contains(prompt.trimmingCharacters(in: .whitespacesAndNewlines).count),
                  let object = try JSONSerialization.jsonObject(with: Data(arguments.normalizedJSONString().utf8)) as? [String: Any],
                  Set(object.keys) == Set(["prompt"]) else { throw BionicFailure("invalidFields") }
        case .breakDown:
            _ = try arguments.requiredString("path")
            let items = arguments.stringArray("items") ?? []
            if !items.isEmpty, arguments.int("start") != nil || arguments.int("count") != nil {
                throw AppError.invalidState("break_down 的 items 不能与 start/count 同时使用。")
            }
        case .edit:
            _ = try arguments.requiredString("path")
            _ = try editContent(arguments, operation: editOperation(arguments))
        case .workspace:
            if actionID == .listDirectory {
                return
            }
            let operation = try normalizedOperation(arguments)
            _ = try arguments.requiredString("path")
            if ["move", "rename", "copy"].contains(operation) {
                _ = try arguments.requiredString("destination")
            }
        case .askUser:
            let question = try arguments.requiredString("question")
            guard !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, question.count <= 1000 else {
                throw AppError.invalidState("ask_user.question 必须是 1–1000 字的非空问题。")
            }
            let options = arguments.stringArray("options") ?? []
            guard (1...4).contains(options.count), options.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.count <= 200 }) else {
                throw AppError.invalidState("ask_user.options 必填，1–4 个，每个 1–200 字；第一项是超时默认答案，须为用户未作答时影响最小的保守选择。")
            }
        case .readSkill:
            _ = try arguments.requiredString("skill")
        case .importSkill:
            _ = try arguments.requiredString("path")
            if let rawScope = arguments.string("scope"), SkillScope(rawValue: rawScope) == nil {
                throw AppError.invalidState("import_skill.scope 只支持 global 或 project。")
            }
        case .createBionicPersona:
            _ = try arguments.requiredString("nickname")
            _ = try arguments.requiredString("identity")
            _ = try arguments.requiredString("birth_date")
        default:
            break
        }
    }

    static func editContent(_ arguments: ToolArguments, operation: String) throws -> String {
        if operation == "replace" {
            guard let old = arguments.string("old_string"), !old.isEmpty, let new = arguments.string("new_string") else {
                throw AppError.invalidState("Pass an exact non-empty old_string and a new_string (empty deletes the match).")
            }
            return new
        }
        // Accept the original content payload for stored calls. Newly advertised
        // page operations accept real JSON fields, including numeric page numbers.
        if let content = arguments.string("content") { return content }
        let spec: [String: Any]
        switch operation {
        case "render_page":
            guard let source = arguments.string("source"), let page = arguments.int("page"), page >= 1 else {
                throw AppError.invalidState("render_page requires source, a 1-based page, and an output path ending in .png.")
            }
            spec = ["source": source, "page": page]
        case "compose_pdf":
            guard let sources = arguments.dictionaryArray("sources"), !sources.isEmpty else {
                throw AppError.invalidState("compose_pdf requires sources, e.g. [{\"path\":\"input.pdf\",\"pages\":[2,1]}].")
            }
            spec = ["sources": sources]
        default:
            throw AppError.invalidState("Pass content as a string.")
        }
        return String(decoding: try JSONSerialization.data(withJSONObject: spec), as: UTF8.self)
    }

    static func editOperation(_ arguments: ToolArguments) throws -> String {
        if arguments.contains("operation") { return try normalizedOperation(arguments) }
        return arguments.contains("old_string") || arguments.contains("new_string") ? "replace" : "write"
    }

    private static func normalizedOperation(_ arguments: ToolArguments) throws -> String {
        try arguments.requiredString("operation")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
    }
}
