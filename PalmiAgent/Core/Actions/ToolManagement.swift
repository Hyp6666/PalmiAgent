import Foundation
import Observation

enum ToolManagementSectionID: String, CaseIterable, Identifiable, Codable, Sendable {
    case app
    case nonApp
    case bionic
    case imageGeneration

    var id: String { rawValue }

    var title: String {
        switch self {
        case .app:
            return "APP 类"
        case .nonApp:
            return "非 APP 类"
        case .bionic:
            return PalmiL10n.tr("tool.section.bionic")
        case .imageGeneration:
            return PalmiL10n.tr("image.generation")
        }
    }
}

struct ToolManagementSectionDefinition: Identifiable, Hashable, Sendable {
    let id: ToolManagementSectionID
    let title: String
}

enum ToolManagementGroupID: String, CaseIterable, Identifiable, Codable, Sendable {
    case calendar
    case reminders
    case contacts
    case timeAlarms
    case mapsLocation
    case cameraPhotos
    case scanRecognition
    case notificationsSpeech
    case communication
    case systemEntrypoints
    case workspaceFiles
    case skills
    case multimodal
    case conversationCollaboration
    case webResearch
    case bionicPersonas
    case imageGeneration

    var id: String { rawValue }
}

struct ToolManagementGroupDefinition: Identifiable, Hashable, Sendable {
    let id: ToolManagementGroupID
    let sectionID: ToolManagementSectionID
    let title: String
    let subtitle: String
    let actionIDs: [ToolActionID]
}

enum ToolManagementCatalog {
    static let sections: [ToolManagementSectionDefinition] = [
        .init(id: .app, title: "APP 类"),
        .init(id: .nonApp, title: "非 APP 类"),
        .init(id: .bionic, title: PalmiL10n.tr("tool.section.bionic")),
        .init(id: .imageGeneration, title: PalmiL10n.tr("image.generation"))
    ]

    static let groups: [ToolManagementGroupDefinition] = [
        .init(
            id: .calendar,
            sectionID: .app,
            title: "日历",
            subtitle: "事件创建与读取",
            actionIDs: [.createCalendarEvent, .listTodayEvents]
        ),
        .init(
            id: .reminders,
            sectionID: .app,
            title: "提醒事项",
            subtitle: "提醒创建与读取",
            actionIDs: [.createReminder, .listReminders]
        ),
        .init(
            id: .contacts,
            sectionID: .app,
            title: "通讯录",
            subtitle: "联系人写入与搜索",
            actionIDs: [.createContact, .searchContacts]
        ),
        .init(
            id: .timeAlarms,
            sectionID: .app,
            title: "时间与闹钟",
            subtitle: "当前时间、系统闹钟、倒计时",
            actionIDs: [.getCurrentDateTime, .requestAlarmPermission, .listAlarms, .createAlarm, .createClockTimer, .manageAlarm]
        ),
        .init(
            id: .mapsLocation,
            sectionID: .app,
            title: "地图与定位",
            subtitle: "定位、附近搜索、路线",
            actionIDs: [.requestLocation, .searchNearbyPlaces, .openMapsRoute]
        ),
        .init(
            id: .cameraPhotos,
            sectionID: .app,
            title: "相机与照片",
            subtitle: "拍照、选图、生成图片",
            actionIDs: [.openCamera, .openPhotoLibrary, .saveGeneratedPhoto]
        ),
        .init(
            id: .scanRecognition,
            sectionID: .app,
            title: "扫描与识别",
            subtitle: "文档扫描与实时文字识别",
            actionIDs: [.scanDocument, .scanLiveText]
        ),
        .init(
            id: .notificationsSpeech,
            sectionID: .app,
            title: "通知与语音",
            subtitle: "通知、语音授权、朗读",
            actionIDs: [.requestNotificationPermission, .sendLocalNotification, .requestSpeechPermission, .speakText]
        ),
        .init(
            id: .communication,
            sectionID: .app,
            title: "通信能力",
            subtitle: "邮件、短信、电话、FaceTime",
            actionIDs: [.openMailDraft, .openMessageDraft, .callPhoneNumber, .openFaceTime]
        ),
        .init(
            id: .systemEntrypoints,
            sectionID: .app,
            title: "系统入口",
            subtitle: "设置、内容应用、Spotlight、Handoff",
            actionIDs: [.openAppSettings, .openAppStore, .openPodcasts, .openBooks, .openTV, .indexWorkspaceToSpotlight, .clearSpotlightIndex, .appIntentsDiagnostics, .publishHandoffActivity]
        ),
        .init(
            id: .workspaceFiles,
            sectionID: .nonApp,
            title: "工作区文件",
            subtitle: "文件读写、目录、管理、Python",
            actionIDs: [.fileRead, .breakDownFile, .fileWrite, .fileAppend, .listDirectory, .fileManage, .runPython]
        ),
        .init(
            id: .skills,
            sectionID: .nonApp,
            title: "技能",
            subtitle: "渐进读取与验证导入",
            actionIDs: [.readSkill, .importSkill]
        ),
        .init(
            id: .multimodal,
            sectionID: .nonApp,
            title: "多模态",
            subtitle: "本地图片 OCR 与视觉处理",
            actionIDs: [.recognizeImageText, .scanImageWithMultimodalModel]
        ),
        .init(
            id: .conversationCollaboration,
            sectionID: .nonApp,
            title: PalmiL10n.tr("tool.group.conversationCollaboration.title"),
            subtitle: PalmiL10n.tr("tool.group.conversationCollaboration.subtitle"),
            actionIDs: [.askUser, .tunePalmi]
        ),
        .init(
            id: .webResearch,
            sectionID: .nonApp,
            title: "网页研究",
            subtitle: "搜索候选、网页浏览",
            actionIDs: [.detectWebSearchProviders, .searchWeb, .fetchStaticWebPage, .openInAppBrowser, .browser]
        ),
        .init(
            id: .bionicPersonas,
            sectionID: .bionic,
            title: PalmiL10n.tr("tool.group.bionicPersonas"),
            subtitle: "",
            actionIDs: [.createBionicPersona]
        ),
        .init(id: .imageGeneration, sectionID: .imageGeneration, title: "图片生成", subtitle: "", actionIDs: [.generateImage])
    ]

