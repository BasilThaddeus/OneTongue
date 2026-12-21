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
        /// After each translation, translate it back into the source language so people
        /// can check what it says. Costs one more request per translation (cached).
        public var backTranslates: Bool
        /// Notice when the text is written in the target language and translate it the
        /// other way (needs a detector).
        public var detectsDirection: Bool

        public init(
            pair: LanguagePair,
            debounce: Duration = .milliseconds(200),
            translatesBySentence: Bool = true,
            backTranslates: Bool = false,
            detectsDirection: Bool = false
        ) {
            self.pair = pair
            self.debounce = debounce
            self.translatesBySentence = translatesBySentence
            self.backTranslates = backTranslates
            self.detectsDirection = detectsDirection
        }
    }

    public struct Update: Equatable, Sendable {
        public enum State: Equatable, Sendable {
            case translating
            case translated(String)
            /// The translation translated back into the source language: what it means.
            /// Arrives after `translated`, only when `backTranslates` is on.
            case meaning(String)
            case failed(TranslationError)
        }

        /// Increases with every `submit`; compare to know which is newest.
        public let revision: Int
        /// The text this update is about.
        public let source: String
        public let state: State
        /// The direction actually used, which differs from the configured one when the
        /// text was detected to be in the other language. Set on `translated`.
        public let pair: LanguagePair?

        init(revision: Int, source: String, state: State, pair: LanguagePair? = nil) {
            self.revision = revision
            self.source = source
            self.state = state
            self.pair = pair
        }
    }

    public nonisolated let updates: AsyncStream<Update>
    private let continuation: AsyncStream<Update>.Continuation

    public private(set) var configuration: Configuration
    private var provider: any TranslationProvider
    private let cache: TranslationCache
    private let detector: (any LanguageDetecting)?

    public private(set) var revision = 0
    private var pending: Task<Void, Never>?
    private var lastResult: (source: String, translation: String)?

    public init(
        provider: any TranslationProvider,
        configuration: Configuration,
        cache: TranslationCache = TranslationCache(),
        detector: (any LanguageDetecting)? = nil
    ) {
        self.provider = provider
        self.configuration = configuration
        self.cache = cache
        self.detector = detector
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
        return try await translation(of: text, pair: pair(for: text))
    }

    /// The direction to translate `text` in, after detection.
    public func pair(for text: String) -> LanguagePair {
        configuration.detectsDirection
            ? Direction.resolve(configuration.pair, for: text, detector: detector)
            : configuration.pair
    }

    /// Up to `count` other ways to translate `text`, after the current translation.
    /// Empty when the engine can't offer alternatives.
    public func alternatives(for text: String, count: Int = 3) async throws -> [String] {
        let pair = pair(for: text)
        let current = try await translateNow(text)
        let parts = Whitespace.split(text)
        guard !parts.core.isEmpty else { return [] }
        let found = try await provider.alternatives(to: String(parts.core), pair: pair, count: count)
        var seen: Set<String> = [Whitespace.split(current).core.lowercased()]
        var result: [String] = []
        for option in found {
            let core = String(Whitespace.split(option).core)
            guard !core.isEmpty, seen.insert(core.lowercased()).inserted else { continue }
            result.append(String(parts.leading) + core + String(parts.trailing))
        }
        return Array(result.prefix(count))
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
            let pair = pair(for: text)
            let result = try await translation(of: text, pair: pair)
            guard requested == revision, !Task.isCancelled else { return }
            lastResult = (text, result)
            continuation.yield(Update(revision: requested, source: text, state: .translated(result), pair: pair))

            if configuration.backTranslates, let reverse = Self.reverse(of: pair) {
                // A failed check isn't worth an error message: the translation itself worked.
                if let meaning = try? await translation(of: result, pair: reverse),
                   requested == revision, !Task.isCancelled {
                    continuation.yield(Update(revision: requested, source: text, state: .meaning(meaning)))
                }
            }
        } catch is CancellationError {
            return
        } catch {
            guard requested == revision, !Task.isCancelled else { return }
            let failure = (error as? TranslationError) ?? .providerFailure(String(describing: error))
            continuation.yield(Update(revision: requested, source: text, state: .failed(failure)))
        }
    }

    /// The direction for checking a translation: back into the source language, plainly.
    static func reverse(of pair: LanguagePair) -> LanguagePair? {
        guard let source = pair.source, source != pair.target else { return nil }
        return LanguagePair(source: pair.target, target: source)
    }

    private func translation(of text: String, pair: LanguagePair) async throws -> String {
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
