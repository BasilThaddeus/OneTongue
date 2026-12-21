import Cocoa
import InputMethodKit
import TranslationCore

/// One instance per text field (client) using the OneTongue input source.
///
/// While translation is on, typed English is kept in `buffer` and the live
/// translation is shown inline as marked (underlined, uncommitted) text.
/// The English shows in a small panel under the cursor.
///
/// Keys while composing:
///   Return / Enter / Tab  insert the translation
///   Esc                   insert the English as typed
///   Delete                remove the last typed character
///   ⌃⌥T                   turn translation on or off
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
        case configure(any TranslationProvider, LanguagePair)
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
    private var status: Status = .idle
    private var isCommitting = false
    private var typedDuringCommit = ""
    /// What the translator was last configured with, to skip unrelated setting changes.
    private var configuredRevision = -1
    private var configuredPair: LanguagePair?

    override init!(server: IMKServer!, delegate: Any!, client inputClient: Any!) {
        let (translator, commands, stream) = MainActor.assumeIsolated {
            let state = AppState.shared
            let translator = LiveTranslator(
                provider: state.provider,
                configuration: .init(pair: state.pair),
                cache: state.cache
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
                case .configure(let provider, let pair):
                    await translator.setProvider(provider)
                    await translator.setConfiguration(.init(pair: pair))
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
        return MainActor.assumeIsolated { handleKeyDown(event) }
    }

    override func commitComposition(_ sender: Any!) {
        // Called when focus moves elsewhere. Never wait here: use what we have.
        MainActor.assumeIsolated {
            guard !buffer.isEmpty else { return }
            insert(freshTranslation ?? buffer)
        }
    }

    override func activateServer(_ sender: Any!) {
        super.activateServer(sender)
        MainActor.assumeIsolated { settingsChanged() }
    }

    override func deactivateServer(_ sender: Any!) {
        MainActor.assumeIsolated {
            if !buffer.isEmpty { insert(freshTranslation ?? buffer) }
            PreviewPanel.shared.hide()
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

        if Shortcut.toggleTranslation.matches(event) {
            toggleTranslation()
            return true
        }
        guard AppState.shared.isTranslationEnabled else { return false }

        let modifiers = event.modifierFlags.intersection([.command, .control])
        if !modifiers.isEmpty {
            // Shortcuts such as ⌘S or ⌘A: finish the sentence first, then let the app have the key.
            if !buffer.isEmpty { commitTranslation() }
            return false
        }

        switch event.keyCode {
        case KeyCode.return, KeyCode.keypadEnter, KeyCode.tab:
            guard !buffer.isEmpty else { return false }
            commitTranslation()
            return true
        case KeyCode.escape:
            guard !buffer.isEmpty else { return false }
            insert(buffer)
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

        let inline = freshTranslation ?? (previousTranslation.isEmpty ? buffer : previousTranslation)
        let marked = NSAttributedString(string: inline, attributes: [
            .underlineStyle: NSUnderlineStyle.single.rawValue,
        ])
        client.setMarkedText(
            marked,
            selectionRange: NSRange(location: (inline as NSString).length, length: 0),
            replacementRange: noReplacement
        )
        PreviewPanel.shared.show(source: buffer, status: statusLine(), near: caretRect())
    }

    @MainActor
    private func statusLine() -> String {
        let pair = AppState.shared.pairLabel
        switch status {
        case .idle, .translated: return "\(pair): Return to insert, Esc to keep English"
        case .translating: return "\(pair): translating…"
        case .failed(let message): return "\(pair): \(message)"
        }
    }

    /// Inserts the translation of the buffer, waiting briefly if it isn't ready.
    @MainActor
    private func commitTranslation() {
        guard !buffer.isEmpty else { return }
        if let freshTranslation {
            insert(freshTranslation)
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
            // Fall back to the English rather than losing what was typed.
            self.insert(result ?? text)
            if !self.typedDuringCommit.isEmpty {
                self.buffer = self.typedDuringCommit
                self.typedDuringCommit = ""
                self.bufferChanged()
            }
        }
    }

    /// Commits `text` into the document and clears the composition.
    @MainActor
    private func insert(_ text: String) {
        client()?.insertText(text, replacementRange: NSRange(location: NSNotFound, length: NSNotFound))
        buffer = ""
        freshTranslation = nil
        previousTranslation = ""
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
        state.isTranslationEnabled.toggle()
        let message = state.isTranslationEnabled
            ? "Translation on: \(state.pairLabel)"
            : "Translation off, typing English"
        PreviewPanel.shared.flash(message, near: caretRect())
    }

    @MainActor
    private func settingsChanged() {
        let state = AppState.shared
        if !state.isTranslationEnabled {
            if !buffer.isEmpty { commitTranslation() }
            return
        }
        guard state.providerRevision != configuredRevision || state.pair != configuredPair else { return }
        configuredRevision = state.providerRevision
        configuredPair = state.pair
        // Queued with the keystrokes, so it can't overtake (or be overtaken by) a submit.
        commands.yield(.configure(state.provider, state.pair))
        if !buffer.isEmpty, !isCommitting {
            freshTranslation = nil
            previousTranslation = ""
            bufferChanged()
        }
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

    @objc func openProjectPage(_ sender: Any?) {
        MainActor.assumeIsolated { MenuActions.shared.openProjectPage(nil) }
    }

    // MARK: - Helpers

    private static func message(for error: TranslationError) -> String {
        switch error {
        case .notReady(let message): return message
        case .unsupportedPair(let pair): return "Can't translate \(pair) on this Mac."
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
