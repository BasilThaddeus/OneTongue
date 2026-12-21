/// Anything that can turn text in one language into another.
///
/// Implementations must be safe to call concurrently and should honour task
/// cancellation (`Task.checkCancellation()`), because the live translator
/// cancels requests that a newer keystroke has made stale.
///
/// See `docs/adding-a-provider.md` for how to add a new one.
public protocol TranslationProvider: Sendable {
    /// A stable identifier, e.g. `apple`, `deepl`, `openai`. Used in settings.
    var id: String { get }

    /// A name to show to people, e.g. "Apple (on-device)".
    var displayName: String { get }

    /// Translates `text`. The text may be a partial sentence that is still being typed.
    func translate(_ text: String, pair: LanguagePair) async throws -> String

    /// Whether this pair can be translated right now.
    func availability(for pair: LanguagePair) async -> ProviderAvailability

    /// Other good ways to translate `text` (not including the usual translation).
    /// Engines that can't offer any return an empty list, which is the default.
    func alternatives(to text: String, pair: LanguagePair, count: Int) async throws -> [String]
}

extension TranslationProvider {
    public func availability(for pair: LanguagePair) async -> ProviderAvailability { .ready }

    public func alternatives(to text: String, pair: LanguagePair, count: Int) async throws -> [String] { [] }
}

public enum ProviderAvailability: Equatable, Sendable {
    /// Translation will work immediately.
    case ready
    /// Supported, but something must happen first (e.g. a language download). The message says what.
    case needsSetup(String)
    /// This provider can't translate this pair.
    case unsupported
}

public enum TranslationError: Error, Equatable, Sendable {
    case unsupportedPair(LanguagePair)
    case notReady(String)
    case providerFailure(String)
}
