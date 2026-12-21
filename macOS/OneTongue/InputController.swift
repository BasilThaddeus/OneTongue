import Carbon
import Cocoa
import InputMethodKit
import TranslationCore

/// One instance per text field (client) using the OneTongue input source.
///
/// While translation is on, typed text is kept in `buffer` and the live
/// translation is shown inline as marked (underlined, uncommitted) text.
/// What you typed shows in a small panel under the cursor.
///
/// Keys:
///   Return / Enter / Tab  insert the translation
///   Esc                   insert what you typed, untranslated
///   ↓ / ↑                 show other ways to say it, and choose one
///   Delete                remove the last typed character
///   ⌃⌥T                   turn translation on or off
///   ⌃⌥S                   swap the two languages
///   ⌃⌥Z                   switch the text just inserted between translation and original
///
/// IMKInputController calls us on the main thread, so every entry point hops
/// into the main actor with `MainActor.assumeIsolated`.
@objc(OneTongueInputController)
final class OneTongueInputController: IMKInputController {
    private enum Status {
        case idle, translating, translated, failed(String)
    }

    private enum Command {
        case submit(String)
        case reset
        case configure(any TranslationProvider, LiveTranslator.Configuration)
    }

    private let translator: LiveTranslator
    /// Keystrokes reach the translator through one ordered queue, so a later
    /// buffer can never be submitted before an earlier one.
    private let commands: AsyncStream<Command>.Continuation
    private var tasks: [Task<Void, Never>] = []
    private var settingsObserver: NSObjectProtocol?

    private var buffer = ""
    /// Translation of exactly `buffer`, when it has arrived.
    private var freshTranslation: String?
    /// The most recent translation of an earlier buffer, shown until a fresh one arrives.
    private var previousTranslation = ""
    /// The fresh translation translated back: what it says, for checking.
    private var meaning: String?
    /// The direction the fresh translation used ("EN → ES"), which detection may flip.
    private var translatedPairLabel: String?
    /// Other ways to say it, shown after ↓: the current translation first.
    private var alternatives: [String]?
    private var selectedAlternative = 0
    private var isLoadingAlternatives = false
    private var noAlternativesMessage: String?
    private var status: Status = .idle
    private var isCommitting = false
    private var typedDuringCommit = ""
    /// What the translator was last configured with, to skip unrelated setting changes.
    private var configuredRevision = -1
    private var configuredConfiguration: LiveTranslator.Configuration?
    private var appliedKeyboardLayout: String?

    /// The text most recently inserted, so ⌃⌥Z can switch it to the other version.
    private struct LastInsert {
        let inserted: String
        let alternative: String
        /// Cursor position right after the insert, in UTF-16 units.
        let end: Int
    }
    private var lastInsert: LastInsert?

    /// True when this text field belongs to a system prompt (password dialogs, the login
    /// window…). OneTongue then passes every key straight through and never calls back
    /// into the field, so it can never hold such a prompt up.
    private var isSystemPrompt = false
    /// The app this text field belongs to, for per-app rules.
    private var clientBundleID: String?
    /// True between activateServer and deactivateServer: this field has focus.
    private var isActive = false
    private static let systemPromptApps: Set<String> = [
        "com.apple.SecurityAgent",
        "com.apple.loginwindow",
        "com.apple.LocalAuthentication.UIAgent",
        "com.apple.CoreAuthUI",
        "com.apple.screensaver",
    ]

    /// Secure input is on while any password field has focus; keystrokes must not be touched.
    private var shouldStayOut: Bool {
        isSystemPrompt || IsSecureEventInputEnabled()
    }

