#if canImport(Translation)
import Foundation
import Translation
import TranslationCore

/// Apple's on-device translation (the engine behind the Translate app).
///
/// Free, private and offline. Creating a session without a SwiftUI view needs
/// macOS 26 or later. Languages must be downloaded first, in
/// System Settings → General → Language & Region → Translation Languages.
@available(macOS 26.0, iOS 26.0, *)
public final class AppleTranslationProvider: TranslationProvider, @unchecked Sendable {
    public let id = "apple"
    public let displayName = "Apple (on-device)"

    private let lock = NSLock()
    private var sessions: [LanguagePair: TranslationSession] = [:]

    public init() {}

    public func translate(_ text: String, pair: LanguagePair) async throws -> String {
        guard let source = pair.source else {
            // The installed-language initializer needs an explicit source.
            throw TranslationError.notReady("Choose a source language for on-device translation.")
        }
        let session = self.session(for: pair, source: source)
        do {
            let response = try await session.translate(text)
            return response.targetText
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // A failed session can't be reused; make a new one next time.
            dropSession(for: pair)
            switch await availability(for: pair) {
            case .ready: throw TranslationError.providerFailure(error.localizedDescription)
            case .unsupported: throw TranslationError.unsupportedPair(pair)
            case .needsSetup: throw TranslationError.notReady(Self.downloadHint(for: pair))
            }
        }
    }

    public func availability(for pair: LanguagePair) async -> ProviderAvailability {
        guard let source = pair.source else {
            return .needsSetup("Choose a source language for on-device translation.")
        }
        let status = await LanguageAvailability().status(
            from: Locale.Language(identifier: source.code),
            to: Locale.Language(identifier: pair.target.code)
        )
        switch status {
        case .installed: return .ready
        case .supported: return .needsSetup(Self.downloadHint(for: pair))
        case .unsupported: return .unsupported
        @unknown default: return .unsupported
        }
    }

    /// Languages Apple can translate on this Mac, one per language (regions merged),
    /// e.g. `en`, `es`, `zh-Hans`.
    public static func supportedLanguages() async -> [Language] {
        var seen = Set<String>()
        var result: [Language] = []
        for language in await LanguageAvailability().supportedLanguages {
            guard var code = language.languageCode?.identifier else { continue }
            if code == "zh" {
                code += "-" + (language.script?.identifier ?? "Hans")
            }
            if seen.insert(code).inserted {
                result.append(Language(code))
            }
        }
        return result
    }

    /// Apple's languages as of macOS 26, used until the live list has loaded.
    public static let knownLanguages: [Language] = [
        "ar", "de", "en", "es", "fr", "hi", "id", "it", "ja", "ko", "nl", "pl",
        "pt", "ru", "th", "tr", "uk", "vi", "zh-Hans", "zh-Hant",
    ].map(Language.init)

    private func session(for pair: LanguagePair, source: Language) -> TranslationSession {
        lock.lock()
        defer { lock.unlock() }
        if let existing = sessions[pair] { return existing }
        let session = TranslationSession(
            installedSource: Locale.Language(identifier: source.code),
            target: Locale.Language(identifier: pair.target.code)
        )
        sessions[pair] = session
        return session
    }

    private func dropSession(for pair: LanguagePair) {
        lock.lock()
        sessions[pair] = nil
        lock.unlock()
    }

    private static func downloadHint(for pair: LanguagePair) -> String {
        "Download the \(pair.source?.code ?? "?") and \(pair.target.code) languages in System Settings → General → Language & Region → Translation Languages."
    }
}
#endif
