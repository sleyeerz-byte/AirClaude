import Foundation
import NaturalLanguage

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

    /// The language you speak most: Spanish if the app or the iPhone is in Spanish.
    /// When both recognizers sound plausible, this one wins.
    static var home: AppLanguage {
        if current == .es { return .es }
        return Locale.preferredLanguages.first?.hasPrefix("es") == true ? .es : .en
    }

    /// Speech code: the phone's own variant when it matches (en-GB, es-CL…), else en-US / es-ES
    var speechCode: String {
        Locale.preferredLanguages.first(where: { $0.hasPrefix(rawValue) })
            ?? (self == .en ? "en-US" : "es-ES")
    }
}

extension AppLanguage {
    var nl: NLLanguage { self == .en ? .english : .spanish }

    /// How likely `text` is in `lang` (0…1), comparing only English and Spanish
    static func probability(of lang: AppLanguage, in text: String) -> Double {
        let r = NLLanguageRecognizer()
        r.languageConstraints = [.english, .spanish]
        r.processString(text)
        return r.languageHypotheses(withMaximum: 2)[lang.nl] ?? 0
    }

    /// The language a text is written in (English or Spanish; ties go to your main language)
    static func of(_ text: String) -> AppLanguage {
        let other: AppLanguage = home == .en ? .es : .en
        return probability(of: other, in: text) > 0.5 ? other : home
    }
}

/// Picks the text for the current language
func L(_ en: String, _ es: String) -> String {
    AppLanguage.current == .es ? es : en
}
