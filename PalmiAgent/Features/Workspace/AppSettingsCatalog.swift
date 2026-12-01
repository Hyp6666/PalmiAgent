import Foundation

enum AppSettingsRowID: String, CaseIterable, Hashable, Sendable {
    case modelManagement
    case toolCapabilities
    case toolManagement
    case personalization
    case runtime
    case greatPalmi
    case bionicPro
    case systemSettings
    case privacyAndPolicy
}

enum AppSettingsRowIcon: Hashable, Sendable {
    case system(String)
    case asset(String)
}

struct AppSettingsRowDefinition: Identifiable, Hashable, Sendable {
    let id: AppSettingsRowID
    let titleKey: String
    let icon: AppSettingsRowIcon

    var title: String {
        PalmiL10n.tr(titleKey)
    }
}

struct AppSettingsSectionDefinition: Identifiable, Hashable, Sendable {
    let id: String
    let titleKey: String
    let rows: [AppSettingsRowDefinition]

    var title: String {
        PalmiL10n.tr(titleKey)
    }
}

enum AppSettingsCatalog {
    static let sections: [AppSettingsSectionDefinition] = [
        .init(
            id: "models",
            titleKey: "settings.section.models",
            rows: [
                .init(id: .modelManagement, titleKey: "settings.row.modelManagement", icon: .system("brain.head.profile"))
            ]
        ),
        .init(
            id: "tools",
            titleKey: "settings.section.toolsAndKnowledge",
            rows: [
                // 工具能力：看图、权限与自动审核、网页搜索与抓取、图片生成——说明各自用哪个模型或连接。
                .init(id: .toolCapabilities, titleKey: "ml.tool.title", icon: .system("wrench.and.screwdriver")),
                .init(id: .toolManagement, titleKey: "settings.row.toolManagement", icon: .system("switch.2"))
            ]
        ),
        .init(
            id: "experience",
            titleKey: "settings.section.experience",
            rows: [
                .init(id: .personalization, titleKey: "settings.row.personalization", icon: .system("paintpalette.fill")),
                .init(id: .runtime, titleKey: "settings.row.runtime", icon: .system("waveform.path")),
                .init(id: .greatPalmi, titleKey: "greatPalmi.title", icon: .asset("GreatPalmiOutline"))
            ]
        ),
        .init(
            id: "upgrades",
            titleKey: "bionic.pro.settingsSection",
            rows: [.init(id: .bionicPro, titleKey: "bionic.pro.title", icon: .system("sparkles"))]
        ),
        .init(
            id: "system",
            titleKey: "settings.section.system",
            rows: [
                .init(id: .systemSettings, titleKey: "settings.row.systemSettings", icon: .system("gearshape")),
                .init(id: .privacyAndPolicy, titleKey: "settings.row.privacyAndPolicy", icon: .system("hand.raised"))
            ]
        )
    ]
}
