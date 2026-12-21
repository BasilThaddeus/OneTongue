import Foundation
import TranslationCore
import AppleTranslationProvider

/// Settings and shared services for every text field the input method serves.
/// Changing a setting posts `didChange`; open text fields, the menu bar item and
/// the settings window listen for it.
@MainActor
final class AppState {
    static let shared = AppState()
    nonisolated static let didChange = Notification.Name("OneTongueSettingsDidChange")

    private let defaults = UserDefaults.standard
    let cache = TranslationCache()
    private(set) var provider: any TranslationProvider = MockTranslationProvider()
    /// Increases whenever `provider` is replaced.
    private(set) var providerRevision = 0
    private var appleLanguages: [Language]?

    private init() {
        provider = makeProvider(for: engine)
    }

    func start() {
        Task {
            let languages = await AppleTranslationProvider.supportedLanguages()
            appleLanguages = languages.isEmpty ? nil : languages
            notify()
        }
    }

    // MARK: - Translation

    var isTranslationEnabled: Bool {
        get { defaults.object(forKey: Keys.enabled) as? Bool ?? true }
        set { set(newValue, for: Keys.enabled, current: isTranslationEnabled) }
    }

    var source: Language { .english }

    var target: Language {
        get { Language(defaults.string(forKey: Keys.target) ?? "es") }
        set { set(newValue.code, for: Keys.target, current: target.code) }
    }

    var pair: LanguagePair { LanguagePair(source: source, target: target) }

    /// "EN → ES"
    var pairLabel: String { "\(source.code.uppercased()) → \(target.code.uppercased())" }

    /// Languages the current engine can translate into, sorted by name.
    var supportedLanguages: [Language] {
        let all = engine.translatesAnyLanguage ? Language.common : (appleLanguages ?? Language.common)
        return all
            .filter { $0.code != source.code && !$0.code.hasPrefix(source.code + "-") }
            .sorted { displayName(for: $0).localizedCompare(displayName(for: $1)) == .orderedAscending }
    }

    func displayName(for language: Language) -> String {
        Locale.current.localizedString(forIdentifier: language.code) ?? language.code
    }

    // MARK: - Engine

    var engine: Engine {
        get { defaults.string(forKey: Keys.engine).flatMap(Engine.init(rawValue:)) ?? .apple }
        set {
            guard newValue != engine else { return }
            defaults.set(newValue.rawValue, forKey: Keys.engine)
            engineSettingsChanged()
        }
    }

    /// The model name saved for an engine; empty means its default.
    func model(for engine: Engine) -> String {
        defaults.string(forKey: Keys.model(engine)) ?? ""
    }

    func setModel(_ model: String, for engine: Engine) {
        let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != self.model(for: engine) else { return }
        defaults.set(trimmed, forKey: Keys.model(engine))
        if engine == self.engine { engineSettingsChanged() }
    }

    var serverURL: String {
        get { defaults.string(forKey: Keys.serverURL) ?? OpenAICompatibleProvider.ollamaBaseURL.absoluteString }
        set {
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed != serverURL else { return }
            defaults.set(trimmed, forKey: Keys.serverURL)
            if engine == .custom { engineSettingsChanged() }
        }
    }

    func hasAPIKey(for engine: Engine) -> Bool {
        !(Keychain.read(engine.rawValue) ?? "").isEmpty
    }

    func setAPIKey(_ key: String?, for engine: Engine) {
        let trimmed = key?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty {
            Keychain.delete(engine.rawValue)
        } else {
            Keychain.save(trimmed, for: engine.rawValue)
        }
        if engine == self.engine { engineSettingsChanged() } else { notify() }
    }

    /// Builds an engine from the saved settings. Also used by the Test button.
    func makeProvider(for engine: Engine) -> any TranslationProvider {
        // Developers can try the UI without any engine:
        //   defaults write com.onetongue.inputmethod.OneTongue provider mock
        if defaults.string(forKey: Keys.developerProvider) == "mock" {
            return MockTranslationProvider(delay: .milliseconds(120))
        }
        let key = engine.usesAPIKey ? (Keychain.read(engine.rawValue) ?? "") : ""
        let saved = model(for: engine)
        let model = saved.isEmpty ? engine.defaultModel : saved
        switch engine {
        case .apple:
            return AppleTranslationProvider()
        case .openai:
            return OpenAICompatibleProvider(apiKey: key, model: model)
        case .anthropic:
            return AnthropicProvider(apiKey: key, model: model)
        case .deepl:
            return DeepLProvider(apiKey: key)
        case .custom:
            let url = URL(string: serverURL) ?? OpenAICompatibleProvider.ollamaBaseURL
            return OpenAICompatibleProvider(
                id: "custom",
                displayName: url.host ?? "Custom server",
                baseURL: url,
                apiKey: key,
                model: model
            )
        }
    }

    // MARK: - Menu bar

    var showsMenuBarItem: Bool {
        get { defaults.object(forKey: Keys.menuBar) as? Bool ?? true }
        set { set(newValue, for: Keys.menuBar, current: showsMenuBarItem) }
    }

    // MARK: - Private

    private func engineSettingsChanged() {
        provider = makeProvider(for: engine)
        providerRevision += 1
        let cache = self.cache
        Task { await cache.removeAll() }
        notify()
    }

    private func set<Value: Equatable>(_ value: Value, for key: String, current: Value) {
        guard value != current else { return }
        defaults.set(value, forKey: key)
        notify()
    }

    private func notify() {
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }

    private enum Keys {
        static let enabled = "translationEnabled"
        static let target = "targetLanguage"
        static let engine = "engine"
        static let serverURL = "customServerURL"
        static let menuBar = "showsMenuBarItem"
        static let developerProvider = "provider"
        static func model(_ engine: Engine) -> String { "model.\(engine.rawValue)" }
    }
}
