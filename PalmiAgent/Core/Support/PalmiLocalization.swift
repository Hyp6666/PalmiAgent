import Foundation
import SwiftUI

nonisolated enum PalmiL10n {
    // The shipped lproj bundles are immutable. Keep language selection dynamic.
    private static let bundles = NSCache<NSString, Bundle>()

    static func tr(_ key: String, _ args: CVarArg...) -> String {
        let language = PalmiLanguage.current
        let localizedBundle = Self.bundle(for: language)
        let localized = localizedBundle.localizedString(forKey: key, value: nil, table: "Localizable")
        let format = localized == key
            ? bundle(for: .zhHans).localizedString(forKey: key, value: key, table: "Localizable")
            : localized
        guard !args.isEmpty else { return format }
        return String(format: format, locale: language.locale, arguments: args)
    }

    static func tr(_ key: String, language: PalmiLanguage) -> String {
        let localizedBundle = Self.bundle(for: language)
        let localized = localizedBundle.localizedString(forKey: key, value: nil, table: "Localizable")
        return localized == key
            ? bundle(for: .zhHans).localizedString(forKey: key, value: key, table: "Localizable")
            : localized
    }

    static func bundle(for language: PalmiLanguage) -> Bundle {
        let key = language.rawValue as NSString
        if let cached = bundles.object(forKey: key) { return cached }
        guard let path = Bundle.main.path(forResource: language.rawValue, ofType: "lproj"),
              let bundle = Bundle(path: path) else {
            return .main
        }
        bundles.setObject(bundle, forKey: key)
        return bundle
    }
}


extension WorkspaceAttachmentSource {
    var localizedTitle: String {
        switch self {
        case .camera:
            PalmiL10n.tr("attachment.camera")
        case .photoLibrary:
            PalmiL10n.tr("attachment.photos")
        case .filePicker:
            PalmiL10n.tr("attachment.files")
        }
    }
}

extension SkillScope {
    var localizedDisplayTitle: String {
        switch self {
        case .global:
            PalmiL10n.tr("skill.scope.global")
        case .project:
            PalmiL10n.tr("skill.scope.project")
        }
    }
}

extension SkillSource {
    var localizedDisplayTitle: String {
        switch self {
        case .builtIn:
            PalmiL10n.tr("skill.source.builtIn")
        case .imported:
            PalmiL10n.tr("skill.source.imported")
        case .project:
            PalmiL10n.tr("skill.source.project")
        }
    }
}

extension ToolManagementSectionID {
    var localizedTitle: String {
        if self == .bionic { return PalmiL10n.tr("tool.section.bionic") }
        if self == .imageGeneration { return PalmiL10n.tr("image.generation") }
        return PalmiL10n.tr("tool.section.\(rawValue).title")
    }
}

extension ToolManagementGroupID {
    var localizedTitle: String {
        if self == .bionicPersonas { return PalmiL10n.tr("tool.group.bionicPersonas") }
        if self == .imageGeneration { return PalmiL10n.tr("image.generation") }
        return PalmiL10n.tr("tool.group.\(rawValue).title")
    }

    var localizedSubtitle: String {
        PalmiL10n.tr("tool.group.\(rawValue).subtitle")
    }
}

extension ToolAction {
    var localizedTitleForUI: String {
        if id == .generateImage { return PalmiL10n.tr("image.generate") }
        return PalmiL10n.tr("tool.action.\(id.rawValue).title")
    }

    var localizedEffectForUI: String {
        if id == .generateImage { return PalmiL10n.tr("image.generated") }
        return PalmiL10n.tr("tool.action.\(id.rawValue).effect")
    }
}

extension ToolActionID {
    var localizedTitleForUI: String {
        ActionCatalog.all.first { $0.id == self }?.localizedTitleForUI ?? rawValue
    }
}

extension ToolAvailability {
    var localizedTitleForUI: String {
        switch self {
        case .live:
            PalmiL10n.tr("tool.availability.live")
        case .partial:
            PalmiL10n.tr("tool.availability.partial")
        case .deferred:
            PalmiL10n.tr("tool.availability.deferred")
        }
    }
}

extension ToolAuthorizationMode {
    var localizedTitle: String {
        PalmiL10n.tr("tool.authorization.\(rawValue)")
    }
}

extension ToolConfirmationPolicy {
    var localizedTitle: String {
        PalmiL10n.tr("tool.confirmation.\(rawValue)")
    }
}

extension ToolRiskLevel {
    var localizedTitle: String {
        switch self {
        case .r0TextOnly, .r1PublicRead:
            PalmiL10n.tr("tool.risk.low")
        case .r2LocalRead, .r3WorkspaceMutationOrSandbox:
            PalmiL10n.tr("tool.risk.medium")
        case .r4PersonalDataOrSystemUI, .r5ExternalVisibleOrPersistentSystemChange:
            PalmiL10n.tr("tool.risk.high")
        }
    }
}

extension ToolSideEffect {
    var localizedTitle: String {
        PalmiL10n.tr("tool.sideEffect.\(rawValue)")
    }
}

extension ToolSystemPermissionDomain {
    var localizedTitle: String {
        PalmiL10n.tr("tool.systemPermission.\(rawValue)")
    }
}

extension ToolSystemPermissionRequirement {
    var localizedTitleForUI: String {
        domain.localizedTitle
    }
}

extension WebSearchProviderID {
    var localizedTitleForUI: String {
        PalmiL10n.tr("webSearch.provider.\(rawValue)")
    }

    var localizedRegionNoteForUI: String {
        PalmiL10n.tr("webSearch.provider.\(rawValue).regionNote")
    }
}
