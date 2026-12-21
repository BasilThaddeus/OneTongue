import Cocoa
import SwiftUI
import TranslationCore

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
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            self.window = window
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}

/// Mirrors AppState for SwiftUI. Edits write straight through; outside changes reload it.
@MainActor
final class SettingsModel: ObservableObject {
    @Published var isEnabled = true {
        didSet { AppState.shared.isTranslationEnabled = isEnabled }
    }
    @Published var targetCode = "es" {
        didSet { AppState.shared.target = Language(targetCode) }
    }
    @Published var sourceCode = "en" {
        didSet { AppState.shared.source = Language(sourceCode) }
    }
    @Published var styleID = "natural" {
        didSet { AppState.shared.styleID = styleID }
    }
    @Published var customStyle = "" {
        didSet { AppState.shared.customStyle = customStyle }
    }
    @Published var pause: AppState.Pause = .short {
        didSet { AppState.shared.pause = pause }
    }
    @Published var translatesBySentence = true {
        didSet { AppState.shared.translatesBySentence = translatesBySentence }
    }
    @Published var keyboardLayoutID = "" {
        didSet { AppState.shared.keyboardLayoutID = keyboardLayoutID }
    }
    @Published private(set) var sourceLanguages: [Language] = []
    @Published private(set) var keyboardLayouts: [KeyboardLayout] = []
    @Published var engine: Engine = .apple {
        didSet {
            guard engine != oldValue else { return }
            AppState.shared.engine = engine
            keyDraft = ""
            testResult = nil
            reload()
        }
    }
    @Published var modelName = "" {
        didSet { AppState.shared.setModel(modelName, for: engine) }
    }
    @Published var serverURL = "" {
        didSet { AppState.shared.serverURL = serverURL }
    }
    @Published var showsMenuBarItem = true {
        didSet { AppState.shared.showsMenuBarItem = showsMenuBarItem }
    }

    @Published var keyDraft = ""
    @Published private(set) var hasSavedKey = false
    @Published private(set) var isKeyLoaded = true
    @Published private(set) var languages: [Language] = []
    @Published private(set) var isTesting = false
    @Published private(set) var testResult: TestResult?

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
        if isEnabled != state.isTranslationEnabled { isEnabled = state.isTranslationEnabled }
        if targetCode != state.target.code { targetCode = state.target.code }
        if sourceCode != state.source.code { sourceCode = state.source.code }
        if styleID != state.styleID { styleID = state.styleID }
        if customStyle != state.customStyle { customStyle = state.customStyle }
        if pause != state.pause { pause = state.pause }
        if translatesBySentence != state.translatesBySentence { translatesBySentence = state.translatesBySentence }
        if keyboardLayoutID != state.keyboardLayoutID { keyboardLayoutID = state.keyboardLayoutID }
        sourceLanguages = state.supportedLanguages
        if !sourceLanguages.contains(where: { $0.code == sourceCode }) {
            sourceLanguages.insert(Language(sourceCode), at: 0)
        }
        keyboardLayouts = KeyboardLayouts.enabled()
        if engine != state.engine { engine = state.engine }
        let model = state.model(for: state.engine)
        if modelName != model { modelName = model }
        if serverURL != state.serverURL { serverURL = state.serverURL }
        if showsMenuBarItem != state.showsMenuBarItem { showsMenuBarItem = state.showsMenuBarItem }
        hasSavedKey = state.hasAPIKey(for: state.engine)
        isKeyLoaded = !state.engine.usesAPIKey || state.isKeyLoaded(for: state.engine)
        languages = state.targetLanguages
        if !languages.contains(where: { $0.code == targetCode }) {
            languages.insert(Language(targetCode), at: 0)
        }
    }

    func name(for language: Language) -> String {
        AppState.shared.displayName(for: language)
    }

    func swapLanguages() {
        AppState.shared.swapLanguages()
    }

    /// Styles the current engine can do.
    var availableStyles: [TranslationStyle] { AppState.shared.availableStyles }

    var allowsCustomStyle: Bool { engine.supportsStyles }

    /// What OneTongue changed when the engine was switched, if anything.
    var engineNote: String? { AppState.shared.engineNote }

    var automaticLayoutName: String {
        let state = AppState.shared
        if state.source != .english, let match = KeyboardLayouts.best(for: state.source) {
            return "Automatic (\(match.name))"
        }
        return "Automatic"
    }

    func saveKey() {
        AppState.shared.setAPIKey(keyDraft, for: engine)
        keyDraft = ""
        testResult = nil
    }

    func removeKey() {
        AppState.shared.setAPIKey(nil, for: engine)
        testResult = nil
    }

    func test() {
        let provider = AppState.shared.makeProvider(for: engine)
        let pair = AppState.shared.pair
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
                case .unsupportedPair(let pair): result = .failure("This engine can't translate \(pair).")
                }
            } catch {
                result = .failure(error.localizedDescription)
            }
            isTesting = false
            testResult = result
        }
    }
}

struct SettingsView: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section("Languages") {
                Picker("Type in", selection: $model.sourceCode) {
                    ForEach(model.sourceLanguages, id: \.code) { language in
                        Text(model.name(for: language)).tag(language.code)
                    }
                }
                Picker("Translate into", selection: $model.targetCode) {
                    ForEach(model.languages, id: \.code) { language in
                        Text(model.name(for: language)).tag(language.code)
                    }
                }
                HStack {
                    Button("Swap Languages") { model.swapLanguages() }
                    Spacer()
                    Text("⌃⌥S").foregroundStyle(.secondary)
                }
                Picker("Keyboard layout", selection: $model.keyboardLayoutID) {
                    Text(model.automaticLayoutName).tag("")
                    ForEach(model.keyboardLayouts) { layout in
                        Text(layout.name).tag(layout.id)
                    }
                }
            }

            Section {
                Picker("Style", selection: $model.styleID) {
                    ForEach(model.availableStyles) { style in
                        Text(style.name).tag(style.id)
                    }
                    if model.allowsCustomStyle {
                        Text("Custom…").tag("custom")
                    }
                }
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

            Section("Typing") {
                Toggle("Translate as I type", isOn: $model.isEnabled)
                LabeledContent("Turn on or off", value: "⌃⌥T")
                LabeledContent("Switch last insert between translation and original", value: "⌃⌥Z")
                Picker("Translate after a pause of", selection: $model.pause) {
                    ForEach(AppState.Pause.allCases) { pause in
                        Text(pause.title).tag(pause)
                    }
                }
                Toggle("Translate sentence by sentence (fewer requests)", isOn: $model.translatesBySentence)
            }

            Section {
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
                testRow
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
        .frame(width: 500, height: 700)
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
