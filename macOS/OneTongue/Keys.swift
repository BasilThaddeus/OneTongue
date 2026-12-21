import Cocoa

/// Virtual key codes (from Carbon's Events.h) for the keys we treat specially.
enum KeyCode {
    static let `return`: UInt16 = 36
    static let tab: UInt16 = 48
    static let space: UInt16 = 49
    static let delete: UInt16 = 51
    static let escape: UInt16 = 53
    static let keypadEnter: UInt16 = 76
    static let t: UInt16 = 17
    static let s: UInt16 = 1
    static let z: UInt16 = 6
    static let r: UInt16 = 15
    static let downArrow: UInt16 = 125
    static let upArrow: UInt16 = 126
}

/// A key plus modifiers, e.g. ⌃⌥T. People can change OneTongue's shortcuts in Settings.
struct Shortcut: Codable, Equatable {
    var keyCode: UInt16
    var modifiers: UInt
    /// What to show for the key, e.g. "T" or "Space".
    var key: String

    enum Action: String, CaseIterable, Identifiable {
        case toggleTranslation
        case swapLanguages
        case switchLastInsert
        case translateSelection

        var id: String { rawValue }

        var title: String {
            switch self {
            case .toggleTranslation: return "Turn translation on or off"
            case .swapLanguages: return "Swap languages"
            case .switchLastInsert: return "Switch last insert (translation ⇄ original)"
            case .translateSelection: return "Translate selected text"
            }
        }

        var defaultShortcut: Shortcut {
            switch self {
            case .toggleTranslation: return Shortcut(keyCode: KeyCode.t, modifiers: [.control, .option], key: "T")
            case .swapLanguages: return Shortcut(keyCode: KeyCode.s, modifiers: [.control, .option], key: "S")
            case .switchLastInsert: return Shortcut(keyCode: KeyCode.z, modifiers: [.control, .option], key: "Z")
            case .translateSelection: return Shortcut(keyCode: KeyCode.r, modifiers: [.control, .option], key: "R")
            }
        }
    }

    init(keyCode: UInt16, modifiers: NSEvent.ModifierFlags, key: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers.intersection(Self.relevant).rawValue
        self.key = key
    }

    private static let relevant: NSEvent.ModifierFlags = [.command, .control, .option, .shift]

    var modifierFlags: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifiers) }

    func matches(_ event: NSEvent) -> Bool {
        event.keyCode == keyCode && event.modifierFlags.intersection(Self.relevant) == modifierFlags
    }

    /// "⌃⌥T"
    var displayString: String {
        var text = ""
        if modifierFlags.contains(.control) { text += "⌃" }
        if modifierFlags.contains(.option) { text += "⌥" }
        if modifierFlags.contains(.shift) { text += "⇧" }
        if modifierFlags.contains(.command) { text += "⌘" }
        return text + key
    }

    /// For NSMenuItem.keyEquivalent: a single lowercase character, or empty.
    var menuKeyEquivalent: String {
        key.count == 1 ? key.lowercased() : ""
    }

    /// Builds a shortcut from a key press in the recorder; nil if it isn't usable.
    static func from(_ event: NSEvent) -> Shortcut? {
        let modifiers = event.modifierFlags.intersection(relevant)
        // Needs ⌃ or ⌥ so it can't collide with normal typing or most app shortcuts.
        guard modifiers.contains(.control) || modifiers.contains(.option) else { return nil }
        let key: String
        switch event.keyCode {
        case KeyCode.space: key = "Space"
        case KeyCode.return: key = "↩"
        case KeyCode.tab: key = "⇥"
        case KeyCode.delete, KeyCode.escape: return nil
        default:
            guard let characters = event.charactersIgnoringModifiers?.uppercased(),
                  characters.count == 1, characters.isTypedText
            else { return nil }
            key = characters
        }
        return Shortcut(keyCode: event.keyCode, modifiers: modifiers, key: key)
    }

    // MARK: - Saved shortcuts

    @MainActor private static var cache: [Action: Shortcut] = [:]

    @MainActor
    static func current(_ action: Action) -> Shortcut {
        if let cached = cache[action] { return cached }
        let saved = UserDefaults.standard.data(forKey: "shortcut.\(action.rawValue)")
            .flatMap { try? JSONDecoder().decode(Shortcut.self, from: $0) }
        let shortcut = saved ?? action.defaultShortcut
        cache[action] = shortcut
        return shortcut
    }

    /// Saves a shortcut; nil restores the default.
    @MainActor
    static func set(_ shortcut: Shortcut?, for action: Action) {
        let key = "shortcut.\(action.rawValue)"
        if let shortcut, shortcut != action.defaultShortcut, let data = try? JSONEncoder().encode(shortcut) {
            UserDefaults.standard.set(data, forKey: key)
        } else {
            UserDefaults.standard.removeObject(forKey: key)
        }
        cache[action] = nil
        NotificationCenter.default.post(name: AppState.didChange, object: nil)
    }

    /// The action that already uses `shortcut`, if any.
    @MainActor
    static func action(using shortcut: Shortcut) -> Action? {
        Action.allCases.first { current($0) == shortcut }
    }
}

extension String {
    /// True for text a person typed, false for arrows, function keys and control characters.
    var isTypedText: Bool {
        !isEmpty && unicodeScalars.allSatisfy { scalar in
            // AppKit reports arrows and function keys as private-use characters (U+F700…).
            !CharacterSet.controlCharacters.contains(scalar) && !(0xF700...0xF8FF).contains(scalar.value)
        }
    }
}
