import Foundation

/// The instructions given to LLM engines. Kept in one place so every engine behaves the same.
public enum TranslationPrompt {
    public static func system(for pair: LanguagePair) -> String {
        let target = pair.target.englishName
        let source = pair.source.map { "from \($0.englishName) " } ?? ""
        return """
        You are a translation engine inside a keyboard. Translate the user's text \(source)into \(target).
        The text is being typed live and may stop mid-sentence: translate exactly what is there, \
        without finishing the sentence or adding anything.
        Keep the meaning, tone and formality. Keep names, numbers, URLs, emoji and punctuation.
        Reply with the translation only: no quotes, notes, explanations or alternatives.
        """
    }
}

extension Language {
    /// The language's name in English, e.g. "Spanish". Falls back to the code.
    public var englishName: String {
        Locale(identifier: "en_US").localizedString(forIdentifier: code) ?? code
    }

    /// Languages offered when the engine can translate almost anything (LLMs, DeepL).
    public static let common: [Language] = [
        "ar", "bg", "bn", "cs", "da", "de", "el", "es", "et", "fa", "fi", "fr", "he", "hi",
        "hu", "hy", "id", "it", "ja", "ka", "ko", "lt", "lv", "ms", "nb", "nl", "pl", "pt",
        "ro", "ru", "sk", "sl", "sr", "sv", "sw", "th", "tl", "tr", "uk", "ur", "vi",
        "zh-Hans", "zh-Hant",
    ].map(Language.init)
}