    static let settingsGroups: [ToolManagementGroupDefinition] = [
        settingsGroup(.timeAlarms, actionIDs: [.getCurrentDateTime]),
        settingsGroup(.mapsLocation, actionIDs: [.requestLocation]),
        settingsGroup(.workspaceFiles),
        settingsGroup(.skills),
        settingsGroup(.multimodal),
        settingsGroup(.conversationCollaboration),
        settingsGroup(.webResearch, actionIDs: [.searchWeb, .fetchStaticWebPage, .browser]),
        settingsGroup(.bionicPersonas),
        settingsGroup(.imageGeneration)
    ]

    static func groups(in sectionID: ToolManagementSectionID) -> [ToolManagementGroupDefinition] {
        groups.filter { $0.sectionID == sectionID }
    }

    static func settingsGroups(in sectionID: ToolManagementSectionID) -> [ToolManagementGroupDefinition] {
        settingsGroups.filter { $0.sectionID == sectionID }
    }

    static func settingsFacades(in groupID: ToolManagementGroupID) -> [AgentExternalToolFacade] {
        let names: [AgentExternalToolName]
        switch groupID {
        case .timeAlarms:
            names = [.systemTime]
        case .mapsLocation:
            names = [.location]
        case .workspaceFiles:
            names = [.read, .breakDown, .edit, .workspace, .python]
        case .skills:
            names = [.readSkill, .importSkill]
        case .multimodal:
            names = [.ocr, .vision]
        case .conversationCollaboration:
            names = [.askUser, .tunePalmi]
        case .webResearch:
            names = [.webSearch, .fetch, .browser]
        case .bionicPersonas:
            names = [.createBionicPersona]
        case .imageGeneration:
            names = [.generateImage]
        default:
            names = []
        }
        let facadesByName = Dictionary(
            uniqueKeysWithValues: AgentExternalToolFacadeCatalog.all.map { ($0.name, $0) }
        )
        return names.compactMap { facadesByName[$0] }
    }

    static func group(for groupID: ToolManagementGroupID) -> ToolManagementGroupDefinition {
        guard let group = settingsGroups.first(where: { $0.id == groupID })
            ?? groups.first(where: { $0.id == groupID }) else {
            preconditionFailure("Missing tool management group for \(groupID.rawValue)")
        }
        return group
    }

    private static func settingsGroup(
        _ groupID: ToolManagementGroupID,
        actionIDs: [ToolActionID]? = nil
    ) -> ToolManagementGroupDefinition {
        guard let group = groups.first(where: { $0.id == groupID }) else {
            preconditionFailure("Missing tool management group for \(groupID.rawValue)")
        }
        return ToolManagementGroupDefinition(
            id: group.id,
            sectionID: group.sectionID,
            title: group.title,
            subtitle: group.subtitle,
            actionIDs: actionIDs ?? group.actionIDs
        )
    }
}

