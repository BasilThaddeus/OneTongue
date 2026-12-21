import Carbon
import TranslationCore

/// A keyboard layout enabled on this Mac, e.g. "Armenian – HM QWERTY".
struct KeyboardLayout: Hashable, Identifiable {
    let id: String          // e.g. com.apple.keylayout.Armenian-HMQWERTY
    let name: String
    let languages: [String] // BCP-47 codes the layout is for
}

/// An input method receives keystrokes through a keyboard layout. By default that's the
/// last English-style layout used, so to type Armenian, Russian, Greek… through OneTongue
/// we switch ("override") to a layout for the language being typed.
enum KeyboardLayouts {
    /// Keyboard layouts the person has enabled in System Settings.
    static func enabled() -> [KeyboardLayout] {
        let filter = [kTISPropertyInputSourceType as String: kTISTypeKeyboardLayout as String] as CFDictionary
        guard let sources = TISCreateInputSourceList(filter, false)?.takeRetainedValue() as? [TISInputSource] else {
            return []
        }
        return sources.compactMap { source in
            guard let id = string(source, kTISPropertyInputSourceID),
                  let name = string(source, kTISPropertyLocalizedName)
            else { return nil }
            return KeyboardLayout(id: id, name: name, languages: strings(source, kTISPropertyInputSourceLanguages))
        }
    }

    /// The best enabled layout for typing `language`, if there is one.
    static func best(for language: Language) -> KeyboardLayout? {
        let code = language.code.lowercased()
        let base = String(code.split(separator: "-").first ?? Substring(code))
        let layouts = enabled()
        return layouts.first { $0.languages.first?.lowercased() == code }
            ?? layouts.first { $0.languages.first?.lowercased().hasPrefix(base) == true }
            ?? layouts.first { $0.languages.contains { $0.lowercased() == code || $0.lowercased() == base } }
    }

    /// The English-style (ASCII-capable) layout macOS would use by default, e.g. U.S. or ABC.
    static func defaultASCII() -> String? {
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue() else {
            return nil
        }
        return string(source, kTISPropertyInputSourceID)
    }

    private static func string(_ source: TISInputSource, _ key: CFString) -> String? {
        guard let pointer = TISGetInputSourceProperty(source, key) else { return nil }
        return Unmanaged<CFString>.fromOpaque(pointer).takeUnretainedValue() as String
    }

    private static func strings(_ source: TISInputSource, _ key: CFString) -> [String] {
        guard let pointer = TISGetInputSourceProperty(source, key) else { return [] }
        return (Unmanaged<CFArray>.fromOpaque(pointer).takeUnretainedValue() as? [String]) ?? []
    }
}