    override init!(server: IMKServer!, delegate: Any!, client inputClient: Any!) {
        let (translator, commands, stream) = MainActor.assumeIsolated {
            let state = AppState.shared
            let translator = LiveTranslator(
                provider: state.provider,
                configuration: state.translatorConfiguration(for: nil),
                cache: state.cache,
                detector: NaturalLanguageDetector()
            )
            let (stream, continuation) = AsyncStream.makeStream(of: Command.self)
            return (translator, continuation, stream)
        }
        self.translator = translator
        self.commands = commands
        super.init(server: server, delegate: delegate, client: inputClient)

        tasks.append(Task { [translator] in
            for await command in stream {
                switch command {
                case .submit(let text): await translator.submit(text)
                case .reset: await translator.reset()
                case .configure(let provider, let configuration):
                    await translator.setProvider(provider)
                    await translator.setConfiguration(configuration)
                }
            }
        })
        tasks.append(Task { @MainActor [weak self, translator] in
            for await update in translator.updates {
                self?.apply(update)
            }
        })
        settingsObserver = NotificationCenter.default.addObserver(
            forName: AppState.didChange, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.settingsChanged() }
        }
    }

    deinit {
        commands.finish()
        tasks.forEach { $0.cancel() }
        if let settingsObserver { NotificationCenter.default.removeObserver(settingsObserver) }
    }

    // MARK: - IMKInputController

    override func recognizedEvents(_ sender: Any!) -> Int {
        Int(NSEvent.EventTypeMask.keyDown.rawValue)
    }

    override func handle(_ event: NSEvent!, client sender: Any!) -> Bool {
        guard let event, event.type == .keyDown else { return false }
        if shouldStayOut { return false }
        return MainActor.assumeIsolated { handleKeyDown(event) }
    }

    override func commitComposition(_ sender: Any!) {
        // Called when focus moves elsewhere. Never wait here: use what we have.
        MainActor.assumeIsolated {
            guard !buffer.isEmpty else { return }
            insert(freshTranslation ?? buffer, alternative: buffer)
        }
    }

    override func activateServer(_ sender: Any!) {
        super.activateServer(sender)
        let bundleID = (sender as? IMKTextInput)?.bundleIdentifier() ?? ""
        isSystemPrompt = Self.systemPromptApps.contains(bundleID)
        clientBundleID = bundleID
        if shouldStayOut { return }
        isActive = true
        MainActor.assumeIsolated {
            AppState.shared.setActiveApp(bundleID: bundleID)
            settingsChanged()
        }
    }

    override func deactivateServer(_ sender: Any!) {
        isActive = false
        MainActor.assumeIsolated {
            if !buffer.isEmpty { insert(freshTranslation ?? buffer, alternative: buffer) }
            PreviewPanel.shared.hide()
            appliedKeyboardLayout = nil
        }
        super.deactivateServer(sender)
    }

    override func menu() -> NSMenu! {
        // NSMenu isn't Sendable, so build it inside the main actor and hand it out after.
        nonisolated(unsafe) var menu: NSMenu?
        MainActor.assumeIsolated { menu = buildMenu() }
        return menu
    }

    // MARK: - Keys

    @MainActor
    private func handleKeyDown(_ event: NSEvent) -> Bool {
        // Typing in OneTongue's own settings window (e.g. an API key) must never be translated.
        if client()?.bundleIdentifier() == Bundle.main.bundleIdentifier { return false }

        if isCommitting {
            // A commit is waiting for its translation; hold on to what's typed meanwhile.
            if let characters = event.characters, characters.isTypedText,
               event.modifierFlags.isDisjoint(with: [.command, .control]) {
                typedDuringCommit += characters
            }
            return true
        }

        if Shortcut.current(.toggleTranslation).matches(event) {
            toggleTranslation()
            return true
        }
        if Shortcut.current(.swapLanguages).matches(event) {
            swapLanguages()
            return true
        }
        if Shortcut.current(.switchLastInsert).matches(event) {
            switchLastInsert()
            return true
        }
        // Any other key means the person moved on; the last insert can't be switched safely.
        lastInsert = nil
        guard AppState.shared.isTranslating(in: clientBundleID) else { return false }

        let modifiers = event.modifierFlags.intersection([.command, .control])
        if !modifiers.isEmpty {
            // Shortcuts such as ⌘S or ⌘A: finish the sentence first, then let the app have the key.
            if !buffer.isEmpty { commitTranslation() }
            return false
        }

        switch event.keyCode {
        case KeyCode.return, KeyCode.keypadEnter, KeyCode.tab:
            guard !buffer.isEmpty else { return false }
            if let alternatives {
                insert(alternatives[selectedAlternative], alternative: buffer)
            } else {
                commitTranslation()
            }
            return true
        case KeyCode.escape:
            guard !buffer.isEmpty else { return false }
            if alternatives != nil || isLoadingAlternatives {
                closeAlternatives()  // back to the usual translation; nothing is inserted
            } else {
                insert(buffer, alternative: freshTranslation)
            }
            return true
        case KeyCode.downArrow:
            guard !buffer.isEmpty else { return false }
            if let alternatives {
                selectedAlternative = min(selectedAlternative + 1, alternatives.count - 1)
                render()
            } else if !isLoadingAlternatives {
                loadAlternatives()
            }
            return true
        case KeyCode.upArrow where alternatives != nil:
            selectedAlternative = max(selectedAlternative - 1, 0)
            render()
            return true
        case KeyCode.delete:
            guard !buffer.isEmpty else { return false }
            buffer.removeLast()
            bufferChanged()
            return true
        default:
            break
        }

        guard let characters = event.characters else { return false }
        if characters.isEmpty {
            // A dead key (e.g. ⌥E for an accent) is waiting for the next key.
            return !buffer.isEmpty
        }
        guard characters.isTypedText else {
            // Arrows, Page Up, function keys: commit, then let the app move the cursor.
            if !buffer.isEmpty { commitTranslation() }
            return false
        }
        buffer += characters
        bufferChanged()
        return true
    }

    // MARK: - Composition

    @MainActor
    private func bufferChanged() {
        freshTranslation = nil
        meaning = nil
        translatedPairLabel = nil
        alternatives = nil
        selectedAlternative = 0
        isLoadingAlternatives = false
        noAlternativesMessage = nil
        if buffer.isEmpty {
            previousTranslation = ""
            status = .idle
            commands.yield(.reset)
        } else {
            status = .translating
            commands.yield(.submit(buffer))
        }
        render()
    }

    @MainActor
    private func apply(_ update: LiveTranslator.Update) {
        // Ignore anything that isn't about what's on screen right now.
        guard !buffer.isEmpty, update.source == buffer, !isCommitting else { return }
        switch update.state {
        case .translating:
            status = .translating
        case .translated(let text):
            freshTranslation = text
            previousTranslation = text
            status = .translated
            translatedPairLabel = update.pair.map(Self.label(for:))
        case .meaning(let text):
            meaning = text
        case .failed(let error):
            status = .failed(Self.message(for: error))
        }
        render()
    }

    /// Updates the inline marked text and the floating panel.
    @MainActor
    private func render() {
        guard let client = client() else { return }
        let noReplacement = NSRange(location: NSNotFound, length: NSNotFound)

        if buffer.isEmpty {
            client.setMarkedText("", selectionRange: NSRange(location: 0, length: 0), replacementRange: noReplacement)
            PreviewPanel.shared.hide()
            return
        }

        let chosen = alternatives.map { $0[selectedAlternative] }
        let inline = chosen ?? freshTranslation ?? (previousTranslation.isEmpty ? buffer : previousTranslation)
        let marked = NSAttributedString(string: inline, attributes: [
            .underlineStyle: NSUnderlineStyle.single.rawValue,
        ])
        client.setMarkedText(
            marked,
            selectionRange: NSRange(location: (inline as NSString).length, length: 0),
            replacementRange: noReplacement
        )
        PreviewPanel.shared.show(
            source: buffer,
            meaning: alternatives == nil && freshTranslation != nil ? meaning : nil,
            options: alternatives,
            selected: selectedAlternative,
            status: statusLine(),
            near: caretRect()
        )
    }

    @MainActor
    private func statusLine() -> String {
        let pair = translatedPairLabel ?? AppState.shared.pairLabel(for: clientBundleID)
        if isLoadingAlternatives { return "\(pair): finding other ways to say it…" }
        if alternatives != nil { return "↑↓ to choose, Return to insert, Esc to go back" }
        if let noAlternativesMessage { return noAlternativesMessage }
        let more = AppState.shared.engine.supportsAlternatives ? ", ↓ for more" : ""
        switch status {
        case .idle, .translated: return "\(pair): Return to insert\(more), Esc to keep original"
        case .translating: return "\(pair): translating…"
        case .failed(let message): return "\(pair): \(message)"
        }
    }

    private static func label(for pair: LanguagePair) -> String {
        "\((pair.source?.code ?? "auto").uppercased()) → \(pair.target.code.uppercased())"
    }

    /// Asks the engine for other ways to say it (after ↓).
    @MainActor
    private func loadAlternatives() {
        guard AppState.shared.engine.supportsAlternatives else {
            noAlternativesMessage = "Apple's engine offers one translation. Try DeepL or an AI engine for alternatives."
            render()
            return
        }
        isLoadingAlternatives = true
        render()
        let text = buffer
        let translator = self.translator
        Task { @MainActor [weak self] in
            let options = (try? await translator.alternatives(for: text, count: 3)) ?? []
            let current = try? await translator.translateNow(text)
            guard let self, self.buffer == text, self.isLoadingAlternatives else { return }
            self.isLoadingAlternatives = false
            if options.isEmpty || current == nil {
                self.noAlternativesMessage = "No other ways to say this. Keep typing, or press Return."
            } else {
                self.freshTranslation = current
                self.alternatives = [current!] + options
                self.selectedAlternative = 1
            }
            self.render()
        }
    }

    @MainActor
    private func closeAlternatives() {
        alternatives = nil
        selectedAlternative = 0
        isLoadingAlternatives = false
        render()
    }

    /// Inserts the translation of the buffer, waiting briefly if it isn't ready.
    @MainActor
    private func commitTranslation() {
        guard !buffer.isEmpty else { return }
        if let freshTranslation {
            insert(freshTranslation, alternative: buffer)
            return
        }

        isCommitting = true
        status = .translating
        render()

        let text = buffer
        let translator = self.translator
        Task { @MainActor [weak self] in
            let result = await Self.withTimeout(seconds: 3) {
                try await translator.translateNow(text)
            }
            guard let self else { return }
            self.isCommitting = false
            // Fall back to what was typed rather than losing it.
            self.insert(result ?? text, alternative: result == nil ? nil : text)
            if !self.typedDuringCommit.isEmpty {
                self.buffer = self.typedDuringCommit
                self.typedDuringCommit = ""
                self.bufferChanged()
            }
        }
    }

    /// Commits `text` into the document and clears the composition. `alternative` is the
    /// other version (original or translation) that ⌃⌥Z can switch to afterwards.
    @MainActor
    private func insert(_ text: String, alternative: String? = nil) {
        let client = client()
        client?.insertText(text, replacementRange: NSRange(location: NSNotFound, length: NSNotFound))
        if let alternative, alternative != text, let end = client?.selectedRange().location, end != NSNotFound {
            lastInsert = LastInsert(inserted: text, alternative: alternative, end: end)
        } else {
            lastInsert = nil
        }
        buffer = ""
        freshTranslation = nil
        previousTranslation = ""
        meaning = nil
        status = .idle
        commands.yield(.reset)
        PreviewPanel.shared.hide()
    }

    @MainActor
    private func caretRect() -> NSRect {
        var rect = NSRect.zero
        _ = client()?.attributes(forCharacterIndex: 0, lineHeightRectangle: &rect)
        return rect
    }

    // MARK: - Settings and menu

    @MainActor
    private func toggleTranslation() {
        let state = AppState.shared
        if state.isTranslationEnabled, state.rule(for: clientBundleID)?.neverTranslate == true {
            let app = state.rule(for: clientBundleID)?.appName ?? "this app"
            PreviewPanel.shared.flash("Translation is turned off for \(app) in OneTongue Settings", near: caretRect())
            return
        }
        state.isTranslationEnabled.toggle()
        let message = state.isTranslationEnabled
            ? "Translation on: \(state.pairLabel(for: clientBundleID))"
            : "Translation off, typing normally"
        PreviewPanel.shared.flash(message, near: caretRect())
    }

    @MainActor
    private func swapLanguages() {
        let state = AppState.shared
        state.swapLanguages()
        PreviewPanel.shared.flash("Now translating \(state.pairLabel(for: clientBundleID))", near: caretRect())
    }

    /// Replaces the text just inserted with its other version (translation ⇄ original).
    /// Only when the cursor is still right after it, so nothing else gets overwritten.
    @MainActor
    private func switchLastInsert() {
        guard buffer.isEmpty, let last = lastInsert, let client = client() else {
            PreviewPanel.shared.flash("Nothing to switch. Use ⌃⌥Z right after inserting.", near: caretRect())
            return
        }
        let length = (last.inserted as NSString).length
        let selection = client.selectedRange()
        guard selection.location == last.end, selection.length == 0, last.end >= length else {
            lastInsert = nil
            PreviewPanel.shared.flash("Can't switch: the cursor has moved.", near: caretRect())
            return
        }
        let range = NSRange(location: last.end - length, length: length)
        if let existing = client.attributedSubstring(from: range)?.string, existing != last.inserted {
            lastInsert = nil
            PreviewPanel.shared.flash("Can't switch: the text has changed.", near: caretRect())
            return
        }
        client.insertText(last.alternative, replacementRange: range)
        let newEnd = range.location + (last.alternative as NSString).length
        lastInsert = LastInsert(inserted: last.alternative, alternative: last.inserted, end: newEnd)
        PreviewPanel.shared.flash("Switched. Press ⌃⌥Z to switch back", near: caretRect())
    }

    @MainActor
    private func settingsChanged() {
        let state = AppState.shared
        guard isActive, !shouldStayOut else { return }
        applyKeyboardLayout()
        if !state.isTranslating(in: clientBundleID) {
            if !buffer.isEmpty { commitTranslation() }
            return
        }
        let configuration = state.translatorConfiguration(for: clientBundleID)
        guard state.providerRevision != configuredRevision || configuration != configuredConfiguration else { return }
        configuredRevision = state.providerRevision
        configuredConfiguration = configuration
        // Queued with the keystrokes, so it can't overtake (or be overtaken by) a submit.
        commands.yield(.configure(state.provider, configuration))
        if !buffer.isEmpty, !isCommitting {
            freshTranslation = nil
            previousTranslation = ""
            bufferChanged()
        }
    }

    /// Types through a keyboard layout for the source language (e.g. Armenian).
    @MainActor
    private func applyKeyboardLayout() {
        guard isActive, !shouldStayOut, let layout = AppState.shared.effectiveKeyboardLayoutID(for: clientBundleID),
              layout != appliedKeyboardLayout,
              let client = client()
        else { return }
        client.overrideKeyboard(withKeyboardNamed: layout)
        appliedKeyboardLayout = layout
    }

    @MainActor
    private func buildMenu() -> NSMenu {
        let menu = NSMenu(title: "OneTongue")
        MenuBuilder.populate(menu, style: .inputMenu)
        return menu
    }

    /// InputMethodKit sends input-menu actions here, with a dictionary holding the chosen item.
    private static func menuItem(from sender: Any?) -> NSMenuItem? {
        if let item = sender as? NSMenuItem { return item }
        return (sender as? NSDictionary)?[kIMKCommandMenuItemName] as? NSMenuItem
    }

    @objc func toggleTranslation(_ sender: Any?) {
        MainActor.assumeIsolated { toggleTranslation() }
    }

    @objc func selectTargetLanguage(_ sender: Any?) {
        let item = Self.menuItem(from: sender)
        MainActor.assumeIsolated { MenuActions.shared.selectTargetLanguage(item) }
    }

    @objc func openSettings(_ sender: Any?) {
        MainActor.assumeIsolated { MenuActions.shared.openSettings(nil) }
    }

    @objc func swapLanguages(_ sender: Any?) {
        MainActor.assumeIsolated { swapLanguages() }
    }

    @objc func openProjectPage(_ sender: Any?) {
        MainActor.assumeIsolated { MenuActions.shared.openProjectPage(nil) }
    }

    // MARK: - Helpers

    private static func message(for error: TranslationError) -> String {
        switch error {
        case .notReady(let message): return message
        case .unsupportedPair: return "This engine can't translate this language pair. Choose another engine in Settings."
        case .providerFailure(let message): return "Translation failed: \(message)"
        }
    }

    /// Runs `operation`, giving up after `seconds`. Returns nil on timeout or error.
    private static func withTimeout(
        seconds: Double,
        _ operation: @escaping @Sendable () async throws -> String
    ) async -> String? {
        await withTaskGroup(of: String?.self) { group in
            group.addTask { try? await operation() }
            group.addTask {
                try? await Task.sleep(for: .seconds(seconds))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }
}
