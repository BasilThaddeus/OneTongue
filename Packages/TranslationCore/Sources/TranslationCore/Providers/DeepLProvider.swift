import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// DeepL's translation API. Free-plan keys end in ":fx" and use a different host.
public struct DeepLProvider: TranslationProvider {
    public let id = "deepl"
    public let displayName = "DeepL"
    private let apiKey: String
    private let client: any HTTPClient

    public init(apiKey: String, client: any HTTPClient = URLSessionHTTPClient()) {
        self.apiKey = apiKey
        self.client = client
    }

    var baseURL: URL {
        apiKey.hasSuffix(":fx")
            ? URL(string: "https://api-free.deepl.com/v2")!
            : URL(string: "https://api.deepl.com/v2")!
    }

    var endpoint: URL { baseURL.appendingPathComponent("translate") }

    /// Characters used and allowed in the current billing period.
    public struct Usage: Equatable, Sendable {
        public let characterCount: Int
        public let characterLimit: Int

        public init(characterCount: Int, characterLimit: Int) {
            self.characterCount = characterCount
            self.characterLimit = characterLimit
        }

        /// 0…1
        public var fraction: Double {
            characterLimit > 0 ? min(1, Double(characterCount) / Double(characterLimit)) : 0
        }
    }

    /// Asks DeepL how much of this period's allowance has been used.
    public func usage() async throws -> Usage {
        guard !apiKey.isEmpty else {
            throw TranslationError.notReady("Add your DeepL API key in OneTongue Settings.")
        }
        var request = URLRequest(url: baseURL.appendingPathComponent("usage"), timeoutInterval: 20)
        request.setValue("DeepL-Auth-Key \(apiKey)", forHTTPHeaderField: "Authorization")
        let data = try await HTTP.send(request, with: client, service: displayName)
        guard let response = try? JSONDecoder().decode(UsageResponse.self, from: data) else {
            throw TranslationError.providerFailure("DeepL sent a usage report OneTongue couldn't read.")
        }
        return Usage(characterCount: response.character_count, characterLimit: response.character_limit)
    }

    private struct UsageResponse: Decodable {
        let character_count: Int
        let character_limit: Int
    }

    public func translate(_ text: String, pair: LanguagePair) async throws -> String {
        guard !apiKey.isEmpty else {
            throw TranslationError.notReady("Add your DeepL API key in OneTongue Settings.")
        }
        if pair.style.needsAI {
            throw TranslationError.notReady("DeepL can't do the \(pair.style.name) style. Choose Natural, Casual or Formal, or an AI engine.")
        }
        // Glossary terms are wrapped in a tag DeepL is told to leave untouched.
        let marked = GlossaryMarkup.protect(text, with: pair.applicableGlossary)
        let body = TranslateRequest(
            text: [marked.changed ? marked.text : text],
            target_lang: Self.targetCode(for: pair.target),
            source_lang: pair.source.map(Self.sourceCode(for:)),
            formality: pair.style.formality.map { $0 == .more ? "prefer_more" : "prefer_less" },
            tag_handling: marked.changed ? "xml" : nil,
            ignore_tags: marked.changed ? [GlossaryMarkup.tag] : nil
        )
        let request = try HTTP.jsonRequest(
            url: endpoint,
            headers: ["Authorization": "DeepL-Auth-Key \(apiKey)"],
            body: body
        )
        let data = try await HTTP.send(request, with: client, service: displayName)
        guard let response = try? JSONDecoder().decode(TranslateResponse.self, from: data),
              let first = response.translations.first
        else {
            throw TranslationError.providerFailure("DeepL sent a response OneTongue couldn't read.")
        }
        return marked.changed ? GlossaryMarkup.restore(first.text) : first.text
    }

    public func availability(for pair: LanguagePair) async -> ProviderAvailability {
        apiKey.isEmpty ? .needsSetup("Add your DeepL API key in OneTongue Settings.") : .ready
    }

    /// DeepL has no "other phrasings" option, but more and less formal versions differ
    /// in languages with formal and informal forms (German, Spanish, French...).
    public func alternatives(to text: String, pair: LanguagePair, count: Int) async throws -> [String] {
        var results: [String] = []
        for formality in [TranslationStyle.formal, TranslationStyle.casual] {
            var variant = pair
            variant.style = formality
            if let text = try? await translate(text, pair: variant) { results.append(text) }
        }
        return results
    }

    /// DeepL wants regional variants for a few target languages.
    static func targetCode(for language: Language) -> String {
        switch language.code.lowercased() {
        case "en": return "EN-US"
        case "pt": return "PT-BR"
        case "zh", "zh-hans": return "ZH-HANS"
        case "zh-hant": return "ZH-HANT"
        default: return language.code.uppercased()
        }
    }

    /// Source languages never take a region.
    static func sourceCode(for language: Language) -> String {
        String(language.code.split(separator: "-").first ?? Substring(language.code)).uppercased()
    }

    private struct TranslateRequest: Encodable {
        let text: [String]
        let target_lang: String
        let source_lang: String?
        let formality: String?
        let tag_handling: String?
        let ignore_tags: [String]?
    }

    private struct TranslateResponse: Decodable {
        struct Translation: Decodable { let text: String }
        let translations: [Translation]
    }
}
