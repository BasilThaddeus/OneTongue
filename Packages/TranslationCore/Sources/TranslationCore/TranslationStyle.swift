/// How the translation should sound: natural, casual, formal, or something fun.
///
/// AI engines follow `instruction`. DeepL only understands `formality`.
/// Apple's on-device engine ignores styles.
public struct TranslationStyle: Hashable, Sendable, Codable, Identifiable {
    public enum Formality: String, Hashable, Sendable, Codable {
        case less, more
    }

    public let id: String
    public let name: String
    /// Extra instruction for AI engines; nil means a plain, natural translation.
    public let instruction: String?
    public let formality: Formality?

    public init(id: String, name: String, instruction: String?, formality: Formality? = nil) {
        self.id = id
        self.name = name
        self.instruction = instruction
        self.formality = formality
    }

    /// Whether only AI engines can do this style.
    public var needsAI: Bool { instruction != nil && formality == nil }

    public static let natural = TranslationStyle(id: "natural", name: "Natural", instruction: nil)
    public static let casual = TranslationStyle(
        id: "casual", name: "Casual",
        instruction: "Use a relaxed, friendly tone, like a message to a friend.",
        formality: .less
    )
    public static let formal = TranslationStyle(
        id: "formal", name: "Formal",
        instruction: "Use a polite, formal tone suitable for work or official messages.",
        formality: .more
    )
    public static let pirate = TranslationStyle(
        id: "pirate", name: "Pirate 🏴‍☠️",
        instruction: "Write it the way a swashbuckling pirate would say it (arr, matey, ye), keeping the meaning clear."
    )
    public static let shakespeare = TranslationStyle(
        id: "shakespeare", name: "Shakespearean 🎭",
        instruction: "Write it in the style of Shakespeare's plays (thee, thou, doth), keeping the meaning clear."
    )
    public static let genZ = TranslationStyle(
        id: "genz", name: "Gen Z 💅",
        instruction: "Write it in playful Gen Z internet slang, keeping the meaning clear."
    )
    public static let cowboy = TranslationStyle(
        id: "cowboy", name: "Cowboy 🤠",
        instruction: "Write it the way an old Wild West cowboy would say it, keeping the meaning clear."
    )

    public static let presets: [TranslationStyle] = [.natural, .casual, .formal, .pirate, .shakespeare, .genZ, .cowboy]

    /// A style written by the person, e.g. "like a sports commentator".
    public static func custom(_ description: String) -> TranslationStyle {
        TranslationStyle(id: "custom", name: "Custom", instruction: "Style: \(description)")
    }
}
