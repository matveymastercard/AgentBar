import Foundation

enum Language: String {
    case ru, en

    static var interface: Language {
        if let selected = Language(rawValue: UserDefaults.standard.string(forKey: "uiLanguage") ?? "") {
            return selected
        }
        return Locale.preferredLanguages.first?.hasPrefix("ru") == true ? .ru : .en
    }

    static func detect(hint: String?, language: String?) -> Language? {
        let prompt = hint?.lowercased() ?? ""
        if ["спросите codex", "спросить codex", "опишите задачу для codex"].contains(where: prompt.hasPrefix) { return .ru }
        if ["ask codex", "ask for follow-up changes"].contains(where: prompt.hasPrefix) { return .en }
        guard let code = language?.lowercased().prefix(2) else { return nil }
        return Language(rawValue: String(code))
    }
}

func tr(_ ru: String, _ en: String) -> String {
    Language.interface == .ru ? ru : en
}
