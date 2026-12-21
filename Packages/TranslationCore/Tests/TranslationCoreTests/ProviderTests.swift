import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import TranslationCore

/// Records the request and answers with a canned response.
private final class FakeHTTPClient: HTTPClient, @unchecked Sendable {
    private let status: Int
    private let body: String
    private(set) var lastRequest: URLRequest?

    init(status: Int = 200, body: String) {
        self.status = status
        self.body = body
    }

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        lastRequest = request
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        return (Data(body.utf8), response)
    }

    var lastJSON: [String: Any] {
        guard let body = lastRequest?.httpBody,
              let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any]
        else { return [:] }
        return object
    }
}

private let spanish = LanguagePair(source: .english, target: Language("es"))

final class OpenAICompatibleProviderTests: XCTestCase {
    func testBuildsChatCompletionRequest() async throws {
        let client = FakeHTTPClient(body: #"{"choices":[{"message":{"role":"assistant","content":"Hola"}}]}"#)
        let provider = OpenAICompatibleProvider(apiKey: "sk-test", model: "test-model", client: client)

        let result = try await provider.translate("Hello", pair: spanish)

        XCTAssertEqual(result, "Hola")
        let request = try XCTUnwrap(client.lastRequest)
        XCTAssertEqual(request.url?.absoluteString, "https://api.openai.com/v1/chat/completions")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer sk-test")
        XCTAssertEqual(client.lastJSON["model"] as? String, "test-model")
        let messages = try XCTUnwrap(client.lastJSON["messages"] as? [[String: String]])
        XCTAssertEqual(messages.last?["content"], "Hello")
        XCTAssertEqual(messages.first?["role"], "system")
    }

    func testLocalServerNeedsNoKey() async throws {
        let client = FakeHTTPClient(body: #"{"choices":[{"message":{"content":"Bonjour"}}]}"#)
        let provider = OpenAICompatibleProvider(
            baseURL: OpenAICompatibleProvider.ollamaBaseURL, apiKey: nil, model: "llama", client: client
        )
        _ = try await provider.translate("Hello", pair: spanish)
        XCTAssertNil(client.lastRequest?.value(forHTTPHeaderField: "Authorization"))
        XCTAssertEqual(client.lastRequest?.url?.absoluteString, "http://localhost:11434/v1/chat/completions")
    }

    func testRejectedKeyExplainsWhatToDo() async {
        let client = FakeHTTPClient(status: 401, body: #"{"error":{"message":"Incorrect API key"}}"#)
        let provider = OpenAICompatibleProvider(apiKey: "bad", model: "m", client: client)
        do {
            _ = try await provider.translate("Hello", pair: spanish)
            XCTFail("expected an error")
        } catch let error as TranslationError {
            guard case .notReady(let message) = error else { return XCTFail("wrong error: \(error)") }
            XCTAssertTrue(message.contains("API key"))
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }

    func testServerErrorMessageIsShown() async {
        let client = FakeHTTPClient(status: 400, body: #"{"error":{"message":"model not found"}}"#)
        let provider = OpenAICompatibleProvider(apiKey: "k", model: "nope", client: client)
        do {
            _ = try await provider.translate("Hello", pair: spanish)
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? TranslationError, .providerFailure("OpenAI: model not found"))
        }
    }
}

final class AnthropicProviderTests: XCTestCase {
    func testBuildsMessagesRequest() async throws {
        let client = FakeHTTPClient(body: #"{"content":[{"type":"text","text":"Hola"}]}"#)
        let provider = AnthropicProvider(apiKey: "key", model: "claude-test", client: client)

        let result = try await provider.translate("Hello", pair: spanish)

        XCTAssertEqual(result, "Hola")
        let request = try XCTUnwrap(client.lastRequest)
        XCTAssertEqual(request.url?.absoluteString, "https://api.anthropic.com/v1/messages")
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-api-key"), "key")
        XCTAssertNotNil(request.value(forHTTPHeaderField: "anthropic-version"))
        XCTAssertEqual(client.lastJSON["model"] as? String, "claude-test")
        XCTAssertNotNil(client.lastJSON["system"] as? String)
    }

    func testMissingKeyAsksForSetup() async {
        let provider = AnthropicProvider(apiKey: "", client: FakeHTTPClient(body: "{}"))
        let availability = await provider.availability(for: spanish)
        guard case .needsSetup = availability else { return XCTFail("expected needsSetup") }
    }
}

final class DeepLProviderTests: XCTestCase {
    func testFreeKeysUseFreeHost() {
        XCTAssertEqual(DeepLProvider(apiKey: "abc:fx").endpoint.host, "api-free.deepl.com")
        XCTAssertEqual(DeepLProvider(apiKey: "abc").endpoint.host, "api.deepl.com")
    }

    func testReadsUsage() async throws {
        let client = FakeHTTPClient(body: #"{"character_count":125000,"character_limit":500000}"#)
        let usage = try await DeepLProvider(apiKey: "key:fx", client: client).usage()
        XCTAssertEqual(usage, DeepLProvider.Usage(characterCount: 125_000, characterLimit: 500_000))
        XCTAssertEqual(usage.fraction, 0.25)
        XCTAssertEqual(client.lastRequest?.url?.absoluteString, "https://api-free.deepl.com/v2/usage")
        XCTAssertEqual(client.lastRequest?.value(forHTTPHeaderField: "Authorization"), "DeepL-Auth-Key key:fx")
    }

    func testLanguageCodes() {
        XCTAssertEqual(DeepLProvider.targetCode(for: Language("pt")), "PT-BR")
        XCTAssertEqual(DeepLProvider.targetCode(for: Language("zh-Hans")), "ZH-HANS")
        XCTAssertEqual(DeepLProvider.targetCode(for: Language("de")), "DE")
        XCTAssertEqual(DeepLProvider.sourceCode(for: Language("en")), "EN")
    }

    func testBuildsRequest() async throws {
        let client = FakeHTTPClient(body: #"{"translations":[{"detected_source_language":"EN","text":"Hola"}]}"#)
        let provider = DeepLProvider(apiKey: "key:fx", client: client)

        let result = try await provider.translate("Hello", pair: spanish)

        XCTAssertEqual(result, "Hola")
        XCTAssertEqual(client.lastRequest?.value(forHTTPHeaderField: "Authorization"), "DeepL-Auth-Key key:fx")
        XCTAssertEqual(client.lastJSON["target_lang"] as? String, "ES")
        XCTAssertEqual(client.lastJSON["source_lang"] as? String, "EN")
        XCTAssertEqual(client.lastJSON["text"] as? [String], ["Hello"])
    }
}

final class PromptTests: XCTestCase {
    func testPromptNamesTargetLanguage() {
        let prompt = TranslationPrompt.system(for: spanish)
        XCTAssertTrue(prompt.contains("Spanish") || prompt.contains("es"))
        XCTAssertTrue(prompt.contains("translation only"))
    }
}

final class StyleTests: XCTestCase {
    func testStyleInstructionReachesPrompt() {
        let pair = LanguagePair(source: .english, target: Language("es"), style: .pirate)
        XCTAssertTrue(TranslationPrompt.system(for: pair).contains("pirate"))
    }

    func testSameLanguageIsARewrite() {
        let pair = LanguagePair(source: .english, target: .english, style: .shakespeare)
        XCTAssertTrue(pair.isRewrite)
        XCTAssertTrue(TranslationPrompt.system(for: pair).contains("Rewrite"))
    }

    func testDeepLSendsFormality() async throws {
        let client = FakeHTTPClient(body: #"{"translations":[{"text":"Hola"}]}"#)
        let provider = DeepLProvider(apiKey: "k:fx", client: client)
        _ = try await provider.translate("Hi", pair: LanguagePair(source: .english, target: Language("de"), style: .formal))
        XCTAssertEqual(client.lastJSON["formality"] as? String, "prefer_more")
    }

    func testDeepLRefusesFunStyles() async {
        let provider = DeepLProvider(apiKey: "k:fx", client: FakeHTTPClient(body: "{}"))
        do {
            _ = try await provider.translate("Hi", pair: LanguagePair(source: .english, target: Language("de"), style: .pirate))
            XCTFail("expected an error")
        } catch {
            guard case .notReady = error as? TranslationError else { return XCTFail("wrong error \(error)") }
        }
    }

    func testCacheSeparatesStyles() async {
        let cache = TranslationCache()
        let plain = LanguagePair(source: .english, target: Language("es"))
        await cache.insert("Hola", for: "Hi", pair: plain)
        let pirate = await cache.value(for: "Hi", pair: LanguagePair(source: .english, target: Language("es"), style: .pirate))
        XCTAssertNil(pirate)
    }
}


final class GlossaryTests: XCTestCase {
    private let keepBrand = GlossaryEntry(term: "OneTongue")
    private let bank = GlossaryEntry(term: "bank", translation: "orilla", language: "es")

    func testMarksTermsAndEscapesText() {
        let result = GlossaryMarkup.protect("I love onetongue & <tags>", with: [keepBrand])
        XCTAssertTrue(result.changed)
        XCTAssertEqual(result.text, "I love <x>onetongue</x> &amp; &lt;tags&gt;")
        XCTAssertEqual(GlossaryMarkup.restore("Me encanta <x>onetongue</x> &amp; &lt;tags&gt;"), "Me encanta onetongue & <tags>")
    }

    func testFixedTranslationAndWholeWordsOnly() {
        let result = GlossaryMarkup.protect("The bank, not the banker.", with: [bank])
        XCTAssertEqual(result.text, "The <x>orilla</x>, not the banker.")
    }

    func testLongestTermWins() {
        let result = GlossaryMarkup.protect("New York", with: [GlossaryEntry(term: "York"), GlossaryEntry(term: "New York")])
        XCTAssertEqual(result.text, "<x>New York</x>")
    }

    func testEntriesApplyPerLanguage() {
        let spanish = LanguagePair(source: .english, target: Language("es"), glossary: [keepBrand, bank])
        let german = LanguagePair(source: .english, target: Language("de"), glossary: [keepBrand, bank])
        XCTAssertEqual(spanish.applicableGlossary.count, 2)
        XCTAssertEqual(german.applicableGlossary, [keepBrand])
    }

    func testPromptListsGlossary() {
        let pair = LanguagePair(source: .english, target: Language("es"), glossary: [keepBrand, bank])
        let prompt = TranslationPrompt.system(for: pair)
        XCTAssertTrue(prompt.contains("Keep \"OneTongue\" exactly as it is."))
        XCTAssertTrue(prompt.contains("Translate \"bank\" as \"orilla\"."))
    }

    func testDeepLKeepsTermsWithIgnoredTags() async throws {
        let client = FakeHTTPClient(body: #"{"translations":[{"text":"Me encanta <x>OneTongue</x>"}]}"#)
        let provider = DeepLProvider(apiKey: "k:fx", client: client)
        let pair = LanguagePair(source: .english, target: Language("es"), glossary: [keepBrand])
        let result = try await provider.translate("I love OneTongue", pair: pair)
        XCTAssertEqual(result, "Me encanta OneTongue")
        XCTAssertEqual(client.lastJSON["tag_handling"] as? String, "xml")
        XCTAssertEqual(client.lastJSON["ignore_tags"] as? [String], ["x"])
    }

    func testDeepLSendsPlainTextWithoutGlossaryHits() async throws {
        let client = FakeHTTPClient(body: #"{"translations":[{"text":"Hola"}]}"#)
        let provider = DeepLProvider(apiKey: "k:fx", client: client)
        _ = try await provider.translate("Hello & bye", pair: LanguagePair(source: .english, target: Language("es"), glossary: [keepBrand]))
        XCTAssertNil(client.lastJSON["tag_handling"])
        XCTAssertEqual(client.lastJSON["text"] as? [String], ["Hello & bye"])
    }
}

final class ProviderAlternativesTests: XCTestCase {
    func testOpenAIAlternatives() async throws {
        let client = FakeHTTPClient(body: #"{"choices":[{"message":{"content":"Hola\n2. Buenas\n- ¡Hola!"}}]}"#)
        let provider = OpenAICompatibleProvider(apiKey: "k", model: "m", client: client)
        let options = try await provider.alternatives(to: "Hello", pair: LanguagePair(source: .english, target: Language("es")), count: 3)
        XCTAssertEqual(options, ["Hola", "Buenas", "¡Hola!"])
        let system = (client.lastJSON["messages"] as? [[String: String]])?.first?["content"] ?? ""
        XCTAssertTrue(system.contains("Give 3 different good translations"))
    }

    func testDeepLOffersFormalAndInformalVersions() async throws {
        let client = FakeHTTPClient(body: #"{"translations":[{"text":"Wie geht es Ihnen?"}]}"#)
        let provider = DeepLProvider(apiKey: "k:fx", client: client)
        let options = try await provider.alternatives(to: "How are you?", pair: LanguagePair(source: .english, target: Language("de")), count: 3)
        XCTAssertEqual(options.count, 2)
        XCTAssertEqual(client.lastJSON["formality"] as? String, "prefer_less")
    }
}
