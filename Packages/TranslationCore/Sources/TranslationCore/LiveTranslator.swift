/// Translates text that is still being typed.
///
/// Call `submit(_:)` with the *whole* current buffer after every keystroke.
/// The translator waits for a short pause (the debounce), then translates the
/// full text again rather than only the newest word. That is what lets the
/// translation "correct itself": a later word can change the meaning of an
/// earlier one, and the next result reflects that.
///
/// Results that arrive after a newer `submit` are dropped, so a slow response
/// can never overwrite a newer one. Observe results through `updates`.
public actor LiveTranslator {
    public struct Configuration: Equatable, Sendable {
        public var pair: LanguagePair
        /// How long typing must pause before a request is sent.
        public var debounce: Duration
        /// Translate finished sentences once and only re-send the one being typed.
        /// Uses far fewer requests; each sentence loses the context of the others.
        public var translatesBySentence: Bool

        public init(
            pair: LanguagePair,
            debounce: Duration = .milliseconds(200),
            translatesBySentence: Bool = true
        ) {
            self.pair = pair
            self.debounce = debounce
            self.translatesBySentence = translatesBySentence
        }
    }

    public struct Update: Equatable, Sendable {
        public enum State: Equatable, Sendable {
            case translating
            case translated(String)
            case failed(TranslationError)
        }

        /// Increases with every `submit`; compare to know which is newest.
        public let revision: Int
        /// The text this update is about.
        public let source: String
        public let state: State
    }

    public nonisolated let updates: AsyncStream<Update>
    private let continuation: AsyncStream<Update>.Continuation

    public private(set) var configuration: Configuration
    private var provider: any TranslationProvider
    private let cache: TranslationCache

    public private(set) var revision = 0
    private var pending: Task<Void, Never>?
    private var lastResult: (source: String, translation: String)?

    public init(
        provider: any TranslationProvider,
        configuration: Configuration,
        cache: TranslationCache = TranslationCache()
    ) {
        self.provider = provider
        self.configuration = configuration
        self.cache = cache
        (updates, continuation) = AsyncStream.makeStream(of: Update.self, bufferingPolicy: .bufferingNewest(32))
    }

    deinit {
        pending?.cancel()
        continuation.finish()
    }

    // MARK: - Typing

    /// Call with the full text after each change.
    public func submit(_ text: String) {
        revision += 1
        let current = revision
        pending?.cancel()

        if text.allSatisfy(\.isWhitespace) {
            pending = nil
            lastResult = (text, text)
            continuation.yield(Update(revision: current, source: text, state: .translated(text)))
            return
        }

        continuation.yield(Update(revision: current, source: text, state: .translating))
        let debounce = configuration.debounce
        pending = Task { [weak self] in
            if debounce > .zero {
                do { try await Task.sleep(for: debounce) } catch { return }
            }
            await self?.perform(text: text, revision: current)
        }
    }

    /// The translation of `text` if it has already been computed, without waiting.
    public func latestTranslation(for text: String) -> String? {
        guard let lastResult, lastResult.source == text else { return nil }
        return lastResult.translation
    }

    /// Translates `text` right away, skipping the debounce. Use when committing.
    public func translateNow(_ text: String) async throws -> String {
        if let ready = latestTranslation(for: text) { return ready }
        return try await translation(of: text)
    }

    /// Forgets the current text and drops any request in flight.
    public func reset() {
        revision += 1
        pending?.cancel()
        pending = nil
        lastResult = nil
    }

    // MARK: - Settings

    public func setConfiguration(_ configuration: Configuration) {
        guard configuration != self.configuration else { return }
        self.configuration = configuration
        reset()
    }

    public func setProvider(_ provider: any TranslationProvider) {
        self.provider = provider
        reset()
    }

    // MARK: - Private

    private func perform(text: String, revision requested: Int) async {
        guard requested == revision else { return }
        do {
            let result = try await translation(of: text)
            guard requested == revision, !Task.isCancelled else { return }
            lastResult = (text, result)
            continuation.yield(Update(revision: requested, source: text, state: .translated(result)))
        } catch is CancellationError {
            return
        } catch {
            guard requested == revision, !Task.isCancelled else { return }
            let failure = (error as? TranslationError) ?? .providerFailure(String(describing: error))
            continuation.yield(Update(revision: requested, source: text, state: .failed(failure)))
        }
    }

    private func translation(of text: String) async throws -> String {
        let pair = configuration.pair
        if let cached = await cache.value(for: text, pair: pair) {
            return cached
        }
        guard configuration.translatesBySentence else {
            return try await translateSegment(text, pair: pair)
        }
        // Finished sentences usually come from the cache; only the last one is new.
        let sentences = Sentences.split(text)
        var result = ""
        for sentence in sentences.finished {
            result += try await translateSegment(sentence, pair: pair)
        }
        if !sentences.current.isEmpty {
            result += try await translateSegment(sentences.current, pair: pair)
        }
        await cache.insert(result, for: text, pair: pair)
        return result
    }

    private func translateSegment(_ text: String, pair: LanguagePair) async throws -> String {
        if let cached = await cache.value(for: text, pair: pair) {
            return cached
        }
        let provider = self.provider
        let result = try await Whitespace.preserving(text) { core in
            try await provider.translate(core, pair: pair)
        }
        try Task.checkCancellation()
        await cache.insert(result, for: text, pair: pair)
        return result
    }
}
