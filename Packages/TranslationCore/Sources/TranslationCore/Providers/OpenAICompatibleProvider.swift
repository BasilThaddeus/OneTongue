import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Any service that speaks OpenAI's Chat Completions API: OpenAI itself, OpenRouter,
/// Groq, and local servers such as Ollama, LM Studio and llama.cpp.
public struct OpenAICompatibleProvider: TranslationProvider {
    public static let openAIBaseURL = URL(string: "https://api.openai.com/v1")!
    public static let ollamaBaseURL = URL(string: "http://localhost:11434/v1")!

    public let id: String
    public let displayName: String
    private let baseURL: URL
    private let apiKey: String?
    private let model: String
    private let client: any HTTPClient

    /// - Parameters:
    ///   - baseURL: The API root, e.g. `https://api.openai.com/v1` (without `/chat/completions`).
    ///   - apiKey: Sent as a Bearer token. Local servers usually need none.
    public init(
        id: String = "openai",
        displayName: String = "OpenAI",
        baseURL: URL = OpenAICompatibleProvider.openAIBaseURL,
        apiKey: String?,
        model: String,
        client: any HTTPClient = URLSessionHTTPClient()
    ) {
        self.id = id
        self.displayName = displayName
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.model = model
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
        var headers: [String: String] = [:]
        if let apiKey, !apiKey.isEmpty {
            headers["Authorization"] = "Bearer \(apiKey)"
        }
        let body = ChatRequest(
            model: model,
            messages: [
                .init(role: "system", content: system),
                .init(role: "user", content: text),
            ]
        )
        let request = try HTTP.jsonRequest(
            url: baseURL.appendingPathComponent("chat/completions"),
            headers: headers,
            body: body
        )
        let data = try await HTTP.send(request, with: client, service: displayName)
        guard let response = try? JSONDecoder().decode(ChatResponse.self, from: data),
              let content = response.choices.first?.message.content
        else {
            throw TranslationError.providerFailure("\(displayName) sent a response OneTongue couldn't read.")
        }
        return content
    }

    public func availability(for pair: LanguagePair) async -> ProviderAvailability {
        if baseURL == Self.openAIBaseURL, apiKey?.isEmpty ?? true {
            return .needsSetup("Add your OpenAI API key in OneTongue Settings.")
        }
        return .ready
    }

    private struct ChatRequest: Encodable {
        struct Message: Encodable {
            let role: String
            let content: String
        }
        let model: String
        let messages: [Message]
    }

    private struct ChatResponse: Decodable {
        struct Choice: Decodable {
            struct Message: Decodable { let content: String? }
            let message: Message
        }
        let choices: [Choice]
    }
}
