import Foundation
import TranslationCore
import AppleTranslationProvider

/// Settings and shared services for every text field the input method serves.
@MainActor
final class AppState {
    static let shared = AppState()
    nonisolated static let didChange = Notification.Name("OneTongueSettingsDidChange")

    private let defaults = UserDefaults.standard
    let cache = TranslationCache()
    let provider: any TranslationProvider

    /// Languages offered in the menu. Replaced by Apple's live list at launch.
    private(set) var supportedLanguages: [Language] = [
        "ar", "de", "es", "fr", "hi", "id", "it", "ja", "ko", "nl", "pl",
        "pt", "ru", "th", "tr", "uk", "vi", "zh-Hans", "zh-Hant",
    ].map(Language.init)

    private init() {
        // Developers can try the UI without downloading languages:
        //   defaults write com.onetongue.inputmethod.OneTongue provider mock
        if defaults.string(forKey: Keys.provider) == "mock" {
            provider = MockTranslationProvider(delay: .milliseconds(120))
        } else {
            provider = AppleTranslationProvider()
        }
    }

    func start() {
        Task {
            let languages = await AppleTranslationProvider.supportedLanguages()
                .filter { $0.code != source.code && !$0.code.hasPrefix(source.code + "-") }
            guard !languages.isEmpty else { return }
            supportedLanguages = languages.sorted { displayName(for: $0) < displayName(for: $1) }
        }
    }

    // MARK: - Settings

    var isTranslationEnabled: Bool {
        get { defaults.object(forKey: Keys.enabled) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Keys.enabled); notify() }
    }

    var source: Language { .english }

    var target: Language {
        get { Language(defaults.string(forKey: Keys.target) ?? "es") }
        set { defaults.set(newValue.code, forKey: Keys.target); notify() }
    }

    var pair: LanguagePair { LanguagePair(source: source, target: target) }

    /// "EN → ES"
    var pairLabel: String { "\(source.code.uppercased()) → \(target.code.uppercased())" }

    func displayName(for language: Language) -> String {
        Locale.current.localizedString(forIdentifier: language.code) ?? language.code
    }

    private func notify() {
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }

    private enum Keys {
        static let enabled = "translationEnabled"
        static let target = "targetLanguage"
        static let provider = "provider"
    }
}
