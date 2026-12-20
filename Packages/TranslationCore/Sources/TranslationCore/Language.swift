/// A language identified by its BCP-47 tag, such as `en`, `es`, `pt-BR` or `zh-Hans`.
public struct Language: Hashable, Sendable, Codable, CustomStringConvertible {
    public let code: String

    public init(_ code: String) {
        self.code = code
    }

    public var description: String { code }

    public static let english = Language("en")
}

/// The direction of a translation. A `nil` source means "detect automatically".
public struct LanguagePair: Hashable, Sendable, Codable, CustomStringConvertible {
    public var source: Language?
    public var target: Language

    public init(source: Language?, target: Language) {
        self.source = source
        self.target = target
    }

    public var description: String { "\(source?.code ?? "auto") → \(target.code)" }
}
