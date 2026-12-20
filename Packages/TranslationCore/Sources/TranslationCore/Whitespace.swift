/// Translation engines usually trim surrounding spaces and newlines, but when
/// someone types "hello " the space matters: it is about to be followed by
/// another word. These helpers translate only the core text and put the
/// original leading and trailing whitespace back.
public enum Whitespace {
    public static func split(_ text: String) -> (leading: Substring, core: Substring, trailing: Substring) {
        guard let first = text.firstIndex(where: { !$0.isWhitespace }),
              let last = text.lastIndex(where: { !$0.isWhitespace })
        else {
            return (text[...], text[text.endIndex...], text[text.endIndex...])
        }
        return (text[..<first], text[first...last], text[text.index(after: last)...])
    }

    public static func preserving(
        _ text: String,
        _ translate: @Sendable (String) async throws -> String
    ) async throws -> String {
        let parts = split(text)
        guard !parts.core.isEmpty else { return text }
        let translated = try await translate(String(parts.core))
        let trimmed = String(split(translated).core)
        return String(parts.leading) + trimmed + String(parts.trailing)
    }
}
