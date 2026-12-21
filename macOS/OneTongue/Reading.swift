import ApplicationServices
import Carbon
import Cocoa
import SwiftUI
import TranslationCore

// Translating what you receive: select text in any app, then press the shortcut
// (⌃⌥R by default) or choose Services → Translate with OneTongue. The translation
// appears in a small popover near the pointer.

/// Starts reading translations and shows the result.
@MainActor
final class ReadingController {
    static let shared = ReadingController()

    /// Reads the selected text in the frontmost app (needs Accessibility access) and translates it.
    func translateSelection() {
        guard SelectedText.isTrusted else {
            ReadingPanel.shared.show(.needsPermission)
            SelectedText.requestTrustOnce()
            return
        }
        Task {
            // Accessibility calls wait on the other app, so they never run on the main thread.
            var text = await Task.detached(priority: .userInitiated) { SelectedText.read() }.value
            if text == nil {
                // Chat apps and browsers often report the message box as focused, not the
                // message you selected. Copying the selection works almost everywhere.
                text = await SelectedText.readByCopying()
            }
            guard let text else {
                let shortcut = Shortcut.current(.translateSelection).displayString
                ReadingPanel.shared.show(.message("Select some text first, then press \(shortcut)."))
                return
            }
            translate(text)
        }
    }

    /// Translates `text` into your language and shows it. Also used by the Services menu.
    func translate(_ text: String) {
        let state = AppState.shared
        let pair = state.readingPair
        let provider = state.provider
        let label = state.readingLabel
        ReadingPanel.shared.show(.translating(original: text, label: label))

        Task {
            let result: Result<String, Error>
            do {
                let translation = try await Self.withTimeout(seconds: 20) {
                    try await Whitespace.preserving(text) { core in
                        try await provider.translate(core, pair: pair)
                    }
                }
                result = .success(translation)
            } catch {
                result = .failure(error)
            }
            switch result {
            case .success(let translation):
                ReadingPanel.shared.show(.translated(original: text, translation: translation, label: label))
            case .failure(let error):
                ReadingPanel.shared.show(.message(Self.message(for: error)))
            }
        }
    }

    private static func message(for error: Error) -> String {
        switch error as? TranslationError {
        case .notReady(let message), .providerFailure(let message): return message
        case .unsupportedPair: return "This engine can't translate this language. Choose another engine in Settings."
        case nil: return error is CancellationError ? "Translation took too long. Try again." : error.localizedDescription
        }
    }

    private static func withTimeout(
        seconds: Double,
        _ operation: @escaping @Sendable () async throws -> String
    ) async throws -> String {
        try await withThrowingTaskGroup(of: String.self) { group in
            group.addTask { try await operation() }
            group.addTask {
                try await Task.sleep(for: .seconds(seconds))
                throw CancellationError()
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { throw CancellationError() }
            return first
        }
    }
}

// MARK: - Selected text (Accessibility)

/// Reads the selected text of the focused element in whichever app is in front.
enum SelectedText {
    static var isTrusted: Bool { AXIsProcessTrusted() }

    @MainActor private static var hasAskedThisLaunch = false

    /// Shows macOS's prompt at most once per launch; after that, only OneTongue's own
    /// panel explains what to do, so people aren't nagged on every key press.
    @MainActor
    static func requestTrustOnce() {
        guard !hasAskedThisLaunch else { return }
        hasAskedThisLaunch = true
        requestTrust()
    }

