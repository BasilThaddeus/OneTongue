import Foundation
import TranslationCore

/// The translation engines people can pick in Settings.
enum Engine: String, CaseIterable, Identifiable {
    case apple
    case openai
    case anthropic
    case deepl
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .apple: return "Apple (on-device)"
        case .openai: return "OpenAI"
        case .anthropic: return "Claude (Anthropic)"
        case .deepl: return "DeepL"
        case .custom: return "Custom / local server"
        }
    }

    var summary: String {
        switch self {
        case .apple:
            return "Free and private: text never leaves your Mac. Needs the languages downloaded in System Settings → General → Language & Region → Translation Languages."
        case .openai:
            return "Uses your own OpenAI API key. Good at natural, idiomatic translation. You pay OpenAI for usage."
        case .anthropic:
            return "Uses your own Anthropic API key. Good at tone and nuance. You pay Anthropic for usage."
        case .deepl:
            return "Uses your own DeepL API key. Fast, high-quality translation; the free plan includes a monthly allowance."
        case .custom:
            return "Any server with an OpenAI-compatible API: Ollama, LM Studio and llama.cpp on this Mac, or services like OpenRouter and Groq."
        }
    }

    /// The service that receives typed text, for the privacy note. Nil when it stays on the Mac.
    var cloudServiceName: String? {
        switch self {
        case .apple, .custom: return nil
        case .openai: return "OpenAI"
        case .anthropic: return "Anthropic"
        case .deepl: return "DeepL"
        }
    }

    var usesAPIKey: Bool { self != .apple }
    var apiKeyIsOptional: Bool { self == .custom }
    var usesModel: Bool { self == .openai || self == .anthropic || self == .custom }
    var usesServerURL: Bool { self == .custom }

    var defaultModel: String {
        switch self {
        case .openai: return "gpt-4.1-mini"
        case .anthropic: return AnthropicProvider.defaultModel
        default: return ""
        }
    }

    var apiKeyPage: URL? {
        switch self {
        case .openai: return URL(string: "https://platform.openai.com/api-keys")
        case .anthropic: return URL(string: "https://console.anthropic.com/settings/keys")
        case .deepl: return URL(string: "https://www.deepl.com/your-account/keys")
        default: return nil
        }
    }

    /// Whether the engine can translate almost any language (so the full language list applies).
    var translatesAnyLanguage: Bool { self != .apple }

    /// AI engines follow any style, including fun ones, and can rewrite within one language.
    var supportsStyles: Bool { self == .openai || self == .anthropic || self == .custom }

    /// Casual and Formal: AI engines and DeepL.
    var supportsFormality: Bool { supportsStyles || self == .deepl }

    /// Apple's on-device engine offers only one translation.
    var supportsAlternatives: Bool { self != .apple }

    /// Apple's on-device engine has no way to follow a glossary.
    var supportsGlossary: Bool { self != .apple }

    func canDo(_ style: TranslationStyle) -> Bool {
        if style.instruction == nil { return true }
        if supportsStyles { return true }
        return supportsFormality && style.formality != nil
    }
}
