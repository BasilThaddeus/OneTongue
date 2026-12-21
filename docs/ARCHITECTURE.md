# Architecture

## Why an input method

OneTongue is a macOS **input method**, built with InputMethodKit, the same system that Chinese and Japanese keyboards use. While you type, text sits in a temporary *composition* (marked text) that the app hasn't received yet. Only when you commit does the app get the final text. That fits live translation well: the translation can keep changing until you accept it.

Compared with an app that watches keystrokes and rewrites text fields, an input method:

- works in every app that supports text input, the same way;
- doesn't need Accessibility or Input Monitoring permission;
- doesn't fight the app's undo history or cursor;
- is automatically disabled in password fields by macOS.

## Parts

```
┌──────────── macOS/ (AppKit, InputMethodKit) ─────────────┐
│ main.swift            starts IMKServer                   │
│ InputController       one per text field: keys, marked   │
│                       text, commit, menu                 │
│ PreviewPanel          floating panel with the English    │
│ AppState              settings, chosen engine, cache     │
│ StatusItemController  menu bar item                      │
│ SettingsWindow        SwiftUI settings, Keychain keys    │
└───────────────┬──────────────────────────────────────────┘
                │ submit(buffer) / updates
┌───────────────▼──────── Packages/TranslationCore ────────┐
│ LiveTranslator        debounce, cancel, drop stale       │
│ TranslationCache      LRU of recent translations         │
│ Whitespace            keeps spaces around translations   │
│ TranslationProvider   protocol every engine implements   │
│   ├ MockTranslationProvider      (tests, UI development) │
│   ├ OpenAICompatibleProvider     (OpenAI, Ollama, …)     │
│   ├ AnthropicProvider / DeepLProvider                    │
│   └ AppleTranslationProvider     (on-device, macOS 26+)  │
└──────────────────────────────────────────────────────────┘
```

`TranslationCore` depends only on Foundation and must build on Linux, so the Windows and Linux ports can share it. Platform engines (like Apple's) live in their own targets.

## What happens on a keystroke

1. `InputController.handle(_:client:)` receives the key and appends it to the English `buffer`.
2. The whole buffer is sent to `LiveTranslator.submit` through one ordered queue.
3. `LiveTranslator` cancels any pending request and waits for a 200 ms pause in typing.
4. It translates the **whole** buffer (or returns it from the cache). Leading and trailing spaces are kept.
5. If the buffer changed while that was running, the result is dropped. Otherwise it's published on `updates`.
6. The controller shows the translation as marked text and the English in the panel. Until a fresh translation arrives, the previous one stays on screen, so the text doesn't flicker.
7. **Return / Tab** inserts the translation. If it isn't ready yet, the controller asks for it immediately (no debounce) and waits up to 3 seconds; after that it inserts the English rather than lose it. **Esc** inserts the English.

Re-translating the whole sentence each time is what makes the output correct itself: "I saw her duck" changes meaning when "…under the table" follows.

## Installing and first launch

`main.swift` checks where the app is running from (`Installer.swift`):

- **From `~/Library/Input Methods`:** it's the input method. It starts the `IMKServer`, the menu bar item and, until setup is finished, the welcome window (`WelcomeWindow.swift`).
- **From anywhere else** (a disk image, Applications): it only shows the installer, which copies the app into Input Methods, registers and enables the input source with the Text Input Sources API, opens the installed copy and quits.

## Checking and reading translations

- **Back-translation.** With `backTranslates` on, `LiveTranslator` translates each finished translation back into the source language and publishes it as a `.meaning` update. The panel shows it as "Means: …".
- **Translating what you receive** (`Reading.swift`). A Carbon hot key (⌃⌥R by default) reads the selected text of the focused element through the Accessibility API, off the main thread, and translates it from your target language into your source language (`readingPair`). The **Services → Translate with OneTongue** menu item (declared under `NSServices` in `project.yml`) does the same from the pasteboard and needs no permission. Results appear in `ReadingPanel`, a non-activating popover that closes when you click elsewhere.
- **Language detection** (`LanguageDetection.swift`, `LanguageDetector.swift`). With `detectsDirection` on, `LiveTranslator` asks a `LanguageDetecting` (Apple's NaturalLanguage framework in the app) whether typed text is in the target language, and if it clearly is, translates the other way (`Direction.resolve`). Updates report the direction used. Selected text for ⌃⌥R is detected the same way.
- **Alternatives.** `TranslationProvider.alternatives(to:pair:count:)` returns other phrasings: AI engines are asked for several lines (`TranslationPrompt.alternatives`), DeepL returns its formal and informal versions, Apple returns none. ↓ in the input controller shows them in the panel.
- **Glossary** (`Glossary.swift`). Entries travel with the `LanguagePair`. AI engines receive them as prompt instructions; for DeepL, `GlossaryMarkup` wraps matching terms in an `<x>` tag that DeepL is told to ignore, then removes the tags from the result.

## Per-app settings

`AppRule` gives one app (by bundle identifier) its own languages and style, or turns translation off there. When a text field gains focus, its controller tells `AppState` which app is active (`setActiveApp`). Language, style and swap changes from the menu bar or shortcuts then apply to that app's rule if it has one, otherwise to the global settings. Each controller configures its translator for its own app (`translatorConfiguration(for:)`). Settings edits the global values in its Languages and Style sections, and rules in the Apps section.

## Settings

`AppState` owns the settings and the current engine. Preferences live in `UserDefaults` for the bundle `com.onetongue.inputmethod.OneTongue` (`translationEnabled`, `targetLanguage`, `engine`, `model.<engine>`, `customServerURL`, `showsMenuBarItem`, and `provider` = `mock` for development). API keys are stored in the Keychain (`Keychain.swift`), under the service `com.onetongue.api-keys`.

Changing a setting posts `AppState.didChange`. Each input controller then reconfigures its `LiveTranslator` through the same ordered queue as the keystrokes, the menu bar item refreshes, and the settings window reloads.

The process is an `LSUIElement` app (no Dock icon), so it can show:

- a **menu bar item** (`StatusItemController`): on/off, target language, engine, Settings;
- a **settings window** (`SettingsWindow.swift`, SwiftUI): engine, API key, model, server URL, a Test button;
- the **input menu** entries macOS shows for the input source (`MenuBuilder` with the `.inputMenu` style).

Keystrokes typed into OneTongue's own windows are passed straight through, so an API key is never translated.

## Future platforms

- **Windows:** a Text Services Framework (TSF) text input processor has the same composition model.
- **Linux:** IBus or Fcitx5 engines also support preedit (composition) text.
- **iOS:** a custom keyboard extension, with the translation shown in its suggestion bar.

All of them can reuse `TranslationCore` (Swift runs on Windows and Linux) or port its small amount of logic.
