/// Splits typed text into sentences so finished ones can be translated once and cached,
/// while only the sentence still being typed is sent again.
public enum Sentences {
    /// Characters that can end a sentence, across scripts:
    /// Latin, ellipsis, CJK, Arabic, Armenian (։), Devanagari (। ॥), Ethiopic (።).
    static let terminators: Set<Character> = [".", "!", "?", "…", "。", "！", "？", "؟", "۔", "։", "।", "॥", "።"]
    /// Closing marks that stay with the sentence before them: `"Hi!" she said` keeps `"` with `Hi!`.
    static let closers: Set<Character> = ["\"", "'", "”", "’", "»", ")", "]", "}", "」", "』"]

    /// Returns the finished sentences (each with the whitespace after it) and the sentence
    /// still being typed. Joining `finished` and `current` gives back the original text.
    ///
    /// A sentence counts as finished only once whitespace follows its end mark, so "3.5",
    /// "e.g" or an ellipsis being typed are not split early, and not when the next word
    /// starts with a lowercase letter. A line break also ends one.
    public static func split(_ text: String) -> (finished: [String], current: String) {
        var finished: [String] = []
        var start = text.startIndex
        var index = text.startIndex

        while index < text.endIndex {
            let character = text[index]
            if character.isNewline {
                // Keep the line break (and any following blank space) with the sentence.
                var end = text.index(after: index)
                while end < text.endIndex, text[end].isWhitespace { end = text.index(after: end) }
                finished.append(String(text[start..<end]))
                start = end
                index = end
                continue
            }
            if terminators.contains(character) {
                var end = text.index(after: index)
                while end < text.endIndex, terminators.contains(text[end]) || closers.contains(text[end]) {
                    end = text.index(after: end)
                }
                if end < text.endIndex, text[end].isWhitespace {
                    var next = end
                    while next < text.endIndex, text[next].isWhitespace { next = text.index(after: next) }
                    // A lowercase word after the mark means the sentence goes on:
                    // `"Hi!" she said`, `e.g. this`, `approx. five`.
                    if next < text.endIndex, text[next].isLowercase {
                        index = next
                        continue
                    }
                    finished.append(String(text[start..<next]))
                    start = next
                    index = next
                    continue
                }
                index = end
                continue
            }
            index = text.index(after: index)
        }
        return (finished, String(text[start...]))
    }
}
