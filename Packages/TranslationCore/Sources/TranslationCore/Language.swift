/// A language identified by its BCP-47 tag, such as `en`, `es`, `pt-BR` or `zh-Hans`.
public struct Language: Hashable, Sendable, Codable, CustomStringConvertible {
    public let code: String

    public init(_ code: String) {
        self.code = code
    }

    public var description: String { code }

    public static let english = Language("en")
}

/// What a translation should produce: the direction (a `nil` source means "detect
/// automatically") and the style. Source and target may be the same language when a
/// style is set, e.g. to rewrite English as pirate English.
public struct LanguagePair: Hashable, Sendable, Codable, CustomStringConvertible {
    public var source: Language?
    public var target: Language
    public var style: TranslationStyle
    /// Terms to keep or translate a fixed way (see `applicableGlossary`).
    public var glossary: [GlossaryEntry]

    public init(
        source: Language?,
        target: Language,
        style: TranslationStyle = .natural,
        glossary: [GlossaryEntry] = []
    ) {
        self.source = source
        self.target = target
        self.style = style
        self.glossary = glossary
    }

    /// True when the text stays in the same language and only the style changes.
    public var isRewrite: Bool { source == target }

    public var description: String { "\(source?.code ?? "auto") → \(target.code)" }
}