    /// Shows macOS's prompt to allow OneTongue in Privacy & Security → Accessibility.
    static func requestTrust() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Copies the selection with ⌘C, reads it, and puts the clipboard back as it was.
    /// Used when the app doesn't report its selection through Accessibility.
    @MainActor
    static func readByCopying() async -> String? {
        // Wait until the shortcut's own keys (⌃⌥) are released, so the app sees a plain ⌘C.
        for _ in 0..<20 where !NSEvent.modifierFlags.intersection([.control, .option, .shift]).isEmpty {
            try? await Task.sleep(for: .milliseconds(25))
        }

        let pasteboard = NSPasteboard.general
        let saved = Clipboard.snapshot(pasteboard)
        let before = pasteboard.changeCount
        postCopy()

        for _ in 0..<12 where pasteboard.changeCount == before {
            try? await Task.sleep(for: .milliseconds(40))
        }
        guard pasteboard.changeCount != before else { return nil }  // nothing was selected

        let text = pasteboard.string(forType: .string)
        Clipboard.restore(saved, to: pasteboard)
        let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Sends ⌘C to the app in front.
    private static func postCopy() {
        let source = CGEventSource(stateID: .combinedSessionState)
        let keyC: CGKeyCode = 8  // kVK_ANSI_C
        for isDown in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: keyC, keyDown: isDown)
            event?.flags = .maskCommand
            event?.post(tap: .cghidEventTap)
        }
    }

    /// The selected text, or nil when nothing is selected or the app doesn't say.
    static func read() -> String? {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 1.0)
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID()
        else { return nil }
        let element = focused as! AXUIElement  // checked just above
        AXUIElementSetMessagingTimeout(element, 1.0)
        var selected: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextAttribute as CFString, &selected) == .success,
              let text = selected as? String
        else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

/// Saves and restores everything on the clipboard, so reading a selection by copying
/// leaves the person's clipboard untouched.
enum Clipboard {
    typealias Snapshot = [[NSPasteboard.PasteboardType: Data]]

    static func snapshot(_ pasteboard: NSPasteboard) -> Snapshot {
        (pasteboard.pasteboardItems ?? []).map { item in
            var contents: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                if let data = item.data(forType: type) { contents[type] = data }
            }
            return contents
        }
    }

    static func restore(_ snapshot: Snapshot, to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        guard !snapshot.isEmpty else { return }
        let items = snapshot.map { contents -> NSPasteboardItem in
            let item = NSPasteboardItem()
            for (type, data) in contents { item.setData(data, forType: type) }
            return item
        }
        pasteboard.writeObjects(items)
    }
}

// MARK: - Global shortcut

/// Registers the "translate selected text" shortcut system-wide, whatever the input source.
@MainActor
final class ReadingHotKey {
    static let shared = ReadingHotKey()

    private var hotKey: EventHotKeyRef?
    private var registered: Shortcut?
    private var observer: NSObjectProtocol?

    func start() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { ReadingController.shared.translateSelection() }
            }
            return noErr
        }, 1, &spec, nil, nil)
        register()
        observer = NotificationCenter.default.addObserver(forName: AppState.didChange, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { ReadingHotKey.shared.register() }
        }
    }

    /// (Re-)registers the current shortcut if it changed.
    private func register() {
        let shortcut = Shortcut.current(.translateSelection)
        guard shortcut != registered else { return }
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = nil

        var modifiers: UInt32 = 0
        let flags = shortcut.modifierFlags
        if flags.contains(.control) { modifiers |= UInt32(controlKey) }
        if flags.contains(.option) { modifiers |= UInt32(optionKey) }
        if flags.contains(.shift) { modifiers |= UInt32(shiftKey) }
        if flags.contains(.command) { modifiers |= UInt32(cmdKey) }

        let id = EventHotKeyID(signature: OSType(0x4F4E_5447), id: 1)  // "ONTG"
        let status = RegisterEventHotKey(UInt32(shortcut.keyCode), modifiers, id, GetApplicationEventTarget(), 0, &hotKey)
        registered = status == noErr ? shortcut : nil
        if status != noErr {
            NSLog("OneTongue: couldn't register the reading shortcut (%d); another app may use it", status)
        }
    }
}

// MARK: - Services menu

/// "Services → Translate with OneTongue": works in any app, with no permissions needed.
final class ServiceProvider: NSObject {
    @objc func translateSelection(
        _ pasteboard: NSPasteboard,
        userData: String?,
        error: AutoreleasingUnsafeMutablePointer<NSString?>
    ) {
        guard let text = pasteboard.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty
        else { return }
        MainActor.assumeIsolated { ReadingController.shared.translate(text) }
    }
}

