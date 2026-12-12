import Foundation

enum AppLanguage: String, CaseIterable, Identifiable {
    case system, portuguese = "pt-PT", english = "en", spanish = "es"
    var id: String { rawValue }
    var nativeName: String {
        switch self {
        case .system: return "system"
        case .portuguese: return "Português (Portugal)"
        case .english: return "English"
        case .spanish: return "Español"
        }
    }
    var resolvedCode: String {
        if self != .system { return rawValue }
        for preferred in Locale.preferredLanguages {
            if preferred.hasPrefix("pt") { return "pt-PT" }
            if preferred.hasPrefix("es") { return "es" }
            if preferred.hasPrefix("en") { return "en" }
        }
        return "en"
    }
}

struct Localizer {
    let language: AppLanguage
    var locale: Locale { Locale(identifier: language.resolvedCode) }
    func text(_ key: String) -> String {
        let code = language.resolvedCode
        let packaged = Bundle.main.resourceURL?.appendingPathComponent("AgentSentinel_AgentSentinel.bundle")
        let resources = packaged.flatMap(Bundle.init(url:)) ?? Bundle.module
        let bundle = resources.path(forResource: code, ofType: "lproj").flatMap(Bundle.init(path:)) ?? resources
        return bundle.localizedString(forKey: key, value: key, table: nil)
    }
    func format(_ key: String, _ values: CVarArg...) -> String {
        String(format: text(key), locale: locale, arguments: values)
    }
}
