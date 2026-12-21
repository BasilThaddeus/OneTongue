import Cocoa
import SwiftUI
import TranslationCore
import UniformTypeIdentifiers

/// Opens the settings window. OneTongue has no Dock icon, so it brings itself forward first.
@MainActor
final class SettingsWindowController {
    static let shared = SettingsWindowController()
    private var window: NSWindow?

    func show() {
        if window == nil {
            let hosting = NSHostingController(rootView: SettingsView(model: SettingsModel()))
            let window = NSWindow(contentViewController: hosting)
            window.title = "OneTongue Settings"
            window.styleMask = [.titled, .closable, .resizable]
            window.isReleasedWhenClosed = false
            window.center()
            self.window = window
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}

/// Mirrors AppState for SwiftUI. Edits write straight through; outside changes reload it.
/// The Languages and Style sections edit the settings used by all apps; per-app rules
/// are edited in the Apps section.
@MainActor
final class SettingsModel: ObservableObject {
    // Global languages and style
    @Published var sourceCode = "en" {
        didSet { AppState.shared.setLanguages(source: Language(sourceCode), target: nil, for: nil) }
    }
    @Published var targetCode = "es" {
        didSet { AppState.shared.setLanguages(source: nil, target: Language(targetCode), for: nil) }
    }
    @Published var styleID = "natural" {
        didSet { AppState.shared.setStyleID(styleID, for: nil) }
    }
    @Published var customStyle = "" {
        didSet { AppState.shared.customStyle = customStyle }
    }
    @Published var keyboardLayoutID = "" {
        didSet { AppState.shared.keyboardLayoutID = keyboardLayoutID }
    }

    // Typing
    @Published var isEnabled = true {
        didSet { AppState.shared.isTranslationEnabled = isEnabled }
    }
    @Published var pause: AppState.Pause = .short {
        didSet { AppState.shared.pause = pause }
    }
    @Published var translatesBySentence = true {
        didSet { AppState.shared.translatesBySentence = translatesBySentence }
    }
    @Published var showsMeaning = true {
        didSet { AppState.shared.showsMeaning = showsMeaning }
    }
    @Published var detectsLanguage = true {
        didSet { AppState.shared.detectsLanguage = detectsLanguage }
    }

    // Engine
    @Published var engine: Engine = .apple {
        didSet {
            guard engine != oldValue else { return }
            AppState.shared.engine = engine
            keyDraft = ""
            testResult = nil
            usage = nil
            usageMessage = nil
            reload()
        }
    }
    @Published var modelName = "" {
        didSet { AppState.shared.setModel(modelName, for: engine) }
    }
    @Published var serverURL = "" {
        didSet { AppState.shared.serverURL = serverURL }
    }
    @Published var keyDraft = ""
    @Published private(set) var hasSavedKey = false
    @Published private(set) var isKeyLoaded = true
    @Published private(set) var isTesting = false
    @Published private(set) var testResult: TestResult?
    @Published private(set) var usage: DeepLProvider.Usage?
    @Published private(set) var usageMessage: String?
    private var isLoadingUsage = false

    // Lists
    @Published private(set) var sourceLanguages: [Language] = []
    @Published private(set) var targetLanguages: [Language] = []
    @Published private(set) var keyboardLayouts: [KeyboardLayout] = []
    @Published private(set) var rules: [AppRule] = []
    @Published private(set) var activeApp: AppState.ActiveApp?
    @Published private(set) var canReadSelection = SelectedText.isTrusted
    @Published private(set) var glossary: [GlossaryEntry] = []
    /// Every language the engine handles, for the glossary's per-language choice.
    @Published private(set) var allLanguages: [Language] = []

    @Published var showsMenuBarItem = true {
        didSet { AppState.shared.showsMenuBarItem = showsMenuBarItem }
    }

    enum TestResult {
        case success(String)
        case failure(String)
    }

    private var observer: NSObjectProtocol?

    init() {
        reload()
        observer = NotificationCenter.default.addObserver(
            forName: AppState.didChange, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    /// Copies AppState into the published values, only where they differ (avoids loops).
    private func reload() {
        let state = AppState.shared
        let global = state.globalLanguages
        if sourceCode != global.source.code { sourceCode = global.source.code }
        if targetCode != global.target.code { targetCode = global.target.code }
        if styleID != state.globalStyleID { styleID = state.globalStyleID }
        if customStyle != state.customStyle { customStyle = state.customStyle }
        if keyboardLayoutID != state.keyboardLayoutID { keyboardLayoutID = state.keyboardLayoutID }
        if isEnabled != state.isTranslationEnabled { isEnabled = state.isTranslationEnabled }
        if pause != state.pause { pause = state.pause }
        if translatesBySentence != state.translatesBySentence { translatesBySentence = state.translatesBySentence }
        if showsMeaning != state.showsMeaning { showsMeaning = state.showsMeaning }
        if detectsLanguage != state.detectsLanguage { detectsLanguage = state.detectsLanguage }
        if engine != state.engine { engine = state.engine }
        let model = state.model(for: state.engine)
        if modelName != model { modelName = model }
        if serverURL != state.serverURL { serverURL = state.serverURL }
        if showsMenuBarItem != state.showsMenuBarItem { showsMenuBarItem = state.showsMenuBarItem }

        hasSavedKey = state.hasAPIKey(for: state.engine)
        isKeyLoaded = !state.engine.usesAPIKey || state.isKeyLoaded(for: state.engine)

        sourceLanguages = Self.including(sourceCode, in: state.supportedLanguages)
        targetLanguages = Self.including(targetCode, in: state.targetLanguages(from: global.source))
        keyboardLayouts = KeyboardLayouts.enabled()
        rules = state.rules
        activeApp = state.activeApp
        canReadSelection = SelectedText.isTrusted
        glossary = state.glossary
        allLanguages = state.supportedLanguages

        if engine == .deepl, hasSavedKey, usage == nil, usageMessage == nil {
            refreshUsage()
        }
    }

    /// Keeps the current choice in a picker's list even if the engine doesn't offer it.
    private static func including(_ code: String, in languages: [Language]) -> [Language] {
        languages.contains { $0.code == code } ? languages : [Language(code)] + languages
    }

    func name(for language: Language) -> String {
        AppState.shared.displayName(for: language)
    }

    func swapLanguages() {
        AppState.shared.setLanguages(source: Language(targetCode), target: Language(sourceCode), for: nil)
    }

    /// Styles the current engine can do.
    var availableStyles: [TranslationStyle] { AppState.shared.availableStyles }

    var allowsCustomStyle: Bool { engine.supportsStyles }

    /// What OneTongue changed when the engine was switched, if anything.
    var engineNote: String? { AppState.shared.engineNote }

    var automaticLayoutName: String {
        let source = Language(sourceCode)
        if source != .english, let match = KeyboardLayouts.best(for: source) {
            return "Automatic (\(match.name))"
        }
        return "Automatic"
    }

    // MARK: Engine

    func saveKey() {
        AppState.shared.setAPIKey(keyDraft, for: engine)
        keyDraft = ""
        testResult = nil
        usage = nil
        usageMessage = nil
    }

    func removeKey() {
        AppState.shared.setAPIKey(nil, for: engine)
        testResult = nil
        usage = nil
        usageMessage = nil
    }

    func test() {
        let state = AppState.shared
        let provider = state.makeProvider(for: engine)
        // The sample is English, so translate from English into the chosen language.
        let global = state.globalLanguages
        let target = global.target == .english ? global.source : global.target
        let pair = LanguagePair(source: .english, target: target, style: state.effectiveStyle(for: nil))
        isTesting = true
        testResult = nil
        Task {
            let result: TestResult
            do {
                let text = try await provider.translate("Good morning! How are you today?", pair: pair)
                result = .success(text)
            } catch let error as TranslationError {
                switch error {
                case .notReady(let message), .providerFailure(let message): result = .failure(message)
                case .unsupportedPair: result = .failure("This engine can't translate into \(name(for: target)).")
                }
            } catch {
                result = .failure(error.localizedDescription)
            }
            isTesting = false
            testResult = result
            if engine == .deepl { refreshUsage() }
        }
    }

    func refreshUsage() {
        guard engine == .deepl, !isLoadingUsage,
              let provider = AppState.shared.makeProvider(for: .deepl) as? DeepLProvider
        else { return }
        isLoadingUsage = true
        Task {
            do {
                usage = try await provider.usage()
                usageMessage = nil
            } catch let error as TranslationError {
                if case .providerFailure(let message) = error { usageMessage = message }
                else if case .notReady(let message) = error { usageMessage = message }
            } catch {
                usageMessage = error.localizedDescription
            }
            isLoadingUsage = false
        }
    }

    // MARK: Apps

    func addActiveApp() {
        guard let app = activeApp else { return }
        AppState.shared.addRule(bundleID: app.bundleID, name: app.name)
    }

    func chooseApp() {
        let panel = NSOpenPanel()
        panel.title = "Choose an App"
        panel.prompt = "Add"
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url,
              let bundleID = Bundle(url: url)?.bundleIdentifier
        else { return }
        let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        AppState.shared.addRule(bundleID: bundleID, name: name)
    }

    func removeRule(_ rule: AppRule) {
        AppState.shared.removeRule(bundleID: rule.bundleID)
    }

    /// A binding to one field of a rule, writing through AppState.
    func binding<Value>(_ rule: AppRule, _ keyPath: KeyPath<AppRule, Value>, set: @escaping (AppRule, Value) -> Void) -> Binding<Value> {
        Binding(
            get: { [weak self] in (self?.rules.first { $0.id == rule.id } ?? rule)[keyPath: keyPath] },
            set: { set(rule, $0) }
        )
    }

    // MARK: Glossary

    func addGlossaryEntry() {
        AppState.shared.glossary.append(GlossaryEntry(term: ""))
    }

    func removeGlossaryEntry(_ entry: GlossaryEntry) {
        AppState.shared.glossary.removeAll { $0.id == entry.id }
    }

    /// A binding to one field of a glossary entry, writing through AppState.
    func binding<Value>(_ entry: GlossaryEntry, _ keyPath: WritableKeyPath<GlossaryEntry, Value>) -> Binding<Value> {
        Binding(
            get: { [weak self] in (self?.glossary.first { $0.id == entry.id } ?? entry)[keyPath: keyPath] },
            set: { value in
                var entries = AppState.shared.glossary
                guard let index = entries.firstIndex(where: { $0.id == entry.id }) else { return }
                entries[index][keyPath: keyPath] = value
                AppState.shared.glossary = entries
            }
        )
    }

    var glossarySupported: Bool { engine.supportsGlossary }

    func targetLanguages(for rule: AppRule) -> [Language] {
        Self.including(rule.target, in: AppState.shared.targetLanguages(from: Language(rule.source)))
    }
}

// MARK: - Views

struct SettingsView: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section {
                LanguagePickers(model: model)
                Picker("Keyboard layout", selection: $model.keyboardLayoutID) {
                    Text(model.automaticLayoutName).tag("")
                    ForEach(model.keyboardLayouts) { layout in
                        Text(layout.name).tag(layout.id)
                    }
                }
            } header: {
                Text("Languages")
            } footer: {
                Text("Used in every app, except apps with their own settings below.")
                    .font(.footnote).foregroundStyle(.secondary)
            }

            Section {
                StylePicker(model: model, selection: $model.styleID)
                if model.styleID == "custom" {
                    TextField("Describe the style", text: $model.customStyle, prompt: Text("e.g. like an excited sports commentator"))
                }
            } header: {
                Text("Style")
            } footer: {
                Text(model.allowsCustomStyle
                     ? "Tip: set both languages to the same one to rewrite your own text in a style."
                     : "Fun and custom styles need Claude, OpenAI or a local model.")
                    .font(.footnote).foregroundStyle(.secondary)
            }

            appsSection

            glossarySection

            Section {
                Toggle("Translate as I type", isOn: $model.isEnabled)
                Toggle("Show what the translation means", isOn: $model.showsMeaning)
                Toggle("Detect which language I'm typing", isOn: $model.detectsLanguage)
                Picker("Translate after a pause of", selection: $model.pause) {
                    ForEach(AppState.Pause.allCases) { pause in
                        Text(pause.title).tag(pause)
                    }
                }
                Toggle("Translate sentence by sentence (fewer requests)", isOn: $model.translatesBySentence)
            } header: {
                Text("Typing")
            } footer: {
                Text("\"Show what the translation means\" translates each translation back into your language, so you can check it. It uses about twice as many requests. \"Detect which language I'm typing\" translates the other way when you write in the other language; it works when both languages use the same alphabet, since the keyboard layout decides which letters you can type.")
                    .font(.footnote).foregroundStyle(.secondary)
            }

            Section {
                LabeledContent("Selected text") {
                    if model.canReadSelection {
                        Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    } else {
                        Button("Allow Access…") { SelectedText.requestTrust(); SelectedText.openAccessibilitySettings() }
                    }
                }
            } header: {
                Text("Translate What You Receive")
            } footer: {
                Text("Select text in any app and press \(Shortcut.current(.translateSelection).displayString) to translate it into your language. This needs Accessibility access so OneTongue can read the selection. Without it, right-click the text and choose Services → Translate with OneTongue.")
                    .font(.footnote).foregroundStyle(.secondary)
            }

            Section {
                ForEach(Shortcut.Action.allCases) { action in
                    ShortcutRecorder(action: action)
                }
            } header: {
                Text("Shortcuts")
            } footer: {
                Text("Click a shortcut, then press the new keys. Shortcuts need ⌃ or ⌥. Esc cancels.")
                    .font(.footnote).foregroundStyle(.secondary)
            }

            Section {
                EngineFields(model: model)
            } header: {
                Text("Engine")
            } footer: {
                if let service = model.engine.cloudServiceName {
                    Text("While translation is on, the text you type is sent to \(service) to be translated. Your API key is stored in the macOS Keychain.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Menu Bar") {
                Toggle("Show OneTongue in the menu bar", isOn: $model.showsMenuBarItem)
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 520, idealWidth: 540, minHeight: 500, idealHeight: 720)
    }

    private var glossarySection: some View {
        Section {
            ForEach(model.glossary) { entry in
                HStack(spacing: 8) {
                    TextField("Term", text: model.binding(entry, \.term), prompt: Text("Word or name"))
                        .labelsHidden()
                    Image(systemName: "arrow.right").foregroundStyle(.secondary)
                    TextField("Translation", text: model.binding(entry, \.translation), prompt: Text("Keep as is"))
                        .labelsHidden()
                    Picker("Language", selection: model.binding(entry, \.language)) {
                        Text("All languages").tag(String?.none)
                        ForEach(model.allLanguages, id: \.code) { language in
                            Text(model.name(for: language)).tag(String?.some(language.code))
                        }
                    }
                    .labelsHidden()
                    .frame(width: 130)
                    Button {
                        model.removeGlossaryEntry(entry)
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.borderless)
                    .help("Remove")
                }
            }
            Button {
                model.addGlossaryEntry()
            } label: {
                Label("Add Term", systemImage: "plus")
            }
        } header: {
            Text("Glossary")
        } footer: {
            Text(model.glossarySupported
                 ? "Names and terms to keep as they are, or to always translate a fixed way. Leave the translation empty to keep a term unchanged."
                 : "Apple's on-device engine can't follow a glossary. Choose DeepL, Claude, OpenAI or a local model to use it.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private var appsSection: some View {
        Section {
            ForEach(model.rules) { rule in
                AppRuleRow(model: model, rule: rule)
            }
            HStack {
                if let app = model.activeApp, !model.rules.contains(where: { $0.bundleID == app.bundleID }) {
                    Button("Add \(app.name)") { model.addActiveApp() }
                }
                Button("Choose App…") { model.chooseApp() }
                Spacer()
            }
        } header: {
            Text("Apps")
        } footer: {
            Text("Give an app its own languages and style, or turn translation off there. You can also do this from the menu bar icon while using the app.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }
}

/// "Type in" / "Translate into" pickers and the swap button, for the global settings.
struct LanguagePickers: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Picker("Type in", selection: $model.sourceCode) {
            ForEach(model.sourceLanguages, id: \.code) { language in
                Text(model.name(for: language)).tag(language.code)
            }
        }
        Picker("Translate into", selection: $model.targetCode) {
            ForEach(model.targetLanguages, id: \.code) { language in
                Text(model.name(for: language)).tag(language.code)
            }
        }
        LabeledContent("") {
            Button {
                model.swapLanguages()
            } label: {
                Label("Swap Languages", systemImage: "arrow.left.arrow.right")
            }
        }
    }
}

/// Styles the current engine can do, plus Custom for AI engines.
struct StylePicker: View {
    @ObservedObject var model: SettingsModel
    @Binding var selection: String
    var label = "Style"

    var body: some View {
        Picker(label, selection: $selection) {
            ForEach(model.availableStyles) { style in
                Text(style.name).tag(style.id)
            }
            if model.allowsCustomStyle {
                Text("Custom…").tag("custom")
            }
        }
    }
}

/// One app's own settings.
struct AppRuleRow: View {
    @ObservedObject var model: SettingsModel
    let rule: AppRule

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(rule.appName).font(.headline)
                Spacer()
                Button("Remove", role: .destructive) { model.removeRule(rule) }
                    .controlSize(.small)
            }
            Toggle("Never translate in \(rule.appName)", isOn: model.binding(rule, \.neverTranslate) { rule, value in
                var updated = rule
                updated.neverTranslate = value
                AppState.shared.replaceRule(updated)
            })
            if !rule.neverTranslate {
                HStack {
                    Picker("Type in", selection: model.binding(rule, \.source) { rule, code in
                        AppState.shared.setLanguages(source: Language(code), target: nil, for: rule.bundleID)
                    }) {
                        ForEach(model.sourceLanguages, id: \.code) { language in
                            Text(model.name(for: language)).tag(language.code)
                        }
                    }
                    Image(systemName: "arrow.right").foregroundStyle(.secondary)
                    Picker("Into", selection: model.binding(rule, \.target) { rule, code in
                        AppState.shared.setLanguages(source: nil, target: Language(code), for: rule.bundleID)
                    }) {
                        ForEach(model.targetLanguages(for: rule), id: \.code) { language in
                            Text(model.name(for: language)).tag(language.code)
                        }
                    }
                }
                StylePicker(model: model, selection: model.binding(rule, \.styleID) { rule, id in
                    AppState.shared.setStyleID(id, for: rule.bundleID)
                })
            }
        }
        .padding(.vertical, 4)
    }
}

/// Engine choice, API key, model, server, Test and (for DeepL) usage. Also used by the welcome window.
struct EngineFields: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Picker("Engine", selection: $model.engine) {
            ForEach(Engine.allCases) { engine in
                Text(engine.title).tag(engine)
            }
        }
        Text(model.engine.summary)
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        if let note = model.engineNote {
            Label(note, systemImage: "info.circle")
                .font(.callout)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        }
        if model.engine.usesServerURL {
            TextField("Server URL", text: $model.serverURL, prompt: Text("http://localhost:11434/v1"))
        }
        if model.engine.usesAPIKey {
            apiKeyRow
        }
        if model.engine.usesModel {
            TextField(
                "Model",
                text: $model.modelName,
                prompt: Text(model.engine.defaultModel.isEmpty ? "e.g. llama3.2" : model.engine.defaultModel)
            )
        }
        if model.engine == .deepl, model.hasSavedKey {
            usageRow
        }
        testRow
    }

    @ViewBuilder
    private var apiKeyRow: some View {
        if !model.isKeyLoaded {
            LabeledContent("API key") {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Reading from Keychain…").foregroundStyle(.secondary)
                }
            }
        } else if model.hasSavedKey {
            LabeledContent("API key") {
                HStack {
                    Text("Saved in Keychain").foregroundStyle(.secondary)
                    Button("Remove", role: .destructive) { model.removeKey() }
                }
            }
        } else {
            HStack {
                SecureField(model.engine.apiKeyIsOptional ? "API key (optional)" : "API key", text: $model.keyDraft)
                    .onSubmit { if !model.keyDraft.isEmpty { model.saveKey() } }
                Button("Save") { model.saveKey() }
                    .disabled(model.keyDraft.isEmpty)
            }
            if let page = model.engine.apiKeyPage {
                Link("Get an API key", destination: page)
                    .font(.callout)
            }
        }
    }

    @ViewBuilder
    private var usageRow: some View {
        if let usage = model.usage {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Used this month")
                    Spacer()
                    Text("\(usage.characterCount.formatted()) of \(usage.characterLimit.formatted()) characters")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    Button {
                        model.refreshUsage()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.borderless)
                    .help("Refresh")
                }
                ProgressView(value: usage.fraction)
                    .tint(usage.fraction > 0.9 ? .red : usage.fraction > 0.75 ? .orange : .accentColor)
            }
        } else if let message = model.usageMessage {
            LabeledContent("Used this month") {
                Text(message).foregroundStyle(.secondary)
            }
        } else {
            LabeledContent("Used this month") {
                ProgressView().controlSize(.small)
            }
        }
    }

    private var testRow: some View {
        HStack(alignment: .firstTextBaseline) {
            Button("Test") { model.test() }
                .disabled(model.isTesting)
            if model.isTesting {
                ProgressView().controlSize(.small)
            }
            switch model.testResult {
            case .success(let text):
                Text("✓ \(text)").foregroundStyle(.green).textSelection(.enabled)
            case .failure(let message):
                Text(message).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            case nil:
                EmptyView()
            }
        }
    }
}

