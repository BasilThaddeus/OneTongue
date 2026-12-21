import XCTest
@testable import TranslationCore

private let spanish = LanguagePair(source: .english, target: Language("es"))

final class WhitespaceTests: XCTestCase {
    func testKeepsSurroundingWhitespace() async throws {
        let result = try await Whitespace.preserving("  hello there ") { core in
            XCTAssertEqual(core, "hello there")
            return " hola "  // engines sometimes add their own padding
        }
        XCTAssertEqual(result, "  hola ")
    }

    func testWhitespaceOnlyIsUnchanged() async throws {
        let result = try await Whitespace.preserving("   ") { _ in
            XCTFail("should not translate whitespace")
            return ""
        }
        XCTAssertEqual(result, "   ")
    }
}

final class TranslationCacheTests: XCTestCase {
    func testEvictsLeastRecentlyUsed() async {
        let cache = TranslationCache(capacity: 2)
        await cache.insert("A", for: "a", pair: spanish)
        await cache.insert("B", for: "b", pair: spanish)
        _ = await cache.value(for: "a", pair: spanish)  // "a" is now newest
        await cache.insert("C", for: "c", pair: spanish)

        let a = await cache.value(for: "a", pair: spanish)
        let b = await cache.value(for: "b", pair: spanish)
        let c = await cache.value(for: "c", pair: spanish)
        XCTAssertEqual(a, "A")
        XCTAssertNil(b)
        XCTAssertEqual(c, "C")
    }

    func testKeysIncludeLanguagePair() async {
        let cache = TranslationCache()
        await cache.insert("hola", for: "hi", pair: spanish)
        let french = await cache.value(for: "hi", pair: LanguagePair(source: .english, target: Language("fr")))
        XCTAssertNil(french)
    }
}

final class LiveTranslatorTests: XCTestCase {
    /// Collects updates until one is a finished translation or failure.
    private func nextResult(from translator: LiveTranslator, timeout: TimeInterval = 2) async throws -> LiveTranslator.Update {
        try await withThrowingTaskGroup(of: LiveTranslator.Update?.self) { group in
            group.addTask {
                for await update in translator.updates {
                    switch update.state {
                    case .translating, .meaning: continue
                    case .translated, .failed: return update
                    }
                }
                return nil
            }
            group.addTask {
                try await Task.sleep(for: .seconds(timeout))
                return nil
            }
            let first = try await group.next() ?? nil
            group.cancelAll()
            return try XCTUnwrap(first, "timed out waiting for a translation")
        }
    }

    func testTranslatesWholeBufferAfterPause() async throws {
        let provider = MockTranslationProvider()
        let translator = LiveTranslator(
            provider: provider,
            configuration: .init(pair: spanish, debounce: .milliseconds(50))
        )
        for text in ["I", "I s", "I saw", "I saw her", "I saw her duck"] {
            await translator.submit(text)
        }
        let result = try await nextResult(from: translator)
        XCTAssertEqual(result.source, "I saw her duck")
        XCTAssertEqual(result.state, .translated("[es] I saw her duck"))
        XCTAssertEqual(provider.callCount, 1, "debounce should collapse rapid keystrokes into one request")
    }

    func testDropsStaleResults() async throws {
        let provider = MockTranslationProvider(delay: .milliseconds(150))
        let translator = LiveTranslator(provider: provider, configuration: .init(pair: spanish, debounce: .zero))
        await translator.submit("slow")
        try await Task.sleep(for: .milliseconds(20))  // first request is now in flight
        await translator.submit("slow typing")
        let result = try await nextResult(from: translator)
        XCTAssertEqual(result.source, "slow typing")
    }

    func testKeepsTrailingSpaceWhileTyping() async throws {
        let translator = LiveTranslator(
            provider: MockTranslationProvider(),
            configuration: .init(pair: spanish, debounce: .zero)
        )
        await translator.submit("hello ")
        let result = try await nextResult(from: translator)
        XCTAssertEqual(result.state, .translated("[es] hello "))
    }

    func testReportsFailures() async throws {
        let provider = MockTranslationProvider { _, pair in throw TranslationError.unsupportedPair(pair) }
        let translator = LiveTranslator(provider: provider, configuration: .init(pair: spanish, debounce: .zero))
        await translator.submit("hello")
        let result = try await nextResult(from: translator)
        XCTAssertEqual(result.state, .failed(.unsupportedPair(spanish)))
    }