@MainActor
@Observable
final class ToolPermissionStore {
    private let userDefaults: UserDefaults
    private let defaultsKey = "PalmiAgent.disabled_tool_action_ids.v1"

    private var disabledActionIDs: Set<ToolActionID> = []

    init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
        load()
    }

    func isEnabled(_ actionID: ToolActionID) -> Bool {
        !disabledActionIDs.contains(actionID)
    }

    func setEnabled(_ enabled: Bool, for actionID: ToolActionID) {
        if enabled {
            disabledActionIDs.remove(actionID)
        } else {
            disabledActionIDs.insert(actionID)
        }
        persist()
    }

    func isEnabled(_ facade: AgentExternalToolFacade) -> Bool {
        facade.backingActionIDs.allSatisfy(isEnabled(_:))
    }

    func setEnabled(_ enabled: Bool, for facade: AgentExternalToolFacade) {
        for actionID in facade.backingActionIDs {
            if enabled {
                disabledActionIDs.remove(actionID)
            } else {
                disabledActionIDs.insert(actionID)
            }
        }
        persist()
    }

    func isEnabled(_ groupID: ToolManagementGroupID) -> Bool {
        let facades = ToolManagementCatalog.settingsFacades(in: groupID)
        if !facades.isEmpty {
            return facades.allSatisfy(isEnabled(_:))
        }
        let group = ToolManagementCatalog.group(for: groupID)
        return group.actionIDs.allSatisfy(isEnabled(_:))
    }

    func isPartiallyEnabled(_ groupID: ToolManagementGroupID) -> Bool {
        let facades = ToolManagementCatalog.settingsFacades(in: groupID)
        if !facades.isEmpty {
            let enabledCount = facades.filter(isEnabled(_:)).count
            return enabledCount > 0 && enabledCount < facades.count
        }
        let group = ToolManagementCatalog.group(for: groupID)
        let enabledCount = group.actionIDs.filter(isEnabled(_:)).count
        return enabledCount > 0 && enabledCount < group.actionIDs.count
    }

    func setEnabled(_ enabled: Bool, for groupID: ToolManagementGroupID) {
        let facades = ToolManagementCatalog.settingsFacades(in: groupID)
        if !facades.isEmpty {
            for facade in facades {
                for actionID in facade.backingActionIDs {
                    if enabled {
                        disabledActionIDs.remove(actionID)
                    } else {
                        disabledActionIDs.insert(actionID)
                    }
                }
            }
            persist()
            return
        }
        let group = ToolManagementCatalog.group(for: groupID)
        for actionID in group.actionIDs {
            if enabled {
                disabledActionIDs.remove(actionID)
            } else {
                disabledActionIDs.insert(actionID)
            }
        }
        persist()
    }

    func enabledCount(in groupID: ToolManagementGroupID) -> Int {
        let facades = ToolManagementCatalog.settingsFacades(in: groupID)
        if !facades.isEmpty {
            return facades.filter(isEnabled(_:)).count
        }
        return ToolManagementCatalog.group(for: groupID).actionIDs.filter(isEnabled(_:)).count
    }

    func actionCount(in groupID: ToolManagementGroupID) -> Int {
        let facades = ToolManagementCatalog.settingsFacades(in: groupID)
        if !facades.isEmpty {
            return facades.count
        }
        return ToolManagementCatalog.group(for: groupID).actionIDs.count
    }

    func enabledActionCount(in actions: [ToolAction]) -> Int {
        actions.filter { isEnabled($0.id) }.count
    }

    func enabledActions(from actions: [ToolAction]) -> [ToolAction] {
        actions.filter { isEnabled($0.id) }
    }

    private func load() {
        let rawValues = userDefaults.stringArray(forKey: defaultsKey) ?? []
        disabledActionIDs = Set(rawValues.compactMap(ToolActionID.init(rawValue:)))
        // 两个旧浏览器开关合为单一任务开关，保留用户此前关闭浏览器的选择。
        if rawValues.contains("browserRead") || rawValues.contains("browserInteract") { disabledActionIDs.insert(.browser) }
    }

    private func persist() {
        let rawValues = disabledActionIDs.map(\.rawValue).sorted()
        userDefaults.set(rawValues, forKey: defaultsKey)
    }
}
