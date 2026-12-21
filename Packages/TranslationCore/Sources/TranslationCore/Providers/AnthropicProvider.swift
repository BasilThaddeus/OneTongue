import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Anthropic's Claude models, through the Messages API.
public struct AnthropicProvider: TranslationProvider {
    public static let defaultModel = "claude-haiku-5-5"

    public let id = "anthropic"
    public let displayName = "Claude"
    private let apiKey: String
    private let model: String
    private let baseURL: URL
    private let client: any HTTPClient

    public init(
        apiKey: String,
        model: String = AnthropicProvider.defaultModel,
        baseURL: URL = URL(string: "https://api.anthropic.com/v1")!,
        client: any HTTPClient = URLSessionHTTPClient()
    ) {
        self.apiKey = apiKey
        self.model = model
        self.baseURL = baseURL
        self.client = client
    }

    public func translate(_ text: String, pair: LanguagePair) async throws -> String {
        try await complete(system: TranslationPrompt.system(for: pair), user: text)
    }

    public func alternatives(to text: String, pair: LanguagePair, count: Int) async throws -> [String] {
        let reply = try await complete(system: TranslationPrompt.alternatives(for: pair, count: count), user: text)
        return TranslationPrompt.parseAlternatives(reply)
    }

    private func complete(system: String, user text: String) async throws -> String {
        guard !apiKey.isEmpty else {
            throw TranslationError.notReady("Add your Anthropic API key in OneTongue Settings.")
        }
        let body = MessagesRequest(
            model: model,
            max_tokens: 1024,
            system: system,
            messages: [.init(role: "user", content: text)]
        )
        let request = try HTTP.jsonRequest(
            url: baseURL.appendingPathComponent("messages"),
            headers: ["x-api-key": apiKey, "anthropic-version": "2023-06-01"],
            body: body
        )
        let data = try await HTTP.send(request, with: client, service: displayName)
        guard let response = try? JSONDecoder().decode(MessagesResponse.self, from: data) else {
            throw TranslationError.providerFailure("Claude sent a response OneTongue couldn't read.")
        }
        let text = response.content.filter { $0.type == "text" }.compactMap(\.text).joined()
        return text
    }

    public func availability(for pair: LanguagePair) async -> ProviderAvailability {
        apiKey.isEmpty ? .needsSetup("Add your Anthropic API key in OneTongue Settings.") : .ready
    }

    private struct MessagesRequest: Encodable {
        struct Message: Encodable {
            let role: String
            let content: String
        }
        let model: String
        let max_tokens: Int
        let system: String
        let messages: [Message]
    }

    private struct MessagesResponse: Decodable {
        struct Block: Decodable {
            let type: String
            let text: String?
        }
        let content: [Block]
    }
}