/// Click, then press keys, to change a shortcut.
struct ShortcutRecorder: View {
    let action: Shortcut.Action
    @StateObject private var recorder = Recorder()

    var body: some View {
        LabeledContent(action.title) {
            HStack(spacing: 8) {
                if let message = recorder.message {
                    Text(message).font(.callout).foregroundStyle(.orange)
                }
                Button(recorder.isRecording ? "Press keys…" : recorder.display) {
                    recorder.isRecording ? recorder.stop() : recorder.start(action)
                }
                .monospaced()
                .frame(minWidth: 80)
                if recorder.isCustom {
                    Button {
                        Shortcut.set(nil, for: action)
                        recorder.refresh(action)
                    } label: {
                        Image(systemName: "arrow.uturn.backward")
                    }
                    .buttonStyle(.borderless)
                    .help("Restore \(action.defaultShortcut.displayString)")
                }
            }
        }
        .onAppear { recorder.refresh(action) }
        .onDisappear { recorder.stop() }
    }

    @MainActor
    final class Recorder: ObservableObject {
        @Published var isRecording = false
        @Published var display = ""
        @Published var isCustom = false
        @Published var message: String?
        private var monitor: Any?

        func refresh(_ action: Shortcut.Action) {
            let current = Shortcut.current(action)
            display = current.displayString
            isCustom = current != action.defaultShortcut
        }

        func start(_ action: Shortcut.Action) {
            message = nil
            isRecording = true
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                MainActor.assumeIsolated { self?.record(event, for: action) }
                return nil  // swallow the key press
            }
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            isRecording = false
        }

        private func record(_ event: NSEvent, for action: Shortcut.Action) {
            if event.keyCode == KeyCode.escape {
                stop()
                return
            }
            guard let shortcut = Shortcut.from(event) else {
                message = "Use ⌃ or ⌥ with a key"
                NSSound.beep()
                return
            }
            if let other = Shortcut.action(using: shortcut), other != action {
                message = "Already used to \(other.title.lowercased())"
                NSSound.beep()
                return
            }
            Shortcut.set(shortcut, for: action)
            message = nil
            stop()
            refresh(action)
        }
    }
}