    func testTranslateNowReusesFinishedResult() async throws {
        let provider = MockTranslationProvider()
        let translator = LiveTranslator(provider: provider, configuration: .init(pair: spanish, debounce: .zero))
        await translator.submit("good morning")
        _ = try await nextResult(from: translator)
        let committed = try await translator.translateNow("good morning")
        XCTAssertEqual(committed, "[es] good morning")
        XCTAssertEqual(provider.callCount, 1)
    }

    func testTranslateNowSkipsDebounce() async throws {
        let translator = LiveTranslator(
            provider: MockTranslationProvider(),
            configuration: .init(pair: spanish, debounce: .seconds(10))
        )
        await translator.submit("quick")
        let committed = try await translator.translateNow("quick")
        XCTAssertEqual(committed, "[es] quick")
    }
}

final class SentencesTests: XCTestCase {
    func testSplitsFinishedSentences() {
        let parts = Sentences.split("Hello there. How are you? I'm fine")
        XCTAssertEqual(parts.finished, ["Hello there. ", "How are you? "])
        XCTAssertEqual(parts.current, "I'm fine")
    }

    func testLowercaseNextWordContinuesSentence() {
        XCTAssertEqual(Sentences.split("Use e.g. this one. Next").finished, ["Use e.g. this one. "])
    }

    func testWaitsForSpaceAfterPeriod() {
        XCTAssertEqual(Sentences.split("It costs 3.5").finished, [])
        XCTAssertEqual(Sentences.split("Wait...").current, "Wait...")
    }

    func testKeepsClosingQuotesAndLineBreaks() {
        let parts = Sentences.split("\"Hi!\" she said.\nNext line")
        XCTAssertEqual(parts.finished, ["\"Hi!\" she said.\n"])
        XCTAssertEqual(parts.current, "Next line")
    }

    func testOtherScripts() {
        XCTAssertEqual(Sentences.split("Բարև։ Ինչպես ես").finished, ["Բարև։ "])
        XCTAssertEqual(Sentences.split("你好。 再见").finished, ["你好。 "])
    }

    func testJoiningGivesBackOriginal() {
        let text = "One. Two!  Three?\n\nFour"
        let parts = Sentences.split(text)
        XCTAssertEqual(parts.finished.joined() + parts.current, text)
    }
}

final class SentenceCachingTests: XCTestCase {
    func testOnlyNewSentenceIsSent() async throws {
        let provider = MockTranslationProvider()
        let translator = LiveTranslator(
            provider: provider,
            configuration: .init(pair: LanguagePair(source: .english, target: Language("es")), debounce: .zero)
        )
        let first = try await translator.translateNow("Hello there. How")
        XCTAssertEqual(first, "[es] Hello there. [es] How")
        XCTAssertEqual(provider.callCount, 2)

        let second = try await translator.translateNow("Hello there. How are you")
        XCTAssertEqual(second, "[es] Hello there. [es] How are you")
        XCTAssertEqual(provider.callCount, 3, "the finished first sentence should come from the cache")
    }

    func testWholeTextModeSendsEverything() async throws {
        let provider = MockTranslationProvider()
        let translator = LiveTranslator(
            provider: provider,
            configuration: .init(pair: LanguagePair(source: .english, target: Language("es")), debounce: .zero, translatesBySentence: false)
        )
        let result = try await translator.translateNow("Hello there. How")
        XCTAssertEqual(result, "[es] Hello there. How")
        XCTAssertEqual(provider.callCount, 1)
    }
}


final class BackTranslationTests: XCTestCase {
    func testMeaningFollowsTranslation() async throws {
        let translator = LiveTranslator(
            provider: MockTranslationProvider(),
            configuration: .init(pair: LanguagePair(source: .english, target: Language("es")), debounce: .zero, backTranslates: true)
        )
        await translator.submit("Hello")
        var states: [LiveTranslator.Update.State] = []
        for await update in translator.updates {
            states.append(update.state)
            if case .meaning = update.state { break }
        }
        XCTAssertEqual(states, [.translating, .translated("[es] Hello"), .meaning("[en] [es] Hello")])
    }

    func testNoMeaningWhenRewritingWithinOneLanguage() {
        XCTAssertNil(LiveTranslator.reverse(of: LanguagePair(source: .english, target: .english, style: .pirate)))
        XCTAssertNil(LiveTranslator.reverse(of: LanguagePair(source: nil, target: Language("es"))))
        XCTAssertEqual(
            LiveTranslator.reverse(of: LanguagePair(source: .english, target: Language("hy"), style: .formal)),
            LanguagePair(source: Language("hy"), target: .english)
        )
    }
}
