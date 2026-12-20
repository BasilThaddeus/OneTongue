/// A fake provider for tests and for developing the UI without a real engine.
///
/// By default it returns `"[es] hello"` for `"hello"` into Spanish, after an
/// optional delay. It counts calls so tests can check caching and cancellation.
public final class MockTranslationProvider: TranslationProvider, @unchecked Sendable {
    public let id = "mock"
    public let displayName = "Mock (for development)"

    private let delay: Duration
    private let transform: @Sendable (String, LanguagePair) throws -> String
    private let lock = Lock()
    private var _callCount = 0

    public init(
        delay: Duration = .zero,
        transform: @escaping @Sendable (String, LanguagePair) throws -> String = { text, pair in
            "[\(pair.target.code)] \(text)"
        }
    ) {
        self.delay = delay
        self.transform = transform
    }

    public var callCount: Int { lock.withLock { _callCount } }

    public func translate(_ text: String, pair: LanguagePair) async throws -> String {
        lock.withLock { _callCount += 1 }
        if delay > .zero {
            try await Task.sleep(for: delay)
        }
        try Task.checkCancellation()
        return try transform(text, pair)
    }
}
