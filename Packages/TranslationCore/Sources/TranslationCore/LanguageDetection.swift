import Foundation

/// Guesses which language a piece of text is in. The macOS app supplies one built on
/// Apple's NaturalLanguage framework; tests use a fake.
public protocol LanguageDetecting: Sendable {
    /// How likely (0 to 1) `text` is to be in each of `candidates`.
    func likelihoods(of text: String, among candidates: [Language]) -> [Language: Double]
}

/// Decides which way to translate typed text when people may write in either language.
public enum Direction {
    /// Below this many letters, detection is too unreliable: keep the chosen direction.
    public static let minimumLetters = 12
    /// How sure the detector must be before switching direction.
    public static let threshold = 0.75

    /// `pair`, or `pair` reversed when `text` is clearly in the target language
    /// (e.g. you set English → Spanish but typed in Spanish).
    public static func resolve(
        _ pair: LanguagePair,
        for text: String,
        detector: (any LanguageDetecting)?
    ) -> LanguagePair {
        guard let detector, let source = pair.source, source != pair.target else { return pair }
        let letters = text.unicodeScalars.filter { CharacterSet.letters.contains($0) }.count
        guard letters >= minimumLetters else { return pair }

        let scores = detector.likelihoods(of: text, among: [source, pair.target])
        let target = scores[pair.target] ?? 0
        guard target >= threshold, target > (scores[source] ?? 0) else { return pair }
        return LanguagePair(source: pair.target, target: source, style: pair.style, glossary: pair.glossary)
    }
}
