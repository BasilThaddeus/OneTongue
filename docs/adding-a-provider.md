# Adding a translation engine

Every engine implements `TranslationProvider` from `Packages/TranslationCore`:

```swift
public protocol TranslationProvider: Sendable {
    var id: String { get }            // "deepl"
    var displayName: String { get }   // "DeepL"
    func translate(_ text: String, pair: LanguagePair) async throws -> String
    func availability(for pair: LanguagePair) async -> ProviderAvailability  // optional
}
```

## Rules

- **Expect partial sentences.** `translate` is called while someone is still typing, so text is often mid-sentence.
- **Support cancellation.** When a newer keystroke arrives, the request in flight is cancelled. Use `URLSession`'s async APIs (they cancel automatically) or call `try Task.checkCancellation()`.
- **Be fast.** Results are only useful within a second or so. Use streaming or small models where possible.
- **Throw `TranslationError`** so the panel can show a helpful message: `.notReady("…what to do…")`, `.unsupportedPair`, or `.providerFailure`.
- **Don't trim or pad whitespace yourself.** `LiveTranslator` handles leading and trailing spaces.
- **Never log typed text.**
- **API keys** are read from the Keychain by the app and passed to your initializer. Never read them from files or environment variables in release builds.

## Where to put it

- An engine that only uses Foundation and `URLSession` (DeepL, Google, OpenAI-compatible APIs, Ollama) goes in `Packages/TranslationCore/Sources/TranslationCore/Providers/`, so every platform gets it.
- An engine that uses a platform framework gets its own target, like `AppleTranslationProvider`.

## Tests

Add tests in `Packages/TranslationCore/Tests/`. Don't call real services in tests; inject a fake `URLSession`/`URLProtocol` and check the request you build and how you parse the response.

## LLM engines

LLMs can do better than literal translation because they can be told the context ("casual chat message", "keep emoji"). Keep the prompt in the provider, ask for the translation only (no explanations or quotes), and keep the earlier conversation as optional context in a future version of the protocol.
