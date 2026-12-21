import Foundation

/// A term to keep as it is (names, brands) or to always translate one particular way.
public struct GlossaryEntry: Hashable, Sendable, Codable, Identifiable {
    public var id: UUID
    /// The word or phrase as you type it, e.g. "OneTongue" or "bank".
    public var term: String
    /// What it must become. Empty means "keep the term exactly as it is".
    public var translation: String
    /// The target language this entry is for, or nil for every language.
    public var language: String?

    public init(id: UUID = UUID(), term: String, translation: String = "", language: String? = nil) {
        self.id = id
        self.term = term
        self.translation = translation
        self.language = language
    }

    public var keepsTerm: Bool { translation.trimmingCharacters(in: .whitespaces).isEmpty }
}

extension LanguagePair {
    /// Glossary entries that apply when translating into this pair's target language.
    public var applicableGlossary: [GlossaryEntry] {
        glossary.filter { entry in
            !entry.term.trimmingCharacters(in: .whitespaces).isEmpty
                && (entry.language == nil || entry.language == target.code)
        }
    }
}

/// Marks glossary terms in text so an engine that understands XML tags (DeepL) leaves
/// them alone: `I use OneTongue` → `I use <x>OneTongue</x>` with `x` as an ignored tag.
/// Terms with a fixed translation are replaced by that translation inside the tag.
public enum GlossaryMarkup {
    public static let tag = "x"

    /// Returns the marked-up text (XML-escaped) and whether any term was found.
    public static func protect(_ text: String, with entries: [GlossaryEntry]) -> (text: String, changed: Bool) {
        let terms = entries
            .map { ($0.term.trimmingCharacters(in: .whitespaces), $0) }
            .filter { !$0.0.isEmpty }
            .sorted { $0.0.count > $1.0.count }  // longest first, so "New York" beats "York"
        guard !terms.isEmpty else { return (escape(text), false) }

        let alternatives = terms.map { NSRegularExpression.escapedPattern(for: $0.0) }.joined(separator: "|")
        guard let regex = try? NSRegularExpression(pattern: "(?<![\\p{L}\\p{N}])(?:\(alternatives))(?![\\p{L}\\p{N}])", options: [.caseInsensitive]) else {
            return (escape(text), false)
        }

        var result = ""
        var last = text.startIndex
        var changed = false
        let nsText = text as NSString
        for match in regex.matches(in: text, range: NSRange(location: 0, length: nsText.length)) {
            guard let range = Range(match.range, in: text) else { continue }
            let found = String(text[range])
            guard let entry = terms.first(where: { $0.0.caseInsensitiveCompare(found) == .orderedSame })?.1 else { continue }
            result += escape(String(text[last..<range.lowerBound]))
            let replacement = entry.keepsTerm ? found : entry.translation
            result += "<\(tag)>\(escape(replacement))</\(tag)>"
            last = range.upperBound
            changed = true
        }
        result += escape(String(text[last...]))
        return (result, changed)
    }

    /// Removes the marks and XML escaping from a translated result.
    public static func restore(_ text: String) -> String {
        unescape(text.replacingOccurrences(of: "<\(tag)>", with: "").replacingOccurrences(of: "</\(tag)>", with: ""))
    }

    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    static func unescape(_ text: String) -> String {
        text.replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&amp;", with: "&")
    }
}
