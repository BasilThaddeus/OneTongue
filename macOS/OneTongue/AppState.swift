import AppKit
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

    /// API keys, read from the Keychain in the background and kept in memory.
    /// The Keychain is never touched on the main thread: if macOS asks for permission
    /// (it does after each rebuild of an unsigned app), the main thread would freeze
    /// until the prompt is answered, and the prompt's own keystrokes pass through this
    /// input method, so both would wait on each other.
    private var keys: [Engine: String] = [:]
    private var loadingKeys: Set<Engine> = []

    private init() {
        provider = makeProvider(for: engine)
    }

    func start() {
        // Settings saved by an older version may not suit the engine (e.g. Armenian with Apple).
        engineNote = fitSettingsToEngine()
        loadKey(for: engine)
        Task {
            let languages = await AppleTranslationProvider.supportedLanguages()
            appleLanguages = languages.isEmpty ? nil : languages
            if engine == .apple { engineNote = fitSettingsToEngine() }
            notify()
        }
    }

    // MARK: - Translation

    /// The master switch (⌃⌥T). Apps can also be set to never translate.
    var isTranslationEnabled: Bool {
        get { defaults.object(forKey: Keys.enabled) as? Bool ?? true }
        set { set(newValue, for: Keys.enabled, current: isTranslationEnabled) }
    }

    /// Whether to translate in the app with this bundle identifier.
    func isTranslating(in bundleID: String?) -> Bool {
        isTranslationEnabled && !(rule(for: bundleID)?.neverTranslate ?? false)
    }

    /// The language you type in (for the app you're typing in, if it has its own rule).
    var source: Language {
        get { languages(for: activeApp?.bundleID).source }
        set { setLanguages(source: newValue, target: nil, for: activeRule?.bundleID) }
    }

    /// The language your text is translated into (per app, like `source`).
    var target: Language {
        get { languages(for: activeApp?.bundleID).target }
        set { setLanguages(source: nil, target: newValue, for: activeRule?.bundleID) }
    }

    var pair: LanguagePair { pair(for: activeApp?.bundleID) }

    func pair(for bundleID: String?) -> LanguagePair {
        let (source, target) = languages(for: bundleID)
        return LanguagePair(
            source: source,
            target: target,
            style: effectiveStyle(for: bundleID),
            glossary: engine.supportsGlossary ? glossary : []
        )
    }

    // MARK: - Glossary

    /// Terms to keep as they are or always translate a fixed way.
    var glossary: [GlossaryEntry] {
        get {
            guard let data = defaults.data(forKey: Keys.glossary),
                  let entries = try? JSONDecoder().decode([GlossaryEntry].self, from: data)
            else { return [] }
            return entries
        }
        set {
            guard newValue != glossary, let data = try? JSONEncoder().encode(newValue) else { return }
            defaults.set(data, forKey: Keys.glossary)
            notify()
        }
    }

    func languages(for bundleID: String?) -> (source: Language, target: Language) {
        if let rule = rule(for: bundleID) {
            return (Language(rule.source), Language(rule.target))
        }
        return (globalSource, globalTarget)
    }

    /// For translating selected text: usually from the other person's language (your
    /// target) into yours (your source). If the text is already in your language, it goes
    /// the other way, so you can also check something you wrote.
    func readingPair(for text: String) -> LanguagePair {
        let (yours, theirs) = languages(for: activeApp?.bundleID)
        let detected = detectsLanguage ? NaturalLanguageDetector.dominantLanguage(of: text) : nil
        if let detected, detected.base == yours.base, yours != theirs {
            return LanguagePair(source: yours, target: theirs)
        }
        // Apple's engine needs to be told the source; the others detect it themselves.
        let from: Language? = engine == .apple ? (detected ?? theirs) : detected
        return LanguagePair(source: from, target: yours)
    }

    /// "Spanish → English", or "Translated into English" when the source isn't known.
    func readingLabel(for pair: LanguagePair) -> String {
        if let from = pair.source {
            return "\(displayName(for: from)) → \(displayName(for: pair.target))"
        }
        return "Translated into \(displayName(for: pair.target))"
    }

    /// Swaps the languages, e.g. to reply in the other direction.
    func swapLanguages() {
        let (oldSource, oldTarget) = (source, target)
        setLanguages(source: oldTarget, target: oldSource, for: activeRule?.bundleID)
    }

    /// Changes the languages of an app's rule, or the global ones when `bundleID` is nil.
    /// Keeps them different unless the engine can rewrite within one language.
    func setLanguages(source newSource: Language?, target newTarget: Language?, for bundleID: String?) {
        let rule = self.rule(for: bundleID)
        let current = languages(for: rule?.bundleID)
        var source = newSource ?? current.source
        var target = newTarget ?? current.target
        if source == target, !engine.supportsStyles {
            if newTarget == nil {
                target = Self.fallbackTarget(avoiding: source)
            } else {
                source = Self.fallbackTarget(avoiding: target)
            }
        }
        guard source != current.source || target != current.target else { return }
        if var rule {
            rule.source = source.code
            rule.target = target.code
            replaceRule(rule)
        } else {
            defaults.set(source.code, forKey: Keys.source)
            defaults.set(target.code, forKey: Keys.target)
            notify()
        }
    }

    /// The languages used by apps without their own rule.
    var globalLanguages: (source: Language, target: Language) { (globalSource, globalTarget) }

    private var globalSource: Language { Language(defaults.string(forKey: Keys.source) ?? "en") }
    private var globalTarget: Language { Language(defaults.string(forKey: Keys.target) ?? "es") }

    private static func fallbackTarget(avoiding language: Language) -> Language {
        language == .english ? Language("es") : .english
    }

    // MARK: - Per-app rules

    struct ActiveApp: Equatable {
        let bundleID: String
        let name: String
    }

    /// The app you're typing in (never OneTongue itself or a system prompt).
    private(set) var activeApp: ActiveApp?

    func setActiveApp(bundleID: String) {
        guard !bundleID.isEmpty, bundleID != Bundle.main.bundleIdentifier, bundleID != activeApp?.bundleID else { return }
        activeApp = ActiveApp(bundleID: bundleID, name: Self.appName(for: bundleID))
        notify()
    }

    var rules: [AppRule] {
        get {
            guard let data = defaults.data(forKey: Keys.rules),
                  let rules = try? JSONDecoder().decode([AppRule].self, from: data)
            else { return [] }
            return rules
        }
        set {
            guard newValue != rules, let data = try? JSONEncoder().encode(newValue) else { return }
            defaults.set(data, forKey: Keys.rules)
            notify()
        }
    }

    func rule(for bundleID: String?) -> AppRule? {
        guard let bundleID else { return nil }
        return rules.first { $0.bundleID == bundleID }
    }

    var activeRule: AppRule? { rule(for: activeApp?.bundleID) }

    /// Gives an app its own settings, starting from the current global ones.
    func addRule(bundleID: String, name: String? = nil) {
        guard rule(for: bundleID) == nil else { return }
        let rule = AppRule(
            bundleID: bundleID,
            appName: name ?? Self.appName(for: bundleID),
            source: globalSource.code,
            target: globalTarget.code,
            styleID: globalStyleID,
            neverTranslate: false
        )
        rules = (rules + [rule]).sorted { $0.appName.localizedCompare($1.appName) == .orderedAscending }
    }

    func replaceRule(_ rule: AppRule) {
        rules = rules.map { $0.bundleID == rule.bundleID ? rule : $0 }
    }

    func removeRule(bundleID: String) {
        rules = rules.filter { $0.bundleID != bundleID }
    }

    static func appName(for bundleID: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return bundleID }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    // MARK: - Style

    /// The chosen style for the active app (or the global one).
    var style: TranslationStyle { style(for: activeApp?.bundleID) }

    func style(for bundleID: String?) -> TranslationStyle {
        let id = rule(for: bundleID)?.styleID ?? globalStyleID
        if id == "custom" {
            let text = customStyle.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? .natural : .custom(text)
        }
        return TranslationStyle.presets.first { $0.id == id } ?? .natural
    }

    /// The chosen style's id ("custom" uses `customStyle`), per app like the languages.
    var styleID: String {
        get { activeRule?.styleID ?? globalStyleID }
        set { setStyleID(newValue, for: activeRule?.bundleID) }
    }

    /// Sets the style of an app's rule, or the global one when `bundleID` is nil.
    func setStyleID(_ id: String, for bundleID: String?) {
        if var rule = rule(for: bundleID) {
            guard rule.styleID != id else { return }
            rule.styleID = id
            replaceRule(rule)
        } else {
            set(id, for: Keys.style, current: globalStyleID)
        }
    }

    var globalStyleID: String { defaults.string(forKey: Keys.style) ?? TranslationStyle.natural.id }

    /// The person's own style description, e.g. "like a sports commentator".
    var customStyle: String {
        get { defaults.string(forKey: Keys.customStyle) ?? "" }
        set { set(newValue, for: Keys.customStyle, current: customStyle) }
    }

    /// Styles the current engine can do. "Custom" is offered when `supportsStyles` is true.
    var availableStyles: [TranslationStyle] {
        TranslationStyle.presets.filter { engine.canDo($0) }
    }

    /// What changed the last time the engine was switched, e.g. "Armenian isn't available
    /// with Apple (on-device), so it's now Spanish." Shown in Settings.
    private(set) var engineNote: String?

    /// Makes the languages and styles (global and per app) valid for the current engine.
    /// Returns what changed, for Settings.
    private func fitSettingsToEngine() -> String? {
        var notes: [String] = []
        let available = supportedLanguages
        let codes = Set(available.map(\.code))

        func fit(source: inout String, target: inout String, styleID: inout String, label: String) {
            if !codes.contains(source) {
                let replacement = codes.contains("en") ? "en" : (available.first?.code ?? "en")
                notes.append("\(label)\(displayName(for: Language(source))) isn't available with \(engine.title), so you now type in \(displayName(for: Language(replacement))).")
                source = replacement
            }
            if !codes.contains(target) || (target == source && !engine.supportsStyles) {
                let options = available.filter { $0.code != source }
                let replacement = options.first { $0.code == "es" } ?? options.first { $0 == .english } ?? options.first ?? Language("es")
                notes.append("\(label)\(displayName(for: Language(target))) isn't available with \(engine.title), so it's now \(displayName(for: replacement)).")
                target = replacement.code
            }
            let style = TranslationStyle.presets.first { $0.id == styleID } ?? (styleID == "custom" ? .custom("custom") : .natural)
            if !engine.canDo(style) {
                notes.append("\(label)The \(style.name) style isn't available with \(engine.title), so it's now Natural.")
                styleID = TranslationStyle.natural.id
            }
        }

        var source = globalSource.code, target = globalTarget.code, styleID = globalStyleID
        fit(source: &source, target: &target, styleID: &styleID, label: "")
        defaults.set(source, forKey: Keys.source)
        defaults.set(target, forKey: Keys.target)
        defaults.set(styleID, forKey: Keys.style)

        let fixed = rules.map { rule -> AppRule in
            var rule = rule
            var (source, target, styleID) = (rule.source, rule.target, rule.styleID)
            fit(source: &source, target: &target, styleID: &styleID, label: "\(rule.appName): ")
            (rule.source, rule.target, rule.styleID) = (source, target, styleID)
            return rule
        }
        if fixed != rules, let data = try? JSONEncoder().encode(fixed) {
            defaults.set(data, forKey: Keys.rules)
        }
        return notes.isEmpty ? nil : notes.joined(separator: " ")
    }

    /// The style the current engine can actually do.
    var effectiveStyle: TranslationStyle { effectiveStyle(for: activeApp?.bundleID) }

    func effectiveStyle(for bundleID: String?) -> TranslationStyle {
        let style = self.style(for: bundleID)
        return engine.canDo(style) ? style : .natural
    }

    /// How long typing must pause before translating.
    var pause: Pause {
        get { Pause(rawValue: defaults.integer(forKey: Keys.pause)) ?? .short }
        set { set(newValue.rawValue, for: Keys.pause, current: pause.rawValue) }
    }

    /// Translate finished sentences once and re-send only the one being typed.
    var translatesBySentence: Bool {
        get { defaults.object(forKey: Keys.bySentence) as? Bool ?? true }
        set { set(newValue, for: Keys.bySentence, current: translatesBySentence) }
    }

    var translatorConfiguration: LiveTranslator.Configuration {
        translatorConfiguration(for: activeApp?.bundleID)
    }

    func translatorConfiguration(for bundleID: String?) -> LiveTranslator.Configuration {
        LiveTranslator.Configuration(
            pair: pair(for: bundleID),
            debounce: .milliseconds(pause.rawValue),
            translatesBySentence: translatesBySentence,
            backTranslates: showsMeaning,
            detectsDirection: detectsLanguage
        )
    }

    /// Notice which language you're typing (or selected) and translate the right way.
    var detectsLanguage: Bool {
        get { defaults.object(forKey: Keys.detect) as? Bool ?? true }
        set { set(newValue, for: Keys.detect, current: detectsLanguage) }
    }

    /// Show what each translation means, by translating it back (one extra request each).
    var showsMeaning: Bool {
        get { defaults.object(forKey: Keys.meaning) as? Bool ?? true }
        set { set(newValue, for: Keys.meaning, current: showsMeaning) }
    }

    enum Pause: Int, CaseIterable, Identifiable {
        case short = 200, medium = 500, long = 1000
        var id: Int { rawValue }
        var title: String {
            switch self {
            case .short: return "Short (0.2 s), most responsive"
            case .medium: return "Medium (0.5 s)"
            case .long: return "Long (1 s), fewest requests"
            }
        }
    }

    // MARK: - Keyboard layout

    /// The keyboard layout chosen for typing, or empty for automatic.
    var keyboardLayoutID: String {
        get { defaults.string(forKey: Keys.layout) ?? "" }
        set { set(newValue, for: Keys.layout, current: keyboardLayoutID) }
    }

    /// The layout OneTongue should type with: the chosen one, else the best match for the
    /// source language, else the default English-style layout.
    func effectiveKeyboardLayoutID(for bundleID: String?) -> String? {
        if !keyboardLayoutID.isEmpty { return keyboardLayoutID }
        let source = languages(for: bundleID).source
        if source != .english, let match = KeyboardLayouts.best(for: source) { return match.id }
        return KeyboardLayouts.defaultASCII()
    }

    /// "EN → ES"
    var pairLabel: String { pairLabel(for: activeApp?.bundleID) }

    func pairLabel(for bundleID: String?) -> String {
        let (source, target) = languages(for: bundleID)
        return "\(source.code.uppercased()) → \(target.code.uppercased())"
    }

    /// Languages the current engine handles, sorted by name.
    var supportedLanguages: [Language] {
        let all = engine.translatesAnyLanguage
            ? Language.common
            : (appleLanguages ?? AppleTranslationProvider.knownLanguages)
        return all.sorted { displayName(for: $0).localizedCompare(displayName(for: $1)) == .orderedAscending }
    }

    /// Languages to translate into. AI engines can also "translate" into the same
    /// language, to rewrite it in a style (e.g. English → pirate English).
    var targetLanguages: [Language] { targetLanguages(from: source) }

    func targetLanguages(from source: Language) -> [Language] {
        engine.supportsStyles ? supportedLanguages : supportedLanguages.filter { $0 != source }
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
            engineNote = fitSettingsToEngine()
            engineSettingsChanged()
            loadKey(for: newValue)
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

    /// Whether a key is saved. Answers from memory; false until the Keychain has been read.
    func hasAPIKey(for engine: Engine) -> Bool {
        loadKey(for: engine)
        return !(keys[engine] ?? "").isEmpty
    }

    /// True once the key for `engine` has been read (or found missing).
    func isKeyLoaded(for engine: Engine) -> Bool {
        keys[engine] != nil
    }

    func setAPIKey(_ key: String?, for engine: Engine) {
        let trimmed = key?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        keys[engine] = trimmed
        let account = engine.rawValue
        Task.detached(priority: .utility) {
            if trimmed.isEmpty {
                Keychain.delete(account)
            } else {
                Keychain.save(trimmed, for: account)
            }
        }
        if engine == self.engine { engineSettingsChanged() } else { notify() }
    }

    /// Reads a key from the Keychain off the main thread, once.
    private func loadKey(for engine: Engine) {
        guard engine.usesAPIKey, keys[engine] == nil, !loadingKeys.contains(engine) else { return }
        loadingKeys.insert(engine)
        let account = engine.rawValue
        Task {
            let key = await Task.detached(priority: .userInitiated) {
                Keychain.read(account) ?? ""
            }.value
            loadingKeys.remove(engine)
            keys[engine] = key
            if engine == self.engine {
                engineSettingsChanged()
            } else {
                notify()
            }
        }
    }

    /// Builds an engine from the saved settings. Also used by the Test button.
    func makeProvider(for engine: Engine) -> any TranslationProvider {
        // Developers can try the UI without any engine:
        //   defaults write com.onetongue.inputmethod.OneTongue provider mock
        if defaults.string(forKey: Keys.developerProvider) == "mock" {
            return MockTranslationProvider(delay: .milliseconds(120))
        }
        let key = engine.usesAPIKey ? (keys[engine] ?? "") : ""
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

    // MARK: - Setup

    /// Set once the welcome window has been finished.
    var isSetupComplete: Bool {
        get { defaults.bool(forKey: Keys.setupDone) }
        set { set(newValue, for: Keys.setupDone, current: isSetupComplete) }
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
        static let source = "sourceLanguage"
        static let pause = "pauseMilliseconds"
        static let bySentence = "translatesBySentence"
        static let layout = "keyboardLayout"
        static let style = "style"
        static let customStyle = "customStyle"
        static let rules = "appRules"
        static let meaning = "showsMeaning"
        static let glossary = "glossary"
        static let detect = "detectsLanguage"
        static let setupDone = "setupCompleted"
        static let engine = "engine"
        static let serverURL = "customServerURL"
        static let menuBar = "showsMenuBarItem"
        static let developerProvider = "provider"
        static func model(_ engine: Engine) -> String { "model.\(engine.rawValue)" }
    }
}

/// Settings for one app, e.g. "type English, translate into Armenian" in WhatsApp.
struct AppRule: Codable, Equatable, Identifiable {
    var bundleID: String
    var appName: String
    var source: String
    var target: String
    var styleID: String
    /// Never translate in this app (e.g. Terminal or a code editor).
    var neverTranslate: Bool

    var id: String { bundleID }
}
