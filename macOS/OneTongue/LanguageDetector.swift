import NaturalLanguage
import TranslationCore

/// Language detection with Apple's NaturalLanguage framework (on-device, no network).
struct NaturalLanguageDetector: LanguageDetecting {
    func likelihoods(of text: String, among candidates: [Language]) -> [Language: Double] {
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = candidates.map { NLLanguage(rawValue: $0.code) }
        recognizer.processString(text)
        let hypotheses = recognizer.languageHypotheses(withMaximum: max(candidates.count, 1))
        var result: [Language: Double] = [:]
        for candidate in candidates {
            result[candidate] = hypotheses[NLLanguage(rawValue: candidate.code)] ?? 0
        }
        return result
    }

    /// The most likely language of `text`, if it's long enough to tell.
    static func dominantLanguage(of text: String) -> Language? {
        guard text.unicodeScalars.filter({ CharacterSet.letters.contains($0) }).count >= 4,
              let language = NLLanguageRecognizer.dominantLanguage(for: text),
              language != .undetermined
        else { return nil }
        return Language(language.rawValue)
    }
}

extension Language {
    /// "pt-BR" → "pt", "zh-Hans" → "zh": for comparing languages regardless of region.
    var base: String { String(code.split(separator: "-").first ?? Substring(code)).lowercased() }
}
