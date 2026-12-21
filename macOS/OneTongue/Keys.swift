import Cocoa

/// Virtual key codes (from Carbon's Events.h) for the keys we treat specially.
enum KeyCode {
    static let `return`: UInt16 = 36
    static let tab: UInt16 = 48
    static let delete: UInt16 = 51
    static let escape: UInt16 = 53
    static let keypadEnter: UInt16 = 76
    static let t: UInt16 = 17
    static let s: UInt16 = 1
    static let z: UInt16 = 6
}

/// A key plus modifiers, e.g. ⌃⌥T.
struct Shortcut {
    let keyCode: UInt16
    let modifiers: NSEvent.ModifierFlags

    /// Turns live translation on and off. TODO: make this configurable in settings.
    static let toggleTranslation = Shortcut(keyCode: KeyCode.t, modifiers: [.control, .option])
    /// Swaps the source and target languages.
    static let swapLanguages = Shortcut(keyCode: KeyCode.s, modifiers: [.control, .option])
    /// Switches the text just inserted between translation and original.
    static let switchLastInsert = Shortcut(keyCode: KeyCode.z, modifiers: [.control, .option])

    private static let relevant: NSEvent.ModifierFlags = [.command, .control, .option, .shift]

    func matches(_ event: NSEvent) -> Bool {
        event.keyCode == keyCode && event.modifierFlags.intersection(Self.relevant) == modifiers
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
