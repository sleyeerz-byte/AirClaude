import Foundation

/// App language: English by default, Spanish optional (Settings → Language).
/// Drives the UI text, speech recognition, the spoken voice and the reply language Claude is asked for.
enum AppLanguage: String, CaseIterable, Identifiable {
    case en, es

    var id: String { rawValue }
    var name: String { self == .en ? "English" : "Español" }

    private static let key = "airclaude.language"

    static var current: AppLanguage {
        get { AppLanguage(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .en }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: key) }
    }

    /// Speech code: the phone's own variant when it matches (en-GB, es-CL…), else en-US / es-ES
    var speechCode: String {
        Locale.preferredLanguages.first(where: { $0.hasPrefix(rawValue) })
            ?? (self == .en ? "en-US" : "es-ES")
    }
}

/// Picks the text for the current language
func L(_ en: String, _ es: String) -> String {
    AppLanguage.current == .es ? es : en
}
