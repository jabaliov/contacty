import SwiftUI

/// The interface follows the Mac's language, Arabic or English, unless another one is chosen in Settings.
enum AppLanguage: String, CaseIterable, Identifiable {
    case system, english = "en", arabic = "ar"
    var id: String { rawValue }

    /// What the app is showing now. A change needs a relaunch, because AppKit reads the language only once.
    static let isArabic = Bundle.main.preferredLocalizations.first?.hasPrefix("ar") ?? false
    static let arrow = isArabic ? "←" : "→"

    static var chosen: AppLanguage {
        get {
            let own = UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "")?["AppleLanguages"] as? [String]
            return own?.first.map { $0.hasPrefix("ar") ? .arabic : .english } ?? .system
        }
        set {
            if newValue == .system { UserDefaults.standard.removeObject(forKey: "AppleLanguages") }
            else { UserDefaults.standard.set([newValue.rawValue], forKey: "AppleLanguages") }
        }
    }

    /// Each language is named in itself, so it can be found by whoever reads only that one.
    var title: String {
        switch self {
        case .system: tr("Same as This Mac")
        case .english: "English"
        case .arabic: "العربية"
        }
    }
}

extension Locale {
    /// Digits are 0-9 and dates are Gregorian in both languages. Hijri dates are shown on their own.
    static let app: Locale = {
        if AppLanguage.isArabic { return Locale(identifier: "ar_SA@numbers=latn;calendar=gregorian") }
        var parts = Locale.Components(locale: .current)
        parts.languageComponents = Locale.Language.Components(languageCode: .english, region: Locale.current.region)
        parts.numberingSystem = Locale.NumberingSystem("latn")
        parts.calendar = .gregorian
        return Locale(components: parts)
    }()
}

/// Text in the interface language, for places that need a String.
func tr(_ text: String.LocalizationValue) -> String { String(localized: text, locale: .app) }

extension View {
    /// Sheets do not reliably inherit the language and direction from the window, so each one applies them too.
    func appLanguage() -> some View {
        environment(\.locale, .app).environment(\.layoutDirection, AppLanguage.isArabic ? .rightToLeft : .leftToRight)
    }
}
