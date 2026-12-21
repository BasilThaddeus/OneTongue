import Foundation

/// The instructions given to LLM engines. Kept in one place so every engine behaves the same.
public enum TranslationPrompt {
    public static func system(for pair: LanguagePair) -> String {
        let target = pair.target.englishName
        let task: String
        if pair.isRewrite {
            task = "Rewrite the user's \(target) text in \(target), in the style described below."
        } else {
            let source = pair.source.map { "from \($0.englishName) " } ?? ""
            task = "Translate the user's text \(source)into \(target)."
        }
        var lines = [
            "You are a translation engine inside a keyboard. \(task)",
            "The text is being typed live and may stop mid-sentence: translate exactly what is there, "
                + "without finishing the sentence or adding anything.",
        ]
        if let instruction = pair.style.instruction {
            lines.append(instruction)
            lines.append("Keep names, numbers, URLs and emoji.")
        } else {
            lines.append("Keep the meaning, tone and formality. Keep names, numbers, URLs, emoji and punctuation.")
        }
        let glossary = pair.applicableGlossary
        if !glossary.isEmpty {
            lines.append("Follow this glossary exactly:")
            for entry in glossary {
                lines.append(entry.keepsTerm
                    ? "- Keep \"\(entry.term)\" exactly as it is."
                    : "- Translate \"\(entry.term)\" as \"\(entry.translation)\".")
            }
        }
        lines.append("Reply with the translation only: no quotes, notes, explanations or alternatives.")
        return lines.joined(separator: "\n")
    }
}

extension TranslationPrompt {
    /// Asks for several different translations, one per line.
    public static func alternatives(for pair: LanguagePair, count: Int) -> String {
        system(for: pair).replacingOccurrences(
            of: "Reply with the translation only: no quotes, notes, explanations or alternatives.",
            with: "Give \(count) different good translations, each worded differently. Put each on its own line, with no numbering, quotes, notes or explanations."
        )
    }

    /// Reads a list of translations from a reply, one per line, tolerating numbering,
    /// bullets and quotes that models sometimes add anyway.
    public static func parseAlternatives(_ reply: String) -> [String] {
        var seen = Set<String>()
        return reply
            .split(whereSeparator: \.isNewline)
            .map { line -> String in
                var text = line.trimmingCharacters(in: .whitespaces)
                if let range = text.range(of: #"^(\d+[.)]|[-*•])\s*"#, options: .regularExpression) {
                    text.removeSubrange(range)
                }
                let quotes = CharacterSet(charactersIn: "\"“”«»'")
                return text.trimmingCharacters(in: quotes.union(.whitespaces))
            }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }
}

extension Language {
    /// The language's name in English, e.g. "Spanish". Falls back to the code.
    public var englishName: String {
        Locale(identifier: "en_US").localizedString(forIdentifier: code) ?? code
    }

    /// Languages offered when the engine can translate almost anything (LLMs, DeepL).
    public static let common: [Language] = [
        "en", "ar", "bg", "bn", "cs", "da", "de", "el", "es", "et", "fa", "fi", "fr", "he", "hi",
        "hu", "hy", "id", "it", "ja", "ka", "ko", "lt", "lv", "ms", "nb", "nl", "pl", "pt",
        "ro", "ru", "sk", "sl", "sr", "sv", "sw", "th", "tl", "tr", "uk", "ur", "vi",
        "zh-Hans", "zh-Hant",
    ].map(Language.init)
}