// MARK: - Popover

/// A small floating panel near the pointer with the translation, a Copy button and a
/// Close button. It doesn't take focus from the app you're reading in, and a click
/// anywhere else closes it.
@MainActor
final class ReadingPanel {
    static let shared = ReadingPanel()

    enum Content: Equatable {
        case translating(original: String, label: String)
        case translated(original: String, translation: String, label: String)
        case message(String)
        case needsPermission
    }

    final class Model: ObservableObject {
        @Published var content: Content = .message("")
        @Published var copied = false
    }

    private let panel: NSPanel
    private let model = Model()
    private var outsideClickMonitor: Any?

    private init() {
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 380, height: 120),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let hosting = NSHostingController(rootView: ReadingView(model: model) { [weak self] in self?.close() })
        hosting.sizingOptions = [.preferredContentSize]
        panel.contentViewController = hosting
    }

    func show(_ content: Content) {
        let wasVisible = panel.isVisible
        model.content = content
        model.copied = false
        if !wasVisible {
            // Open just below and right of the pointer, kept on screen.
            let mouse = NSEvent.mouseLocation
            let size = panel.frame.size
            var origin = NSPoint(x: mouse.x + 8, y: mouse.y - size.height - 12)
            if let visible = (NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main)?.visibleFrame {
                origin.x = min(max(origin.x, visible.minX + 8), visible.maxX - 400)
                origin.y = max(origin.y, visible.minY + 8)
            }
            panel.setFrameTopLeftPoint(NSPoint(x: origin.x, y: origin.y + size.height))
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.15
                panel.animator().alphaValue = 1
            }
        }
        if outsideClickMonitor == nil {
            outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { _ in
                MainActor.assumeIsolated { ReadingPanel.shared.close() }
            }
        }
    }

    func close() {
        if let outsideClickMonitor { NSEvent.removeMonitor(outsideClickMonitor) }
        outsideClickMonitor = nil
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            panel.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.outsideClickMonitor == nil else { return }
                self.panel.orderOut(nil)
            }
        }
    }
}

private struct ReadingView: View {
    @ObservedObject var model: ReadingPanel.Model
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch model.content {
            case .translating(let original, let label):
                header(label)
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Translating…").foregroundStyle(.secondary)
                }
                originalText(original)

            case .translated(let original, let translation, let label):
                header(label)
                ScrollView {
                    Text(translation)
                        .font(.system(size: 15))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 220)
                .fixedSize(horizontal: false, vertical: true)
                originalText(original)
                HStack {
                    Spacer()
                    Button(model.copied ? "Copied" : "Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(translation, forType: .string)
                        model.copied = true
                    }
                    Button("Close", action: close)
                        .keyboardShortcut(.cancelAction)
                }
                .controlSize(.small)

            case .message(let text):
                Text(text).fixedSize(horizontal: false, vertical: true)
                closeRow

            case .needsPermission:
                Text("Allow OneTongue to read selected text")
                    .font(.headline)
                Text("Turn on OneTongue in System Settings → Privacy & Security → Accessibility, then try again. If it's already on, remove it with the minus button and add it again: each new build needs fresh permission. Or right-click selected text and choose Services → Translate with OneTongue, which needs no permission.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    Button("Open Settings") { SelectedText.openAccessibilitySettings(); close() }
                    Button("Close", action: close)
                }
                .controlSize(.small)
            }
        }
        .padding(14)
        .frame(width: 380, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.separator, lineWidth: 0.5))
    }

    private func header(_ label: String) -> some View {
        HStack(spacing: 6) {
            Image(nsImage: NSImage(named: "MenuBarIcon") ?? NSImage())
                .resizable()
                .frame(width: 12, height: 12)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func originalText(_ original: String) -> some View {
        Text(original)
            .font(.caption)
            .foregroundStyle(.tertiary)
            .lineLimit(2)
            .truncationMode(.tail)
    }

    private var closeRow: some View {
        HStack {
            Spacer()
            Button("Close", action: close).controlSize(.small)
        }
    }
}
